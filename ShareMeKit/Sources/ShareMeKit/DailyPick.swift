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

    public struct Choice: Equatable, Sendable {
        public let id: UUID
        public let date: Date
        public let reason: Rediscovery.Reason
    }

    /// What was or will be offered, and when.
    public struct Offer: Codable, Equatable, Sendable {
        public let id: UUID
        public let date: Date

        public init(id: UUID, date: Date) {
            self.id = id
            self.date = date
        }
    }

    /// The coming days' picks, at most one a day.
    /// - Parameters:
    ///   - candidates: everything saved, since that says what this person is into.
    ///   - leavingOut: saves with nothing to show.
    ///   - minutes: when, counted from midnight.
    ///   - offered: earlier offers, as `kept` returns them.
    ///   - hasWeekly: Thursdays belong to the weekly reminder while that's on.
    public static func plan(from candidates: [Rediscovery.Candidate], leavingOut: Set<UUID> = [], at minutes: Int, offered: [Offer] = [],
                            hasWeekly: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> [Choice] {
        var choices: [Choice] = []
        var skipped = leavingOut.union(offered.map(\.id))
        let today = calendar.startOfDay(for: now)
        for offset in 0..<daysAhead {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), date > now else { continue }
            if hasWeekly, calendar.component(.weekday, from: day) == weeklyWeekday { continue }
            if offered.contains(where: { calendar.isDate($0.date, inSameDayAs: day) }) { continue }
            guard let choice = choose(from: candidates, leavingOut: skipped, turn: 0, now: date, calendar: calendar) else { continue }
            choices.append(choice)
            skipped.insert(choice.id)
        }
        return choices
    }

    /// Something else for right now, when the one offered wasn't it.
    public static func another(from candidates: [Rediscovery.Candidate], leavingOut: Set<UUID> = [], offered: [Offer],
                               now: Date = Date(), calendar: Calendar = .current) -> Choice? {
        let turn = offered.filter { calendar.isDate($0.date, inSameDayAs: now) }.count
        return choose(from: candidates, leavingOut: leavingOut.union(offered.map(\.id)), turn: turn, now: now, calendar: calendar)
    }

    /// Offers that still count: made already, and not too long ago. The rest is about to be chosen again.
    public static func kept(_ offers: [Offer], now: Date = Date(), calendar: Calendar = .current) -> [Offer] {
        // Whole days, so that something can come back at the same time of day.
        let oldest = calendar.date(byAdding: .day, value: 1 - restDays, to: calendar.startOfDay(for: now)) ?? now
        return offers.filter { $0.date <= now && $0.date >= oldest }
    }

    /// Thursday. 1 is Sunday.
    public static let weeklyWeekday = 5

    private static func choose(from candidates: [Rediscovery.Candidate], leavingOut: Set<UUID>, turn: Int, now: Date, calendar: Calendar) -> Choice? {
        // A plan has an alert of its own.
        let lastWeek = calendar.date(byAdding: .day, value: -8, to: now) ?? now
        let open = candidates.filter { !leavingOut.contains($0.id) && ($0.plannedFor ?? .distantPast) < lastWeek }.map { item in
            var item = item
            item.openedBefore = item.openedAt // what was looked at today isn't waiting to be brought back
            return item
        }
        let hasDinner = Rediscovery.hasDinner(in: candidates, on: now, calendar: calendar)
        var options: [(pick: Rediscovery.Pick, weight: Double)] = []
        for category in ItemCategory.allCases where !(category == .recipe && hasDinner) {
            let ofKind = open.filter { $0.category == category }
            guard let pick = Rediscovery.picks(from: ofKind, now: now, calendar: calendar, limit: 1).first else { continue }
            let count = candidates.filter { $0.category == category }.count
            options.append((pick, Double(count) * fit(of: category, for: pick.reason)))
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
    private static func fit(of category: ItemCategory, for reason: Rediscovery.Reason) -> Double {
        switch category {
        case .recipe: return reason == .tonight ? 1 : 0.25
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
    public static func words(for item: ParsedItem, savedAt: Date, collection: String? = nil, choice: Choice, calendar: Calendar = .current) -> Words {
        let name = Glance(item).name
        let facts = facts(of: item).joined(separator: ", ").capitalizingFirst
        let saved = "Saved \(SavedDate.phrase(savedAt, now: choice.date, calendar: calendar))"
        if let question = question(for: item, choice: choice, calendar: calendar) {
            return Words(title: "\(name) \(question)", body: facts.isEmpty ? saved : facts)
        }
        let lead = collection.map(TextTools.trimmed).flatMap { $0.isEmpty ? nil : "In \($0)" } ?? facts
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
