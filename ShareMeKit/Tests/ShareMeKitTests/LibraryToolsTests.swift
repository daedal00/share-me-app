import XCTest
@testable import ShareMeKit

final class LibraryToolsTests: XCTestCase {
    // MARK: Post identity

    func testSamePostHasOneIdentity() {
        let groups = [
            ["https://www.instagram.com/reel/C4x_-/?igsh=1", "https://instagram.com/p/C4x_-", "https://www.instagram.com/chef/reel/C4x_-/"],
            ["https://youtu.be/abc?si=1", "https://www.youtube.com/watch?v=abc&feature=share", "https://m.youtube.com/shorts/abc"],
            ["https://www.tiktok.com/@a/video/12?_t=1", "https://m.tiktok.com/@a/video/12"],
            ["https://www.shop.com/a/?utm_source=x&id=2", "https://shop.com/a?id=2"],
        ]
        let keys = groups.map { Set($0.map { PostIdentity.key(for: URL(string: $0)) }) }
        for key in keys { XCTAssertEqual(key.count, 1, "\(key)") }
        XCTAssertEqual(Set(keys).count, groups.count)
        // A library looks for the saves with this in their address, so none of the same post may be without it.
        for group in groups {
            for one in group {
                let part = PostIdentity.commonPart(of: URL(string: one))
                for other in group { XCTAssertTrue(part.map { other.lowercased().contains($0.lowercased()) } != false, "\(part ?? "") \(other)") }
            }
        }
        XCTAssertEqual(PostIdentity.commonPart(of: URL(string: "https://www.Example.com/caf%C3%A9/lemon-bars?utm_source=x")), "lemon-bars")
        XCTAssertEqual(PostIdentity.commonPart(of: URL(string: "https://www.Example.com/caf%C3%A9/")), "example.com")
        XCTAssertNil(PostIdentity.commonPart(of: URL(string: "tel:911")))
        XCTAssertNil(PostIdentity.key(for: nil))
        XCTAssertNil(PostIdentity.key(for: URL(string: "tel:911")))
    }

    // MARK: Hostile input

    func testOnlyWebLinksSurvive() {
        XCTAssertNil(ShareInput(url: URL(string: "tel:911"), text: "hi").normalized().url)
        XCTAssertNil(ShareInput(url: URL(string: "file:///etc/passwd")).normalized().url)
        XCTAssertNotNil(ShareInput(url: URL(string: "https://a.com/x")).normalized().url)
        XCTAssertEqual(ShareInput(text: String(repeating: "a", count: 50_000)).normalized().text?.count, ShareInput.maximumText)
    }

    // MARK: When AI is worth it

    private func quality(_ text: String) -> ReadQuality {
        ReadQuality.assess(ExtractionPipeline.parse(input: ShareInput(text: text), metadata: nil))
    }

    func testWellWrittenCaptionsNeedNoAI() {
        XCTAssertEqual(quality("Lemon orzo recipe\nIngredients\n1 cup orzo\n2 cups broth\nMethod\n1. Simmer the orzo in broth."), .complete)
        XCTAssertEqual(quality("Best tacos in LA 🌮 📍 Sonoratown, 208 E 8th St, Los Angeles"), .complete)
        XCTAssertEqual(quality("A Sunday reset routine that actually sticks. Open the windows and take a slow walk."), .complete)
        XCTAssertEqual(quality("wow"), .complete)
    }

    func testVagueCaptionsAreThinAndEmptyOnesAreUnreadable() {
        XCTAssertEqual(quality("The creamiest pasta recipe you will make all winter, you simmer it all in one pot and it is so good"), .thin)
        XCTAssertEqual(quality("best recipe ever #recipe"), .nothingToRead)
    }

    // MARK: Scaling

    func testScaling() {
        let cases: [(String, Double, String)] = [
            ("1 cup orzo", 2, "2 cups orzo"),
            ("2 cups broth", 0.5, "1 cup broth"),
            ("1 1/2 cups flour", 2, "3 cups flour"),
            ("1½ tsp salt", 2, "3 tsp salt"),
            ("1/2 cup parmesan", 0.5, "¼ cup parmesan"),
            ("1/3 cup sugar", 2, "⅔ cup sugar"),
            ("2-3 cloves garlic", 2, "4–6 cloves garlic"),
            ("250g flour", 1.5, "375 g flour"),
            ("1 (14 oz) can tomatoes", 2, "2 (14 oz) can tomatoes"),
            ("3 eggs", 0.5, "1½ eggs"),
            ("1 pinch saffron", 3, "3 pinches saffron"),
            ("a handful of basil", 2, "a handful of basil"),
            ("2% milk", 2, "2% milk"),
            ("1-inch piece ginger", 2, "1-inch piece ginger"),
            ("2 large eggs", 2, "4 large eggs"),
        ]
        for (line, factor, expected) in cases {
            XCTAssertEqual(IngredientLine(line).scaled(by: factor), expected, line)
        }
        XCTAssertEqual(IngredientLine("1 1/2 cups flour").scaled(by: 1), "1 1/2 cups flour")
        XCTAssertNil(IngredientLine("1/0 cup nope").amount)
        XCTAssertEqual(IngredientLine("2 servings").scaled(by: 2), "4 servings")
        XCTAssertEqual(IngredientLine("2-3 servings").scaled(by: 2), "4–6 servings")
    }

