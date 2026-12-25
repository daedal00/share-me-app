import XCTest
import UIKit
@testable import ShareMe

/// The lock screen button's link, and what it may not close.
@MainActor
final class SearchLinkTests: XCTestCase {
    func testTheLinkAsksForSearch() {
        let router = NotificationRouter()
        router.open(SearchLink.url, duringWelcome: false)
        XCTAssertTrue(router.searchAsked)
    }

    /// Anything can send a link, so nothing but this exact one does anything.
    func testNoOtherLinkDoesAnything() {
        let router = NotificationRouter()
        for other in ["shareme-search://delete", "shareme-search://open?q=nails", "shareme-search://open/settings", "https://example.com/open"] {
            router.open(URL(string: other)!, duringWelcome: false)
        }
        XCTAssertFalse(router.searchAsked)
    }

    /// Or search would come up by itself once the welcome is done.
    func testDuringTheWelcomeItIsForgotten() {
        let router = NotificationRouter()
        router.open(SearchLink.url, duringWelcome: true)
        XCTAssertFalse(router.searchAsked)
    }

    func testTypedWordsAreUnsaved() {
        let page = UIViewController()
        let field = UITextField()
        page.view.addSubview(field)
        XCTAssertFalse(OnScreen.isUnsaved(page))
        field.text = "Lemon bars"
        XCTAssertTrue(OnScreen.isUnsaved(page))
    }

    func testAPageThatWontBeSwipedAwayIsUnsaved() {
        let page = UIViewController()
        page.isModalInPresentation = true
        XCTAssertTrue(OnScreen.isUnsaved(page))
    }

    /// A question waits for its answer.
    func testAnAlertStays() {
        XCTAssertTrue(OnScreen.isUnsaved(UIAlertController(title: "Rename", message: nil, preferredStyle: .alert)))
    }
}
