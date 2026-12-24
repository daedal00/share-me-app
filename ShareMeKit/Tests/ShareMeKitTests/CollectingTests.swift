import XCTest
@testable import ShareMeKit

final class CollectingTests: XCTestCase {
    private func check(_ names: [String], _ view: CollectionView, _ word: DoneWord, line: UInt = #line) {
        for name in names {
            XCTAssertEqual(CollectionStyle.suggested(for: name), CollectionStyle(view, word), name, line: line)
        }
    }

    func testTheirOwnWordsSuggestAView() {
        check(["Nails", "Gel nails", "nails for prom", "uñas", "네일", "Hair", "Outfits", "Clothes", "Shoes"], .looks, .tried)
        check(["Tattoos", "Home", "Living room ideas", "Wedding"], .looks, .done)
        check(["K-pop photocards", "kpop", "photocards", "Sneakers", "Labubu"], .haveWant, .have)
        check(["Beach outfits", "Date night outfits"], .looks, .tried)
        check(["Things to buy", "Wishlist", "Gift ideas for Mum", "Clothes to buy"], .haveWant, .bought)
        check(["Road trip with Sam", "Lisbon trip", "Road trip with my dog", "Restaurants", "Cafés in Seoul", "Shops", "Hotels"], .map, .been)
        check(["Recipes", "Weeknight dinners"], .list, .made)
        check(["Books", "Books to read"], .list, .read)
        check(["Movies", "Films to watch"], .list, .watched)
        check(["NewJeans cards", "Seventeen", "trading cards"], .haveWant, .have)
        check(["Apartments", "House hunting"], .looks, .been)
        check(["Credit cards", "Seventeen again", "Think twice"], .list, .done)
        check(["Asdf", "Mia", "", "🙂", "Things I love"], .list, .done)
    }

    func testChangingTheViewChangesTheWord() {
        XCTAssertEqual(CollectionStyle.showing(.map, name: "Gel nails"), CollectionStyle(.map, .been))
        XCTAssertEqual(CollectionStyle.showing(.looks, name: "Gel nails"), CollectionStyle(.looks, .tried))
        XCTAssertEqual(CollectionStyle.showing(.haveWant, name: "Wishlist").doneWord, .bought)
        XCTAssertEqual(CollectionStyle.showing(.looks, name: "Tattoos").doneWord, .done)
    }

    func testWhoItsWith() {
        XCTAssertEqual(CollectionStyle.companion(in: "Road trip with Sam"), "Sam")
        XCTAssertEqual(CollectionStyle.companion(in: "Dinner with Ana and Leo "), "Ana and Leo")
        XCTAssertNil(CollectionStyle.companion(in: "Nails"))
        XCTAssertNil(CollectionStyle.companion(in: "With love"))
        XCTAssertNil(CollectionStyle.companion(in: "Wedding with a view"))
        XCTAssertEqual(CollectionText.title(name: "Nails", companion: "Dani"), "Nails with Dani")
        XCTAssertEqual(CollectionText.title(name: "Road trip with Sam", companion: "sam"), "Road trip with Sam")
        XCTAssertEqual(CollectionText.title(name: "Nails", companion: nil), "Nails")
    }

