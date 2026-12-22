import EventKit
import Foundation
import ShareMeKit

/// Copies the grocery list to a list in Apple's Reminders, which can be shared with family and used from Apple Watch and Siri.
enum RemindersExporter {
    enum Failure: LocalizedError {
        case denied, noAccount

        var errorDescription: String? {
            switch self {
            case .denied: return "\(AppInfo.name) needs permission to add reminders. You can turn it on in Settings › Apps › \(AppInfo.name)."
            case .noAccount: return "Reminders isn’t set up on this iPhone."
            }
        }
    }

    static let listName = "\(AppInfo.name) Groceries"

    static func export(_ rows: [GroceryList.Row]) async throws {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else { throw Failure.denied }
        let list: EKCalendar
        if let existing = store.calendars(for: .reminder).first(where: { $0.title == listName }) {
            list = existing
        } else {
            guard let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
                throw Failure.noAccount
            }
            list = EKCalendar(for: .reminder, eventStore: store)
            list.title = listName
            list.source = source
            try store.saveCalendar(list, commit: false)
        }
        for row in rows {
            let reminder = EKReminder(eventStore: store)
            reminder.title = row.amount.map { "\(row.title), \($0)" } ?? row.title
            reminder.calendar = list
            try store.save(reminder, commit: false)
        }
        try store.commit()
    }
}
