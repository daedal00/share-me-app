import XCTest
@testable import ShareMeKit

final class CoverWordsTests: XCTestCase {
    func testPinSuitsTheKindOfPlace() {
        func pin(_ kind: String?) -> String { PlaceDetails(kind: kind).symbolName }
        for (kind, symbol) in [("Café", "cup.and.saucer.fill"), ("Restaurant", "fork.knife"), ("Tacos", "fork.knife"), ("Wine Bar", "wineglass.fill"),
                               ("Nail Salon", "scissors"), ("Hotel", "bed.double.fill"), ("Hotel bar", "wineglass.fill"), ("Bookshop", "book.fill"),
                               ("Museum", "building.columns.fill"), ("Beach", "beach.umbrella.fill"), ("Apartment", "house.fill"), ("Barbershop", "scissors"),
                               ("Rooftop", "mappin"), ("", "mappin")] {
            XCTAssertEqual(pin(kind), symbol, kind)
        }
        XCTAssertEqual(pin(nil), "mappin")
        // Every kind a caption can give has one, except a rooftop, which could be anything.
        for (_, kind) in PlaceParser.kindKeywords where kind != "Rooftop" { XCTAssertNotEqual(pin(kind), "mappin", kind) }
    }

    func testPlainNames() {
        let expected = [
            "1 cup orzo": "orzo", "2 cups chicken broth": "chicken broth", "1 lemon, zested and juiced": "lemon",
            "a handful of basil": "basil", "a small handful of fresh basil": "basil", "3 garlic cloves, minced": "garlic",
            "2 cloves garlic": "garlic", "1 (14 oz) can of coconut milk": "coconut milk", "400g/14oz spaghetti": "spaghetti",
            "2-3 large eggs": "eggs", "juice of 1 lemon": "lemon", "Juice of half a lime": "lime", "boneless skinless chicken thighs": "chicken thighs",
            "1½ cups all-purpose flour": "flour", "1 tsp freshly ground black pepper": "black pepper", "1/2 cup unsalted butter (melted)": "butter",
            "1 lb. ground beef": "ground beef", "SPAGHETTI": "spaghetti", "crème fraîche": "crème fraîche", "Parmesan to serve": "Parmesan",
            "2 tbsp gochujang or sriracha": "gochujang", "• 1 cup jalapeños, sliced": "jalapeños", "scallions": "scallions",
            "250 ml half-and-half": "half-and-half", "1 lb ribeye steak": "ribeye steak", "2 cans chickpeas 🫘": "chickpeas",
        ]
        for (line, name) in expected { XCTAssertEqual(CoverWords.name(line), name, line) }
    }

    func testMessyLinesAreLeftOut() {
        for line in ["For the sauce:", "whatever veggies you have in the fridge", "2", "", "1 cup", "https://example.com/recipe",
                     "add the pasta and stir", "350°F oven", "1 tsp", "see notes below", "my secret blend"] {
            XCTAssertNil(CoverWords.name(line), line)
        }
    }

    func testCoverLines() {
        let cookies = ["1 cup butter", "1 cup brown sugar", "2 eggs", "2 1/4 cups flour", "1 tsp baking soda", "2 cups chocolate chips"]
        XCTAssertEqual(CoverWords.lines(for: cookies), ["Butter", "Brown sugar", "Eggs", "Flour", "Chocolate chips"])
        XCTAssertEqual(CoverWords.lines(for: ["pasta", "salt", "olive oil", "garlic", "1 cup water", "butter"]), ["Pasta", "Garlic", "Butter"])
        // With little else, the plain things are better than nothing.
        XCTAssertEqual(CoverWords.lines(for: ["2 eggs", "salt"]), ["Eggs", "Salt"])
        XCTAssertEqual(CoverWords.lines(for: ["1 egg", "2 eggs", "butter"]), ["Egg", "Butter"])
        XCTAssertNil(CoverWords.lines(for: ["2 eggs", "whatever you have in the fridge right now"]))
        XCTAssertNil(CoverWords.lines(for: []))
    }
}

