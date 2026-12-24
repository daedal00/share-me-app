import Foundation

/// 128 random bits. Sixteen bytes and nothing else, so an ID from someone else can't be a path or a huge string.
public struct SharedID: Hashable, Codable, Sendable {
    static let size = 16
    let bytes: Data

    public init() { bytes = SharedCrypto.random(Self.size) }

    /// For a save that isn't shared yet, so a preview of it keeps the same one. Never sent.
    public init(uuid: UUID) { bytes = withUnsafeBytes(of: uuid.uuid) { Data($0) } }

    init?(bytes: Data) {
        guard bytes.count == Self.size else { return nil }
        self.bytes = Data(bytes)
    }

    public init?(_ text: String) {
        guard let bytes = Data(base64URL: text, count: Self.size) else { return nil }
        self.bytes = bytes
    }

    public var text: String { bytes.base64URL }

    /// The same bits, for what this phone keeps under a UUID. A copy made twice gets the same one.
    public var uuid: UUID { bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) } }

    public init(from decoder: Decoder) throws {
        guard let id = SharedID(try decoder.singleValueContainer().decode(String.self)) else { throw SharedError.unreadable }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// So a dictionary with IDs as keys is an object in JSON, and not a list.
extension SharedID: CodingKeyRepresentable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public var codingKey: CodingKey { Key(stringValue: text) }
    public init?<T: CodingKey>(codingKey: T) { self.init(codingKey.stringValue) }
}

extension Data {
    /// Base64 that is safe in a link, without padding.
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Accepts only the one way of writing exactly `count` bytes, so two texts never mean the same thing.
    init?(base64URL text: String, count: Int) {
        guard text.utf8.count == (count * 8 + 5) / 6 else { return nil }
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: plain + String(repeating: "=", count: (3 - count % 3) % 3)),
              data.count == count, data.base64URL == text else { return nil }
        self = data
    }
}
