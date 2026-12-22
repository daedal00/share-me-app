import XCTest
@testable import ShareMeKit

/// Shared text comes from strangers. None of it may freeze the app or the share sheet.
final class HostileTextTests: XCTestCase {
    private static let size = ShareInput.maximumText

    /// `piece` over and over, between a start and an end that make a pattern try hard and fail.
    private static func wall(_ piece: String, _ start: String = "", _ end: String = "") -> String {
        start + String(repeating: piece, count: size / max(piece.count, 1)) + end
    }

    static let texts: [(String, String)] = [
        ("spaces after a heading", wall(" ", "ingredients", "x\u{2028}y")),
        ("tabs and spaces", wall(" \t\u{A0}", "Ingredients", "x")),
        ("spaces", wall(" ", "a", "b")), ("spaces after a number", wall(" ", "1", "x")), ("spaces after a day", wall(" ", "Day 1", "x")),
        ("spaces after a pin", wall(" ", "📍", "x")), ("spaces after at", wall(" ", "at", "x")), ("blank lines", wall("\n", "Ingredients", "x")),
        ("line separators", wall("\u{2028}", "a", "b")), ("digits", wall("1")), ("spaced digits", wall("1 ")), ("dashed digits", wall("1-")),
        ("commas and digits", wall("1,")), ("thousands", wall(",000", "1")), ("fractions", wall("1/")), ("fraction signs", wall("½")),
        ("brackets", wall("(")), ("closed brackets", wall("(1 oz) ")), ("heading brackets", wall("(", "Ingredients ")), ("dollars", wall("$1,000,")),
        ("dollar signs", wall("$")), ("euros", wall("1 €")), ("words", wall("a ")), ("one word", wall("a")), ("capitals", wall("A")),
        ("capitalized words", wall("Aa ", "tried ")), ("visits", wall("tried Aa in ")), ("took to", wall("took a ")), ("streets", wall("1 a-a.a ")),
        ("street words", wall("1 A St ")), ("rue", wall("rue a ")), ("pins", wall("📍 A\n")), ("pins on one line", wall("📍A, ")),
        ("arrows", wall("→")), ("spaced arrows", wall("  > ")), ("angle brackets", wall(">", "a", "b")), ("dashes", wall("- ")), ("spaced dashes", wall("A - ")),
        ("bullets", wall("•")), ("inline bullets", wall("a • ")), ("bulleted amounts", wall("1 cup a • ")), ("stops", wall(".")), ("sentences", wall("a. ")),
        ("ellipses", wall("… ")), ("colons", wall(":")), ("labels", wall("a: ")), ("days", wall("Day 1-2: A\n")), ("days on one line", wall("Day 1 to 2 ")),
        ("list", wall("1 cup a, ", "x: ")), ("amounts", wall("1 cup a\n")), ("steps", wall("1. Mix it\n")), ("step headings", wall("Method: a. ")),
        ("headings", wall("! Ingredients: ")), ("plus", wall("1 cup plus 2 tbsp ")), ("per", wall("1 oz each ")), ("tags", wall("#a ")), ("hashes", wall("#")),
        ("mentions", wall("@a.")), ("ats", wall("@")), ("quotes", wall("\"", "a on Instagram: ")), ("likes", wall("1,", "", " likes, 1 comments - a on b: \"")),
        ("on Instagram", wall("a on Instagram: \"")), ("TikTok suffix", wall("| TikTok ", "", "x")), ("YouTube suffix", wall(" - YouTube", "", "x")),
        ("pictures", wall("🍝")), ("keycaps", wall("1️⃣")), ("joined emoji", wall("👩‍👩‍👧")), ("flags", wall("🇰🇷")), ("combining marks", wall("\u{301}", "e")),
        ("zero width", wall("\u{200B}")), ("links", wall("https://a ")), ("entities", wall("&amp;")), ("Korean", wall("김치 1")), ("Korean words", wall("재료 ")),
        ("time", wall("ready in 1 ")), ("minutes", wall("1 min ")), ("serves", wall("serves 1 to ")), ("ranges", wall("1 to 2 ")), ("best", wall("best ")),
        ("best colon", wall("best ", "", ": a")), ("dinner", wall("a dinner ")), ("check out", wall("a ", "check out ")), ("save", wall("save this ")),
        ("null", wall("\0")), ("right to left", wall("\u{202E}a")), ("inches", wall("1 1/2 ")), ("percent", wall("1% ")), ("ago", wall("1 ")),
    ]

    /// Generous: on an ordinary machine the slowest takes a small part of this, even in a debug build.
    private static let limit = 4.0

    func testNoTextIsSlow() {
        var slowest = (time: 0.0, name: "")
        for (name, text) in Self.texts {
            func time(_ what: String, _ work: () -> Void) {
                let start = Date()
                work()
                let time = Date().timeIntervalSince(start)
                if time > slowest.time { slowest = (time, "\(what), \(name)") }
                XCTAssertLessThan(time, Self.limit, "\(what), \(name)")
            }
            time("pipeline recipe") { _ = ExtractionPipeline.parse(input: ShareInput(text: text), metadata: nil, categoryOverride: .recipe) }
            time("page") { _ = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/a/")), metadata: LinkMetadata(title: text, description: text)) }
            time("split") { _ = RecipeParser.split(text) }
            time("place") { _ = PlaceParser.parse(text: text, url: nil, title: text) }
            time("product") { _ = ProductParser.parse(text: text, url: nil, metadata: nil) }
            time("trip") { _ = TripParser.parse(text) }
            time("classifier") { _ = Classifier.classify(text: text, url: nil) }
            time("ingredient") { _ = IngredientLine(text).scaled(by: 2) }
            time("groceries") { _ = GroceryList.rows(from: [GroceryList.Entry(id: UUID(), text: text), GroceryList.Entry(id: UUID(), text: "1 cup " + text)]) }
            time("dish name") { _ = RecipeParser.dishName(from: [text]) }
            time("short title") { _ = ShortTitle.make(text) }
            time("cover") { _ = Glance(ParsedItem(category: .recipe, title: text, platform: .text, details: ItemDetails(recipe: RecipeDetails(ingredients: [text, "1 cup " + text])))) }
            time("screenshot") { _ = ScreenshotText.caption(from: [text, text]) }
            time("draft") { _ = RecipeDraft(RecipeDetails(ingredients: [text], steps: [text])).recipe }
        }
        print("TIME slowest: \(slowest.name) \(slowest.time)")
    }

    /// Not-a-number coordinates can't be saved as JSON, and a map may refuse them.
    func testMapLinksKeepOnlyRealCoordinates() {
        for pair in ["nan,nan", "inf,0", "999,0", "0,-181", "1e400,2"] {
            let place = PlaceParser.parse(text: "", url: URL(string: "https://maps.apple.com/?q=Cafe&ll=\(pair)"), title: nil)
            XCTAssertNil(place.latitude, pair)
            XCTAssertNil(place.longitude, pair)
        }
    }
}