final class CoverColorTests: XCTestCase {
    private static let white: UInt32 = 0xFFFFFF
    /// The worst things a picture could have behind white text, and a spread of everything else.
    private static let pixels: [UInt32] = [0xFFFFFF, 0x000000, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0x00FFFF, 0xFF00FF, 0x808080]
        + stride(from: UInt32(0), through: 0xFFFFFF, by: 0x0F1E2D)

    private func picture(_ colors: [UInt32]) -> [UInt8] {
        (0..<1024).flatMap { index -> [UInt8] in
            let color = colors[index % colors.count]
            return [UInt8(color >> 16 & 0xFF), UInt8(color >> 8 & 0xFF), UInt8(color & 0xFF), 255]
        }
    }

    func testWhiteTextIsReadableOnEveryPicture() {
        for pixel in Self.pixels {
            for deep in DeepColor.allCases {
                let behind = Contrast.blend(deep.color, HeroShade.behindText, over: pixel)
                XCTAssertGreaterThanOrEqual(Contrast.ratio(Self.white, behind), 4.5, "\(deep) over \(String(pixel, radix: 16))")
            }
            let top = Contrast.blend(0x000000, HeroShade.scrimBehindText, over: pixel)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(Self.white, top), 4.5, "scrim over \(String(pixel, radix: 16))")
        }
        // The second button in a hero is a little lighter than what it sits on.
        for deep in DeepColor.allCases { XCTAssertGreaterThanOrEqual(Contrast.ratio(Self.white, Contrast.blend(Self.white, 0.18, over: deep.color)), 4.5, "\(deep)") }
    }

    func testPapersAreReadable() {
        for paper in Paper.allCases {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(paper.ink, paper.color), 4.5, "\(paper)")
            XCTAssertGreaterThanOrEqual(Contrast.ratio(paper.ink, Contrast.blend(0x000000, 0.1, over: paper.color)), 4.5, "\(paper) button")
        }
        XCTAssertFalse(Paper.lemon.isDark)
        XCTAssertTrue(Paper.herb.isDark)
    }

    func testChoosingADeepColor() {
        XCTAssertEqual(DeepColor.choose(rgba: picture([0xFFFFFF])), .graphite)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0x000000])), .graphite)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0x7F8080])), .graphite)
        XCTAssertEqual(DeepColor.choose(rgba: []), .graphite)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0xFF0000])), .oxblood)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0x00FF00])), .forest)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0x0000FF])), .petrol)
        XCTAssertEqual(DeepColor.choose(rgba: picture([0xFF00FF])), .aubergine)
        // Brown food with nothing else in it, then with a tenth of it herbs.
        XCTAssertEqual(DeepColor.choose(rgba: picture([0xB5702E])), .chestnut)
        XCTAssertEqual(DeepColor.choose(rgba: picture(Array(repeating: 0xB5702E, count: 9) + [0x2EA030])), .forest)
    }

    func testPaperFollowsTheTitleThenTheIngredients() {
        XCTAssertEqual(Paper.match(category: .recipe, title: "One-pan lemon orzo", ingredients: ["basil"]), .lemon)
        XCTAssertEqual(Paper.match(category: .recipe, title: "Weeknight pasta", ingredients: ["1 cup orzo", "2 tomatoes", "basil"]), .tomato)
        XCTAssertEqual(Paper.match(category: .recipe, title: "Miso butter noodles", ingredients: ["8 oz spaghetti", "peanut butter"]), .wheat, "whole words only: a peanut isn't a pea")
        XCTAssertEqual(Paper.match(category: .trip, title: "Lemon road"), .sea)
        XCTAssertEqual(Paper.match(category: .product, title: "Mug"), .stone)
    }
}

final class GlanceTests: XCTestCase {
    private func save(_ category: ItemCategory, _ title: String, url: String? = nil, text: String = "", _ details: ItemDetails = .empty) -> ParsedItem {
        let url = url.flatMap(URL.init(string:))
        return ParsedItem(category: category, title: title, platform: .detect(from: url), sourceURL: url, rawText: text, details: details)
    }

