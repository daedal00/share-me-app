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
    /// What was just said yes to. Its row stays, and says so, until Home is next left in peace: a row that leaves the list
    /// under a finger sends Home back to the top.
    private(set) var made: (id: UUID, isNew: Bool)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let sorter: Sorter
    /// The last pass that was started. A new one stops it, and `sorter` takes one at a time.
    @ObservationIgnored private var pass: Task<InterestSuggestion?, Never>?

    /// How many of the saves in no collection are looked at. More would keep the phone busy for minutes after a large import.
    private static let newest = 1_000

    private static let declinedKey = "interestsDeclined", leftOutKey = "interestLeftOut"

    init(defaults: UserDefaults = AppConfig.perInstall, pictures: ImageStore = .shared) {
        self.defaults = defaults
        sorter = Sorter(pictures: pictures)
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
    /// - Parameter mayShow: what's offered stays as it is until this says it may change, so nothing moves under a finger.
    ///   Cancelling gives up.
    func refresh(_ items: [Item], without names: [String], when mayShow: @MainActor () -> Bool = { true }) async {
        let leftOut = leftOut
        var looked = 0
        guard let copies = await items.copied({ item -> Copy? in
            guard looked < Self.newest, Copy.isLoose(item), !leftOut.contains(item.id.uuidString) else { return nil }
            looked += 1
            return Copy(item)
        }) else { return }
        let skipped = declined.union(Interest.all.filter { interest in names.contains { interest.isNamed($0) } }.map(\.id))
        pass?.cancel()
        let sorter = sorter
        let work = Task.detached(priority: .utility) { await sorter.best(in: copies.compactMap { $0 }, declined: skipped) }
        pass = work
        let best = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        let byID = best == nil ? [:] : Dictionary(items.filter { !$0.isDeleted && $0.modelContext != nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let next = best.map { Offer(interest: $0.interest, saves: $0.saves.compactMap { byID[$0] }) }
        // Through `offer`, which leaves out what has been erased since.
        let shown = offer(without: nil)
        guard made != nil || next?.interest != shown?.interest || next?.saves.map(\.id) != shown?.saves.map(\.id) else { return }
        while !mayShow() {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
        }
        (found, made) = (next, nil)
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
        CollectionUse.used(collection.id)
        context.storeNow()
        let newlyLeftOut = Set(left.map(\.uuidString)).subtracting(leftOut)
        leftOut.formUnion(newlyLeftOut)
        (found, made) = (nil, (collection.id, existing == nil))

        let count = chosen.count == 1 ? "1 save" : "\(chosen.count) saves"
        let text = existing == nil ? "Made “\(collection.name)” with \(count)" : "Added \(count) to “\(collection.name)”"
        undo.offer(text, in: context) { [weak self] in
            // Once a deletion is stored, `isDeleted` is false again, and reading from what's gone would crash.
            let still = before.filter { !$0.item.isDeleted && $0.item.modelContext != nil }
            let isThere = !collection.isDeleted && collection.modelContext != nil
            if isThere {
                let ids = Set(still.map(\.item.id))
                for (item, _) in still { item.forgetTicks(in: collection) }
                // Not one that got something else in the meantime.
                if existing == nil, (collection.items ?? []).allSatisfy({ ids.contains($0.id) }) {
                    context.delete(collection)
                } else {
                    // All at once. One at a time takes seconds when there are many.
                    collection.items?.removeAll { ids.contains($0.id) }
                }
            }
            for (item, handFiled) in still { item.handFiled = handFiled }
            context.storeNow()
            self?.leftOut.subtract(newlyLeftOut)
            // Back as it was, without waiting for the top of Home: they asked.
            self?.found = offer
            self?.made = nil
        }
    }

    /// Never asks about this interest again.
    func decline(_ offer: Offer, in context: ModelContext, undo: UndoableDelete) {
        let id = offer.interest.id
        declined.insert(id)
        found = nil
        undo.offer("Won’t ask about \(offer.interest.name) again", in: context) { [weak self] in
            self?.declined.remove(id)
            self?.found = offer
        }
    }

    /// What sorting needs of a save, free of the library.
    private struct Copy: Hashable, Sendable {
        let id: UUID
        private let category: ItemCategory
        private let text: [String]
        /// Every field, for what mustn't be asked about.
        private let all: SearchableItem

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
            all = SearchableItem(item)
        }

        func isPrivate(picture: PictureWords) -> Bool { SearchIndex.isAboutPrivateSubject(all.document(picture: picture)) }

        var save: InterestSave { InterestSave(id: id, category: category, text: text.joined(separator: "\n")) }
    }

    /// Remembers what each save was found to be about, so it's only worked out again when its words or category change.
    private actor Sorter {
        private var known: [UUID: (hash: Int, interest: Interest?)] = [:]
        /// Kept apart: a picture may be read later, without the save changing.
        private var checked: [UUID: (hash: Int, picture: PictureWords?, isPrivate: Bool)] = [:]
        private let pictures: ImageStore

        init(pictures: ImageStore) { self.pictures = pictures }

        private func isPrivate(_ copy: Copy) -> Bool {
            let hash = copy.hashValue, picture = pictures.words(for: [copy.id])[copy.id]
            if let last = checked[copy.id], last.hash == hash, last.picture == picture { return last.isPrivate }
            let isPrivate = copy.isPrivate(picture: picture ?? PictureWords())
            checked[copy.id] = (hash, picture, isPrivate)
            return isPrivate
        }

        /// Nil if there's nothing to suggest, or the task was cancelled. What was worked out by then is kept.
        func best(in copies: [Copy], declined: Set<String>) -> InterestSuggestion? {
            var sorted: [(save: UUID, interest: Interest)] = []
            for copy in copies {
                if Task.isCancelled { return nil }
                let hash = copy.hashValue
                if known[copy.id]?.hash != hash {
                    LibraryWork.count(\.savesSorted)
                    known[copy.id] = (hash, InterestSuggestion.sure(of: copy.save))
                }
                if let interest = known[copy.id]?.interest, !isPrivate(copy) { sorted.append((copy.id, interest)) }
            }
            return InterestSuggestion.best(of: sorted, declined: declined)
        }
    }
}

extension Interest {
    /// As a collection's name is compared.
    func isNamed(_ other: String) -> Bool { name.localizedCaseInsensitiveCompare(other) == .orderedSame }
}
