import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why something didn't happen. It holds nothing about the request, so it can be shown or logged.
public enum SharedFailure: String, Error, Equatable, Sendable {
    // The server's words
    case badRequest = "bad_request"
    case unauthorized
    case notAllowed = "not_allowed"
    /// Sharing is off there, or the token is wrong, or it's long gone. They look the same, so it says nothing about what happened.
    case notFound = "not_found"
    case oldKey = "old_key"
    case changed, waiting, paused, taken
    case tooMany = "too_many"
    case full
    case removed, left, ended, used
    case tooBig = "too_big"
    case slowDown = "slow_down"
    case tooManyStarted = "too_many_started"
    case busy, failed

    // Ours
    case off
    /// There's no connection, so the server can't have got it.
    case offline
    /// It may have got it.
    case unreachable
    /// Too soon after the last requests. The rest follows by itself.
    case later
    case ownInvite, alreadyIn
    /// There have been too many key changes for another one.
    case needsNewCollection

    private static let codes: [Int: Set<SharedFailure>] = [
        400: [.badRequest], 401: [.unauthorized], 403: [.notAllowed], 404: [.notFound], 413: [.tooBig],
        409: [.oldKey, .changed, .waiting, .paused, .taken, .tooMany, .full], 410: [.removed, .left, .ended, .used],
        429: [.slowDown, .tooManyStarted], 500: [.failed], 503: [.busy],
    ]

    /// A code counts only with its own status. A proxy's bare 410 mustn't look like the end of a collection.
    init(_ reply: SharedReply) {
        struct Body: Decodable { let code: String }
        let known = Self.codes[reply.status] ?? []
        let said = (try? JSONDecoder().decode(Body.self, from: reply.body)).flatMap { SharedFailure(rawValue: $0.code) }
        if let said, known.contains(said) { self = said } else {
            switch reply.status {
            case 404: self = .notFound
            case 429: self = .slowDown
            case 503: self = .busy
            default: self = .failed
            }
        }
    }
}

struct SharedReply: Sendable {
    let status: Int
    var retryAfter: String?
    var body = Data()

    /// Seconds or a date. At most a day, so a mistake there doesn't stop sharing for good.
    func wait(_ now: Date) -> TimeInterval? {
        guard let text = retryAfter.map(TextTools.trimmed) else { return nil }
        var seconds = Double(text)
        if seconds == nil {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.timeZone = TimeZone(identifier: "GMT")
            format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            seconds = format.date(from: text)?.timeIntervalSince(now)
        }
        return seconds.flatMap { $0.isFinite ? min(max($0, 0), 86_400) : nil }
    }
}

/// One request to the server. IDs are in its address, so that is never shown or logged either.
struct SharedRequest: Sendable {
    let method: String
    let path: String
    var query: [String: String] = [:]
    var body: Data?
    /// Nil for someone who has no token yet. Those requests need the usual proof of who's asking.
    var token: SharedToken?

    /// HTTPS only. Plain HTTP is for a server on this machine, for development.
    static func isSafe(_ server: URL) -> Bool {
        guard let host = server.host, !host.isEmpty, server.user == nil, server.password == nil, server.query == nil, server.fragment == nil else { return false }
        return server.scheme == "https" || (server.scheme == "http" && ["localhost", "127.0.0.1"].contains(host))
    }

    func urlRequest(to server: URL) throws -> URLRequest {
        guard Self.isSafe(server), var parts = URLComponents(url: server.appendingPathComponent("v1/" + path), resolvingAgainstBaseURL: false) else { throw SharedFailure.off }
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw SharedFailure.off }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer " + token.text, forHTTPHeaderField: "Authorization") }
        return request
    }
}

extension SharedRequest: Secret {}

// MARK: The requests

extension SharedRequest {
    private static func json(_ value: some Encodable) throws -> Data { try JSONEncoder().encode(value) }

    static func start(_ pass: SharedPass) throws -> SharedRequest {
        struct Body: Encodable { let id, member: SharedID; let token: String }
        return try SharedRequest(method: "POST", path: "shared", body: json(Body(id: pass.access.collection, member: pass.access.me.id, token: pass.token.text)))
    }

    private init(_ method: String, _ pass: SharedPass, _ path: String = "", query: [String: String] = [:], body: Data? = nil) {
        self.init(method: method, path: "shared/" + pass.access.collection.text + path, query: query, body: body, token: pass.token)
    }

    static func goodbye(_ pass: SharedPass) -> SharedRequest {
        pass.access.isOwner ? SharedRequest("DELETE", pass) : SharedRequest("POST", pass, "/leave")
    }

    static func fetch(_ pass: SharedPass, _ collection: SharedCollection) -> SharedRequest {
        var query = ["after": String(collection.position), "forgotten": String(collection.forgotten)]
        query["run"] = collection.run
        return SharedRequest("GET", pass, "/changes", query: query)
    }

    static func send(_ pass: SharedPass, _ records: [SealedRecord]) throws -> SharedRequest {
        try SharedRequest("POST", pass, "/changes", body: json(["changes": records]))
    }

    static func confirm(_ pass: SharedPass) throws -> SharedRequest {
        try SharedRequest("POST", pass, "/confirm", body: json(["keyNumber": pass.access.keyNumber]))
    }

    static func pause(_ pass: SharedPass, _ person: SharedID) -> SharedRequest { SharedRequest("POST", pass, "/members/\(person.text)/pause") }
    static func remove(_ pass: SharedPass, _ person: SharedID) -> SharedRequest { SharedRequest("POST", pass, "/members/\(person.text)/remove") }

    static func keys(_ pass: SharedPass, _ removal: SharedRemoval) throws -> SharedRequest {
        struct Body: Encodable {
            let keyNumber, position: Int
            let remove: Set<SharedID>
            let messages: [SharedID: Data]
            let isRepeat: Bool
        }
        return try SharedRequest("POST", pass, "/keys", body: json(Body(keyNumber: removal.change.keys.number, position: removal.position,
            remove: removal.leaves.union(removal.strangers), messages: removal.messages, isRepeat: removal.isRepeat)))
    }

    static func invite(_ pass: SharedPass, _ invite: SharedInvite, greeting: SharedGreeting, change: SharedKeyChange) throws -> SharedRequest {
        struct Body: Encodable {
            let id: SharedID
            let joinHash: String
            let greeting, welcome: Data
            let keyNumber: Int
        }
        let welcome = SharedWelcome(collection: pass.access.collection, owner: pass.access.owner, change: change)
        return try SharedRequest("POST", pass, "/invites", body: json(Body(id: invite.id, joinHash: invite.joinHash, greeting: invite.seal(greeting),
                                                                           welcome: invite.seal(welcome), keyNumber: change.keys.number)))
    }

    static func cancel(_ pass: SharedPass, _ invite: SharedID) -> SharedRequest { SharedRequest("DELETE", pass, "/invites/" + invite.text) }

    static func look(_ invite: SharedInvite) throws -> SharedRequest {
        try SharedRequest(method: "POST", path: "join/" + invite.id.text, body: json(["joinToken": invite.joinToken.base64URL]))
    }

    static func accept(_ join: SharedJoin) throws -> SharedRequest {
        struct Body: Encodable { let joinToken: String; let member: SharedID; let token: String }
        return try SharedRequest(method: "POST", path: "join/\(join.invite.id.text)/accept",
                                 body: json(Body(joinToken: join.invite.joinToken.base64URL, member: join.me.id, token: join.token.text)))
    }
}
