import Foundation

/// One file for each shared collection. A file that can't be read is set aside, never deleted or written over.
public struct SharedStore: Sendable {
    public let directory: URL
    var write: @Sendable (Data, URL) throws -> Void = { data, url in
        #if os(iOS)
        // Encrypted whenever the phone is locked.
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    public init(directory: URL) {
        self.directory = directory
    }

    /// Whether anything was ever stored here.
    var exists: Bool { FileManager.default.fileExists(atPath: directory.path) }

    public struct Contents {
        public var collections: [SharedCollection] = []
        /// Damaged. Fetch these collections again, into new files, for whatever `SharedAccess` has no collection here.
        public var setAside: [URL] = []
        /// Only a newer version of the app understands these.
        public var newer: [URL] = []
        /// Couldn't be read right now. The phone may be locked, so this says nothing about what's in them.
        public var locked: [URL] = []
    }

    public func load() throws -> Contents {
        let device = try device()
        var contents = Contents()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        for file in files {
            guard let data = try? Data(contentsOf: file) else { contents.locked.append(file); continue }
            if var collection = try? JSONDecoder().decode(SharedCollection.self, from: data) {
                collection.wake(device: device)
                contents.collections.append(collection)
            } else if let format = try? JSONDecoder().decode(Format.self, from: data).format, format > SharedCollection.format {
                contents.newer.append(file)
            } else {
                let aside = file.deletingPathExtension().appendingPathExtension("damaged")
                try? FileManager.default.moveItem(at: file, to: aside)
                contents.setAside.append(aside)
            }
        }
        return contents
    }

    private struct Format: Decodable { let format: Int }

    /// Changes a collection and stores it. If storing fails, nothing has changed. Send only what comes out of here: its
    /// count is on disk, so it can't be used for something else after a crash.
    @discardableResult
    public func update<T>(_ collection: inout SharedCollection, _ work: (inout SharedCollection) throws -> T) throws -> T {
        guard !collection.isReadOnly else { throw SharedError.needsUpdate }
        var changed = collection
        let result = try work(&changed)
        try save(changed)
        collection = changed
        return result
    }

    public func save(_ collection: SharedCollection) throws {
        guard !collection.isReadOnly else { throw SharedError.needsUpdate }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(JSONEncoder().encode(collection), url(for: collection))
    }

    /// Only after "Save a Copy" has really saved, or when the person doesn't want one.
    public func remove(_ collection: SharedCollection) throws {
        try FileManager.default.removeItem(at: url(for: collection))
    }

    func url(for collection: SharedCollection) -> URL { directory.appendingPathComponent("\(collection.file.uuidString).json") }

    /// Tells this phone from one restored from its backup. Kept out of backups, and not in iCloud Keychain either.
    public func device() throws -> SharedID {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("device")
        // If it can't be read because the phone is locked, that's an error and not a new phone.
        let known = FileManager.default.fileExists(atPath: file.path) ? SharedID(String(decoding: try Data(contentsOf: file), as: UTF8.self)) : nil
        let id = known ?? SharedID()
        if known == nil { try write(Data(id.text.utf8), file) }
        #if os(iOS) || os(macOS)
        var excluded = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        #endif
        return id
    }
}
