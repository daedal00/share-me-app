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
            XCTAssertTrue(SearchIndex.isOnlyDateOrPrice(typed), typed)
        }
        for typed in ["green sofa", "sofa under $100", "trip last march", "the", "1850"] {
            XCTAssertFalse(SearchIndex.isOnlyDateOrPrice(typed), typed)
        }
    }
}
