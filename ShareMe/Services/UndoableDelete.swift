import SwiftUI
import SwiftData

/// Hides an item at once, and deletes it for real only after there's been time to change your mind.
@MainActor
@Observable
final class UndoableDelete {
    private(set) var pending: Item?
    /// The same item, for code that must leave it alone until it's been decided.
    private(set) static var pendingID: UUID?
    private var timer: Task<Void, Never>?
    private let saver: LibrarySaver

    init(saver: LibrarySaver) {
        self.saver = saver
    }

    func delete(_ item: Item, in context: ModelContext) {
        commit(in: context)
        withAnimation(.snappy) { pending = item }
        Self.pendingID = item.id
        timer = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { commit(in: context) }
        }
    }

    func undo() {
        timer?.cancel()
        Self.pendingID = nil
        withAnimation(.snappy) { pending = nil }
    }

    func commit(in context: ModelContext) {
        timer?.cancel()
        guard let item = pending else { return }
        Self.pendingID = nil
        withAnimation(.snappy) { pending = nil }
        Self.erase([item], in: context, saver: saver)
    }

    /// Deletes items along with their pictures and any reminders, which go last: if saving fails, the items may come back.
    static func erase(_ items: [Item], in context: ModelContext, saver: LibrarySaver) {
        let ids = items.map(\.id)
        for item in items { context.delete(item) }
        guard saver.save(context) else { return }
        for id in ids { Reminders.forget(id) }
        Task { for id in ids { await ImageStore.shared.remove(id) } }
    }
}
