import XCTest
@testable import ShareMeKit

/// "Flat under 2,000": a price limit puts what fits first and what costs more last, and hides nothing. All made up.
final class PriceSearchTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func save(_ title: String, _ caption: String = "", price: String? = nil, picture: String = "", details: [String] = []) -> SearchDocument {
        var document = SearchDocument(id: UUID(), category: .idea, title: title, caption: caption, details: details, picture: PictureWords(text: picture), dates: [now])
        document.price = price
        return document
    }

    private func titles(_ typed: String, in saves: [SearchDocument]) -> [String] {
        let names = Dictionary(uniqueKeysWithValues: saves.map { ($0.id, $0.title) })
        return SearchIndex(saves).search(typed, now: Self.now).map { names[$0]! }
    }

    private let flats = [save("Dear flat", "washer in the unit $2,400 a month"),
                         save("Stretch", "lie flat on your back"),
                         save("Cheap flat", "washer, second floor", picture: "$1,850/mo"),
                         save("Unpriced flat", "washer, ask the agent")]

    func testALimitPutsWhatFitsFirstAndWhatCostsMoreLast() {
        for typed in ["flat under 2,000 with a washer", "flat washer below $2000", "flat washer less than 2k", "flat washer max 2,000", "flat washer up to 2000"] {
            let found = titles(typed, in: flats)
            XCTAssertEqual(Array(found.prefix(2)), ["Cheap flat", "Unpriced flat"], typed)
            XCTAssertEqual(found.last, "Dear flat", typed)
            XCTAssertEqual(found.count, 3, typed)
        }
    }

    func testOverAndKoreanLimits() {
        for typed in ["flat washer over 2,000", "flat washer more than $2000", "flat washer 2,000 이상"] {
            XCTAssertEqual(titles(typed, in: flats).first, "Dear flat", typed)
            XCTAssertEqual(titles(typed, in: flats).last, "Cheap flat", typed)
        }
        let cups = [Self.save("Big cup", price: "45,000원"), Self.save("Small cup", price: "12,000원")]
        for typed in ["cup 2만원 이하", "cup 2만 원 이하로", "cup under ₩20,000"] { XCTAssertEqual(titles(typed, in: cups), ["Small cup", "Big cup"], typed) }
    }

    func testALimitAloneListsEverythingByPrice() {
        let found = titles("under 2,000", in: flats)
        XCTAssertEqual(found.count, 4)
        XCTAssertEqual(found.first, "Cheap flat")
        XCTAssertEqual(found.last, "Dear flat")
    }

    func testAPriceInAnotherCurrencyIsNotCompared() {
        let cups = [Self.save("Won cup", price: "45,000원"), Self.save("Dollar cup", price: "$12")]
        XCTAssertEqual(titles("cup under $20", in: cups), ["Dollar cup", "Won cup"])
        XCTAssertEqual(titles("cup over $20", in: cups), ["Won cup", "Dollar cup"])
    }

    func testOtherNumbersAndUnderStayWords() {
        for typed in ["under the sea", "under eye cream", "over 40 skincare", "toys under 5", "dinner under 30 minutes", "under 500 calories", "up to 70% off", "air max 270",
                      "over 100 days", "under 30-minute dinner", "30분 이하"] {
            XCTAssertNil(PriceLimit.find(in: SearchWords.folded(typed)), typed)
        }
    }

    /// Only text that names money is read for a price, so every way of naming it has to count.
    func testEveryKindOfMoneyIsStillRead() {
        for price in ["$9", "€ 9", "£9", "¥900", "₩9000", "₹900", "Rs. 900", "CHF 9", "INR900", "9 zł", "9 EUR", "9 usd", "9 Dollars", "9 euros", "900 won", "900 yen", "9000원", "1만 원", "900円", "900엔", "9 GBP", "9CAD", "9 aud"] {
            let saves = [Self.save("Cup", "cup for \(price)"), Self.save("Other cup", "no price")]
            XCTAssertNotNil(SearchIndex.price(of: saves[0]), price)
        }
    }

    func testAPriceIsFoundWithoutItsComma() {
        let saves = [Self.save("Corner house", details: ["1850 Elm Street"]), Self.save("Cheap flat", "$1,850 a month")]
        XCTAssertEqual(titles("1850", in: saves), ["Cheap flat", "Corner house"])
        XCTAssertEqual(titles("1850 elm street", in: saves).first, "Corner house")
    }
}
