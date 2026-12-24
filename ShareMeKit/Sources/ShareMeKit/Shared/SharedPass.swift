import Foundation

/// Proves to the server that this is a certain member. It belongs to one membership and one server, and is never reused.
struct SharedToken: Codable, Equatable, Sendable {
    let text: String

    init() { text = SharedCrypto.random(32).base64URL }
}

/// One membership, as the Keychain keeps it: the keys, the token, and what's still to be told to the server.
struct SharedPass: Codable, Equatable, Sendable {
    /// Names the Keychain item, and the collection's file.
    let file: UUID
    /// The token goes nowhere else, also after the app has been set to another server.
    let server: URL
    let token: SharedToken
    var access: SharedAccess
    /// For the member record, in case it has to be written again.
    var myName: String
    /// False until the server has heard of a collection that was started here.
    var isStarted = true
    /// How often the server was asked to start it, and when to ask again. Each time counts towards the person's few a day.
    var startsAsked = 0
    var startAfter: Date?
    /// The person has started as many as they can this month.
    var hadTooMany = false
    var goodbye: SharedGoodbye?
    /// Invites made here and when they end, so nobody joins their own collection.
    var invites: [SharedID: Date] = [:]
    /// When new keys were made only because the server asked. Optional, like the next one, because older passes don't have it.
    var askedKeyChanges: [Date]?
    /// When this phone first saw each of the people who haven't said who they are.
    var strangersSince: [SharedID: Date]?
}

/// The person has left or stopped sharing. The server may be restored from before that, so it's repeated for as long as
/// such backups exist, also when the collection is no longer on the phone.
struct SharedGoodbye: Codable, Equatable, Sendable {
    private static let day = 86_400.0
    var since: Date
    /// The server has said that it's over.
    var isDone = false
    var checkedAt: Date?

    /// A server that never knew the collection, or has sharing switched off, never says so.
    var isOver: Bool { checkedAt.map { $0.timeIntervalSince(since) > (isDone ? 14 : 180) * Self.day } ?? false }
    func isDue(_ now: Date) -> Bool { !isOver && (checkedAt.map { now.timeIntervalSince($0) >= Self.day } ?? true) }
}

/// The person tapped Join. Kept from before the server is asked, because it may have said yes when the reply gets lost, and
/// says it again only to the same identity and token.
struct SharedJoin: Codable, Equatable, Sendable {
    let file: UUID
    let server: URL
    let token: SharedToken
    let me: SharedIdentity
    let invite: SharedInvite
    let myName: String
    let at: Date
}

/// What one Keychain item holds. A join becomes a pass in a single write.
enum SharedKeychainItem: Codable, Equatable, Sendable {
    case join(SharedJoin), pass(SharedPass)
}

/// The Keychain, on this device only. If a secret isn't stored, nothing that depends on it may be sent.
public protocol SharedSecrets: Sendable {
    /// Throws when they can't be read now, which isn't the same as there being none.
    func all() throws -> [String: Data]
    /// Nil removes it. Replacing one must never leave a moment without either.
    func set(_ data: Data?, for name: String) throws
}

extension SharedAccess: Codable {
    public init(from decoder: Decoder) throws { try self.init(data: decoder.singleValueContainer().decode(Data.self)) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data())
    }
}

extension SharedIdentity: Codable {
    public init(from decoder: Decoder) throws { try self.init(secret: decoder.singleValueContainer().decode(Data.self)) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(secret)
    }
}

