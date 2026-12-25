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
        let undo = looking.found("green sofa", as: item, isShared: false)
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

        let undo = looking.found("green sofa", as: bare, isShared: false)
        XCTAssertEqual(bare.title, "Fern couch")
        XCTAssertEqual(bare.note, "green sofa")
        _ = looking.found("blue lamp", as: noted, isShared: false)
        XCTAssertEqual(noted.note, "for the flat\nblue lamp")

        undo()
        XCTAssertNil(bare.note)
        XCTAssertEqual(looking.words, ["green sofa"])
    }

    func testUndoLeavesWhatWasWrittenSince() {
        let looking = StillLooking(file: file), item = add("Fern couch")
        looking.keep("green sofa")
        let undo = looking.found("green sofa", as: item, isShared: false)
        item.note = "green sofa, the small one"
        undo()
        XCTAssertEqual(item.note, "green sofa, the small one")
        XCTAssertEqual(looking.words, ["green sofa"])
    }

    /// A name goes to the others in a shared collection, and a note never does.
    func testTheWordsOfASharedSaveGoInItsNoteEvenWithoutAName() {
        let looking = StillLooking(file: file), item = add("", isNamed: false)
        looking.keep("green sofa")
        let undo = looking.found("green sofa", as: item, isShared: true)
        XCTAssertEqual(item.title, InboxEntry.pictureTitle)
        XCTAssertFalse(item.titleIsEdited)
        XCTAssertEqual(item.note, "green sofa")
        XCTAssertEqual(looking.words, [])

        undo()
        XCTAssertNil(item.note)
        XCTAssertEqual(looking.words, ["green sofa"])
    }

    func testASaveIsSharedByItsCollectionOrAsAPost() {
        let mine = ItemCollection(name: "My flat"), copy = ItemCollection(name: "Ben's flat"), own = ItemCollection(name: "Own")
        for collection in [mine, copy, own] { library.context.insert(collection) }
        let filed = add("Fern couch"), copied = add("Moss couch"), posted = add("Lamp"), alone = add("Desk")
        let linked = Item(title: "Rug", sourceURL: URL(string: "https://www.instagram.com/p/ABC/"), status: .parsed)
        library.context.insert(linked)
        filed.file(in: mine)
        copied.file(in: copy)
        alone.file(in: own)
        let content = { (url: String?) in SharedContent(ParsedItem(category: .idea, title: "Any", platform: .instagram, sourceURL: url.flatMap(URL.init(string:)))) }
        let me = SharedDisplay.Person(name: "Ana", isMe: true)
        var shared = [
            SharedDisplay(name: "Flat", style: CollectionStyle(.looks, .tried), people: [me], posts: [], isMine: true, startedFrom: mine.id),
            SharedDisplay(id: copy.id, name: "Ben's", style: CollectionStyle(.looks, .tried), people: [me], posts: [
                SharedDisplay.Post(content: content(nil), addedBy: [me], source: posted.id),
                SharedDisplay.Post(content: content("https://www.instagram.com/reel/ABC/"), addedBy: [me]),
            ], isMine: false),
        ]
        let isShared = { (item: Item) in SharedCopies.isShared(item, in: shared) }
        XCTAssertEqual([filed, copied, posted, linked, alone].map(isShared), [true, true, true, true, false])
        for index in shared.indices { shared[index].state = .ended }
        XCTAssertEqual([filed, copied, posted, linked, alone].map(isShared), [false, false, false, false, false], "nothing goes to anyone any more")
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
        looking.keep("blue lamp")
        XCTAssertEqual(StillLooking(file: file).words, ["blue lamp"])
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("damaged"), encoding: .utf8), "not a list")
    }
}
