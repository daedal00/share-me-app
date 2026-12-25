import Foundation

/// "Last month", "hace dos semanas" and 지난주 in what someone typed.
struct SearchDates {
    struct Found: Equatable {
        let interval: DateInterval
        /// What was typed, without the words for the date.
        let rest: String
        /// The month or year that was typed, or else the whole phrase. They may be in the save itself: "Oakland, October 12".
        let words: [String]
        /// Whether that's a month or year, which are often what a save is about.
        let isNamed: Bool
    }

    let now: Date
    let calendar: Calendar

    /// `text` is folded: lowercase, without accents.
    func find(in text: String) -> Found? {
        for (pattern, isNamed, date) in Self.rules {
            guard let match = pattern.firstMatch(in: text), let whole = match[0] else { continue }
            let parts = match.dropFirst().compactMap { $0 }
            guard let interval = date(self, parts) else { continue }
            guard let range = text.range(of: whole) else { continue }
            return Found(interval: interval, rest: text.replacingCharacters(in: range, with: " "),
                         words: isNamed ? parts : SearchWords.split(whole), isNamed: isNamed)
        }
        return nil
    }

    private typealias Rule = (SearchDates, [String]) -> DateInterval?

    private static let months = ["jan(?:uary)?|enero|1월", "feb(?:ruary)?|febrero|2월", "mar(?:ch)?|marzo|3월", "apr(?:il)?|abril|4월", "may|mayo|5월", "june?|junio|6월",
                                 "july?|julio|7월", "aug(?:ust)?|agosto|8월", "sept?(?:ember)?|septiembre|9월", "oct(?:ober)?|octubre|10월", "nov(?:ember)?|noviembre|11월", "dec(?:ember)?|diciembre|12월"]
    /// Say something else as well when nothing around them says it's a date.
    private static let clearMonths = "january|february|april|june|july|august|september|october|november|december|enero|febrero|marzo|abril|junio|julio|agosto|septiembre|octubre|noviembre|diciembre"
    private static let anyMonth = months.map { $0.replacingOccurrences(of: #"\|\d+월"#, with: "", options: .regularExpression) }.joined(separator: "|")
    private static let numbers = ["a": 1, "an": 1, "one": 1, "un": 1, "una": 1, "uno": 1, "a couple of": 2, "two": 2, "dos": 2, "three": 3, "tres": 3, "a few": 3, "four": 4, "cuatro": 4,
                                  "five": 5, "cinco": 5, "six": 6, "seis": 6, "seven": 7, "siete": 7, "eight": 8, "ocho": 8, "nine": 9, "nueve": 9, "ten": 10, "diez": 10, "한": 1, "두": 2, "세": 3, "네": 4]
    private static let number = #"(\d{1,3}|"# + numbers.keys.sorted { $0.count > $1.count }.joined(separator: "|") + ")"

    private static let rules: [(Pattern, isNamed: Bool, Rule)] = {
        func rule(_ pattern: String, isNamed: Bool = false, _ date: @escaping Rule) -> (Pattern, isNamed: Bool, Rule) {
            (Pattern(#"(?<![\p{L}\p{N}])(?:"# + pattern + #")(?![\p{L}\p{N}])"#), isNamed, date)
        }
        /// Korean endings may follow.
        func korean(_ pattern: String, isNamed: Bool = false, _ date: @escaping Rule) -> (Pattern, isNamed: Bool, Rule) {
            (Pattern(#"(?<![\p{L}\p{N}])(?:"# + pattern + #")(?:에|의|에서|쯤|부터)?(?![\p{L}\p{N}])"#), isNamed, date)
        }
        func ago(_ unit: Calendar.Component) -> Rule { { dates, found in dates.ago(found.first, unit) } }
        return [
            rule(number + " (?:days?) ago|hace " + number + " dias?", ago(.day)), korean(number + " ?일 ?전", ago(.day)),
            rule(number + " (?:weeks?) ago|hace " + number + " semanas?", ago(.weekOfYear)), korean(number + " ?주(?:일)? ?전", ago(.weekOfYear)),
            rule(number + " (?:months?) ago|hace " + number + " mes(?:es)?", ago(.month)), korean(number + " ?(?:달|개월) ?전", ago(.month)),
            rule("(?:from )?(?:yesterday|ayer)") { dates, _ in dates.whole(.day, back: 1) }, korean("어제") { dates, _ in dates.whole(.day, back: 1) },
            korean("그제|그저께") { dates, _ in dates.whole(.day, back: 2) },
            rule("(?:from )?(?:today|hoy)") { dates, _ in dates.whole(.day, back: 0) }, korean("오늘") { dates, _ in dates.whole(.day, back: 0) },
            rule("(?:last|past) weekend|(?:el )?fin de semana pasado") { dates, _ in dates.lastWeekend() }, korean("(?:지난|저번) ?주말") { dates, _ in dates.lastWeekend() },
            rule("this week|esta semana") { dates, _ in dates.whole(.weekOfYear, back: 0) }, korean("이번 ?주") { dates, _ in dates.whole(.weekOfYear, back: 0) },
            rule("(?:last|past) week|(?:la )?semana pasada") { dates, _ in dates.whole(.weekOfYear, back: 1) }, korean("(?:지난|저번) ?주") { dates, _ in dates.whole(.weekOfYear, back: 1) },
            rule("this month|este mes") { dates, _ in dates.whole(.month, back: 0) }, korean("이번 ?달") { dates, _ in dates.whole(.month, back: 0) },
            rule("(?:last|past) month|(?:el )?mes pasado") { dates, _ in dates.whole(.month, back: 1) }, korean("(?:지난|저번) ?달") { dates, _ in dates.whole(.month, back: 1) },
            rule("before (?:christmas|xmas) last year|last year before (?:christmas|xmas)|antes de (?:la )?navidad del ano pasado") { dates, _ in dates.beforeChristmas() },
            korean("작년 (?:크리스마스|성탄절) ?전") { dates, _ in dates.beforeChristmas() },
            rule("(?:around|near) easter(?: (last year|20\\d\\d))?|(?:por|en) semana santa(?: (del ano pasado|de 20\\d\\d))?") { dates, found in dates.easter(found.first) },
            korean("부활절 ?(?:무렵|즈음|쯤)") { dates, _ in dates.easter(nil) },
            rule("(?:(?:in|from|en|de|last|back in|early|late) )?(spring|summer|fall|autumn|winter|primavera|verano|otono|invierno) (?:of |de |del )?(20\\d\\d)",
                 isNamed: true) { dates, found in dates.season(found[0], year: Int(found[1])) },
            korean("(20\\d\\d)년 ?(봄|여름|가을|겨울)", isNamed: true) { dates, found in dates.season(found[1], year: Int(found[0])) },
            rule("(?:last|this past) (spring|summer|fall|autumn|winter)") { dates, found in dates.lastSeason(found[0]) },
            rule("(primavera|verano|otono|invierno) pasad[oa]") { dates, found in dates.lastSeason(found[0]) },
            korean("지난 ?(봄|여름|가을|겨울)") { dates, found in dates.lastSeason(found[0]) },
            korean("작년 ?(봄|여름|가을|겨울)") { dates, found in dates.season(found[0], year: dates.thisYear - 1) },
            rule("this year|este ano") { dates, _ in dates.whole(.year, back: 0) }, korean("올해") { dates, _ in dates.whole(.year, back: 0) },
            rule("(?:last|past) year|(?:el )?ano pasado") { dates, _ in dates.whole(.year, back: 1) }, korean("작년") { dates, _ in dates.whole(.year, back: 1) },
            rule("(?:(?:in|from|en|de|last|since|back in|early|late) )?(\(anyMonth)) (?:de |del )?(20\\d\\d)", isNamed: true) { dates, found in dates.month(found[0], year: Int(found[1])) },
            rule("(?:in|from|en|last|back in) (\(anyMonth))", isNamed: true) { dates, found in dates.month(found[0], year: nil) },
            rule("(?:de )?(\(clearMonths))", isNamed: true) { dates, found in dates.month(found[0], year: nil) },
            korean(#"(?:(20\d\d)년 ?)?(\d{1,2}월)"#, isNamed: true) { dates, found in dates.month(found[found.count - 1], year: found.count > 1 ? Int(found[0]) : nil) },
            rule(#"(?:in|from|en|de) (20\d\d)"#, isNamed: true) { dates, found in dates.year(Int(found[0])) }, korean(#"(20\d\d)년"#, isNamed: true) { dates, found in dates.year(Int(found[0])) },
        ]
    }()

    private func whole(_ unit: Calendar.Component, back count: Int) -> DateInterval? {
        calendar.date(byAdding: unit, value: -count, to: now).flatMap { calendar.dateInterval(of: unit, for: $0) }
    }

    /// Nobody counts exactly: "three weeks ago" can be a few days either way.
    private func ago(_ number: String?, _ unit: Calendar.Component) -> DateInterval? {
        guard let number, let count = Int(number) ?? Self.numbers[number], let date = calendar.date(byAdding: unit, value: -count, to: now) else { return nil }
        let days = unit == .day ? max(1, Double(count) * 0.2) : unit == .month ? 16 : 5
        return DateInterval(start: date.addingTimeInterval(-days * 86_400), end: min(now, date.addingTimeInterval(days * 86_400)))
    }

    private func lastWeekend() -> DateInterval? {
        guard let today = calendar.dateInterval(of: .day, for: now)?.start else { return nil }
        // Sunday is 1. On a weekend, "last" means the one before.
        let weekday = calendar.component(.weekday, from: today)
        return calendar.date(byAdding: .day, value: -(weekday == 7 ? 7 : weekday), to: today)
            .flatMap { start in calendar.date(byAdding: .day, value: 2, to: start).map { DateInterval(start: start, end: $0) } }
    }

    private func month(_ name: String, year: Int?) -> DateInterval? {
        guard let number = Self.months.firstIndex(where: { name.range(of: "^(?:\($0))$", options: .regularExpression) != nil }) else { return nil }
        return months(from: number + 1, count: 1, year: year)
    }

    private func season(_ name: String, year: Int?) -> DateInterval? {
        let start: Int
        switch name {
        case "spring", "primavera", "봄": start = 3
        case "summer", "verano", "여름": start = 6
        case "fall", "autumn", "otono", "가을": start = 9
        default: start = 12
        }
        return months(from: start, count: 3, year: year)
    }

    /// The last one that's over: in July, "last summer" isn't the one going on.
    private func lastSeason(_ name: String) -> DateInterval? {
        guard let latest = season(name, year: nil), latest.end > now else { return season(name, year: nil) }
        return season(name, year: calendar.component(.year, from: latest.start) - 1)
    }

    /// The weeks of shopping and planning, in the year before this one.
    private func beforeChristmas() -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: thisYear - 1, month: 11)),
              let end = calendar.date(from: DateComponents(year: thisYear - 1, month: 12, day: 25)) else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Two weeks either side of Easter Sunday: of the year that was said, or else the last one that has begun.
    private func easter(_ said: String?) -> DateInterval? {
        func around(_ year: Int) -> DateInterval? {
            // The usual way of counting it (Meeus).
            let a = year % 19, b = year / 100, c = year % 100
            let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
            let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
            let n = h + l - 7 * ((a + 11 * h + 22 * l) / 451) + 114
            guard let sunday = calendar.date(from: DateComponents(year: year, month: n / 31, day: n % 31 + 1)),
                  let start = calendar.date(byAdding: .day, value: -14, to: sunday),
                  let end = calendar.date(byAdding: .day, value: 15, to: sunday) else { return nil }
            return DateInterval(start: start, end: end)
        }
        if let said { return around(Int(said.suffix(4)) ?? thisYear - 1) }
        return around(thisYear).flatMap { $0.start <= now ? $0 : around(thisYear - 1) }
    }

    private var thisYear: Int { calendar.component(.year, from: now) }

    /// Without a year, the last time it was that month.
    private func months(from month: Int, count: Int, year: Int?) -> DateInterval? {
        func interval(_ year: Int) -> DateInterval? {
            guard let start = calendar.date(from: DateComponents(year: year, month: month)), let end = calendar.date(byAdding: .month, value: count, to: start) else { return nil }
            return DateInterval(start: start, end: end)
        }
        if let year { return interval(year) }
        return interval(thisYear).flatMap { $0.start <= now ? $0 : interval(thisYear - 1) }
    }

    private func year(_ year: Int?) -> DateInterval? {
        guard let year, let start = calendar.date(from: DateComponents(year: year)), let end = calendar.date(from: DateComponents(year: year + 1)) else { return nil }
        return DateInterval(start: start, end: end)
    }
}
