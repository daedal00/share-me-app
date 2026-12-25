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

    func testARemovedSearchCanBePutBackWhereItWas() {
        let looking = StillLooking(file: file)
        for words in ["green sofa", "blue lamp", "oak desk"] { looking.keep(words) }
        let undo = looking.remove("blue lamp")
        XCTAssertEqual(looking.words, ["oak desk", "green sofa"])
        undo()
        undo()
        XCTAssertEqual(looking.words, ["oak desk", "blue lamp", "green sofa"])
        XCTAssertEqual(StillLooking(file: file).words, ["oak desk", "blue lamp", "green sofa"])
    }

    /// A search isn't a name the person chose, and a name goes out with Send as Text.
    func testTheWordsGoInTheNoteOfASaveThatHasNoName() {
        let looking = StillLooking(file: file), item = add("", isNamed: false)
        let collection = ItemCollection(name: "My flat")
        library.context.insert(collection)
        item.file(in: collection)
        // With one named beside it, the other is counted.
        add("Fern couch").file(in: collection)
        looking.keep("green sofa")
        let undo = looking.found("green sofa", as: item)
        XCTAssertEqual(item.title, InboxEntry.pictureTitle)
        XCTAssertFalse(item.titleIsEdited)
        XCTAssertEqual(item.note, "green sofa")
        XCTAssertEqual(looking.words, [])
        let text = SharedOffer.message(name: collection.name, saves: SharedCopies.saves(collection.saves()))
        let want = WantList(collection, saves: collection.saves()).text
        XCTAssertTrue(text.contains("And 1 that isn’t listed"), text)
        XCTAssertTrue(want.contains("• 1 more, in the picture"), want)
        XCTAssertFalse((text + want).contains("green sofa"), text + want)

        undo()
        XCTAssertNil(item.note)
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

    /// Say while the phone is still locked.
    func testAFileThatCannotBeReadIsNotWrittenOver() throws {
        StillLooking(file: file).keep("green sofa")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let looking = StillLooking(file: file)
        looking.keep("blue lamp")
        looking.remove("green sofa")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(StillLooking(file: file).words, ["green sofa"])
        // Read once it can be.
        looking.keep("blue lamp")
        XCTAssertEqual(looking.words, ["blue lamp", "green sofa"])
        XCTAssertEqual(StillLooking(file: file).words, ["blue lamp", "green sofa"])
    }

    func testADamagedFileIsSetAside() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: file)
        let looking = StillLooking(file: file)
        XCTAssertEqual(looking.words, [])
        let aside = file.appendingPathExtension("damaged")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not a list")
        // What's in it may be private, so it doesn't stay for good.
        looking.keep("blue lamp")
        XCTAssertEqual(StillLooking(file: file).words, ["blue lamp"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path))
    }
}
