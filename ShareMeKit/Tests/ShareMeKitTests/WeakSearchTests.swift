import XCTest
@testable import ShareMeKit

/// When a search says it may have missed, and which saves a date in it is about. All of them are invented.
final class WeakSearchTests: XCTestCase {
    private var calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_750_000_000) // 15 June 2025

    private func document(_ title: String) -> SearchDocument {
        SearchDocument(id: UUID(), category: .idea, title: title, dates: [now])
    }

    func testWeakWhenNothingHasEveryWord() {
        let index = SearchIndex([document("Chrome nails"), document("Green sofa")])
        XCTAssertFalse(index.find("chrome nails", now: now, calendar: calendar).isWeak)
        XCTAssertFalse(index.find("sofa", now: now, calendar: calendar).isWeak)
        let some = index.find("chrome sofa", now: now, calendar: calendar)
        XCTAssertFalse(some.ids.isEmpty)
        XCTAssertTrue(some.isWeak, "each save has only one of the words")
        let none = index.find("waffle iron", now: now, calendar: calendar)
        XCTAssertEqual(none.ids, [])
        XCTAssertTrue(none.isWeak)
        XCTAssertFalse(index.find("", now: now, calendar: calendar).isWeak)
        XCTAssertEqual(index.search("chrome sofa", now: now, calendar: calendar), some.ids)
    }

    /// A word that only fits by a typo, or by a piece of it, finds what it found, but doesn't say it's sure.
    func testOneWordThatOnlyFitsByAGuessIsNotSure() {
        let titles = ["Washer dryer", "Wifi password", "Boarding pass", "No phone at dinner", "Gallery wall", "Banana bread"]
        let index = SearchIndex(titles.map(document))
        for word in ["fryer", "passport", "iphone", "wallet", "bananna", "the fryer"] {
            let found = index.find(word, now: now, calendar: calendar)
            XCTAssertFalse(found.ids.isEmpty, word)
            XCTAssertTrue(found.isWeak, word)
        }
        XCTAssertEqual(index.find("bananna", now: now, calendar: calendar).ids, index.find("banana", now: now, calendar: calendar).ids)
        // As typed, by its stem, as the start of a word, by what it means.
        for word in ["dryer", "passwords", "passw", "sofa", "banana"] {
            XCTAssertFalse(SearchIndex((titles + ["Green couch"]).map(document)).find(word, now: now, calendar: calendar).isWeak, word)
        }
    }

    /// Neither spelling has a list of its own: they find what each other finds.
    func testOmeletteIsFoundAsOmletteIs() {
        let index = SearchIndex([document("Fluffy omelette"), document("Tortilla de patatas")])
        let right = index.find("omelette", now: now, calendar: calendar), short = index.find("omlette", now: now, calendar: calendar)
        XCTAssertEqual(right.ids.count, 1)
        XCTAssertEqual(short.ids, right.ids)
        XCTAssertEqual(index.find("spanish omelette", now: now, calendar: calendar).ids, index.find("spanish omlette", now: now, calendar: calendar).ids)
    }

    func testADateInTheSearchPicksWhatWasSavedAroundThen() throws {
        func date(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2025, month: month, day: day))! }
        XCTAssertNil(SearchIndex.savedAround("chrome nails", now: now, calendar: calendar))
        let isAround = try XCTUnwrap(SearchIndex.savedAround("chrome nails last month", now: now, calendar: calendar))
        XCTAssertTrue(isAround([date(5, 20)]))
        XCTAssertTrue(isAround([date(6, 2)]), "nobody remembers dates well")
        XCTAssertFalse(isAround([date(3, 1)]))
        XCTAssertTrue(isAround([date(3, 1), date(5, 20)]), "saved again then")
    }
}
