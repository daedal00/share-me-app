import Foundation

/// Decides which saves to bring back, and why. Saving is easy and returning isn't, so the library
/// opens with a few things that suit the moment instead of waiting to be searched.
public enum Rediscovery {
    /// What's needed to choose, without the item itself.
    public struct Candidate: Sendable {
        public var id: UUID
        public var category: ItemCategory
        public var savedAt: Date
        public var openedAt: Date?
        /// The last time it was opened on a day before `openedAt`.
        public var openedBefore: Date?
        public var plannedFor: Date?
        /// Set by "Not Now".
        public var restingUntil: Date?
        public var isDone: Bool
        public var isFavorite: Bool
        public var hasPicture: Bool
        /// Nothing says what it is.
        public var isUnnamed: Bool
        /// Only matters for recipes.
        public var dinnerFit: DinnerFit

        public init(id: UUID = UUID(), category: ItemCategory, savedAt: Date, openedAt: Date? = nil, openedBefore: Date? = nil,
                    plannedFor: Date? = nil, restingUntil: Date? = nil, isDone: Bool = false, isFavorite: Bool = false,
                    hasPicture: Bool = false, isUnnamed: Bool = false, dinnerFit: DinnerFit = .good) {
            self.id = id
            self.category = category
            self.savedAt = savedAt
            self.openedAt = openedAt
            self.openedBefore = openedBefore
            self.plannedFor = plannedFor
            self.restingUntil = restingUntil
            self.isDone = isDone
            self.isFavorite = isFavorite
            self.hasPicture = hasPicture
            self.isUnnamed = isUnnamed
            self.dinnerFit = dinnerFit
        }

        /// Opening something doesn't change today's picks, so what was known before today is kept.
        public mutating func open(at now: Date, calendar: Calendar = .current) {
            if let last = openedAt, !calendar.isDate(last, inSameDayAs: now) { openedBefore = last }
            openedAt = now
        }
    }

    public enum Reason: Equatable, Sendable {
        case tonightsDinner
        case plannedToday
        case plannedEarlier
        case tonight
        case weekend
        case neverOpened
        case worthAnotherLook

        public var label: String {
            switch self {
            case .tonightsDinner: return "Tonight’s dinner"
            case .plannedToday: return "Planned for today"
            case .plannedEarlier: return "You planned this"
            case .tonight: return "Good for tonight"
            case .weekend: return "For the weekend"
            case .neverOpened: return "Not opened yet"
            case .worthAnotherLook: return "Worth another look"
            }
        }
    }

    public struct Pick: Equatable, Sendable {
        public let id: UUID
        public let reason: Reason
    }

    /// Plans that are due, then dinner while there's one to decide, then what fits the week, then what's been forgotten.
    /// The choice holds still for the day, so the row doesn't reshuffle every time the app opens.
    ///
    /// `cooks` is for people who said they save recipes. For everyone else dinner is never the question, and a recipe
    /// is a save like the others.
    ///
    /// Something without a name is never first if anything else can be. If nothing can, `leads` says so.
    public static func picks(from candidates: [Candidate], cooks: Bool = false, now: Date = Date(), calendar: Calendar = .current, limit: Int = 5) -> [Pick] {
        let today = calendar.startOfDay(for: now)
        // Whole days, so nothing comes or goes partway through one.
        let days = WholeDays(to: today, calendar: calendar)
        func daysSince(_ date: Date) -> Int { days.since(date) }
        let shuffle = DailyShuffle(day: today)
        let asksAboutDinner = cooks && isDinnerTime(now, calendar: calendar) && savesRecipes(candidates)
            && !hasDinner(in: candidates, on: now, calendar: calendar)
        var planned: [(pick: Pick, date: Date)] = []
        var dinners: [Scored] = [], newDinners: [Scored] = [], others: [Scored] = []

        for item in candidates where !item.isDone {
            if let date = item.plannedFor {
                let days = daysSince(date)
                if days < 0 { continue } // it has its moment already
                if days <= 7 {
                    let reason: Reason = isTonightsDinner(item, now: now, calendar: calendar) ? .tonightsDinner
                        : days == 0 ? .plannedToday : .plannedEarlier
                    planned.append((Pick(id: item.id, reason: reason), date))
                    continue
                }
            }
            if let rest = item.restingUntil, rest > now { continue }
            // Something opened today is judged as it was this morning, so looking at a pick doesn't lose it.
            let opened = item.openedAt.flatMap { $0 >= today ? item.openedBefore : $0 }
            let isDinner = asksAboutDinner && item.category == .recipe && item.dinnerFit == .good
            let isNew = daysSince(item.savedAt) < 2
            guard isNew ? isDinner : (opened.map { daysSince($0) >= 5 } ?? true) else { continue }

            let moment: Reason? = isDinner ? .tonight : weekendReason(for: item.category, now: now, calendar: calendar)
            var score = min(Double(daysSince(opened ?? item.savedAt)) / 30, 2) + shuffle.place(of: item.id)
            if moment != nil { score += 3 }
            if opened == nil { score += 1 }
            if item.isFavorite { score += 1 }
            // The first pick is shown large, and a picture says more there than words.
            if item.hasPicture { score += 0.75 }
            let reason = moment ?? (item.openedAt == nil ? .neverOpened : .worthAnotherLook)
            // One that has a name comes first.
            if item.isUnnamed { score -= 10 }
            let entry = Scored(pick: Pick(id: item.id, reason: reason), category: item.category, score: score)
            if !isDinner { others.append(entry) } else if isNew { newDinners.append(entry) } else { dinners.append(entry) }
        }

        // Of two plans for today, dinner is the one to show in the evening.
        var result = planned
            .sorted { ($0.pick.reason == .tonightsDinner ? 1 : 0, $0.date) > ($1.pick.reason == .tonightsDinner ? 1 : 0, $1.date) }
            .prefix(limit).map(\.pick)
        // Three dinners to choose from, with recent saves only filling in, and room left for something else.
        let choices = (best(dinners) + best(newDinners)).prefix(min(3, max(limit - 1, 1)))
        var perCategory: [ItemCategory: Int] = [.recipe: choices.count]
        result += choices.prefix(limit - result.count).map(\.pick)
        for entry in best(others) where result.count < limit {
            guard perCategory[entry.category, default: 0] < 2 else { continue }
            perCategory[entry.category, default: 0] += 1
            result.append(entry.pick)
        }
        let unnamed = Set(candidates.filter(\.isUnnamed).map(\.id))
        if let first = result.first, unnamed.contains(first.id), let named = result.firstIndex(where: { !unnamed.contains($0.id) }) {
            result.insert(result.remove(at: named), at: 0)
        }
        return result
    }