extension SharedInvite: Codable {
    public init(from decoder: Decoder) throws {
        guard let invite = SharedInvite(code: try decoder.singleValueContainer().decode(String.self)) else { throw SharedError.unreadable }
        self = invite
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}

extension SharedToken: Secret {}
extension SharedPass: Secret {}
extension SharedJoin: Secret {}
extension SharedKeychainItem: Secret {}

// MARK: Links

extension SharedInvite {
    /// The secret comes after `#`, which browsers don't send to the server.
    public func link(on site: URL) -> URL? {
        guard SharedRequest.isSafe(site), var parts = URLComponents(url: site.appendingPathComponent("j/" + id.text), resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = secret.base64URL
        return parts.url
    }

    /// Reads a link to that site, or a pasted code.
    public init?(_ text: String, on site: URL) {
        let text = TextTools.trimmed(text)
        guard text.contains("#") else { self.init(code: text); return }
        guard text.utf8.count <= 500, let start = text.firstIndex(of: "#"), let link = URL(string: String(text[..<start])) else { return nil }
        self.init(code: link.lastPathComponent + "." + text[text.index(after: start)...])
        guard let own = self.link(on: site), own.absoluteString == text else { return nil }
    }

    /// Finds one anywhere in what someone pasted, because people copy the whole message.
    public static func find(in text: String, on sites: [URL]) -> SharedInvite? {
        guard text.utf8.count <= 5_000 else { return nil }
        // People put quotes, brackets and full stops around links.
        return text.split(whereSeparator: \.isWhitespace).lazy.map { $0.trimmingCharacters(in: edges) }
            .compactMap { word in sites.lazy.compactMap { SharedInvite(word, on: $0) }.first }.first
    }

    fileprivate static let edges = CharacterSet(charactersIn: ".,;:!?()[]<>\"'“”‘’«»…*")
    /// The text without the secret of any invite in it, to whatever site, and no longer than what someone may share.
    /// Everything that's kept, read or sent to be read goes through this.
    /// - Parameter hasLostLink: whether a link to an invite was taken out of it.
    public static func withoutSecrets(_ text: String, hasLostLink: Bool = false) -> String {
        let secrets = InviteSecrets(in: limited(text), hasLostLink: hasLostLink)
        let rest = secrets.found.isEmpty ? limited(text) : secrets.rest
        // The cut may have gone through a secret.
        return isTooLong(text) ? String(rest.unicodeScalars.dropLast(100)) : rest
    }

    /// Whether there's one in it.
    public static func isIn(_ text: String, hasLostLink: Bool = false) -> Bool { !InviteSecrets(in: limited(text), hasLostLink: hasLostLink).found.isEmpty }

    private static func isTooLong(_ text: String) -> Bool { text.utf8.count > FieldLimit.sharedText }
    private static func limited(_ text: String) -> String { isTooLong(text) ? TextTools.tidied(text, maximumBytes: FieldLimit.sharedText) : text }

    /// Where links that open the app begin, for a domain like `share.example.com`. Nil if it's anything more or less than that.
    public static func site(domain: String?) -> URL? {
        guard let domain, domain.contains("."), domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-.".contains($0)) }) else { return nil }
        return URL(string: "https://" + domain)
    }
}

extension URL {
    public var withoutInviteSecret: URL {
        let secrets = InviteSecrets(in: absoluteString)
        return secrets.found.isEmpty ? self : URL(string: secrets.rest) ?? self
    }
}

extension ShareInput {
    public var holdsInvite: Bool {
        url.map { !InviteSecrets(in: $0.absoluteString).found.isEmpty } == true || text.map { SharedInvite.isIn($0, hasLostLink: leadsToInvite) } == true
    }

    public var withoutInviteSecret: ShareInput {
        ShareInput(url: url?.withoutInviteSecret, text: text.map { SharedInvite.withoutSecrets($0, hasLostLink: leadsToInvite) }, origin: origin)
    }

    /// Whether there's another link beside an invite, or more words than the message written for it.
    var holdsMoreThanInvite: Bool {
        func isInvite(_ word: String) -> Bool { !InviteSecrets(in: word.prefix(FieldLimit.address) + "#").found.isEmpty }
        let kept = withoutInviteSecret
        // `SharedWords.message`, whatever the collection is called.
        let own = (kept.text ?? "").replacingOccurrences(of: #"Join “[^\n]*Join With an Invite\."#, with: "", options: .regularExpression)
        let words = own.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: SharedInvite.edges) }.filter { !isInvite($0) }
        return kept.url.map { !isInvite($0.absoluteString) } == true || words.contains { $0.lowercased().hasPrefix("http") } || words.joined(separator: " ").count >= 40
    }

    /// Whether the link is to an invite, with or without its secret.
    private var leadsToInvite: Bool { url.map { !InviteSecrets(in: $0.absoluteString.prefix(FieldLimit.address) + "#").found.isEmpty } ?? false }
}
