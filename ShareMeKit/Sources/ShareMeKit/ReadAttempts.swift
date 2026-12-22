import Foundation

/// Remembers which items were being read, so one that crashes the app isn't read again at every launch.
///
/// An attempt is written down before the reading starts and crossed out when it ends. One still there at the
/// next launch never ended. It's in a file of its own, not the library, so it's on disk before anything can go
/// wrong and doesn't depend on the library being saved.
public final class ReadAttempts {
    /// After this many readings that never ended, the item stays as it was shared.
    public static let limit = 2

    public struct Plan: Equatable {
        /// Leave as a plain saved link. The person can still ask to read it again.
        public var givenUp: [UUID] = []
        /// One of these may be what crashed the app. One at a time, so it doesn't take the others with it.
        public var oneByOne: [UUID] = []
        public var together: [UUID] = []
    }

    private let file: URL
    private var unfinished: [String: Int]

    public init(file: URL) {
        self.file = file
        unfinished = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
    }

    public func began(_ id: UUID) {
        unfinished[id.uuidString] = min(max(unfinished[id.uuidString] ?? 0, 0), Self.limit) + 1
        save()
    }

    public func ended(_ id: UUID) {
        guard unfinished.removeValue(forKey: id.uuidString) != nil else { return }
        save()
    }

    /// What to do with items left unread by an earlier launch.
    public func plan(for ids: [UUID]) -> Plan {
        var plan = Plan()
        for id in ids {
            switch unfinished[id.uuidString] ?? 0 {
            case ..<1: plan.together.append(id)
            case ..<Self.limit: plan.oneByOne.append(id)
            default: plan.givenUp.append(id)
            }
        }
        return plan
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(unfinished).write(to: file, options: .atomic)
    }
}
