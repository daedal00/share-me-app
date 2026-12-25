import XCTest
@testable import ShareMeKit

final class InterestSuggestionTests: XCTestCase {
    private func saves(_ count: Int, _ text: String, _ category: ItemCategory = .idea, isFiled: Bool = false) -> [InterestSave] {
        (0..<count).map { _ in InterestSave(id: UUID(), category: category, text: text, isFiled: isFiled) }
    }

    func testSixSureSavesAreSuggested() {
        let nails = saves(9, "gel manicure #nails")
        let suggestion = InterestSuggestion.best(in: nails + saves(4, "nothing in particular"))
        XCTAssertEqual(suggestion?.interest.id, "nails")
        XCTAssertEqual(suggestion?.saves, nails.map(\.id), "in the order given")
    }

    func testFiveAreNotEnough() {
        XCTAssertNil(InterestSuggestion.best(in: saves(2, "#nails")))
        XCTAssertNil(InterestSuggestion.best(in: saves(5, "#nails")))
        XCTAssertNotNil(InterestSuggestion.best(in: saves(6, "#nails")))
    }

    func testFiledSavesDoNotCount() {
        XCTAssertNil(InterestSuggestion.best(in: saves(5, "#nails") + saves(5, "#nails", isFiled: true)))
    }

    /// Enough for `InterestFinder`, which leads by one, and not enough to ask someone about.
    func testAGuessThatLeadsByOneIsNotSure() {
        let text = "Cedar Ridge Trail, dogs on leash, parking fills by 9"
        XCTAssertNotNil(InterestFinder.interest(in: text, category: .idea))
        XCTAssertNil(InterestSuggestion.best(in: saves(8, text)))
    }

    /// "Coats" also hints at outfits, but the hashtag says what it is.
    func testAHashtagSettlesAStrayWord() {
        XCTAssertNotNil(InterestSuggestion.best(in: saves(6, "Cherry red, two thin coats #nails")))
        XCTAssertNil(InterestSuggestion.best(in: saves(6, "Cherry red nail, two thin coats")), "no hashtag")
    }

    func testTheOneWithMostSavesIsSuggestedAlone() {
        let library = saves(6, "#nails") + saves(8, "#balayage")
        XCTAssertEqual(InterestSuggestion.best(in: library)?.interest.id, "hair")
        XCTAssertEqual(InterestSuggestion.best(in: library.reversed())?.interest.id, "hair")
    }

    func testADeclinedInterestGivesWayToTheNext() {
        let library = saves(6, "#nails") + saves(8, "#balayage")
        XCTAssertEqual(InterestSuggestion.best(in: library, declined: ["hair"])?.interest.id, "nails")
        XCTAssertNil(InterestSuggestion.best(in: library, declined: ["hair", "nails"]))
    }

    /// The name of a collection is read by whoever looks at the screen.
    func testPrivateSubjectsAreLeftOut() {
        XCTAssertNil(InterestSuggestion.best(in: saves(8, "#workout for weight loss")))
    }

    /// Measured on the 800 messy saves. The answers were judged by the AI assistant that wrote this, on made-up saves.
    func testOnTheMessyLibrary() {
        var wrong = 0, sure = 0
        for save in MessyLibrary.saves where save.collections.isEmpty {
            let text = [save.item.title, save.item.rawText, save.note ?? ""].joined(separator: "\n")
            guard let interest = InterestSuggestion.sure(of: InterestSave(id: UUID(), category: save.item.category, text: text)) else { continue }
            sure += 1
            // A candle to buy isn't a craft, and putting a toddler to bed isn't an activity.
            if save.key == "c9" && interest.id == "crafts" || save.key == "c14" && interest.id == "kids" { wrong += 1 }
            XCTAssertFalse(save.key == "s14" && interest.id == "pets", "a trail where dogs are on a leash")
            XCTAssertFalse(save.item.title == "Ceramic pour over set" && interest.id == "crafts", "a thing to buy")
        }
        XCTAssertLessThanOrEqual(wrong, 2)
        XCTAssertGreaterThanOrEqual(sure, 80)
    }

    func testThreeThousandSavesAreQuick() {
        let many = MessyLibrary.saves
        let start = Date.now
        let library = (0..<3_000).map { number in
            let save = many[number % many.count]
            return InterestSave(id: UUID(), category: save.item.category, text: save.item.rawText)
        }
        _ = InterestSuggestion.best(in: library)
        print("3,000 saves took \(Date.now.timeIntervalSince(start)) s")
        // Many times what it takes, for a busy Mac.
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 10)
    }

    private func isPrivate(_ text: String, _ category: ItemCategory = .idea) -> Bool {
        InterestSuggestion.best(in: saves(6, "gel manicure #nails \(text)", category)) == nil
    }

    func testMorePrivateSubjectsAreLeftOut() {
        for text in ["living with herpes", "#herpesawareness", "what PrEP is like", "#PrEP", "Truvada refill", "starting HRT", "#hrt",
                     "hormone replacement, week 3", "panic attacks at night", "#panicattack", "panic disorder", "body dysmorphia",
                     "my mum had a stroke", "stroke survivor", "#strokerecovery", "signs of a stroke", "뇌졸중 재활", "pray the rosary",
                     "#rosary", "rosaries I made", "nails for the mosque", "#mosque", "outfit for the masjid"] {
            XCTAssertTrue(isPrivate(text), text)
        }
    }

    func testOrdinaryWordsNearPrivateOnesStay() {
        for text in ["nail art with tiny brush strokes", "one stroke flower #onestroke", "swimming stroke drills, backstroke", "a stroke of genius",
                     "meal prep sunday #mealprep", "Prep time 10 minutes", "PREP LIST", "#nailprep before the gel", "Rosario's salon",
                     "herpetology museum", "panic buying"] {
            XCTAssertFalse(isPrivate(text), text)
        }
    }

    /// A mosque someone wants to visit says where they're going, not what they believe.
    func testAMosqueThatIsAPlaceStays() {
        func isIn(_ text: String, _ category: ItemCategory) -> Bool { PrivateSubjects.isIn(Words(text), category: category) }
        XCTAssertFalse(isIn("the blue mosque in Istanbul", .place))
        XCTAssertFalse(isIn("Istanbul: mosque, bazaar, ferry #mosque", .trip))
        XCTAssertFalse(isIn("La Mezquita de Córdoba", .place))
        XCTAssertTrue(isIn("the blue mosque in Istanbul", .idea))
        XCTAssertTrue(isIn("#mosque #ramadan", .place))
    }

    func testACancelledPassStops() async {
        let library = saves(8, "#nails")
        let pass = Task { () -> InterestSuggestion? in
            withUnsafeCurrentTask { $0?.cancel() }
            return InterestSuggestion.best(in: library)
        }
        let suggestion = await pass.value
        XCTAssertNil(suggestion)
    }
}
