import SwiftUI
import SwiftData

/// Hides an item or a collection at once, and deletes it for real only after there's been time to change your mind.
/// Ticking off a whole collection can be taken back in the same way. Only the latest of these can.
@MainActor
@Observable
final class UndoableDelete {
    private enum Step {
        case item(Item)
        case collection(ItemCollection, isShared: Bool)
        /// Done already. `undo` puts it back.
        case change(text: String, undo: () -> Void)
    }

    private var step: Step?
    /// It won't go by itself, so it needs a way to be put away. `commit` does what the wait would have.
    private(set) var isWaiting = false
    /// What's being deleted, for code that must leave it alone until it's been decided.
    private(set) static var pendingID: UUID?
    private(set) static var pendingCollectionID: UUID?
    private var timer: Task<Void, Never>?
    private let saver: LibrarySaver
    private let wait: Duration
    private let needsTime: @MainActor () -> Bool

    init(saver: LibrarySaver, wait: Duration = .seconds(8),
         needsTime: @escaping @MainActor () -> Bool = { UndoableDelete.needsTime(textSize: UIApplication.shared.preferredContentSizeCategory, isVoiceOverOn: UIAccessibility.isVoiceOverRunning) }) {
        self.saver = saver
        self.wait = wait
        self.needsTime = needsTime
    }

    /// Whether someone reads or listens slowly enough that it shouldn't go by itself. It still ends with the next one, and on leaving the app.
    static func needsTime(textSize: UIContentSizeCategory, isVoiceOverOn: Bool) -> Bool { isVoiceOverOn || textSize.isAccessibilityCategory }

    var pending: Item? { if case .item(let item) = step { item } else { nil } }
    var pendingCollection: ItemCollection? { if case .collection(let collection, _) = step { collection } else { nil } }

    /// What happened, as long as it can be undone.
    var text: String? {
        switch step {
        case .item(let item): return "Deleted “\(item.title)”"
        case .collection(let collection, let isShared):
            return "Deleted “\(collection.name)”. " + (isShared ? "The shared version goes on." : "Your saves are still here.")
        case .change(let text, _): return text
        case nil: return nil
        }
    }

    func delete(_ item: Item, in context: ModelContext) {
        begin(.item(item), in: context)
    }

    /// Everything in it stays in the library.
    /// - Parameter isShared: whether others have a version of it, which this doesn't touch.
    func delete(_ collection: ItemCollection, isShared: Bool = false, in context: ModelContext) {
        begin(.collection(collection, isShared: isShared), in: context)
        // Its reminder mustn't come in the meantime.
        CollectionAlerts.refresh(in: context)
    }

    /// For something that was just changed.
    func offer(_ text: String, in context: ModelContext, undo: @escaping () -> Void) {
        begin(.change(text: text, undo: undo), in: context)
    }

    private func begin(_ new: Step, in context: ModelContext) {
        commit(in: context)
        withAnimation(.snappy) { step = new }
        (Self.pendingID, Self.pendingCollectionID) = (pending?.id, pendingCollection?.id)
        isWaiting = needsTime()
        guard !isWaiting else { return }
        timer = Task {
            try? await Task.sleep(for: wait)
            if !Task.isCancelled { commit(in: context) }
        }
    }

    func undo() {
        guard let undone = end() else { return }
        switch undone {
        case .item: break
        case .collection(let collection, _): if let context = collection.modelContext { CollectionAlerts.refresh(in: context) }
        case .change(_, let undo): withAnimation(.snappy) { undo() }
        }
    }

    func commit(in context: ModelContext) {
        switch end() {
        case .item(let item): Self.erase([item], in: context, saver: saver)
        case .collection(let collection, _): erase(collection, in: context)
        case .change, nil: break
        }
    }

    private func end() -> Step? {
        timer?.cancel()
        guard let ended = step else { return nil }
        (Self.pendingID, Self.pendingCollectionID) = (nil, nil)
        withAnimation(.snappy) { step = nil }
        return ended
    }

    /// Deletes items along with their pictures and any reminders, which go last: if saving fails, the items may come back.
    static func erase(_ items: [Item], in context: ModelContext, saver: LibrarySaver) {
        let ids = items.map(\.id)
        for item in items { context.delete(item) }
        guard saver.save(context) else { return }
        for id in ids { Reminders.forget(id) }
        GivenByShares.shared.forget(ids)
        Task { for id in ids { await ImageStore.shared.remove(id) } }
    }

    private func erase(_ collection: ItemCollection, in context: ModelContext) {
        guard !collection.isDeleted, collection.modelContext != nil else { return }
        let id = collection.id
        // Deleting it takes them out, all at once. One at a time takes seconds when there are thousands.
        for item in collection.items ?? [] {
            item.forgetTicks(in: collection)
            if item.importID != nil { item.noteHandFiled(collection) }
        }
        context.delete(collection)
        if saver.save(context) { CollectionAlerts.forget(id, in: context) }
    }
}
