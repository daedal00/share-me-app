import Foundation
import SwiftData
import UserNotifications
import ShareMeKit

/// One reminder for a collection that has a date, for those who asked for it. `CollectionDay` decides when it comes.
@MainActor
enum CollectionAlerts {
    nonisolated static let collectionKey = "collection"
    private static let categoryID = "collection"

    private static var center: UNUserNotificationCenter { .current() }
    static var isOn: Bool { Features.isOn(.collections) && Features.isOn(.interests) }

    /// Says nothing about the collection while previews are hidden.
    static var category: UNNotificationCategory {
        UNNotificationCategory(identifier: categoryID, actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: "Something you’re planning", options: [])
    }

    private static func identifier(_ id: UUID) -> String { "collection-\(id.uuidString)" }

    /// An alert came today that nobody asked for that day, so a reminder waits until tomorrow.
    static var anotherCameToday: Bool { DailyPick.cameToday(AppConfig.dailyOffers, now: AppConfig.now) || Reminders.weeklyCameToday }

    /// Writes the coming reminders again, and takes away what no longer holds. Called when a date changes, and when the app opens and closes.
    /// The Daily Pick makes way for them, so it's chosen again after.
    static func refresh(in context: ModelContext) {
        defer { DailyAlerts.refresh(in: context) }
        guard let all = try? context.fetch(FetchDescriptor<ItemCollection>()) else { return }
        let now = AppConfig.now, calendar = Calendar.current
        for collection in all { collection.moveReminder() }
        let coming = isOn ? all.filter { $0.id != UndoableDelete.pendingCollectionID && ($0.remindAt ?? .distantPast) > now } : []
        // One that came today still counts after its collection was changed or deleted.
        AppConfig.remindersDue = AppConfig.remindersDue.filter { $0 <= now && calendar.isDate($0, inSameDayAs: now) } + coming.compactMap(\.remindAt)
        guard !AppConfig.isUITesting else { return }
        for collection in coming { schedule(collection) }
        let scheduled = Set(coming.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: all.filter { !scheduled.contains($0.id) }.map { identifier($0.id) })
        // On the lock screen it can stay until the day is over, unless the date is another one by now.
        let isOver = all.filter { collection in
            guard isOn, collection.remindAt != nil, !scheduled.contains(collection.id), let date = collection.date else { return true }
            return calendar.startOfDay(for: date) < calendar.startOfDay(for: now)
        }
        center.removeDeliveredNotifications(withIdentifiers: isOver.map { identifier($0.id) })
    }

    /// For a collection that was deleted.
    static func forget(_ id: UUID, in context: ModelContext) {
        if !AppConfig.isUITesting {
            center.removePendingNotificationRequests(withIdentifiers: [identifier(id)])
            center.removeDeliveredNotifications(withIdentifiers: [identifier(id)])
        }
        refresh(in: context)
    }

    private static func schedule(_ collection: ItemCollection) {
        guard let moment = collection.remindAt, let date = collection.date else { return }
        let saves = collection.saves(without: UndoableDelete.pendingID)
        let content = UNMutableNotificationContent()
        content.title = collection.title
        content.body = CollectionDay.reminderText(for: date, hasTime: collection.dateHasTime, at: moment, summary: saves.isEmpty ? nil : collection.summary(of: saves))
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.userInfo = [collectionKey: collection.id.uuidString]
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: moment)
        // Stays this moment until the app is next opened, and `moveReminder` can tell whether it came already.
        parts.timeZone = Calendar.current.timeZone
        // Takes the place of the one there was.
        center.add(UNNotificationRequest(identifier: identifier(collection.id), content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }
}

extension ItemCollection {
    /// When the reminder for a date would come. The date it has already keeps the one it has, so that never comes twice.
    @MainActor
    func reminder(for date: Date, hasTime: Bool) -> Date? {
        if let remindAt, date == self.date, hasTime == dateHasTime { return remindAt }
        return CollectionDay.reminder(for: date, hasTime: hasTime, alertCameToday: CollectionAlerts.anotherCameToday, now: AppConfig.now)
    }

    /// Follows the clock wherever they are now.
    @MainActor
    fileprivate func moveReminder() {
        guard let remindAt, let date else { return }
        let moved = CollectionDay.reminder(remindAt, movedFor: date, hasTime: dateHasTime, alertCameToday: CollectionAlerts.anotherCameToday, now: AppConfig.now)
        if moved != remindAt { self.remindAt = moved }
    }
}
