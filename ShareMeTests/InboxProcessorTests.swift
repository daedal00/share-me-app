import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

@MainActor
final class InboxProcessorTests: XCTestCase {
    private let link = Sample.link

    // MARK: Nothing leaves the inbox early

    func testShareStaysInTheInboxUntilTheLibraryIsSaved() async throws {
        let library = try TestLibrary()
        let entry = InboxEntry(input: ShareInput(text: "Call the plumber"), note: "monday")
        try library.inbox.save(entry)

        library.disk.isFull = true
        library.processor.drain(into: library.context)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.inbox.entries(), [entry])
        XCTAssertTrue(library.saver.showsProblem)
        XCTAssertEqual(try library.onlyItem().id, entry.id)

        library.disk.isFull = false
        library.processor.drain(into: library.context)
        XCTAssertTrue(library.inbox.isEmpty)
        XCTAssertFalse(library.saver.isFailing)
        XCTAssertEqual(try library.onlyItem().note, "monday")
        XCTAssertFalse(library.context.hasChanges)
    }

    func testDeletedBeforeItCouldBeSavedStaysDeleted() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: ShareInput(text: "Call the plumber")))
        library.disk.isFull = true
        library.processor.drain(into: library.context)
        await library.settle()
        library.undoableDelete.delete(try library.onlyItem(), in: library.context)
        library.undoableDelete.commit(in: library.context)
        library.disk.isFull = false
        library.processor.drain(into: library.context)
        XCTAssertEqual(try library.items().count, 0)
        XCTAssertTrue(library.inbox.isEmpty)
    }

    func testDamagedShareBlocksNothingAndIsKept() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: ShareInput(text: "Call the plumber")))
        try Data("{".utf8).write(to: library.inbox.directory.appendingPathComponent("damaged.json"))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.items().count, 1)
        XCTAssertEqual(library.inbox.unreadable().count, 1)
    }

    // MARK: Duplicates

    func testSameShareAndSamePostGiveOneItem() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let first = InboxEntry(createdAt: Date(timeIntervalSince1970: 1_000_000), input: ShareInput(url: link))
        try library.inbox.save(first)
        library.processor.drain(into: library.context)
        await library.settle()

        // The app was closed before the file could be removed, and later the post is shared again.
        try library.inbox.save(first)
        let second = InboxEntry(createdAt: Date(timeIntervalSince1970: 2_000_000), input: ShareInput(url: link), note: "for Ana")
        try library.inbox.save(second)
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.createdAt, second.createdAt)
        XCTAssertEqual(item.firstSavedAt, first.createdAt, "never changes")
        XCTAssertEqual(item.note, "for Ana")
    }

    func testReelSentWithoutItsLinkIsKeptAndRecognizedLater() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: ShareInput(), platform: .instagram, reelID: "17900000000000001"))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, "Reel from Instagram")
        XCTAssertTrue(item.isLinkOnly)
        XCTAssertTrue(item.lacksLink)
        XCTAssertNil(item.sourceURL, "a link can’t be made from the number")

        let link = URL(string: "https://www.instagram.com/reel/C4orzo/")!
        try library.inbox.save(InboxEntry(input: ShareInput(url: link, text: "Lemon orzo"), reelID: "17900000000000001"))
        library.processor.drain(into: library.context)
        await library.settle()
        let same = try library.onlyItem()
        XCTAssertEqual(same.id, item.id)
        XCTAssertEqual(same.sourceURL, link)
        XCTAssertFalse(same.lacksLink)
        XCTAssertEqual(same.rawText, "Lemon orzo")
    }

    func testShareSheetFinishingAfterTheImportStillCounts() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        var entry = InboxEntry(input: ShareInput(url: link))
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        (entry.note, entry.categoryOverride) = ("for Ana", .idea)
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.note, "for Ana")
        XCTAssertEqual(item.category, .idea)
    }

    func testAddingWhatWasJustDeletedBringsItBack() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        library.processor.add(ShareInput(url: link), into: library.context)
        await library.settle()
        library.undoableDelete.delete(try library.onlyItem(), in: library.context)
        library.processor.add(ShareInput(url: link), into: library.context)
        XCTAssertNil(library.undoableDelete.pending)
        library.undoableDelete.commit(in: library.context)
        XCTAssertEqual(try library.items().count, 1)
    }

    /// A short link only turns out to be a post that's already here once it has been followed.
    func testMergingAShortLinkLosesNothing() async throws {
        let library = try TestLibrary()
        let post = URL(string: "https://www.tiktok.com/@ana/video/123")!, short = URL(string: "https://vm.tiktok.com/ZTabc/")!
        library.web.page = LinkMetadata(url: post, description: "Lemon bars. Ingredients: 1 cup flour, 2 lemons, 1 egg")
        library.processor.add(ShareInput(url: post), into: library.context)
        await library.settle()
        let first = try library.onlyItem()

        try library.inbox.save(InboxEntry(input: ShareInput(url: short, text: "Try this with limes"), note: "for Ana", categoryOverride: .idea))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.id, first.id)
        XCTAssertEqual(item.note, "for Ana")
        XCTAssertTrue(item.rawText.contains("Try this with limes"))
        XCTAssertEqual(item.category, .idea)
        XCTAssertFalse(library.context.hasChanges)
    }

    func testShortLinkSomeoneMarkedIsNotMergedAway() async throws {
        let library = try TestLibrary()
        let post = URL(string: "https://www.tiktok.com/@ana/video/123")!, short = URL(string: "https://vm.tiktok.com/ZTabc/")!
        library.web.page = LinkMetadata(url: post, description: "Lemon bars")
        library.processor.add(ShareInput(url: post), into: library.context)
        await library.settle()
        library.processor.add(ShareInput(url: short), into: library.context)
        try library.items().first { $0.sourceURL == short }?.isFavorite = true
        await library.settle()
        XCTAssertEqual(try library.items().count, 2)
    }

    // MARK: Offline

    func testSavedOfflineIsReadWhenTheConnectionReturns() async throws {
        let library = try TestLibrary()
        library.network.update(false)
        try library.inbox.save(InboxEntry(input: ShareInput(url: link)))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.status, .failed)
        XCTAssertEqual(item.readFailures, 0, "being offline says nothing about the link")
        let requests = library.web.requests
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, requests, "nothing is tried without a connection")

        library.web.page = Sample.recipePage
        library.network.update(true)
        await library.settle()
        XCTAssertEqual(item.status, .parsed)
        XCTAssertEqual(item.category, .recipe)
        XCTAssertEqual(item.details.recipe?.ingredients, ["1 cup flour", "2 lemons"])
    }

    func testDeadLinkIsNotTriedForever() async throws {
        let library = try TestLibrary()
        library.processor.add(ShareInput(url: link), into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.readFailures, 1)
        for _ in 0..<20 {
            item.readFailedAt = .distantPast
            library.processor.drain(into: library.context)
            await library.settle()
        }
        XCTAssertEqual(library.web.requests, 6)
        XCTAssertEqual(try library.items().count, 1)

        // Unless the person asks.
        library.web.page = Sample.recipePage
        library.processor.reparse(item, in: library.context)
        await library.settle()
        XCTAssertEqual(item.title, "Lemon Bars")
        XCTAssertEqual(item.readFailures, 0)
    }

    func testRefusedLinkIsNotTriedAgainAndTakesACaption() async throws {
        let library = try TestLibrary()
        library.web.refuses = true
        library.processor.add(ShareInput(url: link), into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.status, .parsed)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)

        library.processor.addCaption("Lemon bars\nIngredients\n1 cup flour\n2 lemons\nMethod\nBake for 20 minutes.", to: item, in: library.context)
        await library.settle()
        XCTAssertEqual(item.category, .recipe)
        XCTAssertEqual(item.title, "Lemon bars")
        XCTAssertEqual(item.details.recipe?.ingredients.count, 2)
    }

    func testReadingOrMovingOfflineKeepsGoodDetails() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        library.processor.add(ShareInput(url: link), into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        let recipe = item.details.recipe

        library.web.page = nil
        library.processor.reparse(item, in: library.context)
        await library.settle()
        XCTAssertEqual(item.title, "Lemon Bars")
        XCTAssertEqual(item.details.recipe, recipe)

        library.processor.move(item, to: .idea, in: library.context)
        await library.settle()
        XCTAssertEqual(item.category, .idea)
        library.processor.reparse(item, in: library.context)
        await library.settle()
        XCTAssertEqual(item.category, .idea, "a chosen category stays when it's read again")
        library.processor.move(item, to: .recipe, in: library.context)
        await library.settle()
        XCTAssertEqual(item.details.recipe, recipe)
    }

    // MARK: Posts that crash the app

    /// Whether it was being read for the first time or tried again later, two crashes are enough.
    func testPostThatKeepsCrashingTheAppIsLeftAlone() async throws {
        for status in [ItemStatus.pending, .failed] {
            let bad = Item(title: "Bad", sourceURL: link, status: status)
            let once = Item(title: "Unlucky", sourceURL: URL(string: "https://example.com/other"), status: status)
            let library = try TestLibrary(unfinished: [bad.id, bad.id, once.id])
            library.web.page = Sample.recipePage
            library.context.insert(bad)
            library.context.insert(once)
            library.processor.drain(into: library.context)
            await library.settle()
            for _ in 0..<200 where once.status != .parsed { try? await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(library.web.requests, 1, "only the other one is read")
            XCTAssertEqual(bad.status, .parsed)
            XCTAssertEqual(bad.title, "Bad")
            XCTAssertEqual(once.title, "Lemon Bars")

            // The person can still ask.
            library.processor.reparse(bad, in: library.context)
            await library.settle()
            XCTAssertEqual(bad.title, "Lemon Bars")
        }
    }

    func testFinishedReadingsAreForgotten() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        library.processor.add(ShareInput(url: link), into: library.context)
        library.processor.move(try library.onlyItem(), to: .idea, in: library.context) // read twice in a row
        await library.settle()
        let id = try library.onlyItem().id
        XCTAssertEqual(ReadAttempts(file: library.readsFile).plan(for: [id]).together, [id])
    }

    func testCaptionSentFromInstagramKeepsItsPlatform() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: ShareInput(text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons"), platform: .instagram))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.platform, .instagram)
        XCTAssertEqual(item.category, .recipe)
    }

    // MARK: Changes made while reading

    func testChangesDuringAReadWin() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        library.web.delay = .milliseconds(100)
        library.processor.add(ShareInput(url: link), into: library.context)
        let item = try library.onlyItem()
        item.rename(to: "Ana’s bars")
        library.processor.move(item, to: .trip, in: library.context)
        library.processor.move(item, to: .idea, in: library.context) // where it started, but now it's a choice
        await library.settle()
        XCTAssertEqual(item.category, .idea)
        XCTAssertEqual(item.title, "Ana’s bars")
    }

    func testCategoryChosenInTheShareSheetFillsItsDetails() async throws {
        let library = try TestLibrary()
        let text = "Weekend getaway from Seattle: 2 days\n📍 Leavenworth\n📍 Lake Wenatchee\n📍 Snoqualmie Falls"
        var entry = InboxEntry(input: ShareInput(text: text), categoryOverride: .trip)
        entry.parsed = ExtractionPipeline.parse(input: entry.input, metadata: nil, categoryOverride: .place)
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.category, .trip)
        XCTAssertEqual(item.details.trip?.stops.count, 3)
    }

    func testShareThatCrashedTheAppBeforeItCouldBeStoredIsLeftAlone() async throws {
        let entry = InboxEntry(input: ShareInput(url: link))
        let library = try TestLibrary(unfinished: [entry.id, entry.id])
        library.web.page = Sample.recipePage
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        XCTAssertEqual(try library.onlyItem().status, .parsed)
        XCTAssertEqual(try library.onlyItem().sourceURL, link)
    }

    func testClosingTheAppWhileReadingIsNoCrash() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        library.web.delay = .milliseconds(200)
        library.processor.add(ShareInput(url: link), into: library.context)
        let id = try library.onlyItem().id
        XCTAssertEqual(ReadAttempts(file: library.readsFile).plan(for: [id]).oneByOne, [id])
        library.processor.pause()
        XCTAssertEqual(ReadAttempts(file: library.readsFile).plan(for: [id]).together, [id])
        library.processor.resume()
        XCTAssertEqual(ReadAttempts(file: library.readsFile).plan(for: [id]).oneByOne, [id])
        await library.settle()
    }

    // MARK: Collections

    func testSeveralPicturesAreEachASaveOfTheirOwn() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails", style: CollectionStyle(.looks, .tried))
        library.context.insert(nails)
        let adding = PictureImport()
        // The one in the middle can't be opened.
        await adding.add([Sample.photo(width: 600, height: 400), nil, Sample.photo(width: 400, height: 600)], to: nails,
                         with: library.processor, in: library.context) { $0 }
        await library.settle()
        XCTAssertEqual(adding.outcome, PictureImport.Outcome(added: 2, failed: 1))
        XCTAssertEqual(adding.outcome?.message, "2 pictures added, 1 couldn’t be opened or stored")
        XCTAssertFalse(adding.isRunning)
        let items = try library.items()
        XCTAssertEqual(items.count, 2)
        for item in items {
            XCTAssertTrue(item.hasOwnPicture)
            XCTAssertTrue(item.isUnnamed)
            XCTAssertEqual(item.collections?.map(\.name), ["Nails"])
            let isThere = await hasFile(item.id)
            XCTAssertTrue(isThere)
            await ImageStore.shared.remove(item.id)
        }
    }

    func testPictureWithALinkInItStaysAPicture() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        for _ in 0..<2 {
            XCTAssertTrue(library.processor.add(Sample.photo(width: 60, height: 40), text: "Lemon bars \(link.absoluteString)", to: trip, into: library.context))
        }
        await library.settle()
        XCTAssertEqual(try library.items().filter(\.hasOwnPicture).count, 2)
        XCTAssertEqual(trip.items?.count, 2)
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    func testLinkAddedAgainFromACollectionIsFiledThere() async throws {
        let library = try TestLibrary()
        library.processor.add(ShareInput(url: link), into: library.context)
        let baking = ItemCollection(name: "Baking")
        library.context.insert(baking)
        library.processor.add(ShareInput(url: link), to: baking, into: library.context)
        await library.settle()
        XCTAssertEqual(try library.onlyItem().collections?.map(\.name), ["Baking"])
    }

    // MARK: Pictures

    private func hasFile(_ id: UUID) async -> Bool { await ImageStore.shared.picture(for: id, from: nil) != nil }

    func testSharedPictureIsKeptUntilItsSaveIsDeleted() async throws {
        let library = try TestLibrary()
        let entry = InboxEntry(input: ShareInput(), note: "for spring", hasPicture: true)
        try library.inbox.save(entry, picture: XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo())))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertTrue(item.hasOwnPicture)
        XCTAssertEqual(item.title, "Picture")
        XCTAssertEqual(item.note, "for spring")
        XCTAssertEqual(item.status, .parsed)
        XCTAssertFalse(item.isLinkOnly)
        XCTAssertTrue(library.inbox.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.inbox.pictureURL(for: entry.id).path))
        var isThere = await hasFile(entry.id)
        XCTAssertTrue(isThere)

        // Words added later may come with a page that has a picture. It must not take this one's place.
        var read = item.parsed
        (read.title, read.imageURL) = ("Lemon Bars", URL(string: "https://example.com/other.jpg"))
        item.apply(read)
        XCTAssertTrue(item.hasOwnPicture)

        UndoableDelete.erase([item], in: library.context, saver: library.saver)
        for _ in 0..<200 where isThere {
            try? await Task.sleep(for: .milliseconds(10))
            isThere = await hasFile(entry.id)
        }
        XCTAssertFalse(isThere)
    }

    func testPictureStaysInTheInboxUntilTheLibraryIsSaved() async throws {
        let library = try TestLibrary()
        let entry = InboxEntry(input: ShareInput(), hasPicture: true), picture = Data("picture".utf8)
        try library.inbox.save(entry, picture: picture)
        library.disk.isFull = true
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.inbox.picture(for: entry), picture)
        library.disk.isFull = false
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertTrue(library.inbox.isEmpty)
        XCTAssertEqual(try library.items().count, 1)
        await ImageStore.shared.remove(entry.id)
    }

    func testPictureThatCantBeCopiedWaitsWhole() async throws {
        let library = try TestLibrary(pictures: ImageStore(folder: URL(fileURLWithPath: "/dev/null/Pictures")))
        let entry = InboxEntry(input: ShareInput(), hasPicture: true), other = InboxEntry(input: ShareInput(text: "Call the plumber"))
        try library.inbox.save(entry, picture: Data("picture".utf8))
        try library.inbox.save(other)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.onlyItem().id, other.id)
        XCTAssertEqual(library.inbox.entries(), [entry])
        XCTAssertFalse(library.processor.add(ShareInput(), picture: Data("picture".utf8), into: library.context))
        XCTAssertEqual(try library.items().count, 1, "nothing half saved")
    }

    func testPicturesCanBeSearched() async throws {
        let store = ImageStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let library = try TestLibrary(pictures: store)
        let item = Item(title: "Picture"), other = Item(title: "Lemon bars", note: "for Ana")
        library.context.insert(item)
        library.context.insert(other)
        try store.keep(Sample.photo(width: 300, height: 200), for: item.id)
        XCTAssertEqual(store.unread(), [item.id])
        // The simulator may not see things, but it can always tell colors.
        let words = await store.readWords(of: item.id)
        XCTAssertEqual(words?.colors, ["red"], "the system's pink is nearly red")
        let again = await store.readWords(of: item.id)
        XCTAssertNil(again, "once is enough")

        let search = LibrarySearch(pictures: store)
        XCTAssertEqual(search.results(for: "lemon", in: [item, other]).map(\.id), [other.id], "before it's ready")
        await search.refresh([item, other])
        XCTAssertEqual(search.results(for: "lemmon bar", in: [item, other]).map(\.id), [other.id])
        XCTAssertEqual(search.results(for: "", in: [item, other]).count, 2)
        other.title = "Plum tart"
        await search.refresh([item, other])
        XCTAssertEqual(search.results(for: "plum", in: [item, other]).map(\.id), [other.id])
        XCTAssertEqual(search.results(for: "plum", in: [item]).count, 0, "deleted since")

        // What's in a collection is only compared with the rest of it.
        let nails = ItemCollection(name: "Nails for June")
        library.context.insert(nails)
        item.note = "wild flowers"
        item.file(in: nails)
        let better = Item(title: "Beach flowers")
        library.context.insert(better)
        await search.refresh([item, other, better])
        XCTAssertEqual(search.results(for: "nails june", in: [item, other, better]).map(\.id), [item.id])
        XCTAssertEqual(search.results(for: "beach flowers", in: [item, other, better]).first?.id, better.id)
        XCTAssertEqual(search.results(for: "beach flowers", in: [item]).map(\.id), [item.id])

        await store.remove(item.id)
        XCTAssertTrue(store.words(for: [item.id]).isEmpty)
        XCTAssertEqual(store.unread(), [])
    }

    func testPictureThatIsGoneStillSavesTheNote() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: ShareInput(), note: "for Ana", hasPicture: true))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.note, "for Ana")
        XCTAssertFalse(item.hasOwnPicture)
    }

    func testPictureAddedInTheApp() async throws {
        let library = try TestLibrary()
        let picture = try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo()))
        XCTAssertTrue(library.processor.add(ShareInput(text: "Almond, milky pink"), picture: picture, into: library.context))
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertTrue(item.hasOwnPicture)
        XCTAssertEqual(item.title, "Almond, milky pink")
        await ImageStore.shared.remove(item.id)

        library.processor.add(ShareInput(url: link), picture: picture, into: library.context)
        await library.settle()
        XCTAssertFalse(try XCTUnwrap(library.items().first { $0.sourceURL == link }).hasOwnPicture, "a link brings its own")
    }
}
