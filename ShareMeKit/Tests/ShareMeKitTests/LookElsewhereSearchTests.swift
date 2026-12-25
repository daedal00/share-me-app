import XCTest
@testable import ShareMeKit

/// What a search has to say about itself before it offers to keep looking. All made up.
final class LookElsewhereSearchTests: XCTestCase {
    private static func save(_ title: String, price: String? = nil) -> SearchDocument {
        var document = SearchDocument(id: UUID(), category: .idea, title: title, dates: [.now])
        document.price = price
        return document
    }

    private func miss(_ typed: String, in saves: [SearchDocument]) -> String? {
        let index = SearchIndex(saves)
        return index.priceNothingFits(typed, among: index.search(typed))
    }

    func testAPriceThatNothingFitsIsSaid() {
        let jackets = [Self.save("Linen jacket", price: "$64")]
        XCTAssertEqual(miss("jacket over $100", in: jackets), "over $100")
        XCTAssertEqual(miss("over $100", in: jackets), "over $100")
        XCTAssertEqual(miss("jacket under 20", in: jackets), "under 20")
        XCTAssertEqual(miss("jacket more than $2000", in: jackets), "over $2,000")
        XCTAssertEqual(miss("jacket ₩2만 이하", in: [Self.save("Jacket", price: "45,000원")]), "under ₩20,000")
    }

    func testNothingIsSaidWhenSomethingFitsOrNothingCanBeCompared() {
        XCTAssertNil(miss("jacket under $100", in: [Self.save("Linen jacket", price: "$64"), Self.save("Wool jacket", price: "$300")]))
        XCTAssertNil(miss("jacket over $100", in: [Self.save("Linen jacket")]), "no price to go by")
        XCTAssertNil(miss("jacket over $100", in: [Self.save("Linen jacket", price: "45,000원")]), "another currency")
        XCTAssertNil(miss("jacket", in: [Self.save("Linen jacket", price: "$64")]))
    }

    func testWhatIsNearestToThePriceComesFirst() {
        let jackets = [Self.save("Jacket one", price: "$20"), Self.save("Jacket two", price: "$90"), Self.save("Jacket three", price: "$50")]
        let index = SearchIndex(jackets), names = Dictionary(uniqueKeysWithValues: jackets.map { ($0.id, $0.title) })
        XCTAssertEqual(index.search("jacket over $100").map { names[$0] }, ["Jacket two", "Jacket three", "Jacket one"])
        XCTAssertEqual(index.search("jacket under $10").map { names[$0] }, ["Jacket one", "Jacket three", "Jacket two"])
    }

    func testASearchThatIsOnlyADateOrAPriceHasNoWordsToKeep() {
        for typed in ["under $100", "over 2,000", "last march", "yesterday", "under $50 last week"] {
            XCTAssertEqual(SearchIndex.wordsToKeep(typed), "", typed)
        }
        for typed in ["green sofa", "the sofa", "the", "1850"] {
            XCTAssertEqual(SearchIndex.wordsToKeep(typed), typed, typed)
        }
    }

    func testTheWordsToKeepLeaveOutTheDateAndThePrice() {
        XCTAssertEqual(SearchIndex.wordsToKeep("sofa from march"), "sofa")
        XCTAssertEqual(SearchIndex.wordsToKeep("jacket over $1000"), "jacket")
        XCTAssertEqual(SearchIndex.wordsToKeep("Café Sofa under $100"), "Café Sofa")
        XCTAssertEqual(SearchIndex.wordsToKeep("trip to Oslo, last march"), "trip to Oslo")
        XCTAssertEqual(SearchIndex.wordsToKeep("소파 2만원 이하"), "소파")
    }

    /// The line under a missed search promises that these words will find it, whenever it was saved and whatever it costs.
    func testWhatIsKeptFindsASaveThatFitsNeitherTheDateNorThePrice() {
        for typed in ["sofa from march", "jacket over $1000"] {
            let words = SearchIndex.wordsToKeep(typed)
            var found = Self.save("Untitled", price: "$64")
            found.note = words
            let other = Self.save("Sofa and jacket", price: "$2000")
            let ranked = SearchIndex([found, other]).ranked(words, among: nil, now: .now, calendar: .current)
            XCTAssertTrue(ranked.sure.contains(found.id), typed)
            XCTAssertNil(SearchIndex([found]).priceNothingFits(words, among: [found.id]), typed)
        }
    }
}
