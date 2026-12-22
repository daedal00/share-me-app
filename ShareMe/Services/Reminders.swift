import Foundation
import SwiftData
import UserNotifications
import ShareMeKit

/// Local notifications that bring saves back: one for each planned item, and at most one a week for the rest.
@MainActor
enum Reminders {
    static let itemKey = "item"
    static let catchUpKey = "catchUp"
    private static let weekly = "weekly-"
    private static let category = "saved"
    /// Stops after this many weeks away. Someone who isn't coming back shouldn't be pestered.
    private static let weeksAhead = 4

    private static var center: UNUserNotificationCenter { .current() }

    /// What to say instead of a saved title when someone hides previews on their lock screen.
    static func hideTitlesWhenLocked() {
        guard !AppConfig.isUITesting else { return }
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [], intentIdentifiers: [],
                                                                 hiddenPreviewsBodyPlaceholder: "Something you saved is waiting", options: [])])
    }

    /// Asks the first time. False means notifications are off.
    static func allowed() async -> Bool {
        guard !AppConfig.isUITesting else { return true }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
    }

    // MARK: Plans

    /// Sets or clears the time an item is planned for. Returns false if the plan is kept but can't be announced.
    static func plan(_ item: Item, for date: Date?) async -> Bool {
        item.plannedFor = date
        item.restingUntil = nil
        guard !AppConfig.isUITesting else { return true }
        let identifier = "plan-\(item.id.uuidString)"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard let date, date > .now else { return true }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = "You planned this for now."
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = [itemKey: item.id.uuidString]
        guard await allowed() else { return false }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return (try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))) != nil
    }

    static func forget(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: ["plan-\(id.uuidString)"])
    }

    // MARK: Weekly

    static func setWeekly(_ on: Bool, in context: ModelContext) async -> Bool {
        let works = on ? await allowed() : false
        AppConfig.weeklyReminder = works
        await refreshWeekly(in: context)
        return works == on
    }

    /// Rewrites the coming Thursdays with what would be worth opening on each. Called when the app closes.
    static func refreshWeekly(in context: ModelContext) async {
        guard !AppConfig.isUITesting else { return }
        center.removePendingNotificationRequests(withIdentifiers: (0..<weeksAhead).map { weekly + "\($0)" })
        guard AppConfig.weeklyReminder, Features.isOn(.weeklyReminder), let items = try? context.fetch(FetchDescriptor<Item>()) else { return }
        let candidates = items.map(\.candidate)
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        var date = Date.now
        for week in 0..<weeksAhead {
            guard let next = Calendar.current.nextDate(after: date, matching: DateComponents(hour: 18, minute: 0, weekday: 5), matchingPolicy: .nextTime) else { return }
            date = next
            let ids = Rediscovery.reminderPicks(from: candidates, now: next).map(\.id)
            let picks = ids.compactMap { titles[$0] }
            guard let first = picks.first else { continue }
            let content = UNMutableNotificationContent()
            content.title = picks.count == 1 ? "Something you saved is waiting" : "\(picks.count) things you saved are waiting"
            content.body = picks.count == 1 ? first : picks.joined(separator: " · ")
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = [catchUpKey: ids.map(\.uuidString)]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: next)
            try? await center.add(UNNotificationRequest(identifier: weekly + "\(week)", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}

/// Where a tapped notification leads.
@MainActor
@Observable
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    var itemToOpen: UUID?
    /// What the weekly notification named.
    var catchUpOn: [UUID]?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let item = (info[Reminders.itemKey] as? String).flatMap(UUID.init(uuidString:))
        let catchUp = (info[Reminders.catchUpKey] as? [String])?.compactMap(UUID.init(uuidString:))
        Task { @MainActor in
            if let item { itemToOpen = item }
            if let catchUp { catchUpOn = catchUp }
        }
        done() // the system expects this on the thread it called on
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void) {
        show([.banner, .sound])
    }
}
