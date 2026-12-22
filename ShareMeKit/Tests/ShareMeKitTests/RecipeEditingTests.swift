import XCTest
@testable import ShareMeKit

final class RecipeEditingTests: XCTestCase {
    // MARK: Splitting

    func testUSRecipeFromAWebsite() throws {
        let result = try XCTUnwrap(RecipeParser.split("""
        Weeknight Skillet Chicken
        My family asks for this every week.
        Prep Time 10 minutes
        Total Time: 35 minutes
        Servings: 4
        Ingredients 1x 2x 3x
        ▢ 1 1/2 pounds chicken thighs
        ▢ 1.5 cups chicken broth
        ▢ 2-3 cloves garlic, minced
        ▢ kosher salt
        Instructions
        Step 1: Season the chicken.
        Step 2
        Sear for 10-15 minutes, until golden.
        Notes
        Keeps for three days.
        """))
        XCTAssertEqual(result.recipe.ingredients, ["1 1/2 pounds chicken thighs", "1.5 cups chicken broth", "2-3 cloves garlic, minced", "kosher salt"])
        XCTAssertEqual(result.recipe.steps, ["Season the chicken.", "Sear for 10-15 minutes, until golden."])
        XCTAssertEqual(result.recipe.servings, "4 servings")
        XCTAssertEqual(result.leftOut, ["Weeknight Skillet Chicken", "My family asks for this every week.", "Notes", "Keeps for three days."])
    }

    func testMetricRecipeWithoutHeadings() throws {
        let result = try XCTUnwrap(RecipeParser.split("""
        Tomato rice
        250 g basmati rice
        1.5 kg tomatoes
        500ml vegetable stock
        1,5 l water
        salt
        olive oil
        1. Rinse the rice until the water runs clear.
        2. Simmer everything for 20 minutes.
        """))
        XCTAssertEqual(result.recipe.ingredients, ["250 g basmati rice", "1.5 kg tomatoes", "500ml vegetable stock", "1,5 l water", "salt", "olive oil"])
        XCTAssertEqual(result.recipe.steps, ["Rinse the rice until the water runs clear.", "Simmer everything for 20 minutes."])
        XCTAssertEqual(result.leftOut, ["Tomato rice"])
    }

    func testOneAmountIsEnoughWhenStepsFollow() throws {
        let result = try XCTUnwrap(RecipeParser.split("1 whole chicken\nchicken thighs\nRoast at 200°C for an hour, then rest."))
        XCTAssertEqual(result.recipe.ingredients, ["1 whole chicken", "chicken thighs"])
        XCTAssertEqual(result.recipe.steps, ["Roast at 200°C for an hour, then rest."])
    }

    func testIngredientsAreNotGuessedAfterTheStepsHeading() throws {
        let result = try XCTUnwrap(RecipeParser.split("Method\nBoil the pasta.\n2 eggs go in last"))
        XCTAssertEqual(result.recipe.steps, ["Boil the pasta.", "2 eggs go in last"])
        XCTAssertEqual(result.recipe.ingredients, [])
    }

    func testTextThatCannotBeSplit() {
        for text in ["", "  \n ", "the best soup I ever had, ask my mum", "chicken thighs\nrice\nsoy sauce", "🍝🍝🍝", "1\n2\n3"] {
            XCTAssertNil(RecipeParser.split(text), text)
        }
        // What the app suggests doing about it has to work.
        XCTAssertEqual(RecipeParser.split("Ingredients\nchicken thighs\nrice\nSteps\nCook it")?.recipe,
                       RecipeDetails(ingredients: ["chicken thighs", "rice"], steps: ["Cook it"]))
    }

    func testDecimalsAndRangesInCaptions() {
        let recipe = RecipeParser.parse("Ingredients\n1.5 cups plain flour\n10-12 large prawns\nMethod\n1.Mix it all together\n2) Rest for 10 - 15 minutes")
        XCTAssertEqual(recipe.ingredients, ["1.5 cups plain flour", "10-12 large prawns"])
        XCTAssertEqual(recipe.steps, ["Mix it all together", "Rest for 10 - 15 minutes"])
    }

