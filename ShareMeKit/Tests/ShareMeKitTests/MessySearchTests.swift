#if DEBUG
import XCTest
@testable import ShareMeKit

/// Search over `MessyLibrary`, in the words someone might use weeks later. All of it was made up by AI assistants, so it
/// finds problems and proves nothing about people.
final class MessySearchTests: XCTestCase {
    typealias Search = (words: String, key: String)

    /// From the experiment that found search wanting: ten for each way a save arrives.
    static let experiment: [Search] = [
        ("white kitchen with wood shelves", "c1"), ("pasta place in chicago", "c2"), ("the high protein breakfast", "c3"), ("jacket like the one from the bear", "c4"),
        ("stretch for lower back pain", "c5"), ("tiny tattoo behind the ear", "c6"), ("hotel in mexico with the pool", "c7"), ("how to get rid of fungus gnats", "c8"),
        ("gift for my sister candle", "c9"), ("easy crochet hat", "c10"),
        ("apartment under 2000 with laundry", "s1"), ("concert in march", "s2"), ("sunscreen my friend recommended", "s3"), ("running shoes on sale", "s4"),
        ("wifi password at the cabin", "s5"), ("banana bread recipe from grandma", "s6"), ("book about octopus", "s7"), ("quote about grief", "s8"),
        ("haircut place phone number", "s9"), ("desk setup monitor arm", "s10"),
        ("red nails", "p1"), ("blue couch", "p2"), ("short brown hair with bangs", "p3"), ("that green dress", "p4"), ("bathroom tile", "p5"),
        ("wedding flowers", "p6"), ("cake for the birthday", "p7"), ("black boots", "p8"), ("cat tattoo", "p9"), ("bookshelf wall", "p10"),
    ]

    /// Links that came alone. Nothing says what they are, so only the line about unnamed saves can help.
    static let bare: [Search] = ["chrome nails", "ramen in los angeles", "balcony garden", "leg workout", "curtain bangs", "lamp from ikea", "tiramisu",
                                 "japan itinerary", "sourdough starter", "wide leg jeans"].enumerated().map { ($1, "b\($0 + 1)") }

    /// Held back: written before search was changed for this library, and never looked at one by one while changing it.
    static let held: [Search] = [
        ("how to center clay", "c11"), ("cleaning white trainers", "c12"), ("chess trick with the knight", "c13"), ("kid not sleeping", "c14"),
        ("saving money spreadsheet", "c15"), ("waterproofing my tent", "c16"), ("how to cook steak", "c17"), ("dying houseplant", "c18"),
        ("easy guitar songs", "c19"), ("taking better photos indoors", "c20"),
        ("puppy vaccine dates", "s11"), ("toddler story hour", "s12"), ("boat times to the island", "s13"), ("hike we can bring the dog", "s14"),
        ("astrophotography settings", "s15"), ("sewing class", "s16"),
        ("red bike", "p11"), ("fish tank", "p12"), ("skiing photo", "p13"), ("board game night", "p14"),
    ]

    /// Nothing in the library is what these look for, so none should seem to have been found for sure.
    static let nothing = ["kayak rental", "piano teacher", "scuba certification", "mortgage rates", "surf lessons", "escape room downtown", "car seat installation",
                          "parrot cage", "knife sharpening", "marathon training plan", "fondue set", "tax return deadline", "snowboard wax", "horse riding lessons",
                          "violin bow repair", "motorcycle helmet", "wine fridge", "baby shower games", "passport renewal", "solar panel quote"]

    static let saves = MessyLibrary.saves
    private static let ids = saves.map { _ in UUID() }
    private static let keys = Dictionary(uniqueKeysWithValues: zip(ids, saves.map(\.key)))

    static func documents(_ saves: [MessyLibrary.Save], _ ids: [UUID]) -> [SearchDocument] {
        zip(saves, ids).map { save, id in
            SearchDocument(id: id, item: save.item, note: save.note, collections: save.collections, picture: save.picture,
                           dates: [SearchLibrary.now.addingTimeInterval(-Double(save.daysAgo) * 86_400)])
        }
    }

    static let index = SearchIndex(documents(saves, ids))

    static func find(_ words: String) -> (keys: [String], isWeak: Bool) {
        let found = index.find(words, now: SearchLibrary.now, calendar: SearchLibrary.calendar)
        return (found.ids.map { keys[$0]! }, found.isWeak)
    }

    /// How many are in the first five, and how many other saves are shown in the first three.
    static func score(_ searches: [Search]) -> (found: Int, others: Int, misses: [String]) {
        var found = 0, others = 0, misses: [String] = []
        for search in searches {
            let result = find(search.words).keys
            let place = result.firstIndex(of: search.key)
            others += result.prefix(3).filter { $0 != search.key }.count
            if let place, place < 5 { found += 1 } else { misses.append("\(search.words): \(place.map { "number \($0 + 1)" } ?? "not found") of \(result.count)") }
        }
        return (found, others, misses)
    }

    func testTheLibraryIsWhatItSays() {
        XCTAssertEqual(Self.saves.count, 800)
        let keys = Self.saves.map(\.key).filter { !$0.isEmpty }
        XCTAssertEqual(Set(keys).count, keys.count)
        for search in Self.experiment + Self.bare + Self.held { XCTAssertTrue(keys.contains(search.key), search.words) }
        XCTAssertEqual([Self.experiment.count, Self.bare.count, Self.held.count], [30, 10, 20])
    }

    func testTheExperimentsSearches() {
        let score = Self.score(Self.experiment), bare = Self.score(Self.bare)
        print("MESSY experiment: \(score.found) of 30 in the first five, \(score.others) other saves in the first three; bare links \(bare.found) of 10")
        score.misses.forEach { print("MESSY   miss \($0)") }
        XCTAssertGreaterThanOrEqual(score.found, 27)
    }

    /// Only the numbers: seeing which ones miss would be the start of tuning for them.
    func testHeldBackSearches() {
        let score = Self.score(Self.held)
        print("MESSY held back: \(score.found) of 20 in the first five, \(score.others) other saves in the first three")
        XCTAssertGreaterThanOrEqual(score.found, 16)
    }

    func testSearchesWithNoRightAnswer() {
        let results = Self.nothing.map { (words: $0, result: Self.find($0)) }
        let sure = results.filter { !$0.result.isWeak }.map(\.words)
        let shown = results.reduce(0) { $0 + min(3, $1.result.keys.count) }
        print("MESSY no answer: \(sure.count) of \(results.count) look sure \(sure), \(shown) wrong saves in the first three")
        XCTAssertEqual(sure, [])
    }

    /// The aim is 50 ms a search in a release build. A debug build is many times slower, so this only catches what's far off.
    func testThreeThousandSavesAreQuick() {
        let saves = (0..<3000).map { Self.saves[$0 % Self.saves.count] }
        var start = Date()
        let index = SearchIndex(Self.documents(saves, saves.map { _ in UUID() }))
        let building = Date().timeIntervalSince(start)
        let searches = (Self.experiment + Self.bare + Self.held).map(\.words) + Self.nothing
        var slowest = 0.0, total = 0.0
        for words in searches {
            start = Date()
            _ = index.find(words, now: SearchLibrary.now, calendar: SearchLibrary.calendar)
            let time = Date().timeIntervalSince(start)
            (slowest, total) = (max(slowest, time), total + time)
        }
        print("MESSY speed: 3000 saves built in \(Int(building * 1000)) ms, a search \(total / Double(searches.count) * 1000) ms, the slowest of \(searches.count) \(slowest * 1000) ms")
        XCTAssertLessThan(slowest, 2)
    }
}
#endif
