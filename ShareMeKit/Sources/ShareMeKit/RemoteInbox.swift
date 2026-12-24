import Foundation

/// What the server is holding for this person: posts they sent to ShareMe on Instagram.
public struct RemoteInbox: Decodable, Sendable {
    public let username: String
    public let connected: Bool
    public let entries: [InboxEntry]

    private struct Post: Decodable {
        let id: UUID
        let createdAt: Date
        let url: String?
        let text: String?
        let note: String?
        let reelId: String?
    }

    private enum CodingKeys: String, CodingKey { case username, connected, entries }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        username = try container.decode(String.self, forKey: .username)
        connected = try container.decode(Bool.self, forKey: .connected)
        // Nothing is parsed here. The server keeps sending a post until it has been stored, so one that crashed
        // the app at this point would do so at every launch.
        entries = try container.decode([Lenient].self, forKey: .entries).compactMap(\.post).map { post in
            let input = ShareInput(url: post.url.flatMap { URL(string: $0) }, text: post.text).normalized()
            // Instagram doesn't always give the post's link. The caption is enough to read,
            // and we still know where it came from.
            return InboxEntry(id: post.id, createdAt: post.createdAt, input: input,
                              note: post.note.map { TextTools.tidied($0, maximumBytes: FieldLimit.caption) },
                              platform: input.url == nil ? .instagram : nil, reelID: post.reelId)
        }
    }

    /// A post this version doesn't understand stays on the server and doesn't hold up the others.
    private struct Lenient: Decodable {
        let post: Post?
        init(from decoder: Decoder) throws { post = try? Post(from: decoder) }
    }

    /// Opens the chat with ShareMe's account, which answers with a code. Nil when it isn't an account name.
    public var chat: URL? {
        guard username.range(of: #"^[A-Za-z0-9._]{1,30}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://ig.me/m/\(username)?ref=connect")
    }

    /// Finds the code in what someone typed, or in the whole message if that's what they copied.
    public static func code(in text: String) -> String? {
        let text = String(text.prefix(1_000))
        if let match = text.range(of: #"\b[A-Z2-9]{4}[ \u00a0-]?[A-Z2-9]{4}\b"#, options: .regularExpression) {
            return text[match].filter { $0.isLetter || $0.isNumber }
        }
        let typed = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        return typed.range(of: "^[A-Z2-9]{8}$", options: .regularExpression) != nil ? typed : nil
    }

    public static func decode(_ data: Data) throws -> RemoteInbox {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            // The server writes fractions of a second only when there are any.
            let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            guard let date = ISO8601DateFormatter().date(from: whole) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(text)"))
            }
            return date
        }
        return try decoder.decode(RemoteInbox.self, from: data)
    }
}
