import Foundation

/// A record with its place in the order the server accepted them.
struct SharedNumbered: Codable, Equatable, Sendable {
    let number: Int
    let record: SealedRecord
}

/// Something that was skipped. The rest of the page still counts.
public struct SharedRefusal: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case broken(SharedError)
        /// Not later than what that phone already sent.
        case old
        case notMember
        case notAllowed
        /// A person's key can't be exchanged for another.
        case changedKey
        case tooMany
        /// The new keys themselves couldn't be used.
        case keys(SharedError)
    }

    public let number: Int?
    public let author: SharedID?
    public let reason: Reason
}

/// One reply from the server: what was accepted after a certain number.
public struct SharedPage: Decodable, Sendable {
    /// Changes when the server has been restored from a backup.
    let run: String
    let keyNumber: Int
    /// The latest keys, encrypted for me.
    let keys: Data?
    let after: Int
    let last: Int
    let hasMore: Bool
    /// This phone was away too long for the server to say what was removed, so it gets a copy of everything.
    let isFull: Bool
    /// The server was restored and takes nothing before the owner's phone has confirmed the keys.
    let isWaiting: Bool
    /// The last removal that the server no longer knows about.
    let forgotten: Int
    /// Someone who had the latest keys may have gone, also if this phone never knew them. Only the owner hears of it.
    let needsKeys: Bool
    /// Who the server lets in. Only for comparing with the records.
    public let members: Set<SharedID>
    let changes: [SharedNumbered]
    let broken: [SharedRefusal]

    private enum CodingKeys: String, CodingKey { case run, keyNumber, keys, after, last, hasMore, isFull, isWaiting, forgotten, needsKeys, members, changes }

    /// Each record by itself, so a broken one can't hold up the others.
    private struct Lenient: Decodable {
        private enum CodingKeys: String, CodingKey { case number, record }
        var change: SharedNumbered?
        var refusal: SharedRefusal?

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            let number = try? container?.decode(Int.self, forKey: .number)
            do {
                guard let container, let number else { throw SharedError.unreadable }
                change = SharedNumbered(number: number, record: try container.decode(SealedRecord.self, forKey: .record))
            } catch {
                refusal = SharedRefusal(number: number, author: nil, reason: .broken(error as? SharedError ?? .unreadable))
            }
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        run = try container.decode(String.self, forKey: .run)
        keyNumber = try container.decode(Int.self, forKey: .keyNumber)
        keys = try container.decodeIfPresent(Data.self, forKey: .keys)
        after = try container.decode(Int.self, forKey: .after)
        last = try container.decode(Int.self, forKey: .last)
        hasMore = try container.decode(Bool.self, forKey: .hasMore)
        isFull = try container.decodeIfPresent(Bool.self, forKey: .isFull) ?? false
        isWaiting = try container.decodeIfPresent(Bool.self, forKey: .isWaiting) ?? false
        forgotten = try container.decodeIfPresent(Int.self, forKey: .forgotten) ?? 0
        needsKeys = try container.decodeIfPresent(Bool.self, forKey: .needsKeys) ?? false
        members = Set(try container.decode([SharedID].self, forKey: .members))
        let all = try container.decode([Lenient].self, forKey: .changes)
        changes = all.compactMap(\.change)
        broken = all.compactMap(\.refusal)
        guard after >= 0, last >= after, run.utf8.count <= 100 else { throw SharedError.unreadable }
    }
}
