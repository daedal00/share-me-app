import Foundation

/// One saved thing a day, at a time the person chose. iOS wants alerts written ahead of time, so a few days are
/// chosen at once and chosen again whenever something changes. Nothing is written beyond that, which is how it
/// stops by itself when someone stays away.
///
/// Which kind of thing comes up follows what this person saves. Which one of that kind, and why, is `Rediscovery`'s.
public enum DailyPick {
    public static let daysAhead = 3
    /// 4:30 pm, in minutes from midnight: early enough to still shop for dinner or make a plan.
    public static let usualTime = 16 * 60 + 30
    /// What was offered isn't offered again for this long.
    static let restDays = 14
    /// With fewer saves than this it would mostly be quiet, so it isn't offered yet.
    public static let enough = 5

    public struct Choice: Equatable, Sendable {
        public let id: UUID
        public let date: Date
        public let reason: Rediscovery.Reason
    }

    /// What was or will be offered, and when. That's a day and a time on the clock, not a moment, because alerts go by
    /// the clock wherever the person is by then.
    public struct Offer: Codable, Equatable, Sendable {
        public let id: UUID
        /// 20261223
        let day: Int
        let minutes: Int
        /// The person asked for something else, so it wasn't the day's own pick.
        let isAnswer: Bool
        /// Seen to have come. Flying west turns the clock back, but not this.
        var hasCome = false

        public init(id: UUID, date: Date, isAnswer: Bool = false, calendar: Calendar = .current) {
            self.id = id
            (day, minutes) = Self.clock(date, calendar)
            self.isAnswer = isAnswer
        }

        func hasCome(by now: Date, _ calendar: Calendar) -> Bool { hasCome || (day, minutes) <= Self.clock(now, calendar) }
        func isOn(_ date: Date, _ calendar: Calendar) -> Bool { day == Self.clock(date, calendar).day }

