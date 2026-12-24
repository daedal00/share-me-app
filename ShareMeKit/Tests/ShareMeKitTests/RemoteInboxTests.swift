import XCTest
@testable import ShareMeKit

final class RemoteInboxTests: XCTestCase {
    func testPostsBecomeInboxEntries() throws {
        let inbox = try RemoteInbox.decode(Data("""
        {"username":"olmisaves","connected":true,"entries":[
          {"id":"0F4C2B1A-0000-5000-8000-000000000001","createdAt":"2026-12-22T09:00:00.123Z","url":"https://www.instagram.com/reel/C4orzo/?igsh=abc","text":"Lemon orzo","note":"friday"},
          {"id":"0F4C2B1A-0000-5000-8000-000000000002","createdAt":"2026-12-22T09:00:01Z","text":"Miso noodles\\n\\nIngredients\\n8 oz spaghetti\\n2 tbsp miso\\n\\nMethod\\n1. Boil the spaghetti until tender."},
          {"id":"0F4C2B1A-0000-5000-8000-000000000003","createdAt":"2026-12-22T09:00:02Z","url":"tel:123"},
          {"id":"0F4C2B1A-0000-5000-8000-000000000004","createdAt":"2026-12-22T09:00:02Z","reelId":"17900000000000001"},
          {"id":"","createdAt":"2026-12-22T09:00:03Z","text":"no id"},
          {"id":"0F4C2B1A-0000-5000-8000-000000000005","createdAt":"yesterday","text":"no date"}
        ]}
        """.utf8))
        XCTAssertTrue(inbox.connected)
        XCTAssertEqual(inbox.entries.count, 4, "two that can't be read don't hold back the rest")
        XCTAssertEqual(inbox.entries[0].input.url?.absoluteString, "https://www.instagram.com/reel/C4orzo/")
        XCTAssertEqual(inbox.entries[0].note, "friday")
        XCTAssertNil(inbox.entries[0].parsed, "the phone still reads the full page")
        // Read later, once it's safely stored: a post that crashed the app here would be sent again at every launch.
        XCTAssertNil(inbox.entries[1].parsed)
        XCTAssertEqual(inbox.entries[1].platform, .instagram)
        XCTAssertEqual(ExtractionPipeline.parse(input: inbox.entries[1].input, metadata: nil).details.recipe?.ingredients.count, 2)
        XCTAssertNil(inbox.entries[2].input.url)
        XCTAssertEqual(inbox.entries[3].reelID, "17900000000000001")
        XCTAssertNil(inbox.entries[3].input.url, "no link is made up from the number")
        XCTAssertEqual(inbox.entries[3].platform, .instagram)
        XCTAssertEqual(try JSONDecoder().decode(InboxEntry.self, from: JSONEncoder().encode(inbox.entries[3])), inbox.entries[3])
    }

    func testFindsTheCode() {
        for text in ["ABCD2345", "abcd 2345", " abcd-2345\n", "Your ShareMe code is ABCD 2345\n\nIt works for 15 minutes. Only enter it in your own ShareMe app."] {
            XCTAssertEqual(RemoteInbox.code(in: text), "ABCD2345", text)
        }
        for text in ["", "ABCD", "ABCD 23456", "https://example.com/pie", "Send connect to get a code", "ABCD\u{0} 2345"] {
            XCTAssertNil(RemoteInbox.code(in: text), text)
        }
    }

    func testChatOnlyOpensAnInstagramAccount() throws {
        func chat(_ name: String) throws -> URL? {
            try RemoteInbox.decode(JSONSerialization.data(withJSONObject: ["username": name, "connected": false, "entries": [Any]()] as [String: Any])).chat
        }
        XCTAssertEqual(try chat("share.me_1")?.absoluteString, "https://ig.me/m/share.me_1?ref=connect")
        for name in ["", "../evil", "a?x=1", "a/b", "a b"] { XCTAssertNil(try chat(name), name) }
    }
}
