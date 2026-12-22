import XCTest
@testable import ShareMeKit

final class SuggestionTests: XCTestCase {
    private func suggestion(_ id: String, _ category: ItemCategory = .recipe, words keywords: [String], starts: Date? = nil, ends: Date? = nil) -> Suggestion {
        Suggestion(id: id, category: category, keywords: keywords, title: id, advertiser: "A", url: URL(string: "https://example.com")!, starts: starts, ends: ends)
    }

    private let item = Similarity.Document(id: UUID(), category: .recipe, text: "Lemon orzo with olive oil and parmesan")

    func testBestMatchAndReason() {
        let match = Suggestion.best(for: item, from: [suggestion("pan", words: ["orzo", "steak"]), suggestion("oil", words: ["olive oil", "lemons", "tuna"])])
        XCTAssertEqual(match?.suggestion.id, "oil")
        XCTAssertEqual(match?.because, ["olive oil", "lemons"])
    }

    func testNoLooseMatches() {
        let now = Date()
        XCTAssertNil(Suggestion.best(for: item, from: [
            suggestion("words", words: ["olive tapenade", "best", ""]),
            suggestion("category", .place, words: ["orzo"]),
            suggestion("hidden", words: ["orzo"]),
            suggestion("later", words: ["orzo"], starts: now.addingTimeInterval(60)),
            suggestion("over", words: ["orzo"], ends: now),
        ], hidden: ["hidden"], now: now))
    }

    func testDecodingSkipsOnlyWhatItCannotRead() throws {
        let list = try Suggestion.decodeList(Data("""
        {"suggestions":[
          {"id":"a","category":"recipe","keywords":["orzo"],"title":"Pan","advertiser":"P","url":"https://example.com","ends":"2027-01-01T00:00:00Z"},
          {"id":"b","category":"future","keywords":["orzo"],"title":"Pan","advertiser":"P","url":"https://example.com"},
          {"id":"c","category":"recipe","keywords":["orzo"],"title":"Pan","advertiser":"P","url":"javascript:alert(1)"},
          {"id":"d","category":"recipe","keywords":["orzo"],"title":"Pan","advertiser":"","url":"https://example.com"}
        ]}
        """.utf8))
        XCTAssertEqual(list.map(\.id), ["a"])
        XCTAssertNotNil(list[0].ends)
    }
}
