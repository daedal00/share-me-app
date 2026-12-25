import Foundation

/// What a share last gave a save: its name, note and collection, so that a later version of it can take their place.
struct Given: Codable, Equatable {
    var entry: UUID
    var item: UUID
    var name: String?
    var note: String?
    /// The title the name took the place of.
    var was: String?
    /// The save had a name of theirs already, so this one went into its note.
    var nameIsInNote = false
    /// The collection the share last chose.
    var collection: UUID?
    /// The save's collections right after the share put it in that one. Nil if it was in it already.
    var had: Set<UUID>?
    var at = Date()
}

/// What the latest shares gave their saves, for when the share sheet adds to one the app already has. There are names and
/// notes in it, so it's a file of the app's own, encrypted while the phone is locked, and kept for a day at most.
@MainActor
final class GivenByShares {
    static let shared = GivenByShares(file: (AppConfig.isUITesting ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : URL.applicationSupportDirectory)
        .appendingPathComponent("given-by-shares.json"))
    private static let kept: TimeInterval = 86_400

    /// The latest last. Written down by `keep`.
    var latest: [Given] = []
    let file: URL
    private var isRead = false

    init(file: URL) {
        self.file = file
        read()
    }

    /// Reads the file, once. One that can't be opened or understood is never written over. The first is tried again when
    /// it's next needed. The second is removed after a day, when nothing in it is wanted any more.
    func read() {
        guard !isRead else { return }
        do {
            let data = try Data(contentsOf: file)
            if let stored = try? JSONDecoder().decode([Given].self, from: data) {
                latest = stored.filter { old in !latest.contains { $0.entry == old.entry } } + latest
            } else {
                // A URL would remember the first date it was asked for.
                let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
                guard let written, Date().timeIntervalSince(written) > Self.kept else { return }
                try FileManager.default.removeItem(at: file)
            }
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            return
        }
        isRead = true
    }

    /// Writes down the last 20 of the past day. Only the latest can still have a sheet open.
    func keep() {
        read()
        latest = Array(latest.filter { Date().timeIntervalSince($0.at) < Self.kept }.suffix(20))
        guard isRead else { return }
        guard !latest.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(latest).write(to: file, options: [.atomic, .completeFileProtection])
    }

    /// For saves that are erased.
    func forget(_ items: [UUID]) {
        read()
        let items = Set(items)
        latest.removeAll { items.contains($0.item) }
        keep()
    }
}
