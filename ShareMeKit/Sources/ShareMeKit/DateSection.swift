import Foundation

/// Buckets for a growing library, like Photos and Notes use.
public enum DateSection: Hashable, Sendable, Identifiable {
    case today, yesterday, thisWeek, thisMonth
    case month(year: Int, month: Int)

    public var id: Self { self }

    public static func of(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> DateSection {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if days <= 0 { return .today }
        if days == 1 { return .yesterday }
        if days < 7 { return .thisWeek }
        if calendar.isDate(date, equalTo: now, toGranularity: .month) { return .thisMonth }
        let parts = calendar.dateComponents([.year, .month], from: date)
        return .month(year: parts.year ?? 0, month: parts.month ?? 0)
    }

    public func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch self {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .thisWeek: return "Previous 7 Days"
        case .thisMonth: return "Earlier This Month"
        case .month(let year, let month):
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return "Earlier" }
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(year == calendar.component(.year, from: now) ? "MMMM" : "MMMM yyyy")
            return formatter.string(from: date)
        }
    }

    /// Consecutive runs of the same section. Expects `items` sorted newest first.
    public static func group<T>(_ items: [T], now: Date = Date(), calendar: Calendar = .current,
                                date: (T) -> Date) -> [(section: DateSection, items: [T])] {
        var result: [(section: DateSection, items: [T])] = []
        for item in items {
            let section = of(date(item), now: now, calendar: calendar)
            if result.last?.section == section {
                result[result.count - 1].items.append(item)
            } else {
                result.append((section, [item]))
            }
        }
        return result
    }
}
