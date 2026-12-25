import Foundation

/// A collection the share sheet offers. It can't open the library, so the app leaves these in a small file beside
/// the inbox: the id and name of a few, and nothing else.
public struct CollectionChoice: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) { (self.id, self.name) = (id, name) }

    public static let most = 3
    /// Far more than three names take. A larger file isn't ours, and the sheet mustn't wait for it.
    static let largestFile = 10_000
}

extension SharedInbox {
    /// Beside the inbox, not in it, where every file is taken for a share.
    public var collectionChoicesURL: URL { directory.appendingPathExtension("collections") }

    /// None if there's no file, or it can't be read.
    public func collectionChoices() -> [CollectionChoice] {
        let file = collectionChoicesURL
        guard !isMissing, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= CollectionChoice.largestFile,
              let data = try? Data(contentsOf: file), let choices = try? JSONDecoder().decode([CollectionChoice].self, from: data) else { return [] }
        return limited(choices)
    }

    /// Writes them if they've changed. With none, the file goes.
    public func saveCollectionChoices(_ choices: [CollectionChoice]) {
        guard !isMissing else { return }
        let wanted = limited(choices)
        if wanted.isEmpty {
            try? FileManager.default.removeItem(at: collectionChoicesURL)
        } else if wanted != collectionChoices(), let data = try? JSONEncoder().encode(wanted) {
            try? write(data, to: collectionChoicesURL)
        }
    }

    private func limited(_ choices: [CollectionChoice]) -> [CollectionChoice] {
        choices.prefix(CollectionChoice.most).map { CollectionChoice(id: $0.id, name: TextTools.tidied($0.name, maximumBytes: FieldLimit.name)) }
    }
}
