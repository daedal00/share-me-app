import Foundation

/// A share waiting to be imported into the library. Written by the share extension, read by the app.
public struct InboxEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var input: ShareInput
    public var note: String?
    public var categoryOverride: ItemCategory?
    /// Where it came from, when there's no link to tell.
    public var platform: SourcePlatform?
    /// Instagram's number for the reel. It isn't part of the reel's address, so it can't be made into a link.
    public var reelID: String?
    /// Filled in when the extension had time to parse before closing.
    public var parsed: ParsedItem?

    public init(id: UUID = UUID(), createdAt: Date = Date(), input: ShareInput, note: String? = nil,
                categoryOverride: ItemCategory? = nil, platform: SourcePlatform? = nil, reelID: String? = nil, parsed: ParsedItem? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.input = input
        self.note = note
        self.categoryOverride = categoryOverride
        self.platform = platform
        self.reelID = reelID
        self.parsed = parsed
    }
}

extension InboxEntry {
    /// Files can wait here across an update. If one part no longer decodes, the rest still gets saved.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? container.decode(T.self, forKey: key) }
        self.init(id: try container.decode(UUID.self, forKey: .id), createdAt: value(.createdAt) ?? Date(),
                  input: try container.decode(ShareInput.self, forKey: .input), note: value(.note),
                  categoryOverride: value(.categoryOverride), platform: value(.platform), reelID: value(.reelID),
                  parsed: value(.parsed))
    }
}

/// File-based queue in the App Group container: one JSON file per share. The extension and
/// the app never write the same file at the same time, and nothing needs a database lock.
public struct SharedInbox: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The inbox inside an App Group container, or a local fallback (Simulator without entitlements, tests).
    public static func forAppGroup(_ identifier: String?) -> SharedInbox {
        let fm = FileManager.default
        #if os(iOS) || os(macOS)
        if let identifier, let container = fm.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return SharedInbox(directory: container.appendingPathComponent("Inbox", isDirectory: true))
        }
        #endif
        let fallback = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return SharedInbox(directory: fallback.appendingPathComponent("ShareMeInbox", isDirectory: true))
    }

    private var encoder: JSONEncoder { JSONEncoder() }
    private var decoder: JSONDecoder { JSONDecoder() }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    public func save(_ entry: InboxEntry) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(entry)
        #if os(iOS)
        // Encrypted whenever the phone is locked.
        try data.write(to: fileURL(for: entry.id), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: fileURL(for: entry.id), options: .atomic)
        #endif
    }

    public func entries() -> [InboxEntry] {
        files().compactMap(entry(at:)).sorted { $0.createdAt < $1.createdAt }
    }

    /// Shares that can't be read right now. They stay where they are: the phone may just be locked,
    /// or a later version may understand them.
    public func unreadable() -> [URL] { files().filter { entry(at: $0) == nil } }

    private func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" }
    }

    private func entry(at file: URL) -> InboxEntry? {
        try? decoder.decode(InboxEntry.self, from: Data(contentsOf: file))
    }

    public func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    /// Removes an entry that's now in the library, unless the share sheet has added to it since it was read.
    public func removeIfUnchanged(_ imported: InboxEntry) {
        if entry(at: fileURL(for: imported.id)) == imported { remove(imported.id) }
    }

    public var isEmpty: Bool { entries().isEmpty }
}
