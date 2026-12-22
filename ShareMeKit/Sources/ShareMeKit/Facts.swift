import Foundation

/// One number worth showing large, with a small word under it.
public struct Fact: Hashable, Sendable, Identifiable {
    public let value: String
    public let label: String
    /// How it's read aloud: "25 minutes", or "Price, $28".
    public let spoken: String

    public var id: String { label }

    public init(value: String, label: String, spoken: String? = nil) {
        self.value = value
        self.label = label
        self.spoken = spoken ?? "\(value) \(label)"
    }
}

public enum Facts {
    private static let hoursAndMinutes = Pattern(#"^(\d+)\s*(?:hrs?|hours?|h)\.?\s*(?:and\s*)?(\d{1,2})\s*(?:min(?:ute)?s?|m)\.?$"#)
    private static let minutes = Pattern(#"^(\d+(?:\s*[-–]\s*\d+)?)\s*(?:min(?:ute)?s?|m)\.?$"#)
    private static let hours = Pattern(#"^(\d+(?:[.,]\d+)?(?:\s*[-–]\s*\d+)?)\s*(?:hrs?|hours?|h)\.?$"#)
    private static let counted = Pattern(#"^([\d½¼¾⅓⅔⅛⅜⅝⅞.,]+(?:\s*[-–]\s*[\d½¼¾⅓⅔⅛⅜⅝⅞.,]+)?)\s+(\p{L}[\p{L} ]*)$"#)

    /// "25 min" is 25 over "minutes", "1 hr 10 min" is 1:10 over "hours". Anything else is shown whole.
    public static func time(_ text: String) -> Fact {
        let text = TextTools.trimmed(text)
        if let groups = hoursAndMinutes.firstMatch(in: text), let hour = groups[1], let minute = groups[2] {
            return Fact(value: "\(hour):\(minute.count == 1 ? "0" + minute : minute)", label: "hours", spoken: "\(hour) hr \(minute) min")
        }
        if let value = minutes.firstMatch(in: text)?[1] { return Fact(value: value, label: value == "1" ? "minute" : "minutes") }
        if let value = hours.firstMatch(in: text)?[1] { return Fact(value: value, label: value == "1" ? "hour" : "hours") }
        return Fact(value: text, label: "time", spoken: text)
    }

    /// "4 servings" is 4 over "servings". "12 cookies" keeps its own word.
    public static func servings(_ text: String) -> Fact {
        let text = TextTools.trimmed(text)
        if let groups = counted.firstMatch(in: text), let value = groups[1], let label = groups[2] {
            return Fact(value: value, label: value == "1" && label == "servings" ? "serving" : label, spoken: text)
        }
        return Fact(value: text, label: "servings", spoken: text)
    }

    public static func count(_ count: Int, _ one: String, _ many: String) -> Fact {
        Fact(value: "\(count)", label: count == 1 ? one : many)
    }

    /// What was found in a post, for the share sheet.
    public static func found(in item: ParsedItem) -> [Fact] {
        switch item.category {
        case .recipe:
            let recipe = item.details.recipe ?? RecipeDetails()
            return [recipe.ingredients.isEmpty ? nil : count(recipe.ingredients.count, "ingredient", "ingredients"),
                    recipe.steps.isEmpty ? nil : count(recipe.steps.count, "step", "steps"), recipe.totalTime.map(time)].compactMap { $0 }
        case .product:
            return [item.details.product?.price.map { Fact(value: $0, label: "price", spoken: "Price: \($0)") }].compactMap { $0 }
        case .trip:
            let stops = item.details.trip?.stops.count ?? 0
            return [item.details.trip?.durationDays.map { count($0, "day", "days") }, stops == 0 ? nil : count(stops, "stop", "stops")].compactMap { $0 }
        case .place, .idea: return []
        }
    }
}

public enum SavedDate {
    /// "today", "yesterday", "Sunday", "Oct 3" or "Oct 3, 2024", for after the word "saved".
    public static func phrase(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        if days < 7 { return format(date, "EEEE", calendar) }
        return short(date, now: now, calendar: calendar)
    }

    /// "Dec 20", with the year once it's another one.
    public static func short(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        format(date, calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd", calendar)
    }

    private static func format(_ date: Date, _ template: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