        static func clock(_ date: Date, _ calendar: Calendar) -> (day: Int, minutes: Int) {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return ((parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0), (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
    }

    /// The coming days' picks, at most one a day.
    /// - Parameters:
    ///   - candidates: everything saved, since that says what this person is into.
    ///   - cooks: they said they save recipes, so it can be about dinner.
    ///   - leavingOut: saves with nothing to show.
    ///   - minutes: when, counted from midnight.
    ///   - offered: earlier offers, as `kept` returns them.
    ///   - hasWeekly: Thursdays belong to the weekly reminder while that's on.
    ///   - weeklyCameToday: it did, even if it has been turned off since.
    ///   - reminders: when collections have theirs. Those were asked for, so that day has no pick.
    public static func plan(from candidates: [Rediscovery.Candidate], cooks: Bool = false, leavingOut: Set<UUID> = [], at minutes: Int, offered: [Offer] = [],
                            hasWeekly: Bool = false, weeklyCameToday: Bool = false, reminders: [Date] = [], now: Date = Date(),
                            calendar: Calendar = .current) -> [Choice] {
        var choices: [Choice] = []
        var skipped = leavingOut.union(offered.map(\.id))
        let today = calendar.startOfDay(for: now)
        for offset in 0..<daysAhead {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), date > now else { continue }
            if weeklyCameToday, offset == 0 { continue }
            if hasWeekly, calendar.component(.weekday, from: day) == weeklyWeekday { continue }
            if reminders.contains(where: { calendar.isDate($0, inSameDayAs: day) }) { continue }
            if offered.contains(where: { $0.isOn(day, calendar) }) { continue }
            guard let choice = choose(from: candidates, cooks: cooks, leavingOut: skipped, turn: 0, now: date, calendar: calendar) else { continue }
            choices.append(choice)
            skipped.insert(choice.id)
        }
        return choices
    }

    /// Something else for right now, when the one offered wasn't it.
    public static func another(from candidates: [Rediscovery.Candidate], cooks: Bool = false, leavingOut: Set<UUID> = [], offered: [Offer],
                               now: Date = Date(), calendar: Calendar = .current) -> Choice? {
        let turn = offered.filter { $0.isOn(now, calendar) }.count
        return choose(from: candidates, cooks: cooks, leavingOut: leavingOut.union(offered.map(\.id)), turn: turn, now: now, calendar: calendar)
    }

    /// Offers that still count: made already, and not too long ago. The rest is about to be chosen again.
    public static func kept(_ offers: [Offer], now: Date = Date(), calendar: Calendar = .current) -> [Offer] {
        // Whole days, so that something can come back at the same time of day.
        let oldest = Offer.clock(calendar.date(byAdding: .day, value: 1 - restDays, to: now) ?? now, calendar).day
        return offers.filter { $0.hasCome(by: now, calendar) && $0.day >= oldest }.map { offer in
            var offer = offer
            offer.hasCome = true
            return offer
        }
    }

    /// Whether the day's own pick has come already, not counting what someone asked for.
    public static func cameToday(_ offers: [Offer], now: Date = Date(), calendar: Calendar = .current) -> Bool {
        offers.contains { $0.isOn(now, calendar) && $0.hasCome(by: now, calendar) && !$0.isAnswer }
    }

    /// A save that's only a link is worth bringing back if it has a picture, or words of the person's own to know it by.
    public static func isRecognizable(isLinkOnly: Bool, hasPicture: Bool, note: String?) -> Bool {
        !isLinkOnly || hasPicture || !TextTools.trimmed(note ?? "").isEmpty
    }

    /// A picture that came without words, and that nobody has named yet.
    public static func isUnnamedPicture(title: String, text: String) -> Bool {
        title == InboxEntry.pictureTitle && TextTools.trimmed(text).isEmpty
    }

    /// How many saves could come up, now or once they've rested.
    public static func count(in candidates: [Rediscovery.Candidate], leavingOut: Set<UUID> = [], now: Date = Date(), calendar: Calendar = .current) -> Int {
        candidates.filter { !$0.isDone && !leavingOut.contains($0.id) && !hasPlan($0, now: now, calendar: calendar) }.count
    }

    /// A plan has an alert of its own.
    private static func hasPlan(_ item: Rediscovery.Candidate, now: Date, calendar: Calendar) -> Bool {
        guard let date = item.plannedFor else { return false }
        return date >= calendar.date(byAdding: .day, value: -8, to: now) ?? now
    }

    /// Thursday. 1 is Sunday.
    public static let weeklyWeekday = 5

    private static func choose(from candidates: [Rediscovery.Candidate], cooks: Bool, leavingOut: Set<UUID>, turn: Int, now: Date, calendar: Calendar) -> Choice? {
        let open = candidates.filter { !leavingOut.contains($0.id) && !hasPlan($0, now: now, calendar: calendar) }.map { item in
            var item = item
            item.openedBefore = item.openedAt // what was looked at today isn't waiting to be brought back
            return item
        }
        let hasDinner = Rediscovery.hasDinner(in: candidates, on: now, calendar: calendar)
        var options: [(pick: Rediscovery.Pick, weight: Double)] = []
        for category in ItemCategory.allCases where !(category == .recipe && hasDinner) {
            let ofKind = open.filter { $0.category == category }
            guard let pick = Rediscovery.picks(from: ofKind, cooks: cooks, now: now, calendar: calendar, limit: 1).first else { continue }
            let count = candidates.filter { $0.category == category }.count
            options.append((pick, Double(count) * fit(of: category, for: pick.reason, cooks: cooks)))
        }
        // Steps of the golden ratio spread the days evenly over what's saved, without keeping count anywhere: nobody
        // gets the same kind for a week, and choosing again later the same day gives the same answer.
        let day = Double(calendar.ordinality(of: .day, in: .era, for: now) ?? 0) + Double(turn)
        var place = (day * 0.618_033_988_749_895).truncatingRemainder(dividingBy: 1) * options.reduce(0) { $0 + $1.weight }
        for option in options {
            place -= option.weight
            if place < 0 { return Choice(id: option.pick.id, date: now, reason: option.pick.reason) }
        }
        return options.last.map { Choice(id: $0.pick.id, date: now, reason: $0.pick.reason) }
    }

    /// How well a kind of thing suits the moment. Over a week, places come out about even: twice as likely on the three
    /// days around the weekend, and rare on the other four.
    private static func fit(of category: ItemCategory, for reason: Rediscovery.Reason, cooks: Bool) -> Double {
        switch category {
        case .recipe: return !cooks || reason == .tonight ? 1 : 0.25
        case .place, .trip: return reason == .weekend ? 2 : 0.25
        case .product, .idea: return 1
        }
    }
}

// MARK: - What it says

extension DailyPick {
    public enum Action: String, CaseIterable, Sendable {
        case makeItTonight, planIt, open

