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
}
