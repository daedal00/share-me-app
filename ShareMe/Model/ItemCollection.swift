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
    /// When it's for: an appointment, a party, the day they leave.
    var date: Date?
    /// Off when only the day matters. The date is then the start of that day.
    var dateHasTime: Bool = false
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

    /// A new date can lead Home again, even after "Not Now". Its reminder is a new one too.
    func setDate(_ date: Date?, hasTime: Bool = false, remindAt: Date? = nil) {
        self.date = date.map { hasTime ? $0 : Calendar.current.startOfDay(for: $0) }
        dateHasTime = date != nil && hasTime
        self.remindAt = date == nil ? nil : remindAt
        restingUntil = nil
    }
}