    func testCovers() {
        let recipe = Glance(save(.recipe, "One-pan lemon orzo dinner", ItemDetails(recipe: RecipeDetails(servings: "2 servings", totalTime: "25 min", ingredients: ["1 cup orzo", "1 lemon", "2 tbsp butter"]))))
        XCTAssertEqual(recipe.cover, .words(["Orzo", "Lemon", "Butter"]))
        XCTAssertEqual(recipe.paper, .lemon)
        XCTAssertEqual(recipe.ingredientLine, "Orzo, lemon, butter")
        XCTAssertEqual(recipe.name, "One-pan lemon orzo")
        XCTAssertEqual(Glance(save(.recipe, "Toast", ItemDetails(recipe: RecipeDetails(ingredients: ["bread"])))).cover, .title("Toast"))
        XCTAssertEqual(Glance(save(.place, "Lucali", ItemDetails(place: PlaceDetails(name: "Lucali", city: "Brooklyn", latitude: 40.68, longitude: -74)))).cover, .map(latitude: 40.68, longitude: -74))
        let lucali = Glance(save(.place, "Lucali", ItemDetails(place: PlaceDetails(name: "Lucali", city: "Brooklyn", kind: "Pizza"))))
        XCTAssertEqual(lucali.cover, .place)
        XCTAssertEqual(lucali.name, "Lucali", "two places in one city must not look the same")
        XCTAssertEqual(lucali.placeLine, "Pizza · Brooklyn")
        XCTAssertEqual(Glance(save(.place, "Lucali", ItemDetails(place: PlaceDetails(name: "Lucali", city: " ")))).placeLine, nil)
        XCTAssertEqual(Glance(save(.product, "Mug", ItemDetails(product: ProductDetails(price: "$28", store: "Etsy")))).cover, .price("$28", store: "Etsy"))
        XCTAssertEqual(Glance(save(.product, "Mug")).cover, .title("Mug"))
        XCTAssertEqual(Glance(save(.trip, "PCH", ItemDetails(trip: TripDetails(stops: ["Day 1: San Francisco", "Santa Cruz", "Big Sur", "Santa Barbara", "Los Angeles"])))).cover,
                       .route(["San Francisco", "Santa Cruz", "Big Sur", "Los Angeles"]))
    }

    func testOnlyALink() {
        let reel = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C4x/")), metadata: nil)
        XCTAssertTrue(Glance(reel).isLinkOnly)
        XCTAssertEqual(Glance(reel).name, "Instagram reel")
        XCTAssertEqual(Glance(reel).cover, .link)
        XCTAssertEqual(Glance(reel, note: "The green pasta Mia sent").cover, .note("The green pasta Mia sent"))
        let page = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.example.com/a")), metadata: nil)
        XCTAssertTrue(Glance(page).isLinkOnly)
        XCTAssertEqual(Glance(page).name, "Web link")

        // A name someone typed, a page's own title, or any text at all is more than a link.
        XCTAssertFalse(Glance(save(.recipe, "Green pasta", url: "https://www.instagram.com/reel/C4x/")).isLinkOnly)
        XCTAssertFalse(Glance(save(.idea, "Idea from Instagram", url: "https://www.instagram.com/reel/C4x/", text: "so good")).isLinkOnly)
        XCTAssertFalse(Glance(save(.idea, "Untitled idea")).isLinkOnly)
        // Sent from Instagram without a link or a caption.
        let bare = Glance(ParsedItem(category: .idea, title: "Reel from Instagram", platform: .instagram))
        XCTAssertTrue(bare.isLinkOnly)
        XCTAssertEqual(bare.name, "Instagram reel")
        XCTAssertTrue(ReadQuality.needsCaption(ParsedItem(category: .idea, title: "Reel from Instagram", platform: .instagram)))
        XCTAssertFalse(ReadQuality.needsCaption(ParsedItem(category: .idea, title: "Untitled idea", platform: .text)))
        XCTAssertFalse(Glance(save(.recipe, "Recipe from Instagram", url: "https://www.instagram.com/reel/C4x/", ItemDetails(recipe: RecipeDetails(ingredients: ["2 eggs"])))).isLinkOnly)
    }
}

