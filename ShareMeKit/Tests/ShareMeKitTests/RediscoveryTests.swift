import XCTest
@testable import ShareMeKit

final class RediscoveryTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2026-12-22 is a Tuesday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func picks(_ items: [Rediscovery.Candidate], _ now: Date, limit: Int = 5, cooks: Bool = true) -> [Rediscovery.Pick] {
        Rediscovery.picks(from: items, cooks: cooks, now: now, calendar: calendar, limit: limit)
    }

    // MARK: Quick ways to the same answer

    /// Through both changes of the clock.
    func testDaysAreCountedLikeTheCalendarDoes() {
        var calendar = calendar
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        for month in [1, 4, 11, 12] {
            let now = calendar.date(from: DateComponents(year: 2026, month: month, day: 5, hour: 15))!, today = calendar.startOfDay(for: now)
            let days = Rediscovery.WholeDays(to: today, calendar: calendar)
            for hours in stride(from: -70, through: 24 * 90, by: 1) {
                for seconds in [0.0, 1799] {
                    let date = now.addingTimeInterval(Double(-hours) * 3600 + seconds)
                    let expected = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day!
                    XCTAssertEqual(days.since(date), min(expected, Rediscovery.WholeDays.most), "\(date)")
                }
            }
        }
    }

    func testTheShuffleGoesByTheIDAsItIsWritten() {
        let day = date(22, 0)
        for _ in 0..<50 {
            let id = UUID()
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in "\(id.uuidString)\(Int(day.timeIntervalSince1970))".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
            XCTAssertEqual(Rediscovery.DailyShuffle(day: day).place(of: id), Double(hash >> 40) / Double(1 << 24))
        }
    }

    func testSectionsAreThoseOfEachDate() {
        var calendar = calendar
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // Early in a month, so the last seven days began in the one before.
        for day in [1, 3, 8, 22] {
            let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 1))!
            let dates = stride(from: -30, through: 24 * 120, by: 1).map { now.addingTimeInterval(Double(-$0) * 3600) }
            for dates in [dates, dates.shuffled()] {
                let groups = DateSection.group(dates, now: now, calendar: calendar) { $0 }
                XCTAssertEqual(groups.flatMap(\.items), dates)
                for group in groups { for date in group.items { XCTAssertEqual(group.section, DateSection.of(date, now: now, calendar: calendar), "\(date)") } }
                for (one, next) in zip(groups, groups.dropFirst()) { XCTAssertNotEqual(one.section, next.section) }
            }
        }
    }

    // MARK: Picks

    func testPlansComeFirstAndFuturePlansWait() {
        let recipe = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9))
        let today = Rediscovery.Candidate(category: .idea, savedAt: date(21, 9), plannedFor: date(22, 20))
        let missed = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), plannedFor: date(20, 20))
        let later = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), plannedFor: date(24, 18))
        let result = picks([recipe, missed, later, today], date(22, 17))
        XCTAssertEqual(result.map(\.id), [today.id, missed.id, recipe.id])
        XCTAssertEqual(result.map(\.reason), [.plannedToday, .plannedEarlier, .tonight])
    }

    func testTheMomentDecides() {
        let recipe = Rediscovery.Candidate(category: .recipe, savedAt: date(10, 9))
        let place = Rediscovery.Candidate(category: .place, savedAt: date(10, 9))
        XCTAssertEqual(picks([place, recipe], date(22, 17)).first?.reason, .tonight)
        let saturdayMorning = picks([recipe, place], date(26, 9))
        XCTAssertEqual(saturdayMorning.first, .init(id: place.id, reason: .weekend))
        XCTAssertEqual(saturdayMorning.last?.reason, .neverOpened)
    }

    func testDinnerIsAskedAboutWithAPictureFirst() {
        let plain = Rediscovery.Candidate(category: .recipe, savedAt: date(10, 9))
        let pictured = Rediscovery.Candidate(category: .recipe, savedAt: date(10, 9), hasPicture: true)
        // The daily shuffle can outweigh a picture now and then, but not often.
        let pictureFirst = (1...20).filter { day in
            let now = calendar.date(byAdding: .day, value: day, to: date(12, 17))!
            return picks([plain, pictured], now).first?.id == pictured.id
        }
        XCTAssertGreaterThan(pictureFirst.count, 14)
        XCTAssertEqual(Rediscovery.headline(for: picks([plain], date(22, 17))), "Dinner tonight")
        XCTAssertEqual(Rediscovery.headline(for: picks([plain], date(22, 9))), "Today’s picks")
        XCTAssertEqual(Rediscovery.headline(for: []), "Today’s picks")
    }

    func testLeavesOutWhatDoesNotNeedBringingBack() {
        let now = date(22, 17)
        let items: [Rediscovery.Candidate] = [
            .init(category: .recipe, savedAt: date(1, 9), isDone: true),
            // A recipe this new can fill in for a dinner, but nothing else can.
            .init(category: .idea, savedAt: date(21, 20)),
            .init(category: .recipe, savedAt: date(21, 20), dinnerFit: .treat),
            .init(category: .recipe, savedAt: date(1, 9), openedAt: date(20, 9)),
            // Opened again today: still what it was this morning.
            .init(category: .recipe, savedAt: date(1, 9), openedAt: date(22, 9), openedBefore: date(20, 9)),
            .init(category: .recipe, savedAt: date(1, 9), restingUntil: date(30, 9)),
            .init(category: .recipe, savedAt: date(1, 9), plannedFor: date(23, 18)),
        ]
        XCTAssertEqual(picks(items, now), [])
    }

    func testSteadyWithinADayVariedAndLimited() {
        let items = (0..<40).map { Rediscovery.Candidate(category: $0 < 30 ? .recipe : .idea, savedAt: date(1, 9)) }
        let morning = picks(items, date(22, 15))
        XCTAssertEqual(morning, picks(items.reversed(), date(22, 19)))
        XCTAssertNotEqual(morning, picks(items, date(23, 15)))
        XCTAssertEqual(morning.filter { $0.reason == .tonight }.count, 3, "three dinners to choose from")
        XCTAssertEqual(morning.count, 5)
        XCTAssertEqual(picks(items, date(22, 10)).count, 4, "two of a kind at most")
        XCTAssertEqual(picks(items, date(22, 15), limit: 3).count, 3)
    }

    // MARK: Dinner

    func testDinnerIsNotAskedAboutUnlessTheyChoseRecipes() {
        let now = date(22, 17)
        let recipes = (0..<4).map { _ in Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9)) }
        let result = Rediscovery.picks(from: recipes, now: now, calendar: calendar)
        XCTAssertEqual(Rediscovery.headline(for: result), "Today’s picks")
        XCTAssertEqual(result.map(\.reason), [.neverOpened, .neverOpened], "two of a kind at most, like anything else")
        XCTAssertEqual(picks([.init(category: .recipe, savedAt: date(22, 9))], now, cooks: false), [], "too new, like anything else")
        // A dinner they planned themselves still has its evening.
        let planned = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), plannedFor: date(22, 18))
        XCTAssertEqual(picks(recipes + [planned], now, cooks: false).first, .init(id: planned.id, reason: .tonightsDinner))
    }

    func testARecipeIsNotFirstForBeingARecipe() {
        // The same in every way but what they are. Over many evenings, neither may be favored.
        let days = 300, recipe = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9)), idea = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9))
        func recipeFirst(cooks: Bool) -> Int {
            (1...days).filter { day in
                let evening = calendar.date(byAdding: .day, value: day, to: date(12, 17))!
                return picks([recipe, idea], evening, cooks: cooks).first?.id == recipe.id
            }.count
        }
        XCTAssertEqual(recipeFirst(cooks: true), days)
        XCTAssertEqual(Double(recipeFirst(cooks: false)) / Double(days), 0.5, accuracy: 0.15)
        // What does count is the same for all: here a picture and a star.
        let nails = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), isFavorite: true, hasPicture: true)
        XCTAssertEqual(picks([recipe, nails], date(22, 17), cooks: false).first?.id, nails.id)
    }

    func testDinnerIsOnlyAskedAboutWhenRecipesAreAFairPart() {
        let now = date(22, 17), recipe = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), isFavorite: true, hasPicture: true)
        let ideas = (0..<12).map { _ in Rediscovery.Candidate(category: .idea, savedAt: date(1, 9)) }
        XCTAssertEqual(Rediscovery.headline(for: picks([recipe] + ideas.prefix(4), now)), "Dinner tonight")
        let few = picks([recipe] + ideas, now)
        XCTAssertEqual(Rediscovery.headline(for: few), "Today’s picks")
        XCTAssertEqual(few.first { $0.id == recipe.id }?.reason, .neverOpened, "still a save like the others")
        var planned = recipe
        planned.plannedFor = date(22, 18)
        XCTAssertEqual(picks([planned] + ideas, now).first?.reason, .tonightsDinner)
    }

    func testDinnerIsAskedAboutFromTwoUntilNine() {
        let recipe = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9))
        for time in [date(22, 14), date(22, 17, 29), date(22, 17, 31), date(22, 20, 45), date(22, 20, 59, 59)] {
            XCTAssertEqual(picks([recipe], time), [.init(id: recipe.id, reason: .tonight)], "\(time)")
        }
        for time in [date(22, 0), date(22, 13, 59), date(22, 21), date(22, 23, 59)] {
            XCTAssertEqual(picks([recipe], time), [.init(id: recipe.id, reason: .neverOpened)], "\(time)")
        }
    }

    func testTonightLastsTheEveningWithoutPromisingAnAlert() {
        func tonight(_ now: Date) -> Date? { PlanOption.tonight.date(now: now, calendar: calendar) }
        func title(_ now: Date) -> String { PlanOption.tonight.title(now: now, calendar: calendar) }
        func note(_ now: Date) -> String? { PlanOption.noAlertNote(for: tonight(now)!, now: now, calendar: calendar) }
        XCTAssertEqual(tonight(date(22, 17, 29)), date(22, 18))
        XCTAssertEqual(title(date(22, 17, 29)), "Tonight")
        XCTAssertNil(note(date(22, 17, 29)))
        // Planned for the moment it's chosen: today, and never in the future, so there's nothing to schedule.
        for now in [date(22, 17, 30), date(22, 17, 31), date(22, 18), date(22, 20, 45), date(22, 20, 59, 59)] {
            XCTAssertEqual(tonight(now), now)
            XCTAssertEqual(title(now), "Tonight, No Alert")
            XCTAssertNotNil(note(now))
        }
        XCTAssertNil(tonight(date(22, 21)))
        XCTAssertNil(tonight(date(22, 23, 59)))
        XCTAssertEqual(tonight(date(23, 0)), date(23, 18))
        XCTAssertEqual(title(date(23, 0)), "Tonight")
        XCTAssertNil(PlanOption.noAlertNote(for: date(22, 20), now: date(23, 0), calendar: calendar), "yesterday's plan isn't at the top for today")
    }

    func testOpeningAPickChangesNothingUntilTomorrow() {
        var items: [Rediscovery.Candidate] = (0..<4).map { .init(category: .recipe, savedAt: date(1 + $0, 9), openedAt: $0 == 1 ? date(10, 9) : nil) }
        items += (0..<3).map { .init(category: .idea, savedAt: date(1 + $0, 9)) }
        for time in [date(22, 9), date(22, 17)] {
            let before = picks(items, time)
            for index in items.indices {
                var opened = items
                opened[index].open(at: time, calendar: calendar)
                opened[index].open(at: time.addingTimeInterval(60), calendar: calendar)
                XCTAssertEqual(picks(opened, time.addingTimeInterval(3600)).map(\.id), before.map(\.id))
                XCTAssertFalse(picks(opened, date(23, 0)).contains { $0.id == items[index].id }, "it has had its look")
            }
        }
        var idea = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9))
        idea.open(at: date(22, 9), calendar: calendar)
        XCTAssertEqual(picks([idea], date(22, 10)).first?.reason, .worthAnotherLook, "no longer true that it wasn't opened")
    }

    func testNewRecipesFillInWhenThereAreFewDinners() {
        let old = (0..<3).map { Rediscovery.Candidate(category: .recipe, savedAt: date(1 + $0, 9), openedAt: date(10, 9)) }
        // Everything in a new recipe's favor, and it still comes second.
        let today = Rediscovery.Candidate(category: .recipe, savedAt: date(22, 9), openedAt: date(22, 10), isFavorite: true, hasPicture: true)
        let yesterday = Rediscovery.Candidate(category: .recipe, savedAt: date(21, 0), openedAt: date(21, 9), isFavorite: true, hasPicture: true)
        let place = Rediscovery.Candidate(category: .place, savedAt: date(1, 9))
        let now = date(22, 17)

        XCTAssertEqual(picks([today], now), [.init(id: today.id, reason: .tonight)])
        XCTAssertEqual(Rediscovery.headline(for: picks([place, today], now)), "Dinner tonight")
        let one = picks([today, place, old[0], yesterday], now).map(\.id)
        XCTAssertEqual(one.first, old[0].id)
        XCTAssertEqual(Set(one[1...2]), [today.id, yesterday.id])
        XCTAssertEqual(one.last, place.id)
        let two = picks([today, yesterday] + old[..<2], now).map(\.id)
        XCTAssertEqual(Set(two[..<2]), Set(old[..<2].map(\.id)))
        XCTAssertEqual(two.count, 3)
        XCTAssertEqual(Set(picks([today, yesterday] + old, now).map(\.id)), Set(old.map(\.id)))
        XCTAssertEqual(picks([today, yesterday], date(22, 13)), [], "only while there's a dinner to decide")
        // Two days is old enough whatever the hour it was saved.
        XCTAssertEqual(picks([.init(category: .recipe, savedAt: date(20, 23))], date(22, 9)).count, 1)
    }

    func testDessertsAndUnreadRecipesAreNotDinner() {
        let cookies = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), dinnerFit: .treat)
        let unread = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), dinnerFit: .incomplete)
        let result = picks([cookies, unread], date(22, 17))
        XCTAssertEqual(Set(result.map(\.id)), [cookies.id, unread.id])
        XCTAssertEqual(result.map(\.reason), [.neverOpened, .neverOpened])
        XCTAssertEqual(Rediscovery.headline(for: result), "Today’s picks")
        XCTAssertEqual(picks([], date(22, 17)), [])
    }

    func testAChosenDinnerEndsTheQuestion() {
        let now = date(22, 20, 45)
        let chosen = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9), plannedFor: now)
        let other = Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9))
        let fresh = Rediscovery.Candidate(category: .recipe, savedAt: date(22, 9))
        let late = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), plannedFor: date(22, 22))
        let result = picks([other, late, fresh, chosen], date(22, 20, 50))
        XCTAssertEqual(result, [.init(id: chosen.id, reason: .tonightsDinner), .init(id: late.id, reason: .plannedToday),
                                .init(id: other.id, reason: .neverOpened)])
        XCTAssertEqual(Rediscovery.headline(for: result), "Tonight")
        XCTAssertEqual(picks([chosen], date(22, 23, 59)).first?.reason, .tonightsDinner)
        XCTAssertEqual(picks([chosen], date(23, 0)).first?.reason, .plannedEarlier)

        // Baking tonight, or a breakfast this morning, leaves dinner to decide.
        var cookies = chosen, breakfast = chosen
        cookies.dinnerFit = .treat
        breakfast.plannedFor = date(22, 8)
        for plan in [cookies, breakfast] {
            XCTAssertEqual(picks([other, plan], now).map(\.reason), [.plannedToday, .tonight])
        }
        // Choosing one that couldn't be read is still choosing.
        var unread = chosen
        unread.dinnerFit = .incomplete
        XCTAssertEqual(picks([unread], now).first?.reason, .tonightsDinner)
    }

    func testRemindersAreAboutWhatIsWaiting() {
        let thursday = date(24, 18)
        func reminder(_ items: [Rediscovery.Candidate]) -> [Rediscovery.Pick] {
            Rediscovery.reminderPicks(from: items, cooks: true, now: thursday, calendar: calendar)
        }
        XCTAssertEqual(reminder([.init(category: .recipe, savedAt: date(23, 9)),
                                 .init(category: .recipe, savedAt: date(1, 9), openedAt: date(24, 17))]), [])
        let items = (0..<4).map { Rediscovery.Candidate(category: $0 < 3 ? .recipe : .place, savedAt: date(1, 9)) }
        XCTAssertEqual(reminder(items).count, 3)
        XCTAssertTrue(reminder(items).contains { $0.id == items[3].id })
    }

    func testDessertsAndDrinksByTitle() {
        func fit(_ title: String, _ count: Int = 6) -> DinnerFit { DinnerFit(title: title, ingredientCount: count) }
        for title in ["Brown butter chocolate chip cookies 🍪", "Lemon Tiramisù", "Crème brûlée", "Basque Cheesecake", "Rice pudding", "CARROT CAKE",
                      "Black bean brownies", "Spicy margaritas", "Iced coffee", "No-churn ice cream", "Sweet potato pie"] {
            XCTAssertEqual(fit(title), .treat, title)
        }
        for title in ["Crab cakes", "Crispy crab-cakes with aioli", "Tteokbokki (spicy rice cakes)", "Shrimp cocktail", "Margarita chicken",
                      "Cocktail meatballs", "Chicken pot pie", "Truffle pasta", "Miso butter noodles", "Shepherd’s pie", "Tomato tart", "Pancakes", ""] {
            XCTAssertEqual(fit(title), .good, title)
        }
        XCTAssertEqual(fit("Lemon orzo", 0), .incomplete)
        XCTAssertEqual(fit("Lemon orzo", 1), .incomplete)
        XCTAssertEqual(fit("Lemon orzo", 2), .good)
    }

    func testForgotten() {
        let old = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9))
        let older = Rediscovery.Candidate(category: .idea, savedAt: date(1, 8))
        let opened = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), openedAt: date(2, 9))
        let recent = Rediscovery.Candidate(category: .idea, savedAt: date(20, 9))
        let planned = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), plannedFor: date(30, 9))
        XCTAssertEqual(Rediscovery.forgotten(in: [old, opened, recent, planned, older], now: date(22, 9)), [older.id, old.id])
    }

    /// It would have won on every count, but nobody could tell what it is.
    func testSomethingWithoutANameNeverLeads() {
        let now = date(22, 10)
        let unnamed = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), isFavorite: true, hasPicture: true, isUnnamed: true)
        let planned = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), plannedFor: date(22, 9), isUnnamed: true)
        let named = Rediscovery.Candidate(category: .place, savedAt: date(15, 9), openedAt: date(16, 9))
        func leads(_ items: [Rediscovery.Candidate]) -> [UUID] {
            let picks = picks(items, now), nameless = Set(items.filter(\.isUnnamed).map(\.id))
            return picks.prefix(Rediscovery.leads(picks) { nameless.contains($0) }).map(\.id)
        }
        XCTAssertEqual(picks([unnamed, planned, named], now).map(\.id), [named.id, planned.id, unnamed.id])
        XCTAssertEqual(leads([unnamed, planned, named]), [named.id])
        XCTAssertEqual(leads([unnamed, planned]), [], "better nothing at the top")
        XCTAssertEqual(picks([unnamed, planned], now).count, 2, "they're still brought up")
    }

    func testOnlyDinnersLeadTogether() {
        let recipes = (0..<3).map { _ in Rediscovery.Candidate(category: .recipe, savedAt: date(1, 9)) }
        let place = Rediscovery.Candidate(category: .place, savedAt: date(1, 9))
        let evening = picks(recipes + [place], date(22, 17)), morning = picks(recipes + [place], date(22, 9))
        XCTAssertEqual(Rediscovery.leads(evening) { _ in false }, 3)
        XCTAssertEqual(Rediscovery.leads(evening) { $0 == evening[1].id }, 1)
        XCTAssertEqual(Rediscovery.leads(morning) { _ in false }, 1)
        XCTAssertEqual(Rediscovery.leads([]) { _ in false }, 0)
    }

    func testCatchUpPromisesOneSitting() {
        XCTAssertEqual(Rediscovery.catchUpTitle(waiting: 4), "Catch up on 4")
        XCTAssertEqual(Rediscovery.catchUpTitle(waiting: 784), "Catch up on 12")
        let old = (0..<784).map { _ in Rediscovery.Candidate(category: .idea, savedAt: date(1, 9)) }
        XCTAssertEqual(Rediscovery.catchUp(in: old, now: date(22, 9), limit: Rediscovery.sitting).count, 12)
    }

    func testCatchUpStartsWithWhatTheNotificationNamed() {
        let old = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9))
        let named = Rediscovery.Candidate(category: .idea, savedAt: date(19, 9))
        let done = Rediscovery.Candidate(category: .idea, savedAt: date(1, 9), isDone: true)
        func ids(_ first: [UUID], limit: Int = 5) -> [UUID] {
            Rediscovery.catchUp(in: [old, named, done], startingWith: first, now: date(22, 9), limit: limit)
        }
        XCTAssertEqual(ids([]), [old.id])
        XCTAssertEqual(ids([named.id, done.id, UUID()]), [named.id, old.id])
        XCTAssertEqual(ids([old.id]), [old.id])
        XCTAssertEqual(ids([named.id], limit: 1), [named.id])
    }

    func testPlanOptions() {
        XCTAssertEqual(PlanOption.tonight.date(now: date(22, 12), calendar: calendar), date(22, 18))
        XCTAssertEqual(PlanOption.tomorrow.date(now: date(22, 19), calendar: calendar), date(23, 18))
        XCTAssertEqual(PlanOption.weekend.date(now: date(22, 19), calendar: calendar), date(26, 10))
        for hour in [8, 12] {
            XCTAssertEqual(PlanOption.weekend.date(now: date(26, hour), calendar: calendar), calendar.date(byAdding: .day, value: 7, to: date(26, 10)))
            XCTAssertEqual(PlanOption.weekend.date(now: date(27, hour), calendar: calendar), calendar.date(byAdding: .day, value: 7, to: date(26, 10)))
        }
        XCTAssertEqual(PlanOption.weekend.title(now: date(26, 9), calendar: calendar), "Next Weekend")
    }

    func testHeadingsUseSentenceCase() {
        XCTAssertEqual(DateSection.thisMonth.title(), "Earlier this month")
    }
}

