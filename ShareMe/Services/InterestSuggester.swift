import Foundation
import Observation
import SwiftData
import ShareMeKit

/// Finds a collection to ask about, from the saves that are in none, and remembers what was said no to. It all stays on
/// the phone.
@MainActor
@Observable
final class InterestSuggester {
    struct Offer {
        let interest: Interest
        let saves: [Item]
    }

    private var found: Offer?
    @ObservationIgnored private let defaults: UserDefaults
    /// The last pass that was started. A new one stops it and waits, so there are never two at once.
    @ObservationIgnored private var pass: Task<InterestSuggestion?, Never>?

    /// How many of the saves in no collection are looked at. More would keep the phone busy for minutes after a large import.
    private static let newest = 1_000

    private static let declinedKey = "interestsDeclined", leftOutKey = "interestLeftOut"

    init(defaults: UserDefaults = AppConfig.perInstall) {
        self.defaults = defaults
    }

    /// `Interest.id`s nobody is asked about again.
    private var declined: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.declinedKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.declinedKey) }
    }

    /// Saves that were left out of a collection when it was made. They aren't asked about again either.
    private var leftOut: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.leftOutKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.leftOutKey) }
    }

    /// What can still be asked, whatever was filed or deleted since it was worked out.
    func offer(without deleted: UUID?) -> Offer? {
        guard let found else { return nil }
        let saves = found.saves.filter { !$0.isDeleted && $0.modelContext != nil && $0.id != deleted && ($0.collections ?? []).isEmpty }
        return saves.count < InterestSuggestion.minimum ? nil : Offer(interest: found.interest, saves: saves)
    }

    /// Works it out again. Only copying happens on the main thread, a few milliseconds at a time.
    /// - Parameter items: newest first.
    /// - Parameter names: collections that mustn't get more in them without being asked for, such as shared ones. Nothing is
    ///   suggested for an interest of the same name.
    func refresh(_ items: [Item], without names: [String]) async {
        let leftOut = leftOut
        var looked = 0
        guard let copies = await items.copied({ item -> Copy? in
            guard looked < Self.newest, Copy.isLoose(item), !leftOut.contains(item.id.uuidString) else { return nil }
            looked += 1
            return Copy(item)
        }) else { return }
        let skipped = declined.union(Interest.all.filter { interest in names.contains { interest.isNamed($0) } }.map(\.id))
        let earlier = pass
        earlier?.cancel()
        let work = Task.detached(priority: .utility) { () -> InterestSuggestion? in
            _ = await earlier?.value
            var saves: [InterestSave] = []
            for case let copy? in copies {
                if Task.isCancelled { return nil }
                saves.append(copy.save)
            }
            return InterestSuggestion.best(in: saves, declined: skipped)
        }
        pass = work
        let best = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        let byID = best == nil ? [:] : Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        found = best.map { Offer(interest: $0.interest, saves: $0.saves.compactMap { byID[$0] }) }
    }

    /// Puts all but `left` in `existing`, or in a new collection named for the interest.
    func accept(_ offer: Offer, leaving left: Set<UUID>, into existing: ItemCollection?, in context: ModelContext, undo: UndoableDelete) {
        let chosen = offer.saves.filter { !left.contains($0.id) && !$0.isDeleted && $0.modelContext != nil }
        guard !chosen.isEmpty else { return }
        let name = offer.interest.name
        let collection = existing ?? ItemCollection(name: name, style: .suggested(for: name))
        if existing == nil { context.insert(collection) }
        let before = chosen.map { (item: $0, handFiled: $0.handFiled) }
        for item in chosen { item.file(in: collection) }
        let newlyLeftOut = Set(left.map(\.uuidString)).subtracting(leftOut)
        leftOut.formUnion(newlyLeftOut)
        found = nil

        let count = chosen.count == 1 ? "1 save" : "\(chosen.count) saves"
        let text = existing == nil ? "Made “\(collection.name)” with \(count)" : "Added \(count) to “\(collection.name)”"
        undo.offer(text, in: context) { [weak self] in
            for (item, handFiled) in before where !item.isDeleted {
                item.takeOut(of: collection, byHand: false)
                item.handFiled = handFiled
            }
            // Not one that got something else in the meantime.
            if existing == nil, !collection.isDeleted, (collection.items ?? []).allSatisfy({ item in before.contains { $0.item.id == item.id } }) {
                context.delete(collection)
            }
            self?.leftOut.subtract(newlyLeftOut)
        }
    }

    /// Never asks about this interest again.
    func decline(_ offer: Offer, in context: ModelContext, undo: UndoableDelete) {
        let id = offer.interest.id
        declined.insert(id)
        found = nil
        undo.offer("Won’t ask about \(offer.interest.name) again", in: context) { [weak self] in self?.declined.remove(id) }
    }

    /// What sorting needs of a save, free of the library.
    private struct Copy: Sendable {
        private let id: UUID
        private let category: ItemCategory
        private let text: [String]

        /// In no collection, and not being read.
        @MainActor
        static func isLoose(_ item: Item) -> Bool {
            // One that was taken out of a collection stays out.
            item.status != .pending && item.handFiled.isEmpty && (item.collections ?? []).isEmpty
        }

        @MainActor
        init(_ item: Item) {
            id = item.id
            category = item.category
            text = [item.title, item.rawText, item.note ?? ""]
        }

        var save: InterestSave { InterestSave(id: id, category: category, text: text.joined(separator: "\n")) }
    }
}

extension Interest {
    /// As a collection's name is compared.
    func isNamed(_ other: String) -> Bool { name.localizedCaseInsensitiveCompare(other) == .orderedSame }
}
