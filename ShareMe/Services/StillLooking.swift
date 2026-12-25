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
                let aside = file.appendingPathExtension("damaged")
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: file, to: aside)
            }
        } catch CocoaError.fileReadNoSuchFile {
        } catch {
            return
        }
        isRead = true
    }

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

    func remove(_ old: String) {
        read()
        guard isRead else { return }
        words.removeAll { $0 == old }
        store()
    }

    /// Makes these words find the save from now on: as its name if it has none, otherwise in its note. What people look for
    /// never goes to others by itself, and a name would in a shared collection, so there it's the note.
    /// - Returns: what takes both back.
    func found(_ sought: String, as item: Item, isShared: Bool) -> () -> Void {
        let place = words.firstIndex(of: sought) ?? 0
        let before = (title: item.title, isEdited: item.titleIsEdited, note: item.note)
        if item.needsName, !isShared {
            item.rename(to: sought)
        } else {
            item.note = [item.note, sought].compactMap { $0?.nonEmpty }.joined(separator: "\n")
        }
        let after = (title: item.title, note: item.note)
        item.modelContext?.storeNow()
        remove(sought)
        return { [self] in
            if !item.isDeleted, item.modelContext != nil {
                // Unless it was written over since.
                if after.title != before.title, item.title == after.title { (item.title, item.titleIsEdited) = (before.title, before.isEdited) }
                if after.note != before.note, item.note == after.note { item.note = before.note }
                item.modelContext?.storeNow()
            }
            guard !isKept(sought) else { return }
            words.insert(sought, at: min(place, words.count))
            store()
        }
    }

    private func store() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(words).write(to: file, options: [.atomic, .completeFileProtection])
    }
}
