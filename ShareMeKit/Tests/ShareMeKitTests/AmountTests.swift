import XCTest
@testable import ShareMeKit

final class AmountTests: XCTestCase {
    func testWaysOfWritingAnAmount() {
        let cases: [(String, Double, String)] = [
            ("1-1/2 cups flour", 2, "3 cups flour"),
            ("1–½ cups flour", 2, "3 cups flour"),
            ("1 and 1/2 cups flour", 2, "3 cups flour"),
            ("1 1⁄2 cups flour", 2, "3 cups flour"),
            ("1/2-3/4 cup milk", 2, "1–1½ cups milk"),
            ("1 to 1 1/2 cups stock", 2, "2–3 cups stock"),
            ("1,000 g flour", 2, "2000 g flour"),
            ("1,000 g flour", 0.5, "500 g flour"),
            ("1,5 kg Äpfel", 2, "3 kg Äpfel"),
            ("0,125 l Milch", 2, "0.25 l Milch"),
            ("1.5 lbs chicken", 2, "3 lbs chicken"),
            ("2 T butter", 2, "4 T butter"),
            ("2 c. flour", 2, "4 c flour"),
            ("0.015 kg yeast", 2, "0.03 kg yeast"),
            // Every amount in the line is a total.
            ("1 cup plus 2 tbsp sugar", 2, "2 cups plus 4 tbsp sugar"),
            ("200g / 7 oz pasta", 2, "400 g / 14 oz pasta"),
            ("250g/2 cups flour", 2, "500 g /4 cups flour"),
            ("1–2 cups (240–480 ml) stock", 2, "2–4 cups (480–960 ml) stock"),
            ("1 cup (240 ml) milk", 0.5, "½ cup (120 ml) milk"),
            ("1 cup (2 sticks) butter", 2, "2 cups (4 sticks) butter"),
            ("1 cup sugar, divided", 2, "2 cups sugar, divided"),
            // The size of each one stays.
            ("1 14-oz can tomatoes", 2, "2 14-oz can tomatoes"),
            ("2 x 400g tins tomatoes", 2, "4 x 400g tins tomatoes"),
            ("1 can (14 oz) chickpeas", 2, "2 cans (14 oz) chickpeas"),
            ("4 chicken breasts, 6 oz each", 2, "8 chicken breasts, 6 oz each"),
            ("1 cup 2% milk", 2, "2 cups 2% milk"),
            ("1 lb beef, in 1-inch cubes", 2, "2 lb beef, in 1-inch cubes"),
        ]
        for (line, factor, expected) in cases {
            XCTAssertEqual(IngredientLine(line).scaled(by: factor), expected, line)
        }
    }

    func testAmbiguousAmountsAreLeftAlone() {
        for line in ["1,500 kg potatoes", "1.500 g Mehl", "1 500 g flour", "1 onion (200 g)", "100/200 g flour", "3 large eggs (about 150g)", "10 shrimp (16/20 count)", "1 cup rice (see note 2)", "1 egg + 1 yolk", "2 eggs, beaten with 1 tbsp water",
                     "8 oz block cheddar", "11/2 cups flour", "3-2 cups flour", "1 or 2 chiles", "1 lemon, plus 1 for serving", "200g-250g flour",
                     "1 and a half cups milk", "3. eggs", "1.5.2 cups", "1,0000 g rice", "80/20 beef"] {
            XCTAssertEqual(IngredientLine(line).scaled(by: 2), line)
            XCTAssertNil(IngredientLine(line).amount, line)
        }
    }

    func testSaysWhichLinesTheCookHasToScale() {
        for line in ["1 onion (200 g)", "8 oz block cheddar", "Juice of 1 lemon", "1 or 2 chiles"] {
            XCTAssertTrue(IngredientLine(line).needsScalingByHand, line)
        }
        for line in ["2 cups flour", "1 (14 oz) can tomatoes", "Salt to taste", "2% milk", "1-inch piece ginger", "a handful of basil"] {
            XCTAssertFalse(IngredientLine(line).needsScalingByHand, line)
        }
    }

    func testUnscaledLinesSaySoOnlyWhenItMatters() {
        XCTAssertEqual(IngredientLine("1 or 2 chiles").scalingNote(for: 0.5), "Amount for 1×")
        XCTAssertNil(IngredientLine("1 or 2 chiles").scalingNote(for: 1))
        XCTAssertNil(IngredientLine("2 cups flour").scalingNote(for: 2))
        XCTAssertNil(IngredientLine("a handful of basil").scalingNote(for: 3))
        // The UI test relies on this caption.
        let parsed = RecipeParser.split("Ingredients: 2 eggs, 1 or 2 chiles, 1 avocado. Toast the bread and smash the avocado on top.")
        XCTAssertEqual(parsed?.recipe.ingredients, ["2 eggs", "1 or 2 chiles", "1 avocado"])
    }

