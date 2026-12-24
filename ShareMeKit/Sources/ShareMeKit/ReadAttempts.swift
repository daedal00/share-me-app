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
    private var reading = Set<UUID>()
    private var isPaused = false

    public init(file: URL) {
        self.file = file
        unfinished = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
    }

    public func began(_ id: UUID) { began([id]) }

    /// Several at once are written down at once: hundreds may come together.
    public func began(_ ids: [UUID]) {
        let new = ids.filter { reading.insert($0).inserted }
        guard !new.isEmpty, !isPaused else { return }
        new.forEach(count)
        save()
    }

    public func ended(_ id: UUID) {
        reading.remove(id)
        guard unfinished.removeValue(forKey: id.uuidString) != nil else { return }
        save()
    }

    /// The app is leaving the screen, where it's closed in the ordinary way: that's no crash, so what is being
    /// read now doesn't count unless the app comes back.
    public func pause() {
        guard !isPaused else { return }
        isPaused = true
        guard !reading.isEmpty else { return }
        for id in reading {
            let earlier = (unfinished[id.uuidString] ?? 0) - 1
            unfinished[id.uuidString] = earlier > 0 ? earlier : nil
        }
        save()
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        guard !reading.isEmpty else { return }
        reading.forEach(count)
        save()
    }

    private func count(_ id: UUID) {
        unfinished[id.uuidString] = min(max(unfinished[id.uuidString] ?? 0, 0), Self.limit) + 1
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