        public var title: String {
            switch self {
            case .makeItTonight: return "Make It Tonight"
            case .planIt: return "Plan It"
            case .open: return "Open"
            }
        }
    }

    public struct Words: Equatable, Sendable {
        public let title: String
        public let body: String
    }

    public static func action(for category: ItemCategory, reason: Rediscovery.Reason, canPlan: Bool = true) -> Action {
        guard canPlan else { return .open }
        if reason == .tonight { return .makeItTonight }
        return category == .place || category == .trip ? .planIt : .open
    }

    /// "One-pan lemon orzo tonight?" and "25 minutes, serves 2". It never says how long something has been ignored.
    public static func words(for item: ParsedItem, savedAt: Date, note: String? = nil, collection: String? = nil, choice: Choice, calendar: Calendar = .current) -> Words {
        let glance = Glance(item), name = glance.name
        let facts = facts(of: item).joined(separator: ", ").capitalizingFirst
        let saved = "Saved \(SavedDate.phrase(savedAt, now: choice.date, calendar: calendar))"
        let collected = collection.map(TextTools.trimmed).flatMap { $0.isEmpty ? nil : "In \($0)" }
        if glance.isLinkOnly || isUnnamedPicture(title: item.title, text: item.rawText) {
            // "Instagram reel" and "Picture" say little, so the person's own words go first.
            let own = TextTools.lines(note ?? "").first.map { TextTools.truncated($0, limit: 70) }
            return Words(title: own ?? name, body: [own == nil ? nil : name, collected, saved].compactMap { $0 }.joined(separator: " · "))
        }
        if let question = question(for: item, choice: choice, calendar: calendar) {
            return Words(title: "\(name) \(question)", body: facts.isEmpty ? saved : facts)
        }
        let lead = collected ?? facts
        return Words(title: name, body: lead.isEmpty ? saved : "\(lead) · \(saved)")
    }

    private static func question(for item: ParsedItem, choice: Choice, calendar: Calendar) -> String? {
        switch choice.reason {
        case .tonight: return "tonight?"
        // On a Sunday most of it is over, and a week away doesn't fit in one.
        case .weekend where calendar.component(.weekday, from: choice.date) != 1 && (item.details.trip?.durationDays ?? 1) <= 3: return "this weekend?"
        default: return nil
        }
    }

    private static func facts(of item: ParsedItem) -> [String] {
        let details = item.details
        let all: [String?]
        switch item.category {
        case .recipe:
            let servings = details.recipe?.servings.map(Facts.servings)
            all = [details.recipe?.totalTime.map { Facts.time($0).spoken },
                   servings.map { $0.label.hasPrefix("serving") ? "serves \($0.value)" : $0.spoken }]
        case .place: all = [details.place?.kind, details.place?.city]
        case .product: all = [details.product?.price, details.product?.store]
        case .trip: all = Facts.found(in: item).map(\.spoken)
        case .idea: all = [item.author]
        }
        return all.compactMap { $0 }.map(TextTools.trimmed).filter { !$0.isEmpty }
    }
}