    func testTheNoteGoesAlongToGroceries() {
        let lines = ["1 or 2 chiles, sliced", "Juice of 1 lemon", "2 cups flour"].map { IngredientLine($0).scaledWithNote(by: 2) }
        XCTAssertEqual(lines, ["1 or 2 chiles, sliced (amount for 1×)", "Juice of 1 lemon (amount for 1×)", "4 cups flour"])
        let rows = GroceryList.rows(from: (lines + ["1 lemon"]).map { GroceryList.Entry(id: UUID(), text: $0) })
        XCTAssertEqual(rows.map(\.title), [lines[0], lines[1], "Flour", "Lemon"])
        XCTAssertEqual(IngredientLine("1 or 2 chiles").scaledWithNote(by: 1), "1 or 2 chiles")
    }

    /// Numbers a person would never type, which must not crash anything.
    func testNoNumberIsTooBig() {
        let nines = String(repeating: "9", count: 400)
        for number in ["99999999999999999999999", nines, "1e999", "inf", "nan", "1/0", "0/0", "\(nines)/\(nines)", "999,999,999.999", "999999",
                       "1.\(nines)", "٣", "९९", "⁹", "½½", "-5", "NaN-3"] {
            for line in ["\(number) cups rice", "\(number) rice", "1-\(number) cups rice", "1 cup plus \(number) tbsp rice", "2 (\(number) oz) cans rice"] {
                for factor in [0, -1, 0.5, 3, 1e308, .infinity, .nan] { _ = IngredientLine(line).scaled(by: factor) }
                _ = groceries([line, line, "1 cup rice"])
                _ = RecipeParser.split("Ingredients\n\(line)\nMethod\n\(number). Cook")
            }
        }
        for value in [0, -3.5, 1e19, 1e308, .infinity, -.infinity, .nan] as [Double] { _ = IngredientLine.format(value, unit: "cups") }
        XCTAssertNil(IngredientLine("99999999999999999999999 cups rice").amount)
    }

    private func groceries(_ lines: [String]) -> [String] {
        GroceryList.rows(from: lines.map { GroceryList.Entry(id: UUID(), text: $0) }).map { row in row.amount.map { "\(row.title): \($0)" } ?? row.title }
    }

    func testGroceriesUseTheSameArithmetic() {
        XCTAssertEqual(groceries(["1-1/2 cups flour", "1 cup flour"]), ["Flour: 2½ cups"])
        XCTAssertEqual(groceries(["1,000 g flour", "500 g flour"]), ["Flour: 1500 g"])
        XCTAssertEqual(groceries(["1 cup plus 2 tbsp sugar"]), ["Sugar: 1 cup + 2 tbsp"])
        XCTAssertEqual(groceries(["1 cup plus 2 tbsp sugar", "1 cup sugar"]), ["Sugar: 2 cups + 2 tbsp"])
        XCTAssertEqual(groceries(["1 cup flour, plus 2 tbsp for dusting", "1 cup flour"]), ["Flour: 2 cups + 2 tbsp"])
        XCTAssertEqual(groceries(["200g / 7 oz pasta", "100 g pasta"]), ["Pasta: 300 g"])
        XCTAssertEqual(groceries(["1 (14 oz) can tomatoes", "1 14-oz can tomatoes", "1 can tomatoes"]), ["Tomatoes: 2 (14 oz) cans + 1 can"])
        XCTAssertEqual(groceries(["2 T butter", "1 tbsp butter"]), ["Butter: 3 T"])
        XCTAssertEqual(groceries(["1 cup 2% milk", "1 cup 2% milk"]), ["2% milk: 2 cups"])
    }

    /// "1 onion (200 g)" twice is two onions, so neither may disappear into the other.
    func testAmbiguousLinesKeepTheirOwnRow() {
        XCTAssertEqual(groceries(["1 onion (200 g)", "1 onion (200 g)", "1 onion"]), ["1 onion (200 g)", "1 onion (200 g)", "Onion: 1"])
        XCTAssertEqual(groceries(["Juice of 1 lemon", "Juice of 1 lemon"]), ["Juice of 1 lemon", "Juice of 1 lemon"])
        XCTAssertEqual(groceries(["1 tsp each: cumin, salt", "1 tsp salt"]), ["1 tsp each: cumin, salt", "Salt: 1 tsp"])
        XCTAssertEqual(groceries(["Salt", "salt to taste"]), ["Salt"])
    }

    /// The list stores scaled lines, so what `scaled` writes has to read back as the same amount.
    func testScaledLinesReadBack() {
        for (line, amount) in [("1-1/2 cups flour", 3.0), ("2-3 cloves garlic", 4), ("1 (14 oz) can tomatoes", 2), ("1,000 g flour", 2000),
                               ("1 cup plus 2 tbsp sugar", 2), ("1/3 cup oil", 2.0 / 3)] {
            XCTAssertEqual(IngredientLine(IngredientLine(line).scaled(by: 2)).amount ?? 0, amount, accuracy: 0.001, line)
        }
    }
}
