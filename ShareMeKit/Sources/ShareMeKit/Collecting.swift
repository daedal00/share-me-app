import Foundation

/// How a collection shows what's in it, and what finishing one of them is called.
public struct CollectionStyle: Hashable, Sendable {
    public var view: CollectionView
    public var doneWord: DoneWord

    public init(_ view: CollectionView, _ doneWord: DoneWord) {
        self.view = view
        self.doneWord = doneWord
    }

    /// What fits the words someone typed for a new collection. A suggestion only: they see it at once, and can change it.
    public static func suggested(for name: String) -> CollectionStyle {
        // Said on purpose, unlike a caption, so one word is enough.
        if trips.matches(name) || visits.matches(name) { return CollectionStyle(.map, .been) }
        if shopping.matches(name) { return CollectionStyle(.haveWant, .bought) }
        if let interest = InterestFinder.interest(named: name) { return CollectionStyle(interest.view, interest.doneWord) }
        if places.matches(name) { return CollectionStyle(.map, .been) }
        if food.matches(name) { return CollectionStyle(.list, .made) }
        if homes.matches(name) { return CollectionStyle(.looks, .been) }
        if idols.matches(name) || (cards.matches(name) && !otherCards.matches(name)) { return CollectionStyle(.haveWant, .have) }
        if clothes.matches(name) { return CollectionStyle(.looks, .tried) }
        return CollectionStyle(.list, .done)
    }

    /// The same collection shown another way. The word stays if it's the one that fits the name.
    public static func showing(_ view: CollectionView, name: String) -> CollectionStyle {
        let suggested = suggested(for: name)
        if suggested.view == view { return suggested }
        switch view {
        case .looks: return CollectionStyle(.looks, .tried)
        case .haveWant: return CollectionStyle(.haveWant, .have)
        case .map: return CollectionStyle(.map, .been)
        case .list: return CollectionStyle(.list, .done)
        }
    }

