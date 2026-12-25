import XCTest
@testable import ShareMeKit

/// A collection sent as a message: names and links, by the same rule as sharing. All made up.
final class SendAsTextTests: XCTestCase {
    private func save(_ title: String, link: String? = nil, origin: WordsOrigin? = nil, pageTitle: String? = nil, named: Bool = false, picture: Bool = false, words: String = "private words") -> SharedOffer.Save {
        let url = link.flatMap(URL.init(string:))
        let item = ParsedItem(category: .idea, title: title, platform: SourcePlatform.detect(from: url), sourceURL: url, rawText: words, origin: origin, pageTitle: pageTitle)
        return SharedOffer.Save(id: UUID(), item: item, hasOwnName: named, hasOwnPicture: picture, isDone: false)
    }

    func testNamesAndLinksOnlyAsSharingWouldSendThem() {
        let text = SharedOffer.message(name: "New home", saves: [
            save("Green sofa", link: "https://shop.example/sofa?utm_source=a&color=green", origin: .page),
            save("ask Sam for the deposit", link: "https://shop.example/paint", pageTitle: "Sage paint"),
            save("Tile", link: "https://shop.example/tile", named: true),
            save("my door code is 4411"),
            save("Picture", picture: true),
            save("Picture", picture: true, words: ""),
        ])
        XCTAssertEqual(text, """
        New home

        Green sofa
        https://shop.example/sofa?color=green

        Sage paint
        https://shop.example/paint

        Tile
        https://shop.example/tile

        A note

        A picture

        And 1 that isn’t listed.
        """)
    }

    func testAnInviteNeverGoesWithAName() {
        let invite = "https://share.example.com/j/abc#k=SECRETSECRETSECRET"
        let text = SharedOffer.message(name: "Trip \(invite)", saves: [save("Join \(invite)", named: true)])
        XCTAssertFalse(text.contains("SECRET"), text)
    }

    /// Nobody looks at the links before a message goes, so one that may be for one person stays here, and so does what its page is called.
    func testADoubtfulLinkStaysHereAndSoDoesItsPageTitle() {
        let document = "https://docs.google.com/document/d/1qZx8Rk3mVb7TnY2pLw9sHd4JfA6cEu0iOgK5aNvB1xM/edit?usp=sharing"
        let order = "https://shop.example/orders/48213377/status"
        let keyed = "https://files.example/minutes?token=Zk39dPq81LmAx7"
        let text = SharedOffer.message(name: "Mixed", saves: [
            save("x", link: document, pageTitle: "Salary review for Alex"),
            save("x", link: order, origin: .page, pageTitle: "Order for 12 Elm Street"),
            save("The plan", link: document, named: true),
            save("x", link: keyed, pageTitle: "Minutes, board only"),
        ])
        XCTAssertEqual(text, """
        Mixed

        docs.google.com (link left out)

        shop.example (link left out)

        The plan (link left out)

        files.example
        https://files.example/minutes
        """)
    }

    /// An unlisted video has the same kind of address as any other, so it can't be told apart.
    func testShopAndVideoLinksStillGo() {
        let text = SharedOffer.message(name: "Mixed", saves: [
            save("x", link: "https://shop.example/products/linen-shirt?variant=39481726354&size=M", pageTitle: "Linen shirt"),
            save("x", link: "https://youtu.be/q7Rm2xKp9Lc", pageTitle: "Our rehearsal"),
        ])
        XCTAssertEqual(text, """
        Mixed

        Linen shirt
        https://shop.example/products/linen-shirt?variant=39481726354&size=M

        Our rehearsal
        https://youtu.be/q7Rm2xKp9Lc
        """)
    }
}
