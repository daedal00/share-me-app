#if DEBUG
import XCTest
@testable import ShareMeKit

/// What's offered to a new collection, over `MessyLibrary`, all of it invented. Which saves belong to a name is a judgment
/// written here by an AI assistant, so this finds problems and proves nothing about people.
final class CollectionSubjectTests: XCTestCase {
    /// A name, and what a save that belongs there says somewhere. Nil where nothing in the library does.
    private static let names: [(name: String, belongs: String?)] = [
        ("Lisbon in June", "lisbon"), ("Books to buy", "fantasy books|읽은 책|libros cortos|novelas|midnight library|에세이|audiobooks|sci-fi|reading journal|normal people|cozy myster|eight-armed"),
        ("Nails", "nail|네일|uñas|gloss bar"), ("Nail ideas for the wedding", "cherry nails"), ("Tokyo trip", "japan 2027|tokyo"), ("Japan 2027", "japan"),
        ("My kitchen reno", "kitchen|cocina"), ("Houseplants", "plant|pothos|cactus|succulent|다육|관엽|orqu|potus|propagation|monstera|herb garden|overwatering|tomato"),
        ("Gift ideas for mum", "gift"), ("Running shoes", "running|cirrus"), ("Desk setup", "desk|monitor"), ("Tattoo ideas", "tattoo"), ("Date nights", "date night"),
        ("Dinner recipes", "orzo|떡볶이|curry|noodles|salmon|된장|김치|arroz|tomato soup|tortilla|shrimp|ribeye"),
        ("Fall outfits", "jacket|cardigan|blazer|trousers|코트|vestido|boots|skirt|니트|capsule|scarf|tank|tote|outfit|beacon|camiseta|sneakers"),
        ("Haircut ideas", "hair|cut|컷|bob|trenzas|mechas|ponytail|bangs|bun|scalp|balayage"), ("Camping this summer", "camping|tent"),
        ("Seoul cafes", "커피|성수|seoul"), ("Jeju in October", "제주|jeju"), ("Crochet projects", "crochet"), ("Things to read", nil), ("Wedding", "wedding"),
        ("Baking", "cookie|banana|cottage cheese|bake"), ("Madrid", "madrid|reina|rastro"), ("Ramen places", "ramen"), ("Coffee", "coffee|커피|devoción"),
        ("Road trip", "road trip|coast"), ("Kayaking trip", nil), ("Piano practice", nil), ("Scuba 2027", nil),
    ]

    private static let saves = MessyLibrary.saves
    private static let ids = saves.map { _ in UUID() }
    private static let byID = Dictionary(uniqueKeysWithValues: zip(ids, saves))
    private static let index = SearchIndex(MessySearchTests.documents(saves, ids))

    private func offered(_ name: String) -> [MessyLibrary.Save] {
        Self.index.belonging(to: name, now: SearchLibrary.now, calendar: SearchLibrary.calendar).map { Self.byID[$0]! }
    }

    private func says(_ save: MessyLibrary.Save) -> String {
        ([save.item.title, save.item.rawText, save.note ?? "", save.item.details.place?.city ?? "", save.picture.text] + save.collections + save.picture.things).joined(separator: "\n")
    }

    /// At most one in five of what's offered is wrong over all thirty names, and nothing where nothing belongs.
    func testWhatIsOfferedMostlyBelongs() {
        XCTAssertEqual(Self.names.count, 30)
        var shown = 0, wrong = 0, lines: [String] = []
        for (name, belongs) in Self.names {
            let found = offered(name)
            let strays = found.filter { save in belongs.map { says(save).range(of: $0, options: [.regularExpression, .caseInsensitive]) == nil } ?? true }
            shown += found.count
            wrong += strays.count
            lines.append("\(name): \(found.count) offered, \(strays.count) wrong")
            if belongs == nil { XCTAssertTrue(found.isEmpty, "\(name): \(strays.prefix(4).map { $0.item.title })") }
        }
        print(lines.joined(separator: "\n"))
        print("MEASURE \(wrong) wrong of \(shown) offered, \(Self.names.filter { offered($0.name).isEmpty }.count) names offered nothing")
        XCTAssertLessThanOrEqual(wrong * 5, shown)
    }

    func testTheNameIsSearchedForWhatItIsAbout() {
        for (name, subject) in [("Lisbon in June", "lisbon"), ("Books to buy", "books"), ("Places to eat in Tokyo", "tokyo"), ("My 2027 trip ideas", ""), ("June", "")] {
            XCTAssertEqual(SearchIndex.subject(of: name), subject, name)
        }
    }

    func testAPrivateSubjectIsOfferedNothing() {
        let saves = [SearchDocument(id: UUID(), category: .idea, title: "Pregnancy stretches"), SearchDocument(id: UUID(), category: .idea, title: "Debt payoff plan")]
        let index = SearchIndex(saves)
        for name in ["Pregnancy", "My debt payoff", "교회"] { XCTAssertEqual(index.belonging(to: name), [], name) }
    }

    /// The word list lets search find light for "lamp". That's not sure enough to offer it.
    func testOnlyTheNamesOwnWordOrTheSameThingCounts() {
        let cases: [(name: String, same: [String], other: [String])] = [
            ("Lamps", ["Mushroom lamp", "Lámpara de noche", "램프 추천"], ["Light stick decor", "Low light plants"]),
            ("Ramen places", ["Ramen Nagi", "라면 맛집"], ["Garlic shrimp pasta", "Gochujang butter noodles"]),
            ("Noodles", ["Noodle bar", "국수"], ["Garlic shrimp pasta", "Ramen Nagi"]),
            ("Budgeting", ["Our budget"], ["가성비 좋아요"]),
            ("Baking", ["Baked feta", "Bake this"], ["How to cook steak"]),
            ("Nails", ["네일 모음", "네일아트", "Manicura navideña"], []),
            ("Sofa shopping", ["Linen couch shopping"], []),
        ]
        for (name, same, other) in cases {
            let saves = (same + other).map { SearchDocument(id: UUID(), category: .idea, title: $0) }
            let offered = Set(SearchIndex(saves).belonging(to: name))
            for save in saves.prefix(same.count) { XCTAssertTrue(offered.contains(save.id), "\(name): \(save.title)") }
            for save in saves.dropFirst(same.count) { XCTAssertFalse(offered.contains(save.id), "\(name): \(save.title)") }
        }
    }

    func testASaveAboutAPrivateSubjectIsNeverOffered() {
        let saves = ["Lisbon fertility clinic", "Lisbon tram"].map { SearchDocument(id: UUID(), category: .idea, title: $0) }
        XCTAssertEqual(SearchIndex(saves).belonging(to: "Lisbon"), [saves[1].id])
    }

    func testAtMostThirtyAndNoneThatAreThereAlready() {
        let saves = (0..<40).map { SearchDocument(id: UUID(), category: .idea, title: "Lisbon \($0)") }
        let index = SearchIndex(saves)
        XCTAssertEqual(index.belonging(to: "Lisbon").count, 30)
        XCTAssertEqual(index.belonging(to: "Lisbon", among: [saves[3].id]), [saves[3].id])
    }
}
#endif
