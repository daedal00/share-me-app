import Foundation
import SwiftData
import UserNotifications
import ShareMeKit

/// Local notifications that bring saves back: one for each planned item, and at most one a week for the rest.
/// The Daily Pick is in `DailyAlerts`, and what's for a collection's date in `CollectionAlerts`.
@MainActor
enum Reminders {
    static let itemKey = "item"
    static let catchUpKey = "catchUp"
    private static let weekly = "weekly-"
    private static let category = "saved"
    /// Stops after this many weeks away. Someone who isn't coming back shouldn't be pestered.
    private static let weeksAhead = 4

    private static var center: UNUserNotificationCenter { .current() }

    /// The buttons on alerts, and what to say instead of a saved title when someone hides previews on their lock screen.
    static func setUpCategories() {
        guard !AppConfig.isUITesting else { return }
        let saved = UNNotificationCategory(identifier: category, actions: [], intentIdentifiers: [],
                                           hiddenPreviewsBodyPlaceholder: "Something you saved is waiting", options: [])
        center.setNotificationCategories(Set([saved, CollectionAlerts.category] + DailyAlerts.categories))
    }

    /// iOS asked its question since the app was opened, so ours can wait for another day.
    static var iOSAsked = false

    /// Asks the first time. False means notifications are off.
    static func allowed() async -> Bool {
        guard !AppConfig.isUITesting else { return true }
        if await center.notificationSettings().authorizationStatus == .notDetermined { iOSAsked = true }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
    }

    /// Someone said no before, so asking again does nothing.
    static func areRefused() async -> Bool {
        guard !AppConfig.isUITesting else { return false }
        return await center.notificationSettings().authorizationStatus == .denied
    }

    // MARK: Plans

    /// Sets or clears the time an item is planned for. Returns false if the plan is kept but can't be announced.
    static func plan(_ item: Item, for date: Date?) async -> Bool {
        item.plannedFor = date
        item.restingUntil = nil
        item.modelContext?.storeNow()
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

    /// With Plan It switched off, a time set by an earlier version says nothing. The time itself is kept.
    static func dropPlansIfSwitchedOff() {
        guard !AppConfig.isUITesting, !Features.isOn(.planning) else { return }
        // iOS answers on a thread of its own.
        center.getPendingNotificationRequests { @Sendable requests in
            let plans = requests.map(\.identifier).filter { $0.hasPrefix("plan-") }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: plans)
        }
        center.getDeliveredNotifications { @Sendable delivered in
            let plans = delivered.map(\.request.identifier).filter { $0.hasPrefix("plan-") }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: plans)
        }
    }

    // MARK: Weekly

    static func setWeekly(_ on: Bool, in context: ModelContext) async -> Bool {
        let works = on ? await allowed() : false
        AppConfig.weeklyReminder = works
        await refreshWeekly(in: context)
        DailyAlerts.refresh(in: context)
        return works == on
    }

    static var weeklyCameToday: Bool { AppConfig.weeklyDue.contains { $0 <= .now && Calendar.current.isDateInToday($0) } }

    /// Rewrites the coming Thursdays with what would be worth opening on each. Called when the app closes.
    static func refreshWeekly(in context: ModelContext) async {
        guard !AppConfig.isUITesting else { return }
        center.removePendingNotificationRequests(withIdentifiers: (0..<weeksAhead).map { weekly + "\($0)" })
        // One that came today still counts after it's turned off.
        AppConfig.weeklyDue = AppConfig.weeklyDue.filter { $0 <= .now && Calendar.current.isDateInToday($0) }
        guard AppConfig.weeklyReminder, Features.isOn(.weeklyReminder), let items = try? context.saves() else { return }
        let candidates = items.candidates
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        var date = Date.now
        for week in 0..<weeksAhead {
            guard let next = Calendar.current.nextDate(after: date, matching: DateComponents(hour: 18, minute: 0, weekday: 5), matchingPolicy: .nextTime) else { return }
            date = next
            // Turned on after today's Daily Pick came: one of them is enough.
            if Calendar.current.isDateInToday(next), DailyPick.cameToday(AppConfig.dailyOffers) { continue }
            if AppConfig.remindersDue.contains(where: { Calendar.current.isDate($0, inSameDayAs: next) }) { continue }
            let ids = Rediscovery.reminderPicks(from: candidates, cooks: AppConfig.cooks, now: next).map(\.id)
            let picks = ids.compactMap { titles[$0] }
            guard let first = picks.first else { continue }
            let content = UNMutableNotificationContent()
            content.title = picks.count == 1 ? "Something you saved is waiting" : "\(picks.count) things you saved are waiting"
            content.body = picks.count == 1 ? first : picks.joined(separator: " · ")
            content.sound = .default
            content.categoryIdentifier = category
            AppConfig.weeklyDue.append(next)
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
    struct Destination: Equatable {
        let item: UUID
        /// The button on the alert, if it was one.
        var action: DailyPick.Action?
    }

    var itemToOpen: Destination?
    /// The one a reminder was about.
    var collectionToOpen: UUID?
    /// What the weekly notification named.
    var catchUpOn: [UUID]?
    /// By the lock screen button.
    var searchAsked = false
    /// By the Home Screen widget.
    var collectionAsked = false
    /// For what's done without opening the app, when there's no view to ask.
    @ObservationIgnored var context: ModelContext?

    /// A link that isn't a file. During the welcome it's forgotten, or search would come up by itself afterwards.
    func open(_ link: URL, duringWelcome: Bool) {
        guard !duringWelcome else { return }
        if link == SearchLink.url { searchAsked = true }
        if link == WidgetShelf.url { collectionAsked = true }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let item = (info[Reminders.itemKey] as? String).flatMap(UUID.init(uuidString:))
        let collection = (info[CollectionAlerts.collectionKey] as? String).flatMap(UUID.init(uuidString:))
        let catchUp = (info[Reminders.catchUpKey] as? [String])?.compactMap(UUID.init(uuidString:))
        let action = response.actionIdentifier
        guard action != DailyAlerts.somethingElse else {
            // Not done until the next one is on screen, or iOS may stop the app before it is.
            Task { @MainActor in
                if let context { await DailyAlerts.offerAnother(in: context) }
                done()
            }
            return
        }
        Task { @MainActor in
            if let item { itemToOpen = Destination(item: item, action: DailyPick.Action(rawValue: action)) }
            if let collection { collectionToOpen = collection }
            if let catchUp { catchUpOn = catchUp }
        }
        done() // the system expects this on the thread it called on
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void) {
        show([.banner, .sound])
    }
}