final class FactsTests: XCTestCase {
    func testTimes() {
        for (text, value, label) in [("25 min", "25", "minutes"), ("1 hr 10 min", "1:10", "hours"), ("1 hr 5 min", "1:05", "hours"), ("1 hr", "1", "hour"),
                                     ("2-3 hours", "2-3", "hours"), ("10-15 min", "10-15", "minutes"), ("1.5 hours", "1.5", "hours"), ("overnight", "overnight", "time")] {
            XCTAssertEqual(Facts.time(text).value, value)
            XCTAssertEqual(Facts.time(text).label, label)
        }
        XCTAssertEqual(Facts.time("1 hr 10 min").spoken, "1 hr 10 min")
    }

    func testServings() {
        XCTAssertEqual(Facts.servings("4 servings"), Fact(value: "4", label: "servings"))
        XCTAssertEqual(Facts.servings("1 servings").label, "serving")
        XCTAssertEqual(Facts.servings("4-6 servings").value, "4-6")
        XCTAssertEqual(Facts.servings("12 cookies").label, "cookies")
        XCTAssertEqual(Facts.servings("a crowd").value, "a crowd")
    }

    func testFoundInASharedPost() {
        func item(_ category: ItemCategory, _ details: ItemDetails) -> ParsedItem {
            ParsedItem(category: category, title: "Test", platform: .web, details: details)
        }
        let recipe = item(.recipe, ItemDetails(recipe: RecipeDetails(ingredients: ["1 egg"], steps: ["Boil", "Peel"])))
        XCTAssertEqual(Facts.found(in: recipe).map { "\($0.value) \($0.label)" }, ["1 ingredient", "2 steps"])
        XCTAssertEqual(Facts.found(in: item(.recipe, ItemDetails())), [])
        XCTAssertEqual(Facts.found(in: item(.product, ItemDetails(product: ProductDetails(price: "$20")))).map(\.value), ["$20"])
        let trip = item(.trip, ItemDetails(trip: TripDetails(stops: ["Porto", "Lisbon"], durationDays: 3)))
        XCTAssertEqual(Facts.found(in: trip).map { "\($0.value) \($0.label)" }, ["3 days", "2 stops"])
        XCTAssertEqual(Facts.found(in: item(.place, ItemDetails())), [])
    }

    func testIngredientColumns() {
        func columns(_ text: String, _ factor: Double = 1) -> [String?] { let c = IngredientLine(text).columns(scaledBy: factor); return [c.amount, c.name] }
        XCTAssertEqual(columns("1/2 cup parmesan"), ["½ cup", "parmesan"])
        XCTAssertEqual(columns("1 cup orzo", 2), ["2 cups", "orzo"])
        XCTAssertEqual(columns("1 lemon, zested and juiced"), ["1", "lemon, zested and juiced"])
        XCTAssertEqual(columns("2-3 cloves garlic", 2), ["4–6 cloves", "garlic"])
        XCTAssertEqual(columns("200g / 7 oz pasta", 2), ["400 g", "/ 14 oz pasta"])
        XCTAssertEqual(columns("1 or 2 chiles", 2), [nil, "1 or 2 chiles"])
        XCTAssertEqual(columns("a handful of basil", 2), [nil, "a handful of basil"])
    }

    func testSavedDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
        let now = date(2026, 12, 22) // a Tuesday
        for (saved, phrase) in [(date(2026, 12, 22), "today"), (date(2026, 12, 21), "yesterday"), (date(2026, 12, 20), "Sunday"), (date(2026, 10, 3), "Oct 3"), (date(2025, 10, 3), "Oct 3, 2025")] {
            XCTAssertEqual(SavedDate.phrase(saved, now: now, calendar: calendar), phrase)
        }
    }
}