    private static func words(_ list: String) -> Pattern { Pattern(#"(?<![\p{L}\p{N}])(?:"# + list + #")(?![\p{L}\p{N}])"#) }
    private static let trips = words("road ?trips?|trips?|itinerary|travel|vacations?|getaway|honeymoon|(?:long )?weekend (?:in|away)|viajes?|ruta|여행")
    private static let shopping = words("(?:things |stuff |clothes )?to buy|shopping|wish ?list|gifts?(?: ideas)?|presents?|lista de deseos|regalos?|위시리스트|선물")
    private static let places = words("places?|bars?|brunch|date (?:spots?|nights?)|markets?|beach(?:es)?|parks?|shops?|tiendas?")
    /// Ahead of the interests, or cafés would be about coffee. "Beach outfits" is about outfits, so beaches come after.
    private static let visits = words("restaurants?|cafes|cafés|hotels?|museums?|places to (?:go|eat|visit|see|stay)|restaurantes?|hoteles|맛집|카페")
    private static let food = words("recipes?|dinners?|lunch(?:es)?|breakfasts?|meals?|meal prep|cooking|recetas?|cenas?|레시피|요리")
    private static let homes = words("apartments?|flats?|houses|house ?hunting|apartamentos?|pisos?|casas|아파트|집 ?구하기")
    private static let cards = words("(?:trading ?)?cards")
    private static let otherCards = words("(?:gift|business|birthday|credit|greeting|flash|christmas|holiday|thank you|wedding|place|invitation) cards")
    /// Only as the whole name: "twice" and "seventeen" are words too.
    private static let idols = Pattern(#"^\s*(?:seventeen|svt|new ?jeans|blackpink|stray ?kids|skz|bts|twice|txt|enhypen|aespa|itzy|ateez|le ?sserafim|ive|nct(?: ?(?:127|dream))?|exo|red ?velvet|\(?g\)?i-?dle|세븐틴|뉴진스|블랙핑크|방탄소년단|스트레이 ?키즈|트와이스|에스파|아이브)\s*$"#)
    private static let clothes = words("clothes|clothing|fashion|shoes|dress(?:es)?|bags?|ropa|zapatos|옷|패션|신발|가방")

    /// "Sam" in "Road trip with Sam".
    public static func companion(in name: String) -> String? {
        let found = with.firstMatch(in: name)?[1].map(TextTools.trimmed)
        return found?.isEmpty == false ? found : nil
    }

    private static let with = Pattern(#"\S\s+with\s+(?!(?:an?|no)\s)(.+)$"#)
}

extension InterestFinder {
    /// For a name typed on purpose. One word that hints at it is enough, but not if it says as much about something else.
    static func interest(named name: String) -> Interest? {
        let words = Words.split(name)
        // Words people only use as a hashtag say it here too.
        let text = Words(name + " " + words.map { "#" + $0 }.joined(separator: " "))
        let ranked = points(in: text).sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        guard let best = ranked.first, best.value > (ranked.dropFirst().first?.value ?? 0) else {
            return Interest.all.first { !words.isEmpty && Words.split($0.name) == words }
        }
        return Interest.all[best.key]
    }
}

// MARK: - Words

extension CollectionView: Identifiable {
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .looks: return "Pictures"
        case .haveWant: return "Have & Want"
        case .map: return "Map"
        case .list: return "List"
        }
    }

    /// What choosing it does, in a sentence.
    public var explanation: String {
        switch self {
        case .looks: return "Kept as pictures, big enough to show someone."
        case .haveWant: return "Tick off the ones you have, and see what’s left to find."
        case .map: return "Save posts about places, and each one goes on this map."
        case .list: return "One under the other, to tick off as you go."
        }
    }

    public var symbolName: String {
        switch self {
        case .looks: return "square.grid.2x2"
        case .haveWant: return "checklist"
        case .map: return "map"
        case .list: return "list.bullet"
        }
    }

    public var paper: Paper {
        switch self {
        case .looks: return .aubergine
        case .haveWant: return .lemon
        case .map: return .sea
        case .list: return .herb
        }
    }
}

extension DoneWord {
    /// Having something, or being done with it, is said of a save within one collection: packed for one trip isn't packed for
    /// the next. Having been somewhere or read something is true wherever it's kept.
    public var isPerCollection: Bool { self == .have || self == .done }

    /// On the button.
    public var action: String {
        switch self {
        case .done: return "Done"
        case .tried: return "Tried It"
        case .have: return "Have It"
        case .bought: return "Bought It"
        case .been: return "Been There"
        case .read: return "Read It"
        case .watched: return "Watched It"
        case .played: return "Played It"
        case .made: return "Made It"
        }
    }

    /// On something that is.
    public var label: String {
        switch self {
        case .done: return "Done"
        case .tried: return "Tried it"
        case .have: return "Have it"
        case .bought: return "Bought it"
        case .been: return "Been there"
        case .read: return "Read it"
        case .watched: return "Watched it"
        case .played: return "Played it"
        case .made: return "Made it"
        }
    }

    /// After a number.
    public var counted: String {
        switch self {
        case .done, .tried, .have, .bought, .read, .watched, .played, .made: return rawValue
        case .been: return "visited"
        }
    }

    /// Headings for what's done and what isn't, side by side.
    public var headings: (done: String, open: String) {
        self == .have ? ("Have", "Want") : (counted.prefix(1).uppercased() + counted.dropFirst(), "Still Want")
    }
}

public enum CollectionText {
    /// "10 looks, 2 tried", or "6 have, 3 want".
    public static func summary(_ style: CollectionStyle, count: Int, done: Int) -> String {
        guard count > 0 else { return "Nothing here yet" }
        func many(_ one: String, _ more: String) -> String { count == 1 ? "1 \(one)" : "\(count) \(more)" }
        let finished = done > 0 ? ", \(done) \(style.doneWord.counted)" : ""
        switch style.view {
        case .looks: return many("look", "looks") + finished
        case .map: return many("stop", "stops") + finished
        case .list: return many("save", "saves") + finished
        case .haveWant: return "\(done) \(style.doneWord.counted), \(count - done) want"
        }
    }

    /// What someone sends to a friend or a trading group, beside a picture that shows the first `pictured` of them.
    /// - Parameter wanted: their names, nil for those without one.
    public static func wantList(name: String, wanted: [String?], pictured: Int) -> String {
        let names = wanted.compactMap { $0 }, unnamed = wanted.count - names.count
        let shown = wanted.prefix(pictured).count { $0 == nil }, hidden = unnamed - shown
        if names.isEmpty {
            if hidden > 0 { return "\(name), still looking for \(unnamed). The first \(shown) are in the picture." }
            return unnamed == 1 ? "\(name), still looking for this one" : "\(name), still looking for these \(unnamed)"
        }
        var lines = ["\(name), still looking for:"] + names.map { "• \($0)" }
        if shown > 0 { lines.append("• \(shown) more, in the picture") }
        if hidden > 0 { lines.append("• \(hidden) more, not in the picture") }
        return lines.joined(separator: "\n")
    }

    /// "Nails with Dani", unless the name says so already.
    public static func title(name: String, companion: String?) -> String {
        guard let companion, !companion.isEmpty, name.range(of: companion, options: [.caseInsensitive, .diacriticInsensitive]) == nil else { return name }
        return "\(name) with \(companion)"
    }
}

// MARK: - Dates

/// A day as it's written on a calendar, perhaps with a time. It stays the same day and time wherever someone goes, which a
/// `Date` doesn't: midnight in New York is still the evening before in Los Angeles.
public struct WrittenDate: Equatable, Sendable {
    public let year: Int, month: Int, day: Int
    /// Since midnight. Nil when only the day matters.
    public let minutes: Int?

    public init(_ date: Date, hasTime: Bool, calendar: Calendar = .current) {
        let parts = Self.gregorian(calendar).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        (year, month, day) = (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        minutes = hasTime ? (parts.hour ?? 0) * 60 + (parts.minute ?? 0) : nil
    }

    /// Reads what `text` wrote.
    public init?(_ text: String) {
        let parts = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0) }
        guard parts.count == 3 || parts.count == 5, let year = parts[0], let month = parts[1], let day = parts[2], (1...12).contains(month), (1...31).contains(day) else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
        guard parts.count == 5 else {
            minutes = nil
            return
        }
        guard let hour = parts[3], let minute = parts[4], (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        minutes = hour * 60 + minute
    }

    /// "2026-12-26" or "2026-12-26T15:30".
    public var text: String {
        func padded(_ number: Int, _ length: Int = 2) -> String { String(repeating: "0", count: max(0, length - String(number).count)) + String(number) }
        let day = [padded(year, 4), padded(month), padded(self.day)].joined(separator: "-")
        return minutes.map { "\(day)T\(padded($0 / 60)):\(padded($0 % 60))" } ?? day
    }

    /// The moment that is here. Without a time, the start of the day.
    public func date(in calendar: Calendar = .current) -> Date? {
        let parts = DateComponents(year: year, month: month, day: day, hour: (minutes ?? 0) / 60, minute: (minutes ?? 0) % 60)
        return Self.gregorian(calendar).date(from: parts)
    }

    /// The phone may be set to another calendar, where the years have other numbers.
    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// When a collection is for: an appointment, a party, the day someone leaves.
public enum CollectionDay {
    /// Close enough to come first on Home. A trip takes longer to get ready for.
    public static func isNear(_ date: Date, view: CollectionView, restingUntil: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        if let restingUntil, restingUntil > now { return false }
        let today = calendar.startOfDay(for: now), day = calendar.startOfDay(for: date)
        guard let ahead = calendar.dateComponents([.day], from: today, to: day).day else { return false }
        return (0...(view == .map ? 7 : 3)).contains(ahead)
    }

    /// "Not Now" hides it until the morning of the day. On the day itself, that's the end of it.
    public static func rest(until date: Date, now: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        return day > now ? day : calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
    }

    /// When to remind someone who asked for it: the evening before, while there's still time to get ready. If that's
    /// gone by, the morning of the day, or an hour ahead of something early. Nil if there's no good moment left.
    /// - Parameter alertCameToday: one a day is enough, so then it can't be today.
    public static func reminder(for date: Date, hasTime: Bool, alertCameToday: Bool = false, now: Date, calendar: Calendar = .current) -> Date? {
        let hourAhead = hasTime ? date.addingTimeInterval(-3_600) : nil
        return moments(for: date, hasTime: hasTime, calendar: calendar).first { moment in
            moment > now && moment <= hourAhead ?? .distantFuture && !(alertCameToday && calendar.isDate(moment, inSameDayAs: now))
        }
    }

    private static func moments(for date: Date, hasTime: Bool, calendar: Calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let evening = calendar.date(byAdding: .day, value: -1, to: day).flatMap { calendar.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
        return [evening, morning, hasTime ? date.addingTimeInterval(-3_600) : nil].compactMap { $0 }
    }

    /// The same reminder after someone has traveled: six in the evening is another moment there. One that came already
    /// stays as it is, so it never comes twice. Nil if it's too late for one by the clock there.
    /// - Parameter date: the collection's date, by the clock there.
    public static func reminder(_ moment: Date, movedFor date: Date, hasTime: Bool, alertCameToday: Bool = false, now: Date, calendar: Calendar = .current) -> Date? {
        guard moment > now, !moments(for: date, hasTime: hasTime, calendar: calendar).contains(moment) else { return moment }
        return reminder(for: date, hasTime: hasTime, alertCameToday: alertCameToday, now: now, calendar: calendar)
    }

    /// "Saturday, 3 PM · 10 looks". It names the day, because "Tomorrow" could be wrong by the time it comes: after a
    /// flight, the same moment can be on another day.
    public static func reminderText(for date: Date, hasTime: Bool, at moment: Date, summary: String?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        [phrase(date, hasTime: hasTime, namesDay: true, now: moment, calendar: calendar, locale: locale), summary].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Tomorrow, 3 PM", "Saturday", "June 12".
    /// - Parameter namesDay: never "Today" or "Tomorrow".
    public static func phrase(_ date: Date, hasTime: Bool, namesDay: Bool = false, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        func text(_ template: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        let ahead = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day: String
        switch ahead {
        case 0 where !namesDay: day = "Today"
        case 1 where !namesDay: day = "Tomorrow"
        case 0..<7: day = text("EEEE")
        default: day = text(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMMd" : "MMMMdyyyy")
        }
        guard hasTime else { return day }
        // "3 PM" says enough, but "15" doesn't.
        let hour = text("j"), isWhole = calendar.component(.minute, from: date) == 0
        return "\(day), \(isWhole && hour.contains(where: \.isLetter) ? hour : text("jmm"))"
    }

    /// The Saturday to come, or today if it's the weekend already.
    public static func weekend(after now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now), weekday = calendar.component(.weekday, from: today)
        if weekday == 1 || weekday == 7 { return today }
        return calendar.date(byAdding: .day, value: 7 - weekday, to: today) ?? today
    }
}

// MARK: - Maps

/// The part of the world that shows every stop, with room around it for their names.
public struct MapArea: Equatable, Sendable {
    public let latitude: Double, longitude: Double, latitudeSpan: Double, longitudeSpan: Double

    /// About two kilometers, so a single place isn't shown from its doorstep.
    private static let smallest = 0.02

    public static func around(_ stops: [(latitude: Double, longitude: Double)]) -> MapArea {
        let latitudes = stops.map(\.latitude), longitudes = stops.map(\.longitude)
        guard let south = latitudes.min(), let north = latitudes.max(), let west = longitudes.min(), let east = longitudes.max() else {
            return MapArea(latitude: 0, longitude: 0, latitudeSpan: 90, longitudeSpan: 180)
        }
        func span(_ distance: Double, _ largest: Double) -> Double { min(max(distance * 1.6, smallest), largest) }
        return MapArea(latitude: (south + north) / 2, longitude: (west + east) / 2, latitudeSpan: span(north - south, 170), longitudeSpan: span(east - west, 360))
    }
}
