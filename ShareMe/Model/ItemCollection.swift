import Foundation
import SwiftData
import ShareMeKit

/// A named group people make themselves, such as "Lisbon in May". An item can be in several.
@Model
final class ItemCollection {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date.now
    @Relationship(inverse: \Item.collections) var items: [Item]? = []
    /// How it's shown, and what finishing something in it is called. Nil until one of them is chosen.
    var viewRaw: String?
    var doneWordRaw: String?
    /// It began as what someone has and wants, so its ticks stay its own however it's shown. Nil until its word changes to
    /// one that would say something about the save itself, or back.
    var keepsOwnTicks: Bool?
    /// When it's for, as written on a calendar (`WrittenDate`), so it's the same day after a flight. Change it with `setDate`.
    var dateRaw: String?
    /// When its reminder comes, or came. Nil unless they asked for one.
    var remindAt: Date?
    /// Who it's with, or for, in the person's own words.
    var companion: String?
    /// The ids of its stops, in the order they were put in. Empty until someone does.
    var stopOrder: [String] = []
    /// Set by "Not Now": keeps it from leading Home until then.
    var restingUntil: Date?

    init(name: String, style: CollectionStyle? = nil) {
        self.name = SharedInvite.withoutSecrets(name)
        if let style { self.style = style }
    }

    /// An invite pasted as its name lets nobody in from here.
    func rename(to name: String) { self.name = SharedInvite.withoutSecrets(name) }

    var style: CollectionStyle {
        get {
            CollectionStyle(viewRaw.flatMap(CollectionView.init(rawValue:)) ?? .list, doneWordRaw.flatMap(DoneWord.init(rawValue:)) ?? .done)
        }
        set {
            if doneWordRaw != nil, keepsOwnTicks == nil, style.doneWord.isPerCollection != newValue.doneWord.isPerCollection {
                keepsOwnTicks = style.doneWord == .have
            }
            (viewRaw, doneWordRaw) = (newValue.view.rawValue, newValue.doneWord.rawValue)
        }
    }

    /// Whether a tick in it says nothing about the save elsewhere.
    var ticksAreItsOwn: Bool { style.doneWord.isPerCollection || keepsOwnTicks == true }

    /// What the person picked to put in it.
    @MainActor
    func add(_ saves: [Item]) {
        for save in saves where !save.isDeleted && save.modelContext != nil { save.file(in: self) }
        if !saves.isEmpty { CollectionUse.used(id) }
        modelContext?.storeNow()
    }

    /// Ticks off several at once. What it returns takes that back, and nothing that was ticked elsewhere in the meantime.
    @MainActor
    func markDone(_ items: [Item]) -> @MainActor () -> Void {
        let changes = items.map { item in
            let before = item.ticks
            item.setDone(true, in: self)
            return (item: item, before: before, after: item.ticks)
        }
        modelContext?.storeNow()
        return { [self] in
            // Not one that was changed again since.
            for (item, before, after) in changes where !item.isDeleted && item.modelContext != nil && item.isDone(in: self) {
                item.takeBack(from: after, to: before, in: self)
            }
            modelContext?.storeNow()
        }
    }

    /// The person gave it a date, someone to go with, a look or an order.
    var isSetUp: Bool { dateRaw != nil || companion != nil || viewRaw != nil || !stopOrder.isEmpty }

    private var writtenDate: WrittenDate? { dateRaw.flatMap(WrittenDate.init) }

    /// An appointment, a party, the day they leave. The start of the day if only the day matters.
    var date: Date? { writtenDate?.date() }
    var dateHasTime: Bool { writtenDate?.minutes != nil }

    /// A new date can lead Home again, even after "Not Now". Its reminder is a new one too.
    func setDate(_ date: Date?, hasTime: Bool = false, remindAt: Date? = nil) {
        dateRaw = date.map { WrittenDate($0, hasTime: hasTime).text }
        self.remindAt = date == nil ? nil : remindAt
        restingUntil = nil
    }
}
