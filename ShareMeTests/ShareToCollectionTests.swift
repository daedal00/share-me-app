import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Choosing a collection in the share sheet, and what the app does with it.
@MainActor
final class ShareToCollectionTests: XCTestCase {
    private let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Inbox"))
    private let web = TestLibrary.Web()
    private let home = CollectionChoice(id: UUID(), name: "New home"), nails = CollectionChoice(id: UUID(), name: "Nails")
    private var model: ShareModel { ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in nil } }
    private let input = ShareInput(url: Sample.link)

    private func item(_ providers: NSItemProvider...) -> NSExtensionItem {
        let item = NSExtensionItem()
        item.attachments = providers
        return item
    }

    private func photo(width: Int) -> NSItemProvider {
        NSItemProvider(item: Sample.photo(width: width, height: 600) as NSData, typeIdentifier: "public.jpeg")
    }

    // MARK: The sheet

    func testTheSheetOffersWhatTheAppWrote() {
        XCTAssertEqual(model.collections, [])
        inbox.saveCollectionChoices([home, nails])
        XCTAssertEqual(model.collections, [home, nails])
    }

    func testChoosingIsStoredAtOnceAndTakenBack() async {
        inbox.saveCollectionChoices([home, nails])
        let model = model
        await model.save(input)
        XCTAssertNil(inbox.entries().first?.collectionID)
        model.choose(home.id)
        XCTAssertEqual(model.collectionID, home.id)
        XCTAssertEqual(inbox.entries().map(\.collectionID), [home.id], "swiping the sheet away keeps it")
        model.choose(nails.id)
        XCTAssertEqual(inbox.entries().map(\.collectionID), [nails.id])
        model.choose(nails.id)
        XCTAssertNil(model.collectionID)
        XCTAssertEqual(inbox.entries().map(\.collectionID), [nil])
    }

    func testChosenWhileThePageIsOnItsWayStays() async {
        web.page = Sample.recipePage
        web.delay = .milliseconds(200)
        let model = model
        let saving = Task { await model.save(input) }
        for _ in 0..<200 where model.phase == .reading { try? await Task.sleep(for: .milliseconds(5)) }
        model.choose(home.id)
        await saving.value
        XCTAssertEqual(inbox.entries().map(\.collectionID), [home.id])
        XCTAssertNotNil(inbox.entries().first?.parsed)
        model.done()
        XCTAssertEqual(inbox.entries().map(\.collectionID), [home.id])
    }

    func testAllPicturesGoThere() async {
        let model = model
        await model.start(with: [item(photo(width: 700), photo(width: 800), photo(width: 900))])
        model.choose(home.id)
        XCTAssertEqual(inbox.entries().map(\.collectionID), Array(repeating: home.id, count: 3))
        model.done()
        XCTAssertEqual(inbox.entries().map(\.collectionID), Array(repeating: home.id, count: 3))
    }

    func testChoosingAfterCancelBringsNothingBack() async {
        let model = model
        await model.save(input)
        model.cancel()
        model.choose(home.id)
        XCTAssertTrue(inbox.isEmpty)
    }

    // MARK: The library

    private func collection(_ name: String, in library: TestLibrary) throws -> ItemCollection {
        let collection = ItemCollection(name: name)
        library.context.insert(collection)
        try library.context.save()
        return collection
    }

    private func drain(_ library: TestLibrary) async {
        library.processor.drain(into: library.context)
        await library.settle()
    }

    func testTheSaveArrivesInItsCollection() async throws {
        let library = try TestLibrary()
        let home = try collection("New home", in: library)
        try library.inbox.save(InboxEntry(input: input, collectionID: home.id))
        await drain(library)
        XCTAssertEqual(try library.onlyItem().collections?.map(\.id), [home.id])
        XCTAssertNotNil(CollectionUse.last[home.id.uuidString])
    }

    func testADeletedCollectionLeavesTheSaveInTheLibrary() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: input, collectionID: UUID()))
        await drain(library)
        XCTAssertEqual(try library.onlyItem().collections?.count ?? 0, 0)
        XCTAssertTrue(library.inbox.isEmpty)
    }

    func testAPostAlreadySavedIsAddedToTheCollectionNotSavedTwice() async throws {
        let library = try TestLibrary()
        let home = try collection("New home", in: library)
        library.processor.add(input, into: library.context)
        await library.settle()
        try library.inbox.save(InboxEntry(input: input, collectionID: home.id))
        await drain(library)
        XCTAssertEqual(try library.onlyItem().collections?.map(\.id), [home.id])
    }

    /// The app can take a share in while the sheet is still open.
    func testChosenAfterTheAppAlreadyHasTheSave() async throws {
        let library = try TestLibrary()
        let home = try collection("New home", in: library)
        var entry = InboxEntry(input: input)
        try library.inbox.save(entry)
        await drain(library)
        entry.collectionID = home.id
        try library.inbox.save(entry)
        await drain(library)
        XCTAssertEqual(try library.onlyItem().collections?.map(\.id), [home.id])
    }

    func testAShortLinkPutInACollectionStillBecomesOneSave() async throws {
        let library = try TestLibrary()
        let home = try collection("New home", in: library)
        let post = URL(string: "https://www.tiktok.com/@ana/video/123")!, short = URL(string: "https://vm.tiktok.com/ZTabc/")!
        library.web.page = LinkMetadata(url: post, description: "A green sofa")
        library.processor.add(ShareInput(url: post), into: library.context)
        await library.settle()
        let first = try library.onlyItem()
        try library.inbox.save(InboxEntry(input: ShareInput(url: short), collectionID: home.id))
        await drain(library)
        let item = try library.onlyItem()
        XCTAssertEqual(item.id, first.id)
        XCTAssertEqual(item.collections?.map(\.id), [home.id])
    }

    // MARK: The file

    private func offered(_ library: TestLibrary, shared: [SharedDisplay] = [], deleting: UUID? = nil) -> [String] {
        CollectionChoice.write(to: library.inbox, from: library.context, shared: shared, deleting: deleting)
        return library.inbox.collectionChoices().map(\.name)
    }

    func testTheThreeUsedLastAreOffered() throws {
        let library = try TestLibrary()
        let item = Item(category: .idea, title: "Sofa")
        library.context.insert(item)
        let made = try ["One", "Two", "Three", "Four"].enumerated().map { index, name in
            let collection = try collection(name, in: library)
            collection.createdAt = Date(timeIntervalSince1970: Double(index))
            return collection
        }
        XCTAssertEqual(offered(library), ["Four", "Three", "Two"])
        item.file(in: made[0])
        XCTAssertEqual(offered(library), ["One", "Four", "Three"])
        // Not by an import, which says nothing about the person.
        item.file(in: made[1], byHand: false)
        XCTAssertEqual(offered(library), ["One", "Four", "Three"])
    }

    func testSharedCollectionsAreLeftOut() throws {
        let library = try TestLibrary()
        let mine = try collection("Mine", in: library), sharedByMe = try collection("Trip", in: library), joined = try collection("Dinners", in: library)
        let shared = [SharedDisplay(name: "Trip", style: CollectionStyle(.map, .been), people: [], posts: [], startedFrom: sharedByMe.id),
                      SharedDisplay(id: joined.id, name: "Dinners", style: CollectionStyle(.list, .made), people: [], posts: [], isMine: false)]
        XCTAssertEqual(offered(library, shared: shared), [mine.name])
    }

    func testNoRowWithoutACollection() throws {
        let library = try TestLibrary()
        let only = try collection("Nails", in: library)
        XCTAssertEqual(offered(library), ["Nails"])
        XCTAssertEqual(offered(library, deleting: only.id), [], "while it can still be undone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.inbox.collectionChoicesURL.path))
    }
}
