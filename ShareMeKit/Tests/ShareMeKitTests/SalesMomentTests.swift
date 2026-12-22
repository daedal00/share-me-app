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

    func testPracticeRecipeIsRecognizedHoweverItArrives() {
        let input = ShareInput(text: PracticeRecipe.text).normalized()
        XCTAssertTrue(PracticeRecipe.matches(input.text ?? ""))
        XCTAssertTrue(PracticeRecipe.matches(PracticeRecipe.text.replacingOccurrences(of: "\n", with: "\r\n") + "\n"))
        XCTAssertFalse(PracticeRecipe.matches("One-pan lemon orzo, my way\n1 cup orzo"))
        let recipe = ExtractionPipeline.parse(input: input, metadata: nil).details.recipe
        XCTAssertEqual(recipe?.ingredients.count, 5)
        XCTAssertEqual(recipe?.steps.count, 3)
    }

    func testExampleCovers() {
        XCTAssertEqual(CoverWords.lines(for: ["1 cup orzo", "1 lemon", "2 tbsp butter", "1/2 cup parmesan", "basil"]), ["Orzo", "Lemon", "Butter", "Parmesan", "Basil"])
        XCTAssertEqual(CoverWords.lines(for: ["4 tomatoes", "1 burrata", "basil"]), ["Tomatoes", "Burrata", "Basil"])
    }
}