    func testSummaries() {
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.looks, .tried), count: 10, done: 2), "10 looks, 2 tried")
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.looks, .tried), count: 1, done: 0), "1 look")
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.haveWant, .have), count: 9, done: 6), "6 have, 3 want")
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.haveWant, .bought), count: 2, done: 0), "0 bought, 2 want")
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.map, .been), count: 5, done: 1), "5 stops, 1 visited")
        XCTAssertEqual(CollectionText.summary(CollectionStyle(.list, .read), count: 0, done: 0), "Nothing here yet")
        XCTAssertEqual(DoneWord.have.headings.open, "Want")
        XCTAssertEqual(DoneWord.bought.headings.done, "Bought")
    }

    func testWantList() {
        func text(_ wanted: [String?], pictured: Int = 30) -> String { CollectionText.wantList(name: "Photocards", wanted: wanted, pictured: pictured) }
        XCTAssertEqual(text(["Yuna", "Sion"]), "Photocards, still looking for:\n• Yuna\n• Sion")
        XCTAssertEqual(text([nil, "Yuna", nil]), "Photocards, still looking for:\n• Yuna\n• 2 more, in the picture")
        XCTAssertEqual(text([nil, nil, nil]), "Photocards, still looking for these 3")
        XCTAssertEqual(text([nil]), "Photocards, still looking for this one")
    }

    /// The picture only has room for so many.
    func testWantListOnlyPromisesWhatIsInThePicture() {
        func text(_ wanted: [String?]) -> String { CollectionText.wantList(name: "Photocards", wanted: wanted, pictured: 30) }
        let unnamed = [String?](repeating: nil, count: 38)
        XCTAssertEqual(text(unnamed), "Photocards, still looking for 38. The first 30 are in the picture.")
        XCTAssertEqual(text(["Yuna"] + unnamed), "Photocards, still looking for:\n• Yuna\n• 29 more, in the picture\n• 9 more, not in the picture")
        XCTAssertEqual(text([String?](repeating: "Yuna", count: 30) + [nil]).components(separatedBy: "\n").last, "• 1 more, not in the picture")
    }

    func testWhatIsTrueEverywhere() {
        for word in [DoneWord.have, .done] { XCTAssertTrue(word.isPerCollection, word.action) }
        for word in [DoneWord.tried, .bought, .been, .read, .watched, .played, .made] { XCTAssertFalse(word.isPerCollection, word.action) }
    }

    // MARK: Dates

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 6, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testNearDatesLead() {
        // Wednesday, June 10, 2026, in the evening.
        let now = date(10, 21)
        func isNear(_ date: Date, _ view: CollectionView = .looks, resting: Date? = nil) -> Bool {
            CollectionDay.isNear(date, view: view, restingUntil: resting, now: now, calendar: calendar)
        }
        XCTAssertTrue(isNear(date(10, 15)), "all day, even once it's gone by")
        XCTAssertTrue(isNear(date(11)))
        XCTAssertTrue(isNear(date(13, 23)))
        XCTAssertFalse(isNear(date(14)))
        XCTAssertTrue(isNear(date(17), .map))
        XCTAssertFalse(isNear(date(18), .map))
        XCTAssertFalse(isNear(date(9)))
        XCTAssertFalse(isNear(date(11), resting: date(11)))
        XCTAssertTrue(isNear(date(11), resting: date(10)))
    }

    func testNotNowBringsItBackOnTheDay() {
        XCTAssertEqual(CollectionDay.rest(until: date(12, 15), now: date(10, 21), calendar: calendar), date(12))
        XCTAssertEqual(CollectionDay.rest(until: date(10, 15), now: date(10, 9), calendar: calendar), date(11))
    }

    func testRemindsTheEveningBefore() {
        func reminder(_ date: Date, _ hasTime: Bool = false, came: Bool = false, now: Date) -> Date? {
            CollectionDay.reminder(for: date, hasTime: hasTime, alertCameToday: came, now: now, calendar: calendar)
        }
        XCTAssertEqual(reminder(date(20), now: date(10, 21)), date(19, 18))
        XCTAssertEqual(reminder(date(20, 15), true, now: date(10, 21)), date(19, 18))
        XCTAssertEqual(reminder(date(1, month: 7), now: date(10)), date(30, 18), "the last day of the month before")

        // Wednesday evening, for Thursday.
        XCTAssertEqual(reminder(date(11), now: date(10, 21)), date(11, 9))
        XCTAssertEqual(reminder(date(11, 15), true, now: date(10, 21)), date(11, 9))
        XCTAssertEqual(reminder(date(11, 8, 30), true, now: date(10, 21)), date(11, 7, 30), "nine would be too late")

        XCTAssertEqual(reminder(date(10, 15), true, now: date(10, 12)), date(10, 14))
        XCTAssertNil(reminder(date(10, 15), true, now: date(10, 14, 30)))
        XCTAssertNil(reminder(date(10), now: date(10, 12)))
        XCTAssertNil(reminder(date(9), now: date(10, 12)))
    }

    func testNoSecondAlertOnTheSameDay() {
        func reminder(_ date: Date) -> Date? { CollectionDay.reminder(for: date, hasTime: false, alertCameToday: true, now: self.date(10, 17), calendar: calendar) }
        XCTAssertEqual(reminder(date(11)), date(11, 9), "tonight would have been the second one today")
        XCTAssertEqual(reminder(date(12)), date(11, 18))
        XCTAssertNil(reminder(date(10)))
    }

    func testWhatAReminderSays() {
        func text(_ date: Date, _ hasTime: Bool, at moment: Date, _ summary: String?) -> String {
            CollectionDay.reminderText(for: date, hasTime: hasTime, at: moment, summary: summary, calendar: calendar, locale: Locale(identifier: "en_GB"))
        }
        XCTAssertEqual(text(date(11, 15), true, at: date(10, 18), "10 looks"), "Thursday, 15:00 · 10 looks")
        XCTAssertEqual(text(date(11), false, at: date(11, 9), nil), "Thursday")
    }

    private func calendar(in zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    func testAWrittenDateStaysTheSameEverywhere() throws {
        let home = calendar(in: "America/New_York"), english = Locale(identifier: "en_US")
        let saturday = WrittenDate(home.date(from: DateComponents(year: 2026, month: 12, day: 26))!, hasTime: false, calendar: home)
        let lunch = WrittenDate(home.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 30))!, hasTime: true, calendar: home)
        XCTAssertEqual(saturday.text, "2026-12-26")
        XCTAssertEqual(lunch.text, "2026-12-26T15:30")
        for zone in ["America/New_York", "America/Los_Angeles", "Europe/Lisbon", "Asia/Seoul", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            let there = calendar(in: zone), now = there.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
            let day = try XCTUnwrap(saturday.date(in: there))
            XCTAssertEqual(day, there.startOfDay(for: day), zone)
            XCTAssertEqual(CollectionDay.phrase(day, hasTime: false, now: now, calendar: there, locale: english), "Saturday", zone)
            let time = there.dateComponents([.day, .hour, .minute], from: try XCTUnwrap(lunch.date(in: there)))
            XCTAssertEqual([time.day, time.hour, time.minute], [26, 15, 30], zone)
            // The evening before, by the clock there.
            let reminder = try XCTUnwrap(CollectionDay.reminder(for: day, hasTime: false, now: now, calendar: there))
            XCTAssertEqual(CollectionDay.reminderText(for: day, hasTime: false, at: reminder, summary: nil, calendar: there, locale: english), "Saturday", zone)
        }
    }

    func testWrittenDatesAreReadBack() {
        for text in ["2026-12-26", "2026-01-02T00:00", "2026-06-09T09:05"] { XCTAssertEqual(WrittenDate(text)?.text, text) }
        XCTAssertNotEqual(WrittenDate("2026-01-02"), WrittenDate("2026-01-02T00:00"))
        for text in ["", "soon", "2026", "2026-13-01", "2026-12-26T25:00", "2026-12-26T15"] { XCTAssertNil(WrittenDate(text), text) }
        // The same day on a phone that counts the years another way.
        let day = date(26, month: 12)
        XCTAssertEqual(WrittenDate(day, hasTime: false, calendar: calendar(in: "Europe/Lisbon", .buddhist)).text, "2026-12-26")
        XCTAssertEqual(WrittenDate("2026-12-26")?.date(in: calendar(in: "Europe/Lisbon", .buddhist)), day)
    }

    func testAReminderMovesWithWhoeverTravels() throws {
        let home = calendar(in: "America/New_York"), west = calendar(in: "America/Los_Angeles"), east = calendar(in: "Asia/Seoul")
        func at(_ day: Int, _ hour: Int, _ calendar: Calendar) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        let saturday = WrittenDate(at(26, 0, home), hasTime: false, calendar: home), asked = at(25, 18, home)
        func moved(to calendar: Calendar, came: Bool = false, now: Date) throws -> Date? {
            CollectionDay.reminder(asked, movedFor: try XCTUnwrap(saturday.date(in: calendar)), hasTime: false, alertCameToday: came, now: now, calendar: calendar)
        }
        XCTAssertEqual(try moved(to: home, came: true, now: at(25, 9, home)), asked, "nothing changes at home")
        XCTAssertEqual(try moved(to: west, now: at(24, 12, west)), at(25, 18, west))
        XCTAssertEqual(try moved(to: east, now: at(24, 12, east)), at(25, 18, east))
        XCTAssertEqual(try moved(to: east, now: at(25, 20, east)), at(26, 9, east), "that evening has gone by there")
        XCTAssertEqual(try moved(to: west, now: at(25, 16, west)), asked, "it came before they landed")
    }

    func testPhrases() {
        let now = date(10, 21), english = Locale(identifier: "en_GB")
        func phrase(_ date: Date, _ hasTime: Bool = false) -> String {
            CollectionDay.phrase(date, hasTime: hasTime, now: now, calendar: calendar, locale: english)
        }
        XCTAssertEqual(phrase(date(10)), "Today")
        XCTAssertEqual(phrase(date(11, 15), true), "Tomorrow, 15:00")
        XCTAssertEqual(phrase(date(11, 15, 30), true), "Tomorrow, 15:30")
        let american = CollectionDay.phrase(date(11, 15), hasTime: true, now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(american.replacingOccurrences(of: "\u{202F}", with: " "), "Tomorrow, 3 PM")
        XCTAssertEqual(phrase(date(13)), "Saturday")
        XCTAssertEqual(phrase(date(20)), "20 June")
        XCTAssertEqual(phrase(date(20, month: 6, year: 2027)), "20 June 2027")
        XCTAssertEqual(phrase(date(1)), "1 June")
    }

    func testWeekend() {
        XCTAssertEqual(CollectionDay.weekend(after: date(10, 21), calendar: calendar), date(13))
        XCTAssertEqual(CollectionDay.weekend(after: date(13, 9), calendar: calendar), date(13))
        XCTAssertEqual(CollectionDay.weekend(after: date(14, 9), calendar: calendar), date(14))
    }

    // MARK: Maps

    func testMapShowsEveryStop() {
        let area = MapArea.around([(37.99, -123.02), (36.96, -122.02), (34.05, -118.24)])
        XCTAssertEqual(area.latitude, 36.02, accuracy: 0.001)
        XCTAssertGreaterThan(area.latitudeSpan, 3.94)
        XCTAssertGreaterThan(area.longitudeSpan, 4.78)
        XCTAssertEqual(MapArea.around([(38.7, -9.1)]).latitudeSpan, 0.02)
        XCTAssertLessThanOrEqual(MapArea.around([(-80, -179), (80, 179)]).longitudeSpan, 360)
        XCTAssertLessThanOrEqual(MapArea.around([(-80, -179), (80, 179)]).latitudeSpan, 170)
        XCTAssertGreaterThan(MapArea.around([]).longitudeSpan, 0)
    }
}