    /// How many of the picks go at the top of Home: every dinner to choose from, or one of anything else. None if nobody
    /// could tell what it is.
    public static func leads(_ picks: [Pick], isUnnamed: (UUID) -> Bool) -> Int {
        let named = picks.prefix { !isUnnamed($0.id) }
        let dinners = named.prefix { $0.reason == .tonight }.count
        return dinners > 0 ? dinners : min(named.count, 1)
    }

    /// For a notification, which is about things that are waiting: not what was only just saved or opened.
    public static func reminderPicks(from candidates: [Candidate], cooks: Bool = false, now: Date, calendar: Calendar = .current) -> [Pick] {
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: now) ?? now
        let waiting = candidates.filter { $0.plannedFor != nil || $0.savedAt <= twoDaysAgo }.map { item in
            var item = item
            item.openedBefore = item.openedAt
            return item
        }
        return picks(from: waiting, cooks: cooks, now: now, calendar: calendar, limit: 3)
    }

    /// Says whether there's still a dinner to decide.
    public static func headline(for picks: [Pick]) -> String {
        switch picks.first?.reason {
        case .tonight: return "Dinner tonight"
        case .tonightsDinner: return "Tonight"
        default: return "Today’s picks"
        }
    }

    /// Saved at least a week ago and never opened since, oldest first.
    public static func forgotten(in candidates: [Candidate], now: Date = Date()) -> [UUID] {
        candidates
            .filter { !$0.isDone && $0.openedAt == nil && $0.plannedFor == nil && now.timeIntervalSince($0.savedAt) >= 7 * 86_400 }
            .filter { ($0.restingUntil ?? .distantPast) <= now }
            .sorted { $0.savedAt < $1.savedAt }
            .map(\.id)
    }

    /// Short enough to finish in one sitting.
    public static let sitting = 12

    /// "Catch up on 12", however many hundreds are waiting.
    public static func catchUpTitle(waiting: Int) -> String { "Catch up on \(min(waiting, sitting))" }

    /// What to go through: first what a notification named, then what's been forgotten.
    public static func catchUp(in candidates: [Candidate], startingWith named: [UUID] = [], now: Date = Date(), limit: Int) -> [UUID] {
        let open = Set(candidates.filter { !$0.isDone }.map(\.id))
        let first = named.filter(open.contains)
        return Array((first + forgotten(in: candidates, now: now).filter { !first.contains($0) }).prefix(limit))
    }

    /// From 2 until 9 pm.
    static func isDinnerTime(_ now: Date, calendar: Calendar) -> Bool {
        (14..<dinnerEnds).contains(calendar.component(.hour, from: now))
    }

    fileprivate static let dinnerEnds = 21

    /// One recipe among many nails and outfits is a save like the others, not a question for every evening.
    private static func savesRecipes(_ candidates: [Candidate]) -> Bool {
        let open = candidates.filter { !$0.isDone }
        return open.filter { $0.category == .recipe }.count * 5 >= open.count
    }

    static func hasDinner(in candidates: [Candidate], on day: Date, calendar: Calendar) -> Bool {
        candidates.contains { isTonightsDinner($0, now: day, calendar: calendar) }
    }

    /// A recipe planned for this evening. Baking cookies tonight still leaves dinner to decide.
    private static func isTonightsDinner(_ item: Candidate, now: Date, calendar: Calendar) -> Bool {
        guard item.category == .recipe, !item.isDone, let date = item.plannedFor, item.dinnerFit != .treat else { return false }
        return calendar.isDate(date, inSameDayAs: now) && calendar.component(.hour, from: date) >= 16
    }

    private static func weekendReason(for category: ItemCategory, now: Date, calendar: Calendar) -> Reason? {
        guard category == .place || category == .trip else { return nil }
        let weekday = calendar.component(.weekday, from: now) // 1 is Sunday
        let isNear = weekday == 7 || weekday == 1 || weekday == 6 || (weekday == 5 && calendar.component(.hour, from: now) >= 17)
        return isNear ? .weekend : nil
    }

    private struct Scored {
        let pick: Pick
        let category: ItemCategory
        let score: Double
    }

    private static func best(_ entries: [Scored]) -> [Scored] {
        entries.sorted { $0.score == $1.score ? $0.pick.id.uuidString > $1.pick.id.uuidString : $0.score > $1.score }
    }

    /// How many days ago something was, up to two months: longer makes no difference here. Asking the calendar about every
    /// save would take long in a large library.
    struct WholeDays {
        static let most = 61
        private let today: Date, tomorrow: Date, calendar: Calendar
        /// Today's, yesterday's and so on.
        private let mornings: [Date]

        init(to today: Date, calendar: Calendar) {
            (self.today, self.calendar) = (today, calendar)
            tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            mornings = (0..<Self.most).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { calendar.startOfDay(for: $0) }
        }

        func since(_ date: Date) -> Int {
            if date >= tomorrow { return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0 }
            var low = 0, high = mornings.count
            while low < high {
                let middle = (low + high) / 2
                if mornings[middle] <= date { high = middle } else { low = middle + 1 }
            }
            return low
        }
    }

    struct DailyShuffle {
        private let day: [UInt8]
        init(day: Date) { self.day = Array("\(Int(day.timeIntervalSince1970))".utf8) }

        /// 0 to 1, the same all day for the same item. `hashValue` differs on every launch, so it can't be used here.
        func place(of id: UUID) -> Double {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            func add(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            // The id as it's written, without making a string of it for every save.
            withUnsafeBytes(of: id.uuid) { bytes in
                for (index, byte) in bytes.enumerated() {
                    if [4, 6, 8, 10].contains(index) { add(UInt8(ascii: "-")) }
                    for half in [byte >> 4, byte & 15] { add(half < 10 ? 48 + half : 55 + half) }
                }
            }
            day.forEach(add)
            return Double(hash >> 40) / Double(1 << 24)
        }
    }
}