final class SimilarityTests: XCTestCase {
    func testFindsTheSameSubject() {
        func document(_ category: ItemCategory, _ text: String) -> Similarity.Document { .init(id: UUID(), category: category, text: text) }
        let orzo = document(.recipe, "One-pan lemon orzo dinner: orzo, chicken broth, lemon, butter, parmesan, basil")
        let pasta = document(.recipe, "Lemon butter pasta with parmesan and basil")
        let cookies = document(.recipe, "Brown butter chocolate chip cookies")
        let cafe = document(.place, "The coziest café in Brooklyn, get the cardamom bun")
        let bakery = document(.place, "Brooklyn bakery with cardamom buns")
        let all = [orzo, pasta, cookies, cafe, bakery]
        XCTAssertEqual(Similarity.closest(to: orzo, in: all).first?.id, pasta.id)
        XCTAssertEqual(Similarity.closest(to: cafe, in: all).map(\.id), [bakery.id])
        XCTAssertTrue(Similarity.closest(to: document(.idea, ""), in: all).isEmpty)
    }

    func testCommonWordsDoNotMakeAMatch() {
        XCTAssertEqual(Similarity.words(in: "The BEST easy recipe, 2 cups Cafés & grass!"), ["cafe", "grass"])
    }

    func testTwoLetterKoreanWordsCount() {
        XCTAssertEqual(Similarity.words(in: "가을 네일, 포카 정리! 꿀 a"), ["가을", "네일", "포카", "정리"])
        func document(_ text: String) -> Similarity.Document { .init(id: UUID(), category: .idea, text: text) }
        let nails = document("가을 네일 추천"), others = [document("가을 네일 모음"), document("포카 정리 추천")]
        XCTAssertEqual(Similarity.closest(to: nails, in: others).map(\.id), [others[0].id])
    }

