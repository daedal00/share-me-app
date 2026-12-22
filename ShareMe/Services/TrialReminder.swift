import Foundation
import ShareMeKit
import UserNotifications

/// Keeps the paywall's promise: a heads-up before a free trial turns into a charge.
enum TrialReminder {
    private static let identifier = "trial-ending"
    static let daysBefore = 2

    static func schedule(trialDays: Int) async {
        guard trialDays > daysBefore else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your free trial ends in \(daysBefore) days"
        content.body = "Keep \(AppInfo.name) Pro and do nothing, or cancel now in Settings and you won’t be charged."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(trialDays - daysBefore) * 86_400, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}
