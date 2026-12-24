import XCTest
@testable import ShareMeKit

final class SalesMomentTests: XCTestCase {
    private func isDue(saves: Int = 5, wasShown: Bool = false, isForSale: Bool = true, hasPro: Bool = false, hasPrices: Bool = true) -> Bool {
        SalesMoment.isDue(saves: saves, wasShown: wasShown, isForSale: isForSale, hasPro: hasPro, hasPrices: hasPrices)
    }

    func testOnceAfterTheFifthSave() {
        XCTAssertFalse(isDue(saves: 4))
        XCTAssertTrue(isDue())
        XCTAssertTrue(isDue(saves: 9), "five were busy moments, or there was no connection")
        XCTAssertFalse(isDue(wasShown: true))
    }

    func testNeverWithNothingToSell() {
        XCTAssertFalse(isDue(isForSale: false))
        XCTAssertFalse(isDue(hasPro: true))
        XCTAssertFalse(isDue(hasPrices: false))
    }

    func testPracticeSaveIsRecognizedHoweverItArrives() {
        for category in ItemCategory.allCases {
            let text = PracticeSave.text(for: category), input = ShareInput(text: text).normalized()
            XCTAssertTrue(PracticeSave.matches(input.text ?? ""), "\(category)")
            XCTAssertTrue(PracticeSave.matches(text.replacingOccurrences(of: "\n", with: "\r\n") + "\n"), "\(category)")
        }
        XCTAssertFalse(PracticeSave.matches("One-pan lemon orzo, my way\n1 cup orzo"))
        XCTAssertFalse(PracticeSave.matches(""))
    }

    func testEachPracticeSaveShowsWhatItsKindIsFor() {
        func read(_ category: ItemCategory) -> ParsedItem {
            let item = ExtractionPipeline.parse(input: ShareInput(text: PracticeSave.text(for: category)).normalized(), metadata: nil)
            XCTAssertEqual(item.category, category, item.title)
            return item
        }
        XCTAssertEqual(read(.recipe).details.recipe?.ingredients.count, 5)
        XCTAssertEqual(read(.recipe).details.recipe?.steps.count, 3)
        XCTAssertEqual(read(.place).details.place?.name, "Dolores Park")
        XCTAssertEqual(read(.place).details.place?.symbolName, "tree.fill")
        XCTAssertEqual(read(.product).details.product?.price, "$64")
        XCTAssertEqual(read(.trip).details.trip?.stops.count, 5)
        XCTAssertEqual(read(.idea).title, "Chrome French tips on short almond nails")
        XCTAssertEqual(PracticeSave.category(for: [.idea, .recipe]), .idea)
        XCTAssertEqual(PracticeSave.category(for: []), .trip)
    }

    func testExampleCovers() {
        XCTAssertEqual(CoverWords.lines(for: ["1 cup orzo", "1 lemon", "2 tbsp butter", "1/2 cup parmesan", "basil"]), ["Orzo", "Lemon", "Butter", "Parmesan", "Basil"])
        XCTAssertEqual(CoverWords.lines(for: ["4 tomatoes", "1 burrata", "basil"]), ["Tomatoes", "Burrata", "Basil"])
    }
}
