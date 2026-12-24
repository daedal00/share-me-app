import XCTest
@testable import ShareMeKit

final class AddedPicturesTests: XCTestCase {
    func testSaysWhatHappenedToEachPicture() {
        XCTAssertEqual(AddedPictures(added: 1).message, "1 picture added")
        XCTAssertEqual(AddedPictures(added: 4).message, "4 pictures added")
        XCTAssertEqual(AddedPictures(repeated: 1).message, "1 was already here")
        XCTAssertEqual(AddedPictures(added: 2, repeated: 3).message, "2 pictures added. 3 were already here.")
        XCTAssertEqual(AddedPictures(added: 12, unopened: 2, unstored: 16).message,
                       "12 pictures added. 2 couldn’t be opened. 16 couldn’t be stored: your iPhone may be full. "
                           + "Choose them all again to retry. The ones already here are skipped.")
        XCTAssertFalse(AddedPictures(unstored: 1).message.contains("added"))
        XCTAssertTrue(AddedPictures(added: 1, repeated: 1).isComplete)
        XCTAssertFalse(AddedPictures(added: 1, unopened: 1).isComplete)
    }

    func testChosenOrderPutsNewOnesLast() {
        func arranged(_ order: [String]) -> [String] { ChosenOrder.arranged(["a", "b", "c", "d"], by: order) { $0 } }
        XCTAssertEqual(arranged([]), ["a", "b", "c", "d"])
        XCTAssertEqual(arranged(["c", "a"]), ["c", "a", "b", "d"])
        XCTAssertEqual(arranged(["gone", "d"]), ["d", "a", "b", "c"])
    }

    func testAShareRemembersItsCollection() throws {
        let id = UUID()
        let entry = InboxEntry(input: ShareInput(), collectionID: id, hasPicture: true)
        XCTAssertEqual(try JSONDecoder().decode(InboxEntry.self, from: JSONEncoder().encode(entry)), entry)
        let old = Data(#"{"id":"\#(UUID().uuidString)","input":{}}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(InboxEntry.self, from: old).collectionID)
    }
}
