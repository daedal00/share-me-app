import Foundation

/// A share waiting to be imported into the library. Written by the share extension, read by the app.
public struct InboxEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var input: ShareInput
    public var note: String?
    /// What the person called it, when nothing else said what it is.
    public var name: String?
    public var categoryOverride: ItemCategory?
    /// Where it came from, when there's no link to tell.
    public var platform: SourcePlatform?
    /// Instagram's number for the reel. It isn't part of the reel's address, so it can't be made into a link.
    public var reelID: String?
    /// The collection it was added to inside the app.
    public var collectionID: UUID?
    /// A picture was shared, not a link to one. It waits in a file beside this one.
    public var hasPicture: Bool
    /// One of several shared pictures that the sheet never showed, so nobody has seen what's read in it.
    public var isUnseen = false
    /// Filled in when the extension had time to parse before closing.
    public var parsed: ParsedItem?

    public init(id: UUID = UUID(), createdAt: Date = Date(), input: ShareInput, note: String? = nil, name: String? = nil,
                categoryOverride: ItemCategory? = nil, platform: SourcePlatform? = nil, reelID: String? = nil,
                collectionID: UUID? = nil, hasPicture: Bool = false, parsed: ParsedItem? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.input = input
        self.note = note
        self.name = name
        self.categoryOverride = categoryOverride
        self.platform = platform
        self.reelID = reelID
        self.collectionID = collectionID
        self.hasPicture = hasPicture
        self.parsed = parsed
    }
}

extension InboxEntry {
    /// What a picture without words is called until someone names it.
    public static let pictureTitle = "Picture"

    /// The way it's kept, when it isn't an invite the app can open.
    public var withoutInviteSecret: InboxEntry {
        var entry = self
        (entry.input, entry.note) = (input.withoutInviteSecret, note.map { SharedInvite.withoutSecrets($0) })
        entry.name = name.map { SharedInvite.withoutSecrets($0) }
        return entry
    }

    /// Whether it's worth keeping although there's an invite in it: they added something, or it came with more.
    public var holdsMoreThanInvite: Bool { hasPicture || note != nil || name != nil || input.holdsMoreThanInvite }

    /// Its link was read in a picture, so nobody has looked at where it goes.
    public var hasLinkInPicture: Bool { input.origin == .picture && input.url != nil }

    public var isOnlyPicture: Bool { hasPicture && input.url == nil && TextTools.trimmed(input.text ?? "").isEmpty }

    /// Files can wait here across an update. If one part no longer decodes, the rest still gets saved.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? container.decode(T.self, forKey: key) }
        self.init(id: try container.decode(UUID.self, forKey: .id), createdAt: value(.createdAt) ?? Date(),
                  input: try container.decode(ShareInput.self, forKey: .input), note: value(.note), name: value(.name),
                  categoryOverride: value(.categoryOverride), platform: value(.platform), reelID: value(.reelID),
                  collectionID: value(.collectionID), hasPicture: value(.hasPicture) ?? false,
                  parsed: value(.parsed))
        isUnseen = value(.isUnseen) ?? false
    }
}

/// File-based queue in the App Group container: one JSON file per share, and its picture if it had one. The extension and
/// the app never write the same file at the same time, and nothing needs a database lock.
public struct SharedInbox: Sendable {
    public let directory: URL

    /// There's no App Group, so what one process writes the other never sees. Nothing can be saved here.
    public let isMissing: Bool

    public struct Missing: Error {}

    public init(directory: URL) {
        self.init(directory: directory, isMissing: false)
    }

    private init(directory: URL, isMissing: Bool) {
        self.directory = directory
        self.isMissing = isMissing
    }

    /// The inbox inside the App Group container. Without one it's `isMissing`, and still reads what's in this
    /// process's own folder, where shares went before.
    public static func forAppGroup(_ identifier: String?, own: URL = ownFolder) -> SharedInbox {
        var shared: URL?
        #if os(iOS) || os(macOS)
        shared = identifier.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        #endif
        return open(shared: shared?.appendingPathComponent("Inbox", isDirectory: true), own: own)
    }

    /// A folder only this process can read.
    public static var ownFolder: URL {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return support.appendingPathComponent("ShareMeInbox", isDirectory: true)
    }

    /// Shares left in `own` move to the shared folder, where the app finds them.
    static func open(shared: URL?, own: URL) -> SharedInbox {
        guard let shared else { return SharedInbox(directory: own, isMissing: true) }
        let fm = FileManager.default
        // Pictures first: an entry is never there without its own. What can't be moved stays for the next time.
        let left = ((try? fm.contentsOfDirectory(at: own, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.pathExtension == "jpg" && $1.pathExtension != "jpg" }
        if !left.isEmpty { try? fm.createDirectory(at: shared, withIntermediateDirectories: true) }
        for file in left { try? fm.moveItem(at: file, to: shared.appendingPathComponent(file.lastPathComponent)) }
        return SharedInbox(directory: shared)
    }

    private var encoder: JSONEncoder { JSONEncoder() }
    private var decoder: JSONDecoder { JSONDecoder() }

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    /// The picture goes first: until the entry is there too, nobody looks for it. Saving an entry again without
    /// its picture leaves that as it is.
    public func save(_ entry: InboxEntry, picture: Data? = nil) throws {
        if isMissing { throw Missing() }
        if let picture { try write(picture, to: pictureURL(for: entry.id)) }
        do { try write(encoder.encode(entry), to: fileURL(for: entry.id)) } catch {
            if picture != nil { try? FileManager.default.removeItem(at: pictureURL(for: entry.id)) }
            throw error
        }
    }

    func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        // Encrypted whenever the phone is locked.
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    public func pictureURL(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).jpg") }

    /// For an entry that has been saved again without it.
    public func removePicture(of id: UUID) { try? FileManager.default.removeItem(at: pictureURL(for: id)) }

    /// Nil if there's none. Throws if there is one that can't be read right now, so it isn't taken for gone.
    public func picture(for entry: InboxEntry) throws -> Data? {
        let file = pictureURL(for: entry.id)
        guard entry.hasPicture, FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try Data(contentsOf: file)
    }

    /// Clears pictures left when the share sheet was stopped between a picture and its entry. A new one may still
    /// be getting its entry, so those are left alone.
    public func removeStrayPictures(olderThan age: TimeInterval = 86_400, now: Date = Date()) {
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let names = Set(all.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent })
        for file in all where file.pathExtension == "jpg" && !names.contains(file.deletingPathExtension().lastPathComponent) {
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(date) > age else { continue }
            try? FileManager.default.removeItem(at: file)
        }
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

    /// The entry goes first, so there's never one that has lost its picture.
    public func remove(_ id: UUID) {
        let file = fileURL(for: id)
        try? FileManager.default.removeItem(at: file)
        if !FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.removeItem(at: pictureURL(for: id)) }
    }

    /// Removes an entry that's now in the library, unless the share sheet has added to it since it was read.
    public func removeIfUnchanged(_ imported: InboxEntry) {
        if entry(at: fileURL(for: imported.id)) == imported { remove(imported.id) }
    }

    public var isEmpty: Bool { entries().isEmpty }
}
