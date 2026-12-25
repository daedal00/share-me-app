import Foundation
import OSLog
import SwiftData

/// Writes changes to disk, and tells the person when that fails instead of losing them quietly.
@MainActor
@Observable
final class LibrarySaver {
    /// Set once when saving starts to fail, usually because the phone is full.
    var showsProblem = false
    private(set) var isFailing = false
    @ObservationIgnored private let write: (ModelContext) throws -> Void

    init(write: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.write = write
    }

    /// After a failure the changes are still in `context`, so the next save includes them.
    @discardableResult
    func save(_ context: ModelContext) -> Bool {
        do {
            try write(context)
            (isFailing, showsProblem) = (false, false)
            return true
        } catch {
            Logger.library.error("Saving failed: \(error.localizedDescription, privacy: .public)")
            if !isFailing { showsProblem = true }
            isFailing = true
            return false
        }
    }
}

extension ModelContext {
    /// For what's done with one tap, which iOS would only write a moment later. If it fails, the change is still here,
    /// and `LibrarySaver` tries again and says so when the app is left.
    func storeNow() { try? save() }
}

extension Logger {
    static let library = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ShareMe", category: "library")
}