    func testLargeLibraryIsQuick() {
        let words = (0..<400).map { "word\(String(UnicodeScalar(97 + $0 % 26)!))\(String(UnicodeScalar(97 + $0 / 26)!))" }
        let library = (0..<3000).map { index in
            Similarity.Document(id: UUID(), category: .recipe, text: (0..<60).map { words[(index * 7 + $0 * 13) % 400] }.joined(separator: " "))
        }
        let start = Date()
        XCTAssertEqual(Similarity.closest(to: library[0], in: library).count, 6)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}

final class PostEmbedTests: XCTestCase {
    private func embed(_ link: String) -> String? { PostEmbed(for: URL(string: link))?.url.absoluteString }

    func testPlayers() {
        XCTAssertEqual(embed("https://www.instagram.com/chef/reel/C4_or-zo/?igsh=x"), "https://www.instagram.com/p/C4_or-zo/embed/")
        XCTAssertEqual(embed("https://www.tiktok.com/@a/video/123"), "https://www.tiktok.com/player/v1/123?autoplay=1&rel=0")
        XCTAssertEqual(embed("https://youtu.be/jNQXAC9IVRw?si=1"), "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw?playsinline=1&autoplay=1&rel=0")
        XCTAssertNil(embed("https://www.instagram.com/chef/"))
        XCTAssertNil(embed("https://example.com/reel/C4"))
        XCTAssertNil(embed("https://www.youtube.com/watch?v=a%2F..%2Fb"))
        XCTAssertNil(embed("https://instagram.com.evil.example/reel/C4/"))
    }

    func testStaysOnThePlayer() throws {
        let player = try XCTUnwrap(PostEmbed(for: URL(string: "https://www.instagram.com/reel/C4/")))
        XCTAssertTrue(player.isVideo)
        XCTAssertTrue(player.isOwnPage(URL(string: "https://www.instagram.com/p/C4/embed/?x=1")!))
        XCTAssertTrue(player.isOwnPage(URL(string: "https://www.instagram.com/reel/C4/embed/")!))
        for other in ["https://www.instagram.com/accounts/login/", "https://www.instagram.com/p/OTHER/embed/", "https://www.instagram.com/p/C4/", "http://www.instagram.com/p/C4/embed/", "https://evil.example/p/C4/embed/", "instagram://media"] {
            XCTAssertFalse(player.isOwnPage(URL(string: other)!), other)
        }
    }
}
