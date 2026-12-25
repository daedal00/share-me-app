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

    /// The sheet's list can be out of date: what's true when the share arrives counts.
    func testACollectionThatCantBeChosenAnyMoreTakesNothing() async throws {
        let library = try TestLibrary()
        let mine = try collection("Mine", in: library), sharedByMe = try collection("Trip", in: library), going = try collection("Old", in: library)
        library.processor.sharedCollections = { [SharedDisplay(name: "Trip", style: CollectionStyle(.map, .been), people: [], posts: [], startedFrom: sharedByMe.id)] }
        library.undoableDelete.delete(going, in: library.context)
        for (note, id) in [("a", mine.id), ("b", sharedByMe.id), ("c", going.id)] {
            try library.inbox.save(InboxEntry(input: ShareInput(text: note), collectionID: id))
        }
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.items().count, 3, "all kept")
        XCTAssertEqual(try library.items().filter { $0.collections?.isEmpty == false }.map(\.rawText), ["a"])
        library.undoableDelete.undo()
    }

    /// Right after the app opens, it isn't known yet which are shared.
    func testAShareWithACollectionWaitsUntilTheSharedOnesAreKnown() async throws {
        let library = try TestLibrary()
        let mine = try collection("Mine", in: library)
        library.processor.sharedCollections = { nil }
        try library.inbox.save(InboxEntry(input: ShareInput(text: "a"), collectionID: mine.id))
        try library.inbox.save(InboxEntry(input: ShareInput(text: "b")))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.items().map(\.rawText), ["b"])
        XCTAssertEqual(library.inbox.entries().map(\.input.text), ["a"])
        library.processor.sharedCollections = { [] }
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try XCTUnwrap(library.items().first { $0.rawText == "a" }).collections?.map(\.name), ["Mine"])
        XCTAssertTrue(library.inbox.isEmpty)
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
        item.choose(made[0], isIn: true)
        XCTAssertEqual(offered(library), ["One", "Four", "Three"])
        // Not by an import, which says nothing about the person.
        item.file(in: made[1], byHand: false)
        XCTAssertEqual(offered(library), ["One", "Four", "Three"])
    }

    /// Filing happens hundreds at a time, so the use is noted once by what did it, not by every save.
    func testFilingByItselfNotesNothing() throws {
        let library = try TestLibrary()
        let item = Item(category: .idea, title: "Sofa")
        library.context.insert(item)
        let home = try collection("New home", in: library)
        item.file(in: home)
        XCTAssertNil(CollectionUse.last[home.id.uuidString])
    }

    func testEachActionNotesItsCollection() async throws {
        let library = try TestLibrary()
        let item = Item(category: .idea, title: "Sofa")
        library.context.insert(item)
        func isNoted(_ collection: ItemCollection) -> Bool { CollectionUse.last[collection.id.uuidString] != nil }

        let chosen = try collection("Chosen", in: library)
        item.choose(chosen, isIn: false)
        XCTAssertFalse(isNoted(chosen), "taking out isn’t using it")
        item.choose(chosen, isIn: true)
        XCTAssertTrue(isNoted(chosen))

        let added = try collection("Added", in: library)
        added.add([item])
        XCTAssertTrue(isNoted(added))

        let pasted = try collection("Pasted", in: library)
        library.processor.add(ShareInput(text: "A lamp"), to: pasted, into: library.context)
        XCTAssertTrue(isNoted(pasted))

        let pictured = try collection("Pictured", in: library)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        await PictureImport(defaults: defaults) { _ in nil }.add([Sample.photo(width: 310, height: 300)], to: pictured, with: library.processor, in: library.context) { $0 }
        XCTAssertTrue(isNoted(pictured))

        let suggested = try collection("Suggested", in: library)
        let offer = InterestSuggester.Offer(interest: try XCTUnwrap(Interest.all.first { $0.id == "nails" }), saves: [item])
        InterestSuggester(defaults: defaults).accept(offer, leaving: [], into: suggested, in: library.context, undo: library.undoableDelete)
        XCTAssertTrue(isNoted(suggested))

        let kept = try XCTUnwrap(SharedCopies.save(SharedDisplay(name: "Trip", style: CollectionStyle(.map, .been), people: [], posts: []),
                                                   into: library.context, saver: library.saver, undoing: library.undoableDelete))
        XCTAssertTrue(isNoted(kept))
        await library.settle()
        for item in try library.items() where item.hasOwnPicture { await ImageStore.shared.remove(item.id) }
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
