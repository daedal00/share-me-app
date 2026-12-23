import Foundation
import SwiftData
import ShareMeKit

/// Adds pictures to a collection one after the other, each as a save of its own. One that can't be opened or stored
/// doesn't stop the rest.
@MainActor
@Observable
final class PictureImport {
    struct Outcome: Equatable {
        var added = 0
        var failed = 0

        var message: String {
            let pictures = added == 1 ? "1 picture added" : "\(added) pictures added"
            if failed == 0 { return pictures }
            let problem = failed == 1 ? "1 couldn’t be opened or stored" : "\(failed) couldn’t be opened or stored"
            return added == 0 ? problem : "\(pictures), \(problem)"
        }
    }

    private(set) var isRunning = false
    private(set) var total = 0
    private(set) var outcome: Outcome?

    var progress: String { "Adding \(min((outcome?.added ?? 0) + (outcome?.failed ?? 0) + 1, total)) of \(total)…" }

    /// `load` gets one picture at a time, because 30 photos at full size wouldn't fit in memory.
    func add<Source>(_ sources: [Source], to collection: ItemCollection, with processor: InboxProcessor, in context: ModelContext,
                     load: (Source) async -> Data?) async {
        guard !isRunning, !sources.isEmpty else { return }
        (isRunning, total, outcome) = (true, sources.count, Outcome())
        defer { isRunning = false }
        for source in sources {
            var isAdded = false
            if let data = await load(source) {
                let small = await Task.detached(priority: .userInitiated) { PictureLoader.ownCopy(of: data) }.value
                let text = await ScreenshotReader.text(in: data)
                // Deleted in the meantime.
                guard !collection.isDeleted, collection.modelContext != nil else { return }
                if let small { isAdded = processor.add(small, text: text, to: collection, into: context) }
            }
            if isAdded { outcome?.added += 1 } else { outcome?.failed += 1 }
        }
    }

    func forget() { if !isRunning { outcome = nil } }
}
