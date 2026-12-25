import Foundation

/// Searches someone asked Olmi to keep, until they find what they were after. What people look for is private, so it's in a
/// file of the app's own: not in the app group, not in the library. It goes into backups, as the library does.
@MainActor
@Observable
final class StillLooking {
    static let shared = StillLooking(file: (AppConfig.isUITesting ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : URL.applicationSupportDirectory)
        .appendingPathComponent("still-looking.json"))
    static let most = 10

    /// The latest first.
    private(set) var words: [String] = []
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var isRead = false

    init(file: URL) {
        self.file = file
        read()
    }

    /// Reads the file, once. One that's there and can't be opened, say while the phone is locked, is tried again the next
    /// time it's needed, and nothing is written over it before that. A damaged one is set aside.
    func read() {
        guard !isRead else { return }
        do {
            let data = try Data(contentsOf: file)
            if let kept = try? JSONDecoder().decode([String].self, from: data) {
                words = kept
            } else {
                try? FileManager.default.removeItem(at: damaged)
                try? FileManager.default.moveItem(at: file, to: damaged)
            }
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            return
        }
        isRead = true
    }

    /// Where a file that couldn't be made out goes, until the list is next stored.
    private var damaged: URL { file.appendingPathExtension("damaged") }

    var isFull: Bool { words.count >= Self.most }

    func isKept(_ new: String) -> Bool {
        let new = new.trimmingCharacters(in: .whitespaces)
        return words.contains { $0.compare(new, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Nothing is dropped to make room.
    func keep(_ new: String) {
        read()
        let new = new.trimmingCharacters(in: .whitespaces)
        guard isRead, !new.isEmpty, !isKept(new), !isFull else { return }
        words.insert(new, at: 0)
        store()
    }

    /// - Returns: what puts it back where it was.
    @discardableResult
    func remove(_ old: String) -> () -> Void {
        read()
        guard isRead, let place = words.firstIndex(of: old) else { return {} }
        words.remove(at: place)
        store()
        return { [self] in
            guard !isKept(old) else { return }
            words.insert(old, at: min(place, words.count))
            store()
        }
    }

    /// Makes these words find the save from now on, by putting them in its note. Never in its name, even if it has none:
    /// a search isn't a name the person chose, and a name goes to others with what they send.
    /// - Returns: what takes both back.
    func found(_ sought: String, as item: Item) -> () -> Void {
        let before = item.note
        item.note = [before, sought].compactMap { $0?.nonEmpty }.joined(separator: "\n")
        let after = item.note
        item.modelContext?.storeNow()
        let putBack = remove(sought)
        return {
            if !item.isDeleted, item.modelContext != nil {
                // Unless it was written over since.
                if item.note == after { item.note = before }
                item.modelContext?.storeNow()
            }
            putBack()
        }
    }

    private func store() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(words).write(to: file, options: [.atomic, .completeFileProtection])
        // What's in it may be private, so it doesn't stay for good.
        try? FileManager.default.removeItem(at: damaged)
    }
}