    func testSeveralScreenshotsOfOneRecipe() throws {
        let text = ScreenshotText.joined(["Miso noodles\nIngredients\n8 oz spaghetti\n2 tbsp white miso", "8 oz spaghetti\n2 tbsp white miso\nsalt\nMethod\nBoil the spaghetti.", "Eat it hot."])
        XCTAssertEqual(text, "Miso noodles\nIngredients\n8 oz spaghetti\n2 tbsp white miso\nsalt\nMethod\nBoil the spaghetti.\nEat it hot.")
        let recipe = try XCTUnwrap(RecipeParser.split(text)).recipe
        XCTAssertEqual(recipe.ingredients, ["8 oz spaghetti", "2 tbsp white miso", "salt"])
        XCTAssertEqual(recipe.steps, ["Boil the spaghetti.", "Eat it hot."])
        XCTAssertEqual(ScreenshotText.joined([]), "")
        XCTAssertEqual(ScreenshotText.joined(["a\nb", "c"]), "a\nb\nc")
    }

    // MARK: Editing

    func testEachLineIsKeptAsTyped() {
        var draft = RecipeDraft()
        draft.ingredients = "chicken thighs\n\n  - 2 cups rice \n1.5 kg tomatoes\nchicken thighs"
        draft.steps = "1. Boil the rice\n2. 2 minutes later, add the salt\n10-15 minutes in the oven\n1.5 cups of stock go in\n3."
        XCTAssertEqual(draft.recipe.ingredients, ["chicken thighs", "2 cups rice", "1.5 kg tomatoes", "chicken thighs"])
        XCTAssertEqual(draft.recipe.steps, ["Boil the rice", "2 minutes later, add the salt", "10-15 minutes in the oven", "1.5 cups of stock go in"])
        XCTAssertNil(draft.recipe.servings)
    }

    func testReopeningChangesNothing() {
        let recipe = RecipeDetails(servings: "4 servings", totalTime: "1 hr 15 min", ingredients: ["2 eggs", "salt"], steps: ["Beat.", "Fry."])
        XCTAssertEqual(RecipeDraft(recipe).recipe, recipe)
        var spaced = RecipeDraft(recipe)
        spaced.ingredients += "\n\n"
        XCTAssertEqual(spaced.recipe, recipe, "blank lines aren't a change worth a warning")
    }

    func testClearingEverythingIsAnEmptyRecipe() {
        var draft = RecipeDraft(RecipeDetails(servings: "2 servings", ingredients: ["2 eggs"]))
        draft.ingredients = "\n "
        draft.servings = " "
        XCTAssertEqual(draft.recipe, RecipeDetails())
    }

    func testBareNumbersGetAUnit() {
        var draft = RecipeDraft()
        draft.servings = "4-6"
        draft.time = "25"
        XCTAssertEqual(draft.recipe.servings, "4-6 servings")
        XCTAssertEqual(draft.recipe.totalTime, "25 min")
        draft.servings = "a crowd"
        XCTAssertEqual(draft.recipe.servings, "a crowd")
    }

    func testAddingARecipeKeepsWhatWasTyped() {
        var draft = RecipeDraft()
        draft.ingredients = "chicken thighs"
        draft.servings = "3"
        draft.add(RecipeDetails(servings: "8 servings", totalTime: "30 min", ingredients: ["2 cups rice"], steps: ["Boil."]))
        XCTAssertEqual(draft.recipe, RecipeDetails(servings: "3 servings", totalTime: "30 min", ingredients: ["chicken thighs", "2 cups rice"], steps: ["Boil."]))
    }

    /// The UI test for finishing a recipe starts from this caption.
    func testACaptionWithoutTheRecipe() {
        let parsed = ExtractionPipeline.parse(input: ShareInput(text: "Creamy tuscan chicken dinner, full recipe in my video #recipe"), metadata: nil)
        XCTAssertEqual(parsed.category, .recipe)
        XCTAssertEqual(parsed.details.recipe?.isEmpty, true)
    }
}