final class LibraryLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_940_800) // Dec 22, 2026, noon UTC
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Saves by how many days ago they were made.
    private func sections(_ days: [Int], columns: Int = 2, leads: Bool = false) -> [LibraryLayout.Section<Int>] {
        LibraryLayout.sections(days, columns: columns, now: now, calendar: calendar, date: { now.addingTimeInterval(-86_400 * Double($0)) }, leads: { _ in leads })
    }

    func testSmallDatesAreShownTogether() {
        XCTAssertEqual(sections([0, 0]).map(\.title), [nil])
        XCTAssertEqual(sections([0, 0, 0, 0]).map(\.title), ["Today"])
        XCTAssertEqual(sections([0, 1, 3, 4]).map(\.title), ["Recent"])
        // Three today and one yesterday, then a full October, then two older ones that join it.
        let result = sections([0, 0, 0, 1, 60, 61, 62, 63, 100, 101])
        XCTAssertEqual(result.map(\.count), [4, 6])
        XCTAssertEqual(result.first?.title, "Recent")
        XCTAssertEqual(result.last?.title, DateSection.of(now.addingTimeInterval(-86_400 * 101), now: now, calendar: calendar).title(now: now, calendar: calendar))
        for group in result { XCTAssertGreaterThanOrEqual(group.count, LibraryLayout.smallestSection) }
        XCTAssertTrue(sections([]).isEmpty)
    }

    /// Search shows what's left after a line in the middle as more of the same list, so one left over isn't large.
    func testTheRestOfAListStaysSmall() {
        let rest = LibraryLayout.sections([0], columns: 2, grouped: false, isRest: true, date: { _ in now }, leads: { _ in false })
        XCTAssertEqual(rest.first?.rows.map(\.isLead), [false])
        let alone = LibraryLayout.sections([0], columns: 2, grouped: false, date: { _ in now }, leads: { _ in false })
        XCTAssertEqual(alone.first?.rows.map(\.isLead), [true])
    }

    func testTheStartOfALibraryIsCutFromTheRest() {
        for columns in [1, 2] {
            for leads in [true, false] {
                for count in [0, 1, 3, 5, 16, 800] {
                    let saves = Array(0..<count)
                    // All of one day, so they're one long section.
                    let all = LibraryLayout.sections(saves, columns: columns, now: now, calendar: calendar, date: { _ in now }, leads: { _ in leads })
                    let cut = LibraryLayout.cut(all)
                    let name = "\(count) saves, \(columns) columns, leads \(leads)"
                    XCTAssertEqual((cut.first + cut.rest).flatMap(\.rows).flatMap(\.items), saves, name)
                    let rows = all.first?.rows.count ?? 0
                    XCTAssertEqual(cut.first.flatMap(\.rows).count, rows > 4 ? 3 : rows, name)
                    XCTAssertEqual(cut.isMidSection, rows > 4, name)
                    if cut.isMidSection {
                        XCTAssertEqual(cut.first.first?.title, all.first?.title, name)
                        XCTAssertNil(cut.rest.first?.title, name)
                        XCTAssertLessThanOrEqual(cut.first.flatMap(\.rows).flatMap(\.items).count, 8, name)
                    }
                }
            }
        }
    }

    /// The first date is kept whole when there's little of it, and the other dates follow as they are.
    func testOnlyTheFirstDateIsCut() {
        let all = sections([0, 0, 0, 0, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69])
        let cut = LibraryLayout.cut(all)
        XCTAssertEqual(cut.first.map(\.title), [all.first?.title])
        XCTAssertEqual(cut.rest.map(\.title), all.dropFirst().map(\.title))
        XCTAssertFalse(cut.isMidSection)
        // One more row than the limit stays, so no row is left alone below what comes in between.
        XCTAssertFalse(LibraryLayout.cut(sections([0, 0, 0, 0, 0, 0, 0, 0])).isMidSection)
        XCTAssertTrue(LibraryLayout.cut(sections([0, 0, 0, 0, 0, 0, 0, 0, 0])).isMidSection)
    }

    func testRowsKeepEverythingInOrder() {
        for count in 1...9 {
            for leads in [true, false] {
                let rows = LibraryLayout.rows(Array(0..<count), columns: 2, leads: { _ in leads })
                XCTAssertEqual(rows.flatMap(\.items), Array(0..<count))
                XCTAssertEqual(rows.filter { $0.items.count == 1 && !$0.isLead }.count, (count - (leads ? 1 : 0)) % 2, "only the last can be alone")
            }
        }
        XCTAssertEqual(sections([0]).first?.rows.first?.isLead, true, "a single save is shown large whatever it is")
        XCTAssertEqual(sections([0, 0, 0, 0], columns: 1).first?.rows.count, 4)
        let results = LibraryLayout.sections([0, 40, 400], columns: 2, grouped: false, now: now, calendar: calendar,
                                             date: { now.addingTimeInterval(-86_400 * Double($0)) }, leads: { _ in false })
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first?.title)
    }
}