/// Quick answers to "when?". Choosing a time makes people far likelier to follow through than wanting to.
public enum PlanOption: CaseIterable, Sendable {
    case tonight, tomorrow, weekend

    public func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch self {
        case .tonight:
            // Said before it's chosen, because the other options do send one.
            return date(now: now, calendar: calendar) == now ? "Tonight, No Alert" : "Tonight"
        case .tomorrow: return "Tomorrow Evening"
        case .weekend: return calendar.isDateInWeekend(now) ? "Next Weekend" : "This Weekend"
        }
    }

    /// Nil when it's too late in the day to be useful. From 5:30 until 9 pm tonight means now: still a plan for today,
    /// but with nothing left to announce.
    public func date(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .tonight:
            guard let six = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) else { return nil }
            if six.timeIntervalSince(now) > 1800 { return six }
            return calendar.component(.hour, from: now) < Rediscovery.dinnerEnds ? now : nil
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: now).flatMap { calendar.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }
        case .weekend:
            let start = calendar.isDateInWeekend(now) ? calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now : now
            return calendar.nextDate(after: start, matching: DateComponents(hour: 10, minute: 0, weekday: 7), matchingPolicy: .nextTime)
        }
    }

    /// For a plan whose time has come today. Nil while an alert may still be on its way.
    public static func noAlertNote(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard date <= now, calendar.isDate(date, inSameDayAs: now) else { return nil }
        return "There’s no alert to come. It’s at the top of your library today."
    }
}
