import XCTest
@testable import ShareMeKit

final class DailyPickTests: XCTestCase {
    private typealias Candidate = Rediscovery.Candidate

    private func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    /// 2026-12-21 is a Monday.
    private func date(_ day: Int, _ hour: Int = 9, _ minute: Int = 0, month: Int = 12, in calendar: Calendar? = nil) -> Date {
        let calendar = calendar ?? self.calendar()
        return calendar.date(from: DateComponents(calendar: calendar, year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func saves(_ category: ItemCategory, _ count: Int) -> [Candidate] {
        (0..<count).map { _ in Candidate(category: category, savedAt: date(1, month: 10)) }
    }

    private func plan(_ items: [Candidate], leavingOut: Set<UUID> = [], at minutes: Int = DailyPick.usualTime, offered: [DailyPick.Offer] = [],
                      hasWeekly: Bool = false, cooks: Bool = true, now: Date) -> [DailyPick.Choice] {
        DailyPick.plan(from: items, cooks: cooks, leavingOut: leavingOut, at: minutes, offered: offered, hasWeekly: hasWeekly, now: now, calendar: calendar())
    }

    private func offer(_ id: UUID, _ date: Date, isAnswer: Bool = false) -> DailyPick.Offer {
        DailyPick.Offer(id: id, date: date, isAnswer: isAnswer, calendar: calendar())
    }

    /// What someone who opens the app every morning is offered.
    private func offers(_ items: [Candidate], days: Int, at minutes: Int = DailyPick.usualTime, hasWeekly: Bool = false, cooks: Bool = true) -> [DailyPick.Choice] {
        var offered: [DailyPick.Offer] = [], all: [DailyPick.Choice] = []
        for day in 0..<days {
            let morning = calendar().date(byAdding: .day, value: day, to: date(2, 7, month: 11))!
            offered = DailyPick.kept(offered, now: morning, calendar: calendar())
            let choices = plan(items, at: minutes, offered: offered, hasWeekly: hasWeekly, cooks: cooks, now: morning)
            guard let today = choices.first, calendar().isDate(today.date, inSameDayAs: morning) else { continue }
            all.append(today)
            offered.append(offer(today.id, today.date))
        }
        return all
    }

    // MARK: Days

    func testThreeDaysAheadAndThenItStops() {
        let choices = plan(saves(.idea, 20), now: date(21))
        XCTAssertEqual(choices.map(\.date), [date(21, 16, 30), date(22, 16, 30), date(23, 16, 30)])
        XCTAssertEqual(Set(choices.map(\.id)).count, 3)
        // Too late for today, on the minute too.
        for late in [date(21, 16, 30), date(21, 22)] {
            XCTAssertEqual(plan(saves(.idea, 20), now: late).map(\.date), [date(22, 16, 30), date(23, 16, 30)])
        }
        XCTAssertEqual(plan(saves(.idea, 20), at: 0, now: date(21)).map(\.date), [date(22, 0), date(23, 0)])
        XCTAssertEqual(plan(saves(.idea, 20), at: 23 * 60 + 59, now: date(21)).first?.date, date(21, 23, 59))
    }

    func testChoosingAgainGivesTheSameAnswer() {
        let items = saves(.recipe, 5) + saves(.idea, 5) + saves(.place, 5)
        XCTAssertEqual(plan(items, now: date(21, 8)), plan(items.reversed(), now: date(21, 15)))
    }

    func testFewSavesMeanFewerAlerts() {
        XCTAssertEqual(plan([], now: date(21)), [])
        for category in ItemCategory.allCases {
            XCTAssertEqual(plan(saves(category, 1), now: date(21)).count, 1, "\(category)")
            XCTAssertEqual(plan(saves(category, 2), now: date(21)).count, 2, "\(category)")
        }
    }

    func testNothingRepeatsForTwoWeeks() {
        let one = saves(.idea, 1)
        XCTAssertEqual(offers(one, days: 30).map { calendar().component(.day, from: $0.date) }, [2, 16, 30])
        let ids = offers(saves(.idea, 40), days: 14).map(\.id)
        XCTAssertEqual(ids.count, 14)
        XCTAssertEqual(Set(ids).count, 14)
    }

    func testAnOfferCountsOnlyOnceItWasMade() {
        let made = offer(UUID(), date(21, 16, 30)), old = offer(UUID(), date(1)), coming = offer(UUID(), date(22, 16, 30))
        XCTAssertEqual(DailyPick.kept([old, made, coming], now: date(21, 17), calendar: calendar()).map(\.id), [made.id])
        // Moving the time to later the same day doesn't bring a second one.
        XCTAssertEqual(plan(saves(.idea, 9), at: 20 * 60, offered: [made], now: date(21, 17)).first?.date, date(22, 20))
    }

    func testThursdaysBelongToTheWeeklyReminder() {
        let items = saves(.idea, 20)
        XCTAssertEqual(plan(items, hasWeekly: true, now: date(23)).map(\.date), [date(23, 16, 30), date(25, 16, 30)])
        XCTAssertEqual(plan(items, hasWeekly: false, now: date(23)).count, 3)
        for choice in offers(items, days: 28, hasWeekly: true) { XCTAssertNotEqual(calendar().component(.weekday, from: choice.date), 5) }
    }

    func testOnlyOneOfThemCountsAsThatDays() {
        let items = saves(.idea, 20), thursday = date(24, 18, 10)
        // Turned off right after it came, with the pick still to come at eight.
        let choices = DailyPick.plan(from: items, at: 20 * 60, weeklyCameToday: true, now: thursday, calendar: calendar())
        XCTAssertEqual(choices.map(\.date), [date(25, 20), date(26, 20)])
        let pick = offer(UUID(), date(24, 16, 30)), answer = offer(UUID(), date(24, 9), isAnswer: true)
        XCTAssertTrue(DailyPick.cameToday([pick], now: thursday, calendar: calendar()))
        XCTAssertFalse(DailyPick.cameToday([pick], now: date(24, 12), calendar: calendar()))
        XCTAssertFalse(DailyPick.cameToday([pick], now: date(25, 12), calendar: calendar()))
        XCTAssertFalse(DailyPick.cameToday([answer], now: thursday, calendar: calendar()), "that was the person asking")
    }

    // MARK: Clocks

    func testMakesWayForACollectionsReminder() {
        let items = saves(.recipe, 10)
        func days(_ reminders: Date...) -> [Date] {
            DailyPick.plan(from: items, cooks: true, at: DailyPick.usualTime, reminders: reminders, now: date(23), calendar: calendar()).map(\.date)
        }
        XCTAssertEqual(days(), [date(23, 16, 30), date(24, 16, 30), date(25, 16, 30)])
        XCTAssertEqual(days(date(24, 18)), [date(23, 16, 30), date(25, 16, 30)])
        XCTAssertEqual(days(date(23, 8), date(24, 18)), [date(25, 16, 30)], "it came already")
    }

    func testTravelling() throws {
        let newYork = calendar("America/New_York"), tokyo = calendar("Asia/Tokyo"), items = saves(.idea, 2)
        func offers(_ choices: [DailyPick.Choice], _ calendar: Calendar) -> [DailyPick.Offer] {
            choices.map { .init(id: $0.id, date: $0.date, calendar: calendar) }
        }
        // East: tomorrow's comes at half past four in Tokyo, when that's still the middle of the night at home.
        let east = DailyPick.plan(from: items, at: DailyPick.usualTime, now: date(21, in: newYork), calendar: newYork)
        let landed = date(22, 16, 31, in: tokyo)
        let come = DailyPick.kept(offers(east, newYork), now: landed, calendar: tokyo)
        XCTAssertEqual(come.map(\.id), east.map(\.id))
        XCTAssertNil(DailyPick.another(from: items, offered: come, now: landed, calendar: tokyo))
        // West: one that hasn't come by the clock there hasn't come.
        let west = offers(DailyPick.plan(from: items, at: DailyPick.usualTime, now: date(21, 17, in: tokyo), calendar: tokyo), tokyo)
        let morning = date(22, 8, in: newYork)
        XCTAssertEqual(DailyPick.kept(west, now: morning, calendar: newYork), [])
        // But one that was already seen to have come still has, also after being stored.
        let seen = DailyPick.kept(west, now: date(22, 17, in: tokyo), calendar: tokyo)
        let stored = try JSONDecoder().decode([DailyPick.Offer].self, from: JSONEncoder().encode(seen))
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(DailyPick.kept(stored, now: morning, calendar: newYork), stored)
    }

    func testTheClockOnTheWallIsWhatCounts() {
        for zone in ["America/Los_Angeles", "Asia/Kolkata", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            let calendar = calendar(zone)
            let choices = DailyPick.plan(from: saves(.idea, 9), at: DailyPick.usualTime, now: date(21, in: calendar), calendar: calendar)
            XCTAssertEqual(choices.map(\.date), [21, 22, 23].map { date($0, 16, 30, in: calendar) }, zone)
        }
    }

    func testDaylightSaving() {
        let calendar = calendar("America/New_York")
        // The clocks change on March 8 and on November 1.
        for (day, month) in [(7, 3), (31, 10)] {
            let now = date(day, month: month, in: calendar)
            let items = (0..<9).map { _ in Candidate(category: .idea, savedAt: now.addingTimeInterval(-30 * 86_400)) }
            for minutes in [0, 90, DailyPick.usualTime] {
                let choices = DailyPick.plan(from: items, at: minutes, now: now, calendar: calendar)
                XCTAssertEqual(choices.count, minutes < 540 ? 2 : 3)
                for choice in choices {
                    XCTAssertEqual(calendar.component(.hour, from: choice.date) * 60 + calendar.component(.minute, from: choice.date), minutes)
                }
            }
            // Half past two doesn't exist on March 8, but the day still gets its pick, once.
            let night = DailyPick.plan(from: items, at: 150, now: now, calendar: calendar)
            XCTAssertEqual(night.map { calendar.component(.day, from: $0.date) }, month == 3 ? [8, 9] : [1, 2])
        }
    }

    // MARK: What this person saves

    func testSomeoneWithOneKindOfSaveOnlyHearsAboutThat() {
        for category in ItemCategory.allCases {
            let items = saves(category, 30)
            let choices = offers(items, days: 14)
            XCTAssertEqual(choices.count, 14, "\(category)")
            for choice in choices where category != .recipe {
                XCTAssertNotEqual(choice.reason, .tonight)
                XCTAssertNotEqual(DailyPick.action(for: category, reason: choice.reason), .makeItTonight)
                let words = DailyPick.words(for: sample(category), savedAt: date(1), choice: choice, calendar: calendar())
                XCTAssertFalse((words.title + words.body).lowercased().contains("tonight"), words.title)
                XCTAssertFalse((words.title + words.body).lowercased().contains("dinner"), words.title)
            }
        }
    }

    func testKindsComeUpAsOftenAsTheyAreSaved() {
        let items = saves(.recipe, 100) + saves(.idea, 200) + saves(.place, 100)
        let kinds = Dictionary(items.map { ($0.id, $0.category) }, uniquingKeysWith: { first, _ in first })
        let days = 140
        let choices = offers(items, days: days)
        func share(_ category: ItemCategory) -> Double { Double(choices.filter { kinds[$0.id] == category }.count) / Double(days) }
        XCTAssertEqual(choices.count, days)
        XCTAssertEqual(share(.recipe), 0.25, accuracy: 0.08)
        XCTAssertEqual(share(.idea), 0.5, accuracy: 0.08)
        XCTAssertEqual(share(.place), 0.25, accuracy: 0.08)
        // Rare is still possible: one trip among many recipes gets its turn.
        let trip = saves(.trip, 1)
        XCTAssertTrue(offers(saves(.recipe, 12) + trip, days: 60).contains { $0.id == trip[0].id })
    }

    func testForThoseWhoDoNotCookARecipeIsASaveLikeTheOthers() {
        let recipes = saves(.recipe, 40), ideas = saves(.idea, 40), ids = Set(recipes.map(\.id))
        let choices = offers(recipes + ideas, days: 140, cooks: false)
        XCTAssertFalse(choices.contains { $0.reason == .tonight })
        XCTAssertEqual(Double(choices.filter { ids.contains($0.id) }.count) / 140, 0.5, accuracy: 0.08)
        for choice in choices.prefix(5) { XCTAssertEqual(DailyPick.action(for: .recipe, reason: choice.reason), .open) }
    }

    func testTheMomentDecidesTheKind() {
        let items = saves(.recipe, 40) + saves(.place, 40) + saves(.product, 40)
        let kinds = Dictionary(items.map { ($0.id, $0.category) }, uniquingKeysWith: { first, _ in first })
        func count(_ choices: [DailyPick.Choice], _ category: ItemCategory) -> Int { choices.filter { kinds[$0.id] == category }.count }
        let afternoons = offers(items, days: 84), mornings = offers(items, days: 84, at: 9 * 60)
        XCTAssertGreaterThan(Double(count(afternoons, .recipe)), 1.5 * Double(count(mornings, .recipe)))
        XCTAssertFalse(mornings.contains { $0.reason == .tonight }, "no talk of dinner at nine in the morning")
        let places = afternoons.filter { kinds[$0.id] == .place }
        XCTAssertGreaterThan(places.filter { $0.reason == .weekend }.count, places.count * 2 / 3)
    }

    // MARK: What must not come up

    func testLeavesOutWhatIsSettled() {
        let cooked = Candidate(category: .recipe, savedAt: date(1), isDone: true)
        let planned = Candidate(category: .place, savedAt: date(1), plannedFor: date(26, 10))
        let missed = Candidate(category: .place, savedAt: date(1), plannedFor: date(20, 10))
        let resting = Candidate(category: .idea, savedAt: date(1), restingUntil: date(30))
        let looked = Candidate(category: .product, savedAt: date(1), openedAt: date(21, 8))
        let bare = Candidate(category: .idea, savedAt: date(1))
        XCTAssertEqual(plan([cooked, planned, missed, resting, looked, bare], leavingOut: [bare.id], now: date(21)), [])
    }

    func testAPlannedDinnerLeavesTheEveningToOtherThings() {
        let dinner = Candidate(category: .recipe, savedAt: date(1), plannedFor: date(22, 18))
        let recipes = saves(.recipe, 9)
        XCTAssertEqual(plan(recipes + [dinner], now: date(21)).map(\.date), [date(21, 16, 30), date(23, 16, 30)])
        let ideas = saves(.idea, 1)
        XCTAssertEqual(plan(recipes + ideas + [dinner], now: date(21)).first { $0.date == date(22, 16, 30) }?.id, ideas[0].id)
        XCTAssertFalse(plan(recipes + [dinner], at: 9 * 60, now: date(21, 7)).contains { $0.date == date(22) }, "not in the morning either")
    }

    func testALinkNeedsAPictureOrANote() {
        var link = ParsedItem(category: .idea, title: "Reel from Instagram", platform: .instagram, sourceURL: URL(string: "https://www.instagram.com/reel/C4x/"))
        XCTAssertFalse(DailyPick.isRecognizable(isLinkOnly: true, hasPicture: link.imageURL != nil, note: nil))
        XCTAssertFalse(DailyPick.isRecognizable(isLinkOnly: true, hasPicture: link.imageURL != nil, note: " \n"))
        XCTAssertTrue(DailyPick.isRecognizable(isLinkOnly: true, hasPicture: link.imageURL != nil, note: "Nails for the wedding"))
        let choice = DailyPick.Choice(id: UUID(), date: date(25, 16, 30), reason: .weekend)
        func words(_ note: String?, _ collection: String? = nil) -> DailyPick.Words {
            DailyPick.words(for: link, savedAt: date(3), note: note, collection: collection, choice: choice, calendar: calendar())
        }
        XCTAssertEqual(words("Nails for the wedding\nask Mia"), .init(title: "Nails for the wedding", body: "Instagram reel · Saved Dec 3"))
        link.imageURL = URL(string: "https://example.com/1.jpg")
        XCTAssertTrue(DailyPick.isRecognizable(isLinkOnly: true, hasPicture: link.imageURL != nil, note: nil))
        XCTAssertEqual(words(nil, "K-pop"), .init(title: "Instagram reel", body: "In K-pop · Saved Dec 3"))
        link.category = .place
        XCTAssertEqual(words(nil).title, "Instagram reel", "not a question about the weekend")
        XCTAssertTrue(DailyPick.isRecognizable(isLinkOnly: false, hasPicture: false, note: nil))
    }

    func testAPictureWithoutWordsIsCalledByItsNote() {
        let picture = ParsedItem(category: .place, title: InboxEntry.pictureTitle, platform: .text)
        XCTAssertTrue(DailyPick.isUnnamedPicture(title: picture.title, text: picture.rawText))
        XCTAssertFalse(DailyPick.isUnnamedPicture(title: "Milky nails", text: ""))
        XCTAssertFalse(DailyPick.isUnnamedPicture(title: picture.title, text: "Almond, milky pink"))
        let choice = DailyPick.Choice(id: UUID(), date: date(25, 16, 30), reason: .weekend)
        func words(_ note: String?) -> DailyPick.Words {
            DailyPick.words(for: picture, savedAt: date(3), note: note, choice: choice, calendar: calendar())
        }
        XCTAssertEqual(words("Nails for the wedding"), .init(title: "Nails for the wedding", body: "Picture · Saved Dec 3"))
        XCTAssertEqual(words(nil), .init(title: "Picture", body: "Saved Dec 3"), "not a question about the weekend")
    }

    func testCountsWhatCouldComeUp() {
        let items = saves(.idea, 3) + [Candidate(category: .idea, savedAt: date(21)), Candidate(category: .idea, savedAt: date(1), isDone: true),
                                       Candidate(category: .trip, savedAt: date(1), plannedFor: date(26))]
        XCTAssertEqual(DailyPick.count(in: items, leavingOut: [items[0].id], now: date(21), calendar: calendar()), 3)
    }

    // MARK: Something Else

    func testSomethingElseIsAlwaysElse() {
        let items = saves(.recipe, 3) + saves(.place, 2) + saves(.idea, 2)
        var offered: [DailyPick.Offer] = []
        let now = date(21, 16, 40)
        while let next = DailyPick.another(from: items, cooks: true, offered: offered, now: now, calendar: calendar()) {
            XCTAssertFalse(offered.contains { $0.id == next.id })
            offered.append(offer(next.id, now))
        }
        XCTAssertEqual(offered.count, 7, "all of them, and then it says so")
        XCTAssertGreaterThan(Set(offered.prefix(4).map { offer in items.first { $0.id == offer.id }?.category }).count, 1, "not one kind after the other")
        // That was today's, so the next is tomorrow.
        XCTAssertEqual(plan(items + saves(.idea, 9), at: 18 * 60, offered: offered, now: now).first?.date, date(22, 18))
        // Late at night dinner is over.
        XCTAssertNotEqual(DailyPick.another(from: saves(.recipe, 3), cooks: true, offered: [], now: date(21, 22), calendar: calendar())?.reason, .tonight)
    }

    // MARK: Words

    private func sample(_ category: ItemCategory) -> ParsedItem {
        switch category {
        case .recipe: return ParsedItem(category: .recipe, title: "One-pan lemon orzo", platform: .web, details: ItemDetails(
            recipe: RecipeDetails(servings: "2 servings", totalTime: "25 min", ingredients: ["1 cup orzo", "1 lemon"], steps: ["Boil."])))
        case .place: return ParsedItem(category: .place, title: "Lucali", platform: .instagram, details: ItemDetails(
            place: PlaceDetails(name: "Lucali", city: "Brooklyn", kind: "Pizza")))
        case .product: return ParsedItem(category: .product, title: "Linen duvet cover", platform: .web, details: ItemDetails(product: ProductDetails(price: "$48")))
        case .trip: return ParsedItem(category: .trip, title: "Big Sur road trip", platform: .web, details: ItemDetails(
            trip: TripDetails(stops: ["Carmel", "Big Sur"], durationDays: 2)))
        case .idea: return ParsedItem(category: .idea, title: "Chrome French tips", author: "@nailsbyana", platform: .instagram)
        }
    }

    private func words(_ category: ItemCategory, _ reason: Rediscovery.Reason, _ day: Int = 25, collection: String? = nil, days: Int? = nil) -> [String] {
        var item = sample(category)
        if let days { item.details.trip?.durationDays = days }
        let choice = DailyPick.Choice(id: UUID(), date: date(day, 16, 30), reason: reason)
        let words = DailyPick.words(for: item, savedAt: date(3), collection: collection, choice: choice, calendar: calendar())
        return [words.title, words.body]
    }

    func testWords() {
        XCTAssertEqual(words(.recipe, .tonight), ["One-pan lemon orzo tonight?", "25 minutes, serves 2"])
        XCTAssertEqual(words(.recipe, .neverOpened), ["One-pan lemon orzo", "25 minutes, serves 2 · Saved Dec 3"])
        XCTAssertEqual(words(.place, .weekend), ["Lucali this weekend?", "Pizza, Brooklyn"])
        XCTAssertEqual(words(.place, .weekend, 27), ["Lucali", "Pizza, Brooklyn · Saved Dec 3"], "Sunday")
        XCTAssertEqual(words(.trip, .weekend), ["Big Sur road trip this weekend?", "2 days, 2 stops"])
        XCTAssertEqual(words(.trip, .weekend, days: 9), ["Big Sur road trip", "9 days, 2 stops · Saved Dec 3"])
        XCTAssertEqual(words(.product, .worthAnotherLook), ["Linen duvet cover", "$48 · Saved Dec 3"])
        XCTAssertEqual(words(.idea, .neverOpened), ["Chrome French tips", "@nailsbyana · Saved Dec 3"])
        XCTAssertEqual(words(.idea, .neverOpened, collection: "K-pop"), ["Chrome French tips", "In K-pop · Saved Dec 3"])
    }

    func testTheActionFitsTheItem() {
        XCTAssertEqual(DailyPick.action(for: .recipe, reason: .tonight), .makeItTonight)
        XCTAssertEqual(DailyPick.action(for: .recipe, reason: .neverOpened), .open)
        XCTAssertEqual(DailyPick.action(for: .place, reason: .weekend), .planIt)
        XCTAssertEqual(DailyPick.action(for: .trip, reason: .worthAnotherLook), .planIt)
        XCTAssertEqual(DailyPick.action(for: .product, reason: .neverOpened), .open)
        XCTAssertEqual(DailyPick.action(for: .idea, reason: .neverOpened), .open)
        for category in ItemCategory.allCases { XCTAssertEqual(DailyPick.action(for: category, reason: .tonight, canPlan: false), .open) }
    }
}