    // MARK: Groceries

    private func rows(_ lines: [String]) -> [GroceryList.Row] {
        GroceryList.rows(from: lines.map { GroceryList.Entry(id: UUID(), text: $0) })
    }

    func testGroceriesFromDifferentRecipesAddUp() {
        let list = rows(["2 cloves garlic", "3 garlic cloves, minced", "1 cup butter, softened", "2 tablespoons unsalted butter", "1 Tbsp butter",
                         "2 eggs", "1 large egg", "a handful of basil", "1 tomato", "2 tomatoes"])
        let amounts = Dictionary(uniqueKeysWithValues: list.map { ($0.title, $0.amount) })
        XCTAssertEqual(amounts["Garlic"], "5 cloves")
        XCTAssertEqual(amounts["Butter"], "1 cup + 3 tablespoons")
        XCTAssertEqual(amounts["Eggs"], "3")
        XCTAssertEqual(amounts["Tomato"], "3")
        XCTAssertEqual(amounts["Basil"], "a handful")
        XCTAssertEqual(rows(["4 tbsp butter", "1 cup butter"]).map(\.amount), ["1¼ cups"])
        XCTAssertEqual(rows(["1 tsp sugar", "1 tbsp sugar"]).map(\.amount), ["1 tsp + 1 tbsp"])
        XCTAssertEqual(list.count, 5)
        XCTAssertEqual(list.flatMap(\.entryIDs).count, 10)
    }

    func testDifferentThingsStaySeparate() {
        XCTAssertEqual(rows(["1 cup sugar", "1 cup brown sugar", "1 tsp garlic powder", "1 clove garlic"]).count, 4)
    }

    func testAisles() {
        let expected: [(String, Aisle)] = [
            ("Garlic", .produce), ("Garlic powder", .spices), ("Chicken broth", .pantry), ("Chicken thighs", .protein),
            ("Parmesan", .dairy), ("Eggs", .dairy), ("Orzo", .pantry), ("Olive oil", .spices), ("Coconut milk", .pantry),
            ("Eggplant", .produce), ("Sourdough", .bakery), ("Frozen peas", .frozen), ("Basil", .produce), ("Paper towels", .other),
            ("Brown sugar", .pantry), ("Chocolate chips", .pantry), ("Lemon", .produce), ("Baking soda", .pantry),
        ]
        for (name, aisle) in expected { XCTAssertEqual(Aisle.guess(for: name), aisle, name) }
    }

    // MARK: Screenshots

    func testScreenshotBecomesARecipe() {
        let caption = ScreenshotText.caption(from: [
            "9:41", "5G", "87%", "Following", "Lemon butter orzo", "Ingredients", "1 cup orzo", "2 cups chicken broth", "2 tbsp butter",
            "Method", "1. Melt the butter and toast the", "orzo for 2 minutes.", "2. Add broth and simmer until absorbed.",
            "8,102 likes", "View all 95 comments", "2 days ago", "Add a comment...",
        ])
        XCTAssertFalse(caption.contains("likes") || caption.contains("9:41") || caption.contains("comment") || caption.contains("ago"))
        let item = ExtractionPipeline.parse(input: ShareInput(text: caption), metadata: nil)
        XCTAssertEqual(item.category, .recipe)
        XCTAssertEqual(item.title, "Lemon butter orzo")
        XCTAssertEqual(item.details.recipe?.ingredients, ["1 cup orzo", "2 cups chicken broth", "2 tbsp butter"])
        XCTAssertEqual(item.details.recipe?.steps, ["Melt the butter and toast the orzo for 2 minutes.", "Add broth and simmer until absorbed."])
    }

    // MARK: Dates

    func testDateSections() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        let now = at(2026, 3, 20, 1)
        let dates = [at(2026, 3, 21), at(2026, 3, 20, 0), at(2026, 3, 19, 23), at(2026, 3, 15), at(2026, 3, 2), at(2026, 2, 27), at(2025, 12, 31)]
        let groups = DateSection.group(dates, now: now, calendar: calendar) { $0 }
        XCTAssertEqual(groups.map(\.section), [.today, .yesterday, .thisWeek, .thisMonth, .month(year: 2026, month: 2), .month(year: 2025, month: 12)])
        XCTAssertEqual(groups[0].items.count, 2)
        XCTAssertTrue(DateSection.month(year: 2025, month: 12).title(now: now, calendar: calendar).contains("2025"))
        XCTAssertFalse(DateSection.month(year: 2026, month: 2).title(now: now, calendar: calendar).contains("2026"))
    }
}
