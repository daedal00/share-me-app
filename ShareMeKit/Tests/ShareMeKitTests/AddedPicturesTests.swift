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

    func testTheReceiptSaysHowToFindThem() {
        func receipt(_ outcome: AddedPictures, _ withWords: Int, _ without: Int, toName: Int? = nil) -> String {
            outcome.receipt(withWords: withWords, without: without, toName: toName ?? without)
        }
        XCTAssertEqual(receipt(AddedPictures(added: 5), 1, 4), "5 added. You can search the words in 1 of them. Name the other 4 to find them more easily.")
        XCTAssertEqual(receipt(AddedPictures(added: 2), 1, 1), "2 added. You can search the words in 1 of them. Name the other one to find it more easily.")
        XCTAssertEqual(receipt(AddedPictures(added: 3), 3, 0), "3 added. You can search the words in all of them.")
        XCTAssertEqual(receipt(AddedPictures(added: 4), 0, 4), "4 added. Name them to find them more easily.")
        XCTAssertEqual(receipt(AddedPictures(added: 1), 1, 0), "1 added. You can search its words.")
        XCTAssertEqual(receipt(AddedPictures(added: 1), 0, 1), "1 added. Name it to find it more easily.")
        // Some have a name already.
        XCTAssertEqual(receipt(AddedPictures(added: 5), 1, 4, toName: 2), "5 added. You can search the words in 1 of them. Name 2 more to find them more easily.")
        XCTAssertEqual(receipt(AddedPictures(added: 4), 0, 4, toName: 1), "4 added. Name 1 more to find it more easily.")
        XCTAssertEqual(receipt(AddedPictures(added: 5), 1, 4, toName: 0), "5 added. You can search the words in 1 of them.")
        XCTAssertEqual(receipt(AddedPictures(added: 4), 0, 4, toName: 0), "4 added")
        XCTAssertEqual(receipt(AddedPictures(added: 2, repeated: 1, unopened: 1), 2, 0),
                       "2 added. You can search the words in all of them. 1 was already here. 1 couldn’t be opened. "
                           + "Choose them all again to retry. The ones already here are skipped.")
        // Nothing new, so there's nothing to find.
        XCTAssertEqual(receipt(AddedPictures(repeated: 4), 0, 0), "4 were already here")
    }

    func testAPauseInTheReadingSaysWhatWaits() {
        XCTAssertEqual(AddingPause.lowBattery.readingWaits, "Reading their words waits until your iPhone is charging.")
        XCTAssertEqual(AddingPause.hot.readingWaits, "Reading their words waits until your iPhone cools down.")
        XCTAssertEqual(AddingPause.savingPower.readingWaits, "Reading their words waits until Low Power Mode is off.")
        XCTAssertEqual(AddingPause.lowStorage.readingWaits, "Reading their words waits until your iPhone has more room.")
    }

    func testALongBatchWaitsForABetterMoment() {
        func pause(reading: Bool = true, hot: Bool = false, saving: Bool = false, charging: Bool = false, battery: Double = 0.8,
                   free: Int64? = 5_000_000_000, onScreen: Bool = false) -> AddingPause? {
            AddingPause.now(isReading: reading, isOnScreen: onScreen, isHot: hot, isSavingPower: saving, isCharging: charging, battery: battery, freeBytes: free)
        }
        XCTAssertNil(pause())
        XCTAssertNil(pause(battery: -1, free: nil), "unknown, as in the simulator")
        for reading in [true, false] {
            XCTAssertEqual(pause(reading: reading, hot: true), .hot)
            XCTAssertEqual(pause(reading: reading, free: 100_000_000), .lowStorage)
        }
        XCTAssertEqual(pause(saving: true), .savingPower)
        // Some leave Low Power Mode on all day, so it alone doesn't hold up someone who's waiting.
        XCTAssertNil(pause(saving: true, onScreen: true))
        XCTAssertEqual(pause(saving: true, battery: 0.1, onScreen: true), .lowBattery)
        XCTAssertEqual(pause(hot: true, saving: true, onScreen: true), .hot)
        XCTAssertEqual(pause(battery: 0.1), .lowBattery)
        XCTAssertNil(pause(charging: true, battery: 0.1))
        // Copying them in costs little, and only what's in is safe if the app is closed.
        XCTAssertNil(pause(reading: false, saving: true, battery: 0.1))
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
