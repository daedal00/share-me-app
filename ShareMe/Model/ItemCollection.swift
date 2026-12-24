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
        self.name = name
        if let style { self.style = style }
    }

    var style: CollectionStyle {
        get {
            CollectionStyle(viewRaw.flatMap(CollectionView.init(rawValue:)) ?? .list, doneWordRaw.flatMap(DoneWord.init(rawValue:)) ?? .done)
        }
        set { (viewRaw, doneWordRaw) = (newValue.view.rawValue, newValue.doneWord.rawValue) }
    }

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
