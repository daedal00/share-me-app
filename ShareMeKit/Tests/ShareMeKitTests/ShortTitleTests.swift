import XCTest
@testable import ShareMeKit

final class ShortTitleTests: XCTestCase {
    func testKeepsTheNameOfTheThing() {
        for (full, short) in [
            "One-pan lemon orzo dinner in 25 minutes!": "One-pan lemon orzo",
            "The best viral marry me chicken recipe 🍗 #dinner": "Marry me chicken",
            "Brown butter chocolate chip cookies": "Brown butter chocolate chip cookies",
            "Miso butter salmon (so good)": "Miso butter salmon",
            "Pacific Coast Highway road trip": "Pacific Coast Highway road trip",
            "Tokyo in 5 days | what I'd do again": "Tokyo in 5 days",
            "easy dinner": "Dinner",
            "Devoción": "Devoción",
            "The Best": "The Best",
            "🍜🍜": "🍜🍜",
            "": "",
        ] { XCTAssertEqual(ShortTitle.make(full), short) }
    }
}
