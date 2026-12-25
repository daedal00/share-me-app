import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Searches someone asked Olmi to keep, and what happens when one is found. All of them are invented.
@MainActor
final class StillLookingTests: XCTestCase {
    private var library: TestLibrary!
    private var file: URL!

    override func setUp() async throws {
        library = try TestLibrary()
        file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("looking.json")
    }

    override func tearDown() async throws {
        library = nil
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func add(_ title: String, note: String? = nil, isNamed: Bool = true) -> Item {
        let item = Item(title: title)
        item.note = note
        if !isNamed { (item.imageURLString, item.title) = (Item.ownPicture, InboxEntry.pictureTitle) }
        // Read already, as a save is by the time it's looked for.
        item.status = .parsed
        library.context.insert(item)
        return item
    }

    func testNothingIsStoredUntilSomethingIsKept() {
        _ = StillLooking(file: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testKeptSearchesStayAcrossLaunchesUntilRemoved() {
        let looking = StillLooking(file: file)
        looking.keep("green sofa")
        looking.keep(" Green Sofa ")
        looking.keep("blue lamp")
        XCTAssertEqual(looking.words, ["blue lamp", "green sofa"])
        XCTAssertEqual(StillLooking(file: file).words, ["blue lamp", "green sofa"])
        looking.remove("green sofa")
        XCTAssertEqual(StillLooking(file: file).words, ["blue lamp"])
    }

    func testTenAreKeptAndNoneIsDroppedForAnother() {
        let looking = StillLooking(file: file)
        for number in 1...10 { looking.keep("thing \(number)") }
        XCTAssertTrue(looking.isFull)
        looking.keep("one more")
        XCTAssertEqual(looking.words.count, 10)
        XCTAssertFalse(looking.words.contains("one more"))
        XCTAssertTrue(looking.words.contains("thing 1"))
    }

    func testTheWordsBecomeTheNameOfASaveThatHasNone() {
        let looking = StillLooking(file: file), item = add("", isNamed: false)
        looking.keep("green sofa")
        let undo = looking.found("green sofa", as: item)
        XCTAssertEqual(item.title, "green sofa")
        XCTAssertTrue(item.titleIsEdited)
        XCTAssertNil(item.note)
        XCTAssertEqual(looking.words, [])

        undo()
        XCTAssertEqual(item.title, InboxEntry.pictureTitle)
        XCTAssertFalse(item.titleIsEdited)
        XCTAssertEqual(looking.words, ["green sofa"])
    }

    func testANamedSaveKeepsItsNameAndGetsTheWordsInItsNote() {
        let looking = StillLooking(file: file)
        let bare = add("Fern couch"), noted = add("Moss couch", note: "for the flat")
        looking.keep("green sofa")
        looking.keep("blue lamp")

        let undo = looking.found("green sofa", as: bare)
        XCTAssertEqual(bare.title, "Fern couch")
        XCTAssertEqual(bare.note, "green sofa")
        _ = looking.found("blue lamp", as: noted)
        XCTAssertEqual(noted.note, "for the flat\nblue lamp")

        undo()
        XCTAssertNil(bare.note)
        XCTAssertEqual(looking.words, ["green sofa"])
    }

    func testUndoLeavesWhatWasWrittenSince() {
        let looking = StillLooking(file: file), item = add("Fern couch")
        looking.keep("green sofa")
        let undo = looking.found("green sofa", as: item)
        item.note = "green sofa, the small one"
        undo()
        XCTAssertEqual(item.note, "green sofa, the small one")
        XCTAssertEqual(looking.words, ["green sofa"])
    }
}
