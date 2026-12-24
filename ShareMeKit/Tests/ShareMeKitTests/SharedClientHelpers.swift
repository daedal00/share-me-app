import XCTest
@testable import ShareMeKit

/// The routes, on top of the pretend server. It checks tokens as the real one does and remembers what was asked.
actor PretendRoutes: SharedTransport {
    struct Invite { var collection: SharedID, joinHash: String, greeting: String, welcome: String; var usedBy: SharedID? }
    struct Asked { let method: String, path: String, server: URL, token: String?, body: String, query: [String: String] }

    var servers: [SharedID: SharedServer] = [:]
    var tokens: [SharedID: [String: SharedID]] = [:]
    var gone: [SharedID: [String: String]] = [:]
    var invites: [String: Invite] = [:]
    var asked: [Asked] = []
    /// Answers given instead of the real ones, for paths that end like this. Nil in the list stands for a lost request.
    var instead: [(end: String, replies: [SharedReply?])] = []
    /// The server does it, and the answer gets lost.
    var losesAnswer = ""
    var onAsk: (@Sendable (String) -> Void)?

    func answer(_ end: String, _ replies: SharedReply?...) { instead.append((end, replies)) }
    func answer(_ end: String, _ replies: [SharedReply?]) { instead.append((end, replies)) }
    func stopAnswering() { instead = [] }
    func loseAnswer(to end: String) { losesAnswer = end }
    func watch(_ work: @escaping @Sendable (String) -> Void) { onAsk = work }
    func forgetAsked() { asked = [] }
    func count(_ end: String) -> Int { asked.filter { $0.path.hasSuffix(end) }.count }
    var paths: [String] { asked.map { $0.method + " " + ($0.path.split(separator: "/").last.map(String.init) ?? "") } }
    func server(_ id: SharedID) -> SharedServer { servers[id]! }
    func with<T: Sendable>(_ id: SharedID, _ work: @Sendable (SharedServer) -> T) -> T { work(servers[id]!) }

    static func error(_ status: Int, _ code: String, retryAfter: String? = nil) -> SharedReply {
        SharedReply(status: status, retryAfter: retryAfter, body: Data(#"{"code":"\#(code)","error":"x"}"#.utf8))
    }

    func send(_ request: SharedRequest, to server: URL) async throws -> SharedReply {
        _ = try request.urlRequest(to: server)
        asked.append(Asked(method: request.method, path: request.path, server: server, token: request.token?.text,
                           body: String(decoding: request.body ?? Data(), as: UTF8.self), query: request.query))
        onAsk?(request.path)
        if let index = instead.firstIndex(where: { request.path.hasSuffix($0.end) && !$0.replies.isEmpty }) {
            guard let reply = instead[index].replies.removeFirst() else { throw SharedFailure.unreachable }
            return reply
        }
        let reply = try answer(request)
        if !losesAnswer.isEmpty, request.path.hasSuffix(losesAnswer) { losesAnswer = ""; throw SharedFailure.unreachable }
        return reply
    }

    private struct Body: Decodable {
        var id, member: SharedID?, token, joinToken, joinHash, greeting, welcome: String?, keyNumber, position: Int?
        var changes: [SealedRecord]?, remove: [SharedID]?, messages: [SharedID: Data]?, isRepeat: Bool?
    }

    private func json(_ value: [String: Any]) throws -> SharedReply { SharedReply(status: 200, body: try JSONSerialization.data(withJSONObject: value)) }

    private func done(_ answer: SharedServer.Answer) -> SharedReply {
        switch answer {
        case .accepted: return SharedReply(status: 204)
        case .conflict: return Self.error(409, "changed")
        case .gone: return Self.error(404, "not_found")
        case .notAllowed: return Self.error(403, "not_allowed")
        }
    }

    private func answer(_ request: SharedRequest) throws -> SharedReply {
        let parts = request.path.split(separator: "/").map(String.init)
        let body = try request.body.map { try JSONDecoder().decode(Body.self, from: $0) } ?? Body()
        if parts[0] == "join" {
            guard var invite = invites[parts[1]], SharedInvite.hash(body.joinToken ?? "") == invite.joinHash else { return Self.error(404, "not_found") }
            if parts.count == 2 { return invite.usedBy == nil ? try json(["greeting": invite.greeting]) : Self.error(410, "used") }
            if let used = invite.usedBy, used != body.member || tokens[invite.collection]?[body.token!] != used { return Self.error(410, "used") }
            invite.usedBy = body.member
            invites[parts[1]] = invite
            tokens[invite.collection, default: [:]][body.token!] = body.member
            servers[invite.collection]!.state.members.insert(body.member!)
            return try json(["welcome": invite.welcome])
        }
        if parts.count == 1 {
            if servers[body.id!] == nil { servers[body.id!] = SharedServer(collection: body.id!, owner: body.member!) }
            tokens[body.id!, default: [:]][body.token!] = body.member
            return SharedReply(status: 204)
        }
        let id = SharedID(parts[1])!
        if let code = gone[id]?[request.token?.text ?? ""] { return Self.error(410, code) }
        guard let server = servers[id], let me = tokens[id]?[request.token?.text ?? ""] else { return Self.error(404, "not_found") }
        guard server.state.members.contains(me) else { return Self.error(410, "removed") }
        switch (request.method, parts.count > 2 ? parts[2] : "") {
        case ("DELETE", ""):
            gone[id] = tokens[id]!.mapValues { _ in "ended" }
            servers[id] = nil
            return SharedReply(status: 204)
        case ("POST", "leave"):
            server.state.members.remove(me)
            server.state.needsKeys = true
            invites = invites.filter { $0.value.collection != id || $0.value.usedBy != nil }
            gone[id, default: [:]][request.token!.text] = "left"
            return SharedReply(status: 204)
        case ("GET", "changes"):
            return SharedReply(status: 200, body: try JSONEncoder().encode(server.reply(for: me, after: Int(request.query["after"]!)!)!))
        case ("POST", "changes"):
            switch server.send(body.changes!, from: me) {
            case .accepted(let records, let refused, let number):
                var answer: [String: Any] = ["accepted": records.count, "number": number]
                answer["refused"] = refused.map { _ in "not_allowed" }
                return try json(answer)
            case .conflict: return Self.error(409, server.state.isWaiting ? "waiting" : server.state.paused.contains(me) ? "paused" : "old_key")
            default: return Self.error(410, "removed")
            }
        case ("POST", "confirm"): return done(server.confirm(body.keyNumber!, by: me))
        case ("POST", "members"):
            let person = SharedID(parts[3])!
            guard server.state.members.contains(person) || parts[4] == "remove" else { return Self.error(400, "bad_request") }
            if parts[4] == "pause" { return done(server.pause(person, by: me)) }
            if server.state.members.remove(person) != nil { server.state.needsKeys = true }
            return SharedReply(status: 204)
        case ("POST", "keys"):
            return done(server.change(by: me, to: body.keyNumber!, at: body.position!, isRepeat: body.isRepeat!, removing: Set(body.remove!), messages: body.messages!))
        case ("POST", "invites"):
            guard body.keyNumber == server.state.keyNumber, !server.state.needsKeys else { return Self.error(409, "old_key") }
            invites[body.id!.text] = Invite(collection: id, joinHash: body.joinHash!, greeting: body.greeting!, welcome: body.welcome!)
            return try json(["expires": "2030-01-01T00:00:00Z"])
        case ("DELETE", "invites"):
            invites[parts[3]] = nil
            return SharedReply(status: 204)
        default: return Self.error(400, "bad_request")
        }
    }
}

/// The Keychain, for tests.
final class PretendSecrets: SharedSecrets, @unchecked Sendable {
    struct Locked: Error {}
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var fails = false
    var onSet: (@Sendable () -> Void)?

    var isLocked: Bool {
        get { lock.withLock { fails } }
        set { lock.withLock { fails = newValue } }
    }

    func all() throws -> [String: Data] { try lock.withLock { if fails { throw Locked() }; return items } }

    func set(_ data: Data?, for name: String) throws {
        try lock.withLock { if fails { throw Locked() }; items[name] = data }
        onSet?()
    }

    var stored: [SharedKeychainItem] { (try? all().values.map { try JSONDecoder().decode(SharedKeychainItem.self, from: $0) }) ?? [] }
}

final class PretendClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { time } }
    func pass(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
}

final class PretendSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// One person's phone: the real client with its own Keychain and files, and a clock everybody shares.
final class ClientPhone: @unchecked Sendable {
    let secrets = PretendSecrets(), feature = PretendSwitch(), directory: URL, clock: PretendClock, transport: any SharedTransport
    var client: SharedClient

    init(_ transport: any SharedTransport, _ clock: PretendClock) {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shared-" + UUID().uuidString)
        self.clock = clock
        self.transport = transport
        client = Self.client(directory, secrets, transport, feature, clock)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private static func client(_ directory: URL, _ secrets: PretendSecrets, _ transport: any SharedTransport, _ feature: PretendSwitch, _ clock: PretendClock) -> SharedClient {
        SharedClient(store: SharedStore(directory: directory), secrets: secrets, transport: transport, isOn: { feature.isOn }, now: { clock.now })
    }

    /// Closes the app and opens it again.
    func reopen() { client = another(transport) }
    func another(_ transport: any SharedTransport) -> SharedClient { Self.client(directory, secrets, transport, feature, clock) }
    var files: [URL] { ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" } }

    func entry(_ id: UUID) async throws -> SharedEntry { try await XCTUnwrapAsync(await client.all().first { $0.id == id }) }

    func titles(_ id: UUID) async throws -> [String] {
        let entry = try await entry(id)
        return entry.collection.saves(for: entry.access).map(\.content.title)
    }

    func add(_ title: String, to id: UUID, url: String? = nil, picture: String? = nil) async throws {
        let content = SharedContent(ParsedItem(category: .idea, title: title, imageURL: picture.flatMap(URL.init(string:)), platform: .web, sourceURL: url.flatMap(URL.init(string:))))
        try await client.write(.save(SharedID(), content), to: id)
    }

    /// Later, so nothing is waiting for its turn.
    func syncLater(_ id: UUID, _ seconds: TimeInterval = 4600) async throws {
        clock.pass(seconds)
        try await client.sync(id)
    }
}

func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T { try XCTUnwrap(value, file: file, line: line) }

func assertFails(_ failure: SharedFailure, file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> some Any) async {
    do {
        _ = try await work()
        XCTFail("it worked", file: file, line: line)
    } catch { XCTAssertEqual(error as? SharedFailure, failure, "\(error)", file: file, line: line) }
}

let site = URL(string: "https://share.example")!
