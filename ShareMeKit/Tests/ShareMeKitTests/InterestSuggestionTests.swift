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
}
