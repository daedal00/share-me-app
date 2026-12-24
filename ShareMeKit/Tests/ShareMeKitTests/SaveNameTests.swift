import XCTest
@testable import ShareMeKit

final class SaveNameTests: XCTestCase {
    private func read(_ link: String?, text: String? = nil, page: LinkMetadata? = nil, as category: ItemCategory? = nil) -> ParsedItem {
        ExtractionPipeline.parse(input: ShareInput(url: link.flatMap(URL.init(string:)), text: text), metadata: page, categoryOverride: category)
    }

    func testOnlyALinkHasNoName() {
        for (link, title) in [("https://www.instagram.com/reel/C5one/", "Reel from Instagram"), ("https://www.instagram.com/p/C5one/", "Post from Instagram"),
                              ("https://vm.tiktok.com/ZM123/", "Post from TikTok"), ("https://www.example.com/", "example.com")] {
            let item = read(link)
            XCTAssertEqual(item.title, title)
            XCTAssertTrue(SaveName.isMissing(in: item), title)
            XCTAssertTrue(Glance(item).isUnnamed, title)
        }
        for category in ItemCategory.allCases {
            XCTAssertTrue(SaveName.isMissing(in: read("https://www.instagram.com/reel/C5one/", as: category)), "\(category)")
            XCTAssertTrue(SaveName.isMissing(in: ParsedItem(category: category, title: SaveName.untitled(category), platform: .text)), "\(category)")
        }
        XCTAssertTrue(SaveName.isMissing(in: ParsedItem(category: .idea, title: InboxEntry.pictureTitle, platform: .text)))
    }

    func testWhatIsSharedNamesIt() {
        let reel = "https://www.instagram.com/reel/C5one/"
        let caption = read(reel, text: "Cherry nails for spring")
        XCTAssertEqual(caption.title, "Cherry nails for spring")
        let page = read("https://www.example.com/lamp", page: LinkMetadata(title: "A lamp made of paper"))
        XCTAssertEqual(page.title, "A lamp made of paper")
        for item in [caption, page, ParsedItem(category: .idea, title: "Postcards from Lisbon", platform: .instagram)] {
            XCTAssertFalse(SaveName.isMissing(in: item), item.title)
        }
    }

    /// Whose it is says more than where it was, but the rest is still missing.
    func testTheLinkCanSayWhoseItIs() {
        for (link, title) in [("https://www.tiktok.com/@tidy/video/77", "Video by @tidy"), ("https://www.instagram.com/mina.nails/reel/C5one/", "Reel by @mina.nails"),
                              ("https://x.com/mina/status/1", "Post by @mina")] {
            let item = read(link), glance = Glance(item)
            XCTAssertEqual(item.title, title)
            XCTAssertFalse(glance.isUnnamed, title)
            XCTAssertTrue(glance.isLinkOnly, title)
            XCTAssertEqual(glance.name, title)
        }
        XCTAssertEqual(read("https://www.tiktok.com/@tidy/video/77", as: .recipe).title, "Recipe by @tidy")
        XCTAssertTrue(SaveName.isMissing(in: read("https://x.com/i/status/1")))
    }

    func testTypedNames() {
        XCTAssertEqual(SaveName.typed("  Red nails\n for the wedding "), "Red nails for the wedding")
        for nothing in ["", "   ", "\n"] { XCTAssertNil(SaveName.typed(nothing)) }
        XCTAssertLessThanOrEqual(SaveName.typed(String(repeating: "red nails ", count: 100))?.count ?? 0, 201)
    }

    func testTheInboxKeepsTheName() throws {
        let entry = InboxEntry(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/")), name: "Red nails")
        let data = try JSONEncoder().encode(entry)
        XCTAssertEqual(try JSONDecoder().decode(InboxEntry.self, from: data).name, "Red nails")
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["name"] = nil
        let read = try JSONDecoder().decode(InboxEntry.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(read.id, entry.id)
        XCTAssertNil(read.name)
    }
}
