import Foundation
import SwiftData
import UserNotifications
import ShareMeKit

/// The Daily Pick as notifications. `DailyPick` decides what comes when; this writes it down for iOS.
@MainActor
enum DailyAlerts {
    nonisolated static let somethingElse = "somethingElse"
    private static let categoryPrefix = "daily-"
    private static let identifiers = (0..<DailyPick.daysAhead).map { "daily-\($0)" }
    /// What Something Else brings up. A third or fourth try takes the place of the one before.
    private static let another = "daily-another"

    private static var center: UNUserNotificationCenter { .current() }
    static var isOn: Bool { AppConfig.dailyPick && Features.isOn(.dailyPick) }

    /// One for each action, because iOS wants to know the buttons before there's an alert to put them on.
    static var categories: [UNNotificationCategory] {
        DailyPick.Action.allCases.map { action in
            let main = UNNotificationAction(identifier: action.rawValue, title: action.title, options: [.foreground])
            // Without `.foreground`, iOS wakes the app behind the scenes and the person stays where they are.
            let other = UNNotificationAction(identifier: somethingElse, title: "Something Else", options: [])
            return UNNotificationCategory(identifier: categoryPrefix + action.rawValue, actions: [main, other], intentIdentifiers: [],
                                          hiddenPreviewsBodyPlaceholder: "Something you saved", options: [])
        }
    }

    /// Returns false if it couldn't be turned on because notifications are off.
    static func set(_ on: Bool, in context: ModelContext) async -> Bool {
        let works = on ? await Reminders.allowed() : false
        AppConfig.dailyPick = works
        AppConfig.dailyPickAsked = true
        refresh(in: context)
        return works == on
    }

    /// Chooses the coming days again. Called when the app opens and closes, and when the library changes.
    /// It never waits for anything, so two of these can't get mixed up.
    static func refresh(in context: ModelContext) {
        // Replaced first and removed after: iOS removes in its own time, which mustn't be after they're added again.
        var unused = Set(identifiers)
        defer { if !AppConfig.isUITesting { center.removePendingNotificationRequests(withIdentifiers: Array(unused)) } }
        let offered = DailyPick.kept(AppConfig.dailyOffers)
        guard isOn, let library = Library(context) else {
            AppConfig.dailyOffers = offered
            return
        }
        let choices = library.plan(offered: offered)
        AppConfig.dailyOffers = offered + choices.map { DailyPick.Offer(id: $0.id, date: $0.date) }
        guard !AppConfig.isUITesting else { return }
        for (identifier, choice) in zip(identifiers, choices) {
            guard let content = library.content(for: choice) else { continue }
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: choice.date)
            center.add(UNNotificationRequest(identifier: identifier, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            unused.remove(identifier)
        }
    }

    /// Someone who's here doesn't need the ones that already came, which may be about something that's done or deleted by now.
    static func clearDelivered() {
        guard !AppConfig.isUITesting else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers + [another])
    }

    /// Answers Something Else with another alert, without opening the app.
    static func offerAnother(in context: ModelContext) async {
        guard isOn, let library = Library(context) else { return }
        var offered = DailyPick.kept(AppConfig.dailyOffers)
        let content: UNMutableNotificationContent
        if let choice = DailyPick.another(from: library.candidates, cooks: AppConfig.cooks, leavingOut: library.leftOut, offered: offered), let found = library.content(for: choice) {
            offered.append(DailyPick.Offer(id: choice.id, date: choice.date, isAnswer: true))
            content = found
        } else {
            content = UNMutableNotificationContent()
            content.title = "That’s all for today"
            content.body = "There’s nothing else to suggest right now."
        }
        AppConfig.dailyOffers = offered
        refresh(in: context)
        guard !AppConfig.isUITesting else { return }
        // No sound: they're looking at it. Awaited, because the app may be put back to sleep right after.
        try? await center.add(UNNotificationRequest(identifier: another, content: content, trigger: nil))
    }

    /// What the next one would say, to show before it's turned on.
    static func example(in context: ModelContext) -> DailyPick.Words? {
        guard let library = Library(context), let choice = library.plan(offered: []).first else { return nil }
        return library.words(for: choice)
    }

    /// How much there is to pick from.
    enum Supply { case nothing, little, enough }

    static func supply(in context: ModelContext) -> Supply {
        guard let library = Library(context), !library.plan(offered: []).isEmpty else { return .nothing }
        return DailyPick.count(in: library.candidates, leavingOut: library.leftOut, now: AppConfig.now) < DailyPick.enough ? .little : .enough
    }
}

/// Everything saved, as the picks need it.
@MainActor
private struct Library {
    let candidates: [Rediscovery.Candidate]
    /// Still being read, just deleted, or only a link or a lost picture that nobody would recognize.
    let leftOut: Set<UUID>
    private let items: [UUID: Item]

    init?(_ context: ModelContext) {
        guard let all = try? context.fetch(FetchDescriptor<Item>()) else { return nil }
        candidates = all.map(\.candidate)
        leftOut = Set(all.filter { item in
            item.status == .pending || item.id == UndoableDelete.pendingID
                || !DailyPick.isRecognizable(isLinkOnly: item.isLinkOnly || DailyPick.isUnnamedPicture(title: item.title, text: item.rawText),
                                             hasPicture: item.imageURLString != nil, note: item.note)
        }.map(\.id))
        items = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func plan(offered: [DailyPick.Offer]) -> [DailyPick.Choice] {
        DailyPick.plan(from: candidates, cooks: AppConfig.cooks, leavingOut: leftOut, at: AppConfig.dailyPickTime, offered: offered,
                       hasWeekly: AppConfig.weeklyReminder && Features.isOn(.weeklyReminder), weeklyCameToday: Reminders.weeklyCameToday,
                       reminders: AppConfig.remindersDue, now: AppConfig.now)
    }

    func words(for choice: DailyPick.Choice) -> DailyPick.Words? {
        guard let item = items[choice.id] else { return nil }
        let collections = Features.isOn(.collections) ? item.collections ?? [] : []
        return DailyPick.words(for: item.parsed, savedAt: item.firstSavedAt ?? item.createdAt, note: item.note,
                               collection: collections.min { $0.createdAt < $1.createdAt }?.name, choice: choice)
    }

    func content(for choice: DailyPick.Choice) -> UNMutableNotificationContent? {
        guard let item = items[choice.id], let words = words(for: choice) else { return nil }
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.threadIdentifier = "daily"
        content.categoryIdentifier = DailyAlerts.category(for: DailyPick.action(for: item.category, reason: choice.reason, canPlan: Features.isOn(.planning)))
        content.userInfo = [Reminders.itemKey: choice.id.uuidString]
        return content
    }
}

private extension DailyAlerts {
    static func category(for action: DailyPick.Action) -> String { categoryPrefix + action.rawValue }
}
