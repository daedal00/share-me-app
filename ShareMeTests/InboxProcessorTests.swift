import SwiftData
import UIKit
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

    func testNameGivenInTheShareSheetIsTheTitle() async throws {
        let library = try TestLibrary()
        let reel = ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/"))
        try library.inbox.save(InboxEntry(input: reel, name: "Red nails"))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, "Red nails")
        XCTAssertFalse(item.needsName)
        XCTAssertFalse(item.isLinkOnly)

        // Reading it later finds the page's own title, which isn't what they called it.
        item.apply(ExtractionPipeline.parse(input: reel, metadata: LinkMetadata(title: "Cherry nails for spring")))
        XCTAssertEqual(item.title, "Red nails")

        // Shared again under another name: neither is lost.
        try library.inbox.save(InboxEntry(input: reel, name: "For the wedding"))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.onlyItem().title, "Red nails")
        XCTAssertEqual(try library.onlyItem().note, "For the wedding")
    }

    func testNameThatComesAfterTheImportStillCounts() async throws {
        let library = try TestLibrary()
        var entry = InboxEntry(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/")))
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertTrue(item.needsName)
        entry.name = "Red nails"
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.onlyItem().title, "Red nails")
        XCTAssertFalse(item.needsName)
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

    /// The app that hosts these tests takes in its inbox into a throwaway library, so a real share must not be there.
    func testTestsHaveAnInboxOfTheirOwn() throws {
        let real = SharedInbox(directory: SharedInbox.ownFolder)
        let waiting = InboxEntry(input: ShareInput(text: "Call the plumber"))
        try real.save(waiting)
        defer { real.remove(waiting.id) }
        XCTAssertFalse(AppConfig.inbox.entries().contains(waiting))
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

    /// Naming it in the share sheet is no reason to keep a second save of the same post. Neither name is lost.
    func testNamedShortLinkToASavedPostBecomesOneSave() async throws {
        let post = URL(string: "https://www.tiktok.com/@ana/video/123")!, short = URL(string: "https://vm.tiktok.com/ZTabc/")!
        for olderName in [nil, "Sunday bars"] {
            let library = try TestLibrary()
            library.web.page = LinkMetadata(url: post, description: "Lemon bars")
            library.processor.add(ShareInput(url: post), into: library.context)
            await library.settle()
            let first = try library.onlyItem()
            if let olderName { first.rename(to: olderName) }

            try library.inbox.save(InboxEntry(input: ShareInput(url: short), name: "For Ana"))
            library.processor.drain(into: library.context)
            await library.settle()
            let item = try library.onlyItem()
            XCTAssertEqual(item.id, first.id)
            XCTAssertEqual(item.title, olderName ?? "For Ana")
            XCTAssertEqual(item.note, olderName == nil ? nil : "For Ana")
        }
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
        let adding = PictureImport(defaults: try emptyDefaults())
        let photos = [Sample.photo(width: 600, height: 400), nil, Sample.photo(width: 400, height: 600)]
        // The one in the middle can't be opened.
        await adding.add(photos, to: nails, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nails)?.outcome, AddedPictures(added: 2, unopened: 1))
        XCTAssertEqual(adding.status(of: nails)?.isRunning, false)
        for _ in 0..<500 where adding.status(of: nails)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        // Chosen again, together with a new one.
        await adding.add([photos[0], photos[2], Sample.photo(width: 500, height: 500)], to: nails, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nails)?.outcome, AddedPictures(added: 1, repeated: 2))
        await library.settle()
        let items = try library.items()
        XCTAssertEqual(items.count, 3)
        for item in items {
            XCTAssertTrue(item.hasOwnPicture)
            XCTAssertTrue(item.isUnnamed)
            XCTAssertEqual(item.collections?.map(\.name), ["Nails"])
            let isThere = await hasFile(item.id)
            XCTAssertTrue(isThere)
            await ImageStore.shared.remove(item.id)
        }
    }

    /// Reading gives up when it takes too long, which says nothing about the picture.
    func testPictureWhoseReadingGaveUpIsReadLater() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        var answers: [String?] = [nil, "Almond, milky pink"]
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in answers.removeFirst() }
        await adding.add([Sample.photo()], to: nails, with: library.processor, in: library.context) { $0 }
        for _ in 0..<200 where answers.count == 2 { try? await Task.sleep(for: .milliseconds(10)) }
        let item = try library.onlyItem()
        XCTAssertEqual(item.rawText, "")
        XCTAssertFalse(adding.isWaiting(item.id), "it gave up, so it can be named")

        await adding.readAgain(with: library.processor, in: library.context)
        await library.settle()
        XCTAssertTrue(item.rawText.contains("Almond, milky pink"))
        await ImageStore.shared.remove(item.id)
    }

    func testAddingWaitsWhileThePhoneIsLocked() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        var isLocked = false, loads = 0
        let adding = PictureImport(defaults: try emptyDefaults(), lock: PhoneLock { isLocked })
        let task = Task {
            await adding.add([300, 400], to: nails, with: library.processor, in: library.context) { width -> Data? in
                loads += 1
                // Locked while the second one is on its way, which then can't be opened.
                if loads == 2 { isLocked = true }
                return isLocked ? nil : Sample.photo(width: width, height: 200)
            }
        }
        for _ in 0..<500 where !isLocked { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(adding.status(of: nails)?.outcome, AddedPictures(added: 1), "it isn't given up")
        XCTAssertEqual(adding.status(of: nails)?.isRunning, true)
        isLocked = false
        await task.value
        XCTAssertEqual(adding.status(of: nails)?.outcome, AddedPictures(added: 2))
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    func testPicturesTheAppWasClosedOnAreReported() async throws {
        let library = try TestLibrary()
        let defaults = try emptyDefaults()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        var left: [Int?] = []
        let adding = PictureImport(defaults: defaults)
        await adding.add([600, 500, 400], to: nails, with: library.processor, in: library.context) { width in
            // What the next launch would find if the app was closed here.
            left.append(PictureImport(defaults: defaults).interrupted[nails.id])
            return Sample.photo(width: width, height: 300)
        }
        XCTAssertEqual(left, [3, 2, 1])
        XCTAssertTrue(PictureImport(defaults: defaults).interrupted.isEmpty)
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// Every picture that isn't in yet has to be chosen again, also one that couldn't be opened before the app closed.
    func testAClosedAppSaysExactlyHowManyAreNotIn() async throws {
        let library = try TestLibrary()
        let defaults = try emptyDefaults()
        var left: [Int] = []
        let adding = PictureImport(defaults: defaults) { _ in "" }
        let photos = [Sample.photo(width: 650, height: 300), nil, Sample.photo(width: 550, height: 300)]
        await adding.add(photos, to: nil, with: library.processor, in: library.context) { photo in
            left.append(PictureImport(defaults: defaults).interrupted.values.reduce(0, +))
            return photo
        }
        XCTAssertEqual(left, [3, 2, 2])
        XCTAssertTrue(PictureImport(defaults: defaults).interrupted.isEmpty, "a finished batch has said what it couldn't do")
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    func testScreenshotsWaitWhileThePhoneIsHotAndGoOnByThemselves() async throws {
        let library = try TestLibrary()
        var pause: AddingPause? = .hot, loads = 0, reads = 0
        let adding = PictureImport(defaults: try emptyDefaults(), conditions: { _ in pause }, pauseStep: .milliseconds(10)) { _ in
            reads += 1
            return ""
        }
        let photos = [Sample.photo(width: 660, height: 300), Sample.photo(width: 560, height: 300)]
        let task = Task {
            await adding.add(photos, to: nil, with: library.processor, in: library.context, isPaced: true) { photo -> Data? in
                loads += 1
                return photo
            }
        }
        for _ in 0..<500 where adding.status(of: nil)?.pause == nil { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(adding.status(of: nil)?.pause, .hot)
        XCTAssertEqual(adding.pause, .hot, "search says why too")
        XCTAssertEqual(loads, 0)
        pause = nil
        await task.value
        for _ in 0..<500 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual([loads, reads], [2, 2])
        XCTAssertNil(adding.status(of: nil)?.pause)
        XCTAssertNil(adding.pause)
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// Hundreds take a while to copy, and nothing can be found until something is read.
    func testTheFirstDozenScreenshotsAreReadBeforeTheRestAreCopied() async throws {
        let library = try TestLibrary()
        var reads = 0, readsBeforeLoad: [Int] = []
        let adding = PictureImport(defaults: try emptyDefaults(), conditions: { _ in nil }) { _ in
            reads += 1
            return ""
        }
        let photos = (0..<14).map { Sample.photo(width: 300 + $0 * 20, height: 310) }
        await adding.add(photos, to: nil, with: library.processor, in: library.context, isPaced: true) { photo -> Data? in
            readsBeforeLoad.append(reads)
            return photo
        }
        XCTAssertEqual(readsBeforeLoad, Array(repeating: 0, count: 12) + [12, 12])
        for _ in 0..<500 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(reads, 14, "each once")
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// Low on power it's the reading that waits, and the pictures still have to get in.
    func testReadingThatHasToWaitDoesNotKeepTheRestFromBeingCopied() async throws {
        let library = try TestLibrary()
        var reads = 0
        let adding = PictureImport(defaults: try emptyDefaults(), conditions: { $0 ? .lowBattery : nil }, pauseStep: .milliseconds(10)) { _ in
            reads += 1
            return ""
        }
        let photos = (0..<14).map { Sample.photo(width: 310 + $0 * 20, height: 320) }
        let task = Task { await adding.add(photos, to: nil, with: library.processor, in: library.context, isPaced: true) { $0 } }
        for _ in 0..<500 where adding.status(of: nil)?.outcome.added != 14 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.status(of: nil)?.outcome.added, 14)
        XCTAssertEqual(reads, 0)
        // The line can be closed while they wait, and search still has to know.
        adding.forget(nil)
        XCTAssertNil(adding.status(of: nil))
        XCTAssertEqual(adding.pause, .lowBattery)
        task.cancel()
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// The one that may go on takes back its own reason, not the one the other still waits for.
    func testAddingThatGoesOnDoesNotHideThatReadingStillWaits() async throws {
        let library = try TestLibrary()
        var isLow = true
        // Long enough that the reading can't say it again before this looks.
        let adding = PictureImport(defaults: try emptyDefaults(), conditions: { $0 && isLow ? .lowBattery : nil }, pauseStep: .seconds(3)) { _ in "" }
        let photos = [Sample.photo(width: 870, height: 320), Sample.photo(width: 890, height: 320)]
        await adding.add([photos[0]], to: nil, with: library.processor, in: library.context, isPaced: true) { $0 }
        for _ in 0..<500 where adding.pause == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.pause, .lowBattery)
        // One that doesn't open leaves nothing to read, so nothing says the reason again.
        await adding.add([photos[1]], to: nil, with: library.processor, in: library.context, isPaced: true) { _ in nil }
        XCTAssertEqual(adding.pause, .lowBattery, "search says why")
        XCTAssertEqual(adding.status(of: nil)?.pause, .lowBattery, "and so does the line")
        isLow = false
        for _ in 0..<1000 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(adding.pause)
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// The steps after the welcome are for people who have just seen it.
    func testAnInstallFromBeforeTheWelcomeNeverGetsTheStepsAfterIt() {
        for moment in [IntroStep.Moment.addedScreenshots, .searched, .closed] {
            XCTAssertNil(IntroStep.after(nil, moment))
        }
        XCTAssertEqual(IntroStep.after(.start, .addedScreenshots), .find)
        XCTAssertEqual(IntroStep.after(.start, .searched), .start, "nothing was added yet")
        XCTAssertEqual(IntroStep.after(.find, .searched), .share)
        XCTAssertEqual(IntroStep.after(.find, .closed), .done)
        XCTAssertEqual(IntroStep.after(.share, .closed), .done)
        XCTAssertEqual(IntroStep.after(.done, .addedScreenshots), .done)
    }

    func testAPictureChosenBesideALinkBecomesItsCoverIfItHasNone() async throws {
        let library = try TestLibrary()
        let first = Sample.photo(width: 670, height: 300), second = Sample.photo(width: 570, height: 300)
        let new = try XCTUnwrap(library.processor.save(ShareInput(text: link.absoluteString), picture: first, into: library.context))
        XCTAssertTrue(new.hasOwnPicture)
        // Added again with another: the cover it has stays.
        let again = try XCTUnwrap(library.processor.save(ShareInput(text: link.absoluteString), picture: second, into: library.context))
        XCTAssertEqual(again.id, new.id)
        var keeps = await library.processor.isKept(first, in: library.context)
        XCTAssertTrue(keeps)
        keeps = await library.processor.isKept(second, in: library.context)
        XCTAssertFalse(keeps)

        let bare = try XCTUnwrap(library.processor.save(ShareInput(text: "https://example.com/bare"), into: library.context))
        await library.settle()
        XCTAssertNil(bare.imageURLString)
        let filled = try XCTUnwrap(library.processor.save(ShareInput(text: "https://example.com/bare"), picture: second, into: library.context))
        XCTAssertEqual(filled.id, bare.id)
        XCTAssertTrue(filled.hasOwnPicture)
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    func testASecondBatchChosenDuringTheReadingGetsOneReceiptWithTheFirst() async throws {
        let library = try TestLibrary()
        var finish: [CheckedContinuation<String?, Never>] = []
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in await withCheckedContinuation { finish.append($0) } }
        await adding.add([Sample.photo(width: 680, height: 300)], to: nil, with: library.processor, in: library.context) { $0 }
        for _ in 0..<200 where finish.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        await adding.add([Sample.photo(width: 580, height: 300)], to: nil, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nil)?.outcome, AddedPictures(added: 2))
        XCTAssertEqual(adding.status(of: nil)?.added.count, 2)
        for _ in 0..<200 where finish.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.status(of: nil)?.unreadYet.count, 2)
        finish.forEach { $0.resume(returning: "") }
        for _ in 0..<200 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.status(of: nil)?.unreadYet, [])
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    func testPictureOnAFullPhoneComesBackToItsCollection() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        XCTAssertTrue(library.saver.save(library.context))
        library.disk.isFull = true
        let item = try XCTUnwrap(library.processor.add(Sample.photo(width: 60, height: 40), to: nails, into: library.context))
        XCTAssertEqual(library.inbox.entries().first?.collectionID, nails.id)
        await library.settle()
        await ImageStore.shared.remove(item.id)

        // The next launch has the inbox, and a library without the picture.
        let next = try TestLibrary()
        let sameNails = ItemCollection(name: "Nails")
        sameNails.id = nails.id
        next.context.insert(sameNails)
        for entry in library.inbox.entries() { try next.inbox.save(entry, picture: try library.inbox.picture(for: entry)) }
        next.processor.drain(into: next.context)
        await next.settle()
        XCTAssertEqual(try next.onlyItem().collections?.map(\.id), [nails.id])
        await ImageStore.shared.remove(item.id)
    }

    func testPictureThatCannotBeStoredAnywhereIsNotCounted() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        XCTAssertTrue(library.saver.save(library.context))
        library.disk.isFull = true
        // A file where the inbox's folder should be: nothing can be written there.
        try? FileManager.default.removeItem(at: library.inbox.directory)
        try Data().write(to: library.inbox.directory)
        let adding = PictureImport(defaults: try emptyDefaults())
        await adding.add([Sample.photo(width: 60, height: 40)], to: nails, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nails)?.outcome, AddedPictures(unstored: 1))
        XCTAssertEqual(try library.items().count, 0)
    }

    /// Reading is what takes longest, so an added picture is looked at once: by the one adding it.
    func testAnAddedPictureIsNotReadASecondTime() async throws {
        let library = try TestLibrary()
        // What's still in line from before is done first.
        await ImageStore.shared.readWords(of: UUID())
        let before = LibraryWork.soFar.picturesLookedAt
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in "Almond, milky pink" }
        await adding.add([Sample.photo(width: 630, height: 400)], to: nil, with: library.processor, in: library.context) { $0 }
        await library.settle()
        try? await Task.sleep(for: .milliseconds(500))
        await ImageStore.shared.readWords(of: UUID())
        XCTAssertEqual(LibraryWork.soFar.picturesLookedAt - before, 0)
        let item = try library.onlyItem()
        XCTAssertTrue(item.rawText.contains("Almond, milky pink"))
        await ImageStore.shared.remove(item.id)
    }

    /// Looking for a repeat must not take longer the more is saved.
    func testLookingForARepeatFetchesOnlyWhatMatches() async throws {
        let library = try TestLibrary()
        let nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        let kept = [(640, 400), (400, 640)].map { Sample.photo(width: $0.0, height: $0.1) }
        for photo in kept { XCTAssertNotNil(library.processor.add(photo, to: nil, into: library.context)) }
        await library.settle()
        let before = LibraryWork.soFar.savesFetched
        let isNewOneKept = await library.processor.isKept(Sample.photo(width: 500, height: 510), in: library.context)
        XCTAssertFalse(isNewOneKept)
        XCTAssertEqual(LibraryWork.soFar.savesFetched - before, 0)
        let isOldOneKept = await library.processor.isKept(kept[0], in: library.context)
        XCTAssertTrue(isOldOneKept)
        XCTAssertEqual(LibraryWork.soFar.savesFetched - before, 1, "only the one that matches")
        // It's in the library, but not in this collection.
        let isInNails = await library.processor.isKept(kept[0], in: nails)
        XCTAssertFalse(isInNails)
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// From "+" on Home there's no collection, so what was added before is looked for in the whole library.
    func testSeveralPicturesWithNoCollection() async throws {
        let library = try TestLibrary()
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in "" }
        let photos = [Sample.photo(width: 610, height: 400), Sample.photo(width: 400, height: 610)]
        await adding.add(photos, to: nil, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nil)?.outcome, AddedPictures(added: 2))
        XCTAssertEqual(Set(adding.status(of: nil)?.added ?? []), Set(try library.items().map(\.id)))
        for _ in 0..<200 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        await adding.add(photos, to: nil, with: library.processor, in: library.context) { $0 }
        XCTAssertEqual(adding.status(of: nil)?.outcome, AddedPictures(repeated: 2))
        XCTAssertEqual(adding.status(of: nil)?.added, [], "only the ones just added")
        adding.forget(nil)
        XCTAssertNil(adding.status(of: nil))
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// Naming is offered only once the words are read, which can give a picture its name.
    func testPicturesAreUnreadUntilTheirWordsAreIn() async throws {
        let library = try TestLibrary()
        var finish: CheckedContinuation<String?, Never>?
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in await withCheckedContinuation { finish = $0 } }
        await adding.add([Sample.photo(width: 620, height: 400)], to: nil, with: library.processor, in: library.context) { $0 }
        let item = try library.onlyItem()
        for _ in 0..<200 where finish == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.status(of: nil)?.unreadYet, [item.id])
        XCTAssertTrue(adding.isWaiting(item.id), "nothing asks for a name yet")
        finish?.resume(returning: "Almond milk, two cups")
        for _ in 0..<200 where adding.status(of: nil)?.unreadYet.isEmpty == false { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(adding.status(of: nil)?.unreadYet, [])
        XCTAssertFalse(adding.isWaiting(item.id))
        await library.settle()
        XCTAssertFalse(item.needsName)
        XCTAssertEqual(NameAFewView.waiting(in: library.context, only: [item.id]).map(\.id), [])
        await ImageStore.shared.remove(item.id)
    }

    /// Thirty photos of 12 megapixels would take 1.4 GB if they were all open at once.
    func testThirtyLargePicturesAreNotAllHeldAtOnce() async throws {
        let library = try TestLibrary()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (0..<30).map { number in
            let file = folder.appendingPathComponent("\(number).jpg")
            try autoreleasepool { try Sample.photo(width: 4000, height: 3000 - number * 20).write(to: file) }
            return file
        }
        var peak: UInt64 = 0
        let adding = PictureImport(defaults: try emptyDefaults()) { _ in
            peak = max(peak, Self.footprint())
            return ""
        }
        let start = Self.footprint()
        await adding.add(files, to: nil, with: library.processor, in: library.context) { file in
            peak = max(peak, Self.footprint())
            return try? Data(contentsOf: file)
        }
        peak = max(peak, Self.footprint())
        XCTAssertEqual(adding.status(of: nil)?.outcome, AddedPictures(added: 30))
        let grown = Int(peak > start ? peak - start : 0) / 1_000_000
        print("30 large pictures: memory grew by at most \(grown) MB")
        XCTAssertLessThan(grown, 250)
        await library.settle()
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// What the app takes of the phone's memory now, as iOS counts it.
    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    func testWantListIsAPictureOfWhatIsMissing() async throws {
        let library = try TestLibrary()
        let cards = ItemCollection(name: "Photocards", style: CollectionStyle(.haveWant, .have))
        library.context.insert(cards)
        for width in [60, 80, 100, 120] { XCTAssertNotNil(library.processor.add(Sample.photo(width: width, height: 90), to: cards, into: library.context)) }
        await library.settle()
        let items = try library.items()
        items[0].isDone = true
        items[1].rename(to: "Yuna")
        let list = WantList(cards, saves: items)
        XCTAssertEqual(list.wants.count, 3)
        XCTAssertEqual(list.text, "Photocards, still looking for:\n• Yuna\n• 2 more, in the picture")
        let drawn = try await list.drawn()
        let picture = try XCTUnwrap(UIImage(data: drawn))
        XCTAssertEqual(picture.size.width * picture.scale, 1164)
        XCTAssertGreaterThan(picture.size.height * picture.scale, 700)
        for item in items { await ImageStore.shared.remove(item.id) }
    }

    private func emptyDefaults() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)) }

    func testPictureWithALinkInItStaysAPicture() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        for width in [60, 80] {
            let item = try XCTUnwrap(library.processor.add(Sample.photo(width: width, height: 40), to: trip, into: library.context))
            library.processor.addCaption("Lemon bars \(link.absoluteString)", to: item, in: library.context)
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

    func testWordsReadAfterThePictureWasImportedAreAdded() async throws {
        let library = try TestLibrary()
        var entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try library.inbox.save(entry, picture: XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo())))
        library.processor.drain(into: library.context)
        await library.settle()
        entry.input = ShareInput(text: "Almond, milky pink")
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.rawText, "Almond, milky pink")
        XCTAssertTrue(item.hasOwnPicture)
        XCTAssertTrue(library.inbox.isEmpty)
        await ImageStore.shared.remove(entry.id)
    }

    func testALinkFoundAfterThePictureWasImportedIsKept() async throws {
        for text in ["Try these", nil] {
            let library = try TestLibrary()
            library.web.page = Sample.recipePage
            var entry = InboxEntry(input: ShareInput(), hasPicture: true)
            try library.inbox.save(entry, picture: XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo())))
            library.processor.drain(into: library.context)
            await library.settle()
            // The share sheet only keeps the page's picture when there's a link. This one is in the library by now.
            (entry.input, entry.hasPicture) = (ShareInput(url: link, text: text), false)
            try library.inbox.save(entry)
            library.processor.drain(into: library.context)
            await library.settle()
            let item = try library.onlyItem()
            XCTAssertEqual(item.sourceURL, link)
            XCTAssertEqual(item.details.recipe?.ingredients, ["1 cup flour", "2 lemons"])
            XCTAssertTrue(item.hasOwnPicture)
            XCTAssertTrue(library.inbox.isEmpty)

            // Only the first link counts.
            entry.input.url = URL(string: "https://example.com/other")
            try library.inbox.save(entry)
            library.processor.drain(into: library.context)
            await library.settle()
            XCTAssertEqual(try library.onlyItem().sourceURL, link)
            await ImageStore.shared.remove(entry.id)
        }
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

    /// As while the phone is locked: it's there, but it can't be read, or what's found can't be written.
    func testPictureThatCantBeReadNowIsStillToBeRead() async throws {
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let store = ImageStore(folder: folder), id = UUID()
        let picture = folder.appendingPathComponent("\(id.uuidString).jpg")
        try store.keep(Sample.photo(width: 300, height: 200), for: id)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: picture.path)
        var words = await store.readWords(of: id)
        XCTAssertNil(words)
        XCTAssertEqual(store.unread(), [id])

        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: picture.path)
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        _ = await store.readWords(of: id)
        XCTAssertEqual(store.unread(), [id])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        let stopped = Task { () -> PictureWords? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.readWords(of: id)
        }
        words = await stopped.value
        XCTAssertNil(words)
        XCTAssertEqual(store.unread(), [id])
    }

    /// "Looked through all of them" is only true once every picture has been read.
    func testSearchKnowsWhetherAPictureIsStillToBeRead() async throws {
        let library = try TestLibrary()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ImageStore(folder: folder), search = LibrarySearch(pictures: store)
        let item = Item(title: "Picture")
        library.context.insert(item)
        XCTAssertFalse(search.isAllRead, "not before the library has been looked at")
        try store.keep(Sample.photo(width: 300, height: 200), for: item.id)
        await search.refresh([item])
        XCTAssertFalse(search.isAllRead)
        store.keep(PictureWords(text: ""), for: item.id)
        await search.refresh([item])
        XCTAssertTrue(search.isAllRead)
    }

    func testWhatIsSaidAfterLookingThroughEverySave() {
        XCTAssertEqual(SearchView.lookedThrough(312), "Olmi looked through all 312 saves. Try another word, or maybe it was never saved.")
        XCTAssertEqual(SearchView.lookedThrough(1), "Olmi looked through your 1 save. Try another word, or maybe it was never saved.")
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
        XCTAssertTrue(try XCTUnwrap(library.items().first { $0.sourceURL == link }).hasOwnPicture, "a picture someone chose is theirs to keep")
        for item in try library.items() { await ImageStore.shared.remove(item.id) }
    }

    /// Done can be tapped before the share sheet has read the picture.
    func testWordsReadLaterFromAPictureBecomeTheSavesOwn() throws {
        let library = try TestLibrary(), words = PictureWords(text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons\nMethod\nBake for 20 minutes.")
        func picture(_ change: (Item) -> Void = { _ in }) -> Item {
            let item = Item(title: InboxEntry.pictureTitle, status: .parsed)
            item.imageURLString = Item.ownPicture
            change(item)
            library.context.insert(item)
            return item
        }
        let bare = picture(), named = picture { $0.rename(to: "For Sunday") }, told = picture { $0.rawText = "Grandma's own" }
        let link = Item(title: "Orzo", sourceURL: Sample.link, status: .parsed)
        library.context.insert(link)
        for item in [bare, named, told, link] {
            library.processor.use(words, from: item, in: library.context)
            library.processor.use(words, from: item, in: library.context)
        }
        XCTAssertTrue(bare.rawText.hasPrefix("Lemon bars"))
        XCTAssertEqual(bare.rawText.components(separatedBy: "Lemon bars").count, 2, "only once")
        XCTAssertEqual(bare.origin, .picture)
        XCTAssertEqual(named.title, "For Sunday")
        XCTAssertFalse(named.rawText.isEmpty)
        XCTAssertEqual(told.rawText, "Grandma's own")
        XCTAssertEqual(link.rawText, "")
    }

    /// Olmi may be closed before a picture has been read, or right after, and then the next launch has to finish it.
    func testAPictureReadAtAnotherLaunchStillGivesItsWords() async throws {
        let store = ImageStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let library = try TestLibrary(pictures: store)
        func picture() -> Item {
            let item = Item(title: InboxEntry.pictureTitle, status: .parsed)
            item.imageURLString = Item.ownPicture
            library.context.insert(item)
            return item
        }
        let read = picture(), unread = picture(), wordless = picture()
        store.keep(PictureWords(text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons"), for: read.id)
        store.keep(PictureWords(colors: ["green"]), for: wordless.id)
        await library.processor.useWordsAlreadyRead(in: library.context)
        XCTAssertTrue(read.rawText.hasPrefix("Lemon bars"))
        XCTAssertEqual(read.origin, .picture)
        XCTAssertEqual(unread.rawText, "")
        XCTAssertEqual(wordless.rawText, "")
        XCTAssertNil(wordless.origin, "nothing was read in it")
    }

    private func bareSaves(_ count: Int, in library: TestLibrary) -> [Item] {
        (0..<count).map { _ in
            let item = Item(title: InboxEntry.pictureTitle, status: .parsed)
            item.imageURLString = Item.ownPicture
            library.context.insert(item)
            return item
        }
    }

    /// Thousands of pictures may have no text. They aren't gone through again each time Olmi comes to the front.
    func testAPictureWithNothingInItIsLookedAtOncePerLaunch() async throws {
        let store = ImageStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let library = try TestLibrary(pictures: store)
        let items = bareSaves(3, in: library)
        store.keep(PictureWords(colors: ["green"]), for: items[0].id)
        store.keep(PictureWords(text: "9:41"), for: items[1].id)
        func looked() async -> Int {
            let before = LibraryWork.soFar.wordFilesRead
            await library.processor.useWordsAlreadyRead(in: library.context)
            return LibraryWork.soFar.wordFilesRead - before
        }
        var count = await looked()
        XCTAssertEqual(count, 3)
        count = await looked()
        XCTAssertEqual(count, 1, "only the one that isn't read yet")
        store.keep(PictureWords(text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons"), for: items[2].id)
        count = await looked()
        XCTAssertEqual(count, 1)
        XCTAssertTrue(items[2].rawText.hasPrefix("Lemon bars"), "read since")
    }

    /// Hundreds of texts may be waiting. Home stays usable while they're taken in.
    func testWaitingWordsAreTakenInGroups() async throws {
        let store = ImageStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let library = try TestLibrary(pictures: store)
        let items = bareSaves(60, in: library)
        for item in items { store.keep(PictureWords(text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons"), for: item.id) }
        var seen: Set<Int> = [], isDone = false
        let other = Task { @MainActor in
            while !isDone {
                seen.insert(items.count { !$0.rawText.isEmpty })
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        await library.processor.useWordsAlreadyRead(in: library.context)
        isDone = true
        await other.value
        await library.settle(seconds: 60)
        XCTAssertTrue(items.allSatisfy { !$0.rawText.isEmpty })
        XCTAssertTrue(seen.contains { $0 > 0 && $0 < 60 }, "something else got a turn in between: \(seen.sorted())")
    }

    // MARK: Words read in a picture open nothing by themselves

    private let signIn = "Lemon bars\nIngredients\n1 cup flour\n2 lemons\nhttps://example.com/sign-in?token=once"

    private func barePicture(in library: TestLibrary) -> Item {
        let item = Item(title: InboxEntry.pictureTitle, status: .parsed)
        item.imageURLString = Item.ownPicture
        library.context.insert(item)
        return item
    }

    func testALinkReadInAPictureIsOpenedOnlyWithTheSave() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let item = barePicture(in: library)
        library.processor.use(PictureWords(text: signIn), from: item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        XCTAssertEqual(item.sourceURL?.host, "example.com")
        XCTAssertEqual(item.category, .recipe, "sorted on the phone")
        XCTAssertEqual(item.details.recipe?.ingredients.count, 2)
        XCTAssertEqual(item.status, .parsed)

        // Nor later, without the person.
        library.processor.drain(into: library.context)
        library.processor.move(item, to: .idea, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)

        item.markOpened()
        library.processor.readImported(item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
    }

    func testOneOpenedWhileItWasBeingReadIsReadThen() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let item = barePicture(in: library)
        library.processor.use(PictureWords(text: signIn), from: item, in: library.context)
        item.markOpened()
        library.processor.readImported(item, in: library.context)
        await library.settle()
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
    }

    func testWordsThatReachTheAppFromTheShareSheetLaterOpenNothing() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        var entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try library.inbox.save(entry, picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        library.processor.drain(into: library.context)
        await library.settle()
        entry.input = ShareInput(text: signIn, origin: .picture).normalized()
        entry.hasPicture = false
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        let item = try library.onlyItem()
        XCTAssertEqual(item.origin, .picture)
        await ImageStore.shared.remove(item.id)
    }

    /// Asking whether it may be sent is the step before sending it.
    func testWordsReadInAPictureAreNotForAIUntilItsOpened() async throws {
        let server = AppConfig.ownServerURL
        defer { AppConfig.ownServerURL = server }
        AppConfig.ownServerURL = URL(string: "https://server.invalid")
        let reader = DeepReader(store: ProStore())
        XCTAssertTrue(reader.isAutomatic)
        let library = try TestLibrary(deepReader: reader)
        let item = barePicture(in: library)
        library.processor.use(PictureWords(text: "The best creamy pasta recipe, you have to make this for dinner tonight"), from: item, in: library.context)
        await library.settle()
        XCTAssertFalse(reader.isWaitingForAnswer)

        item.markOpened()
        library.processor.readImported(item, in: library.context)
        await library.settle()
        XCTAssertTrue(reader.isWaitingForAnswer, "now it may")
    }

    func testPicturesAddedToACollectionAreMarkedAsSuchAndOpenNothing() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        let text = signIn
        let pictures = PictureImport(defaults: UserDefaults(suiteName: "picture-words-tests")!, read: { _ in text })
        await pictures.add([Sample.photo(width: 300, height: 200)], to: trip, with: library.processor, in: library.context) { $0 }
        for _ in 0..<500 where trip.items?.first?.rawText.isEmpty != false { try? await Task.sleep(for: .milliseconds(10)) }
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertFalse(item.rawText.isEmpty)
        XCTAssertEqual(item.origin, .picture)
        XCTAssertEqual(library.web.requests, 0)
        await ImageStore.shared.remove(item.id)
    }

    // MARK: The hold starts when the words arrive, and ends on the save's page

    private let pasta = "The best creamy pasta recipe, you have to make this for dinner tonight"

    func testAPictureOpenedBeforeItsWordsArrivedIsHeld() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let item = barePicture(in: library)
        item.markOpened()
        library.processor.use(PictureWords(text: signIn), from: item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)

        library.processor.showing(item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
    }

    /// Catch Up writes down that it was dealt with, without showing it.
    func testKeepingItInCatchUpIsNotOpeningIt() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let item = barePicture(in: library)
        library.processor.use(PictureWords(text: signIn), from: item, in: library.context)
        await library.settle()
        (item.lastOpenedAt, item.openedBefore) = (.now, .now)
        library.processor.move(item, to: .idea, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
    }

    func testWordsThatArriveWhileThePageIsOpenAreReadAtOnce() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let shown = barePicture(in: library)
        library.processor.showing(shown, in: library.context)
        library.processor.use(PictureWords(text: signIn), from: shown, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)

        let left = barePicture(in: library)
        library.processor.showing(left, in: library.context)
        library.processor.left(left)
        library.processor.use(PictureWords(text: signIn), from: left, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
    }

    /// The share sheet has parsed it already, which counts as read.
    func testAPictureTheSheetParsedIsStillAskedAboutWhenOpened() async throws {
        let server = AppConfig.ownServerURL
        defer { AppConfig.ownServerURL = server }
        AppConfig.ownServerURL = URL(string: "https://server.invalid")
        let reader = DeepReader(store: ProStore())
        let library = try TestLibrary(deepReader: reader)
        let input = ShareInput(text: pasta, origin: .picture).normalized()
        let entry = InboxEntry(input: input, hasPicture: true,
                               parsed: ExtractionPipeline.parse(input: input, metadata: nil, categoryOverride: nil))
        try library.inbox.save(entry, picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertFalse(reader.isWaitingForAnswer)

        library.processor.showing(try library.onlyItem(), in: library.context)
        await library.settle()
        XCTAssertTrue(reader.isWaitingForAnswer)
        await ImageStore.shared.remove(entry.id)
    }

    func testAHeldPlaceIsNotLookedUpOnAppleMaps() async throws {
        let library = try TestLibrary()
        let item = barePicture(in: library)
        library.processor.use(PictureWords(text: "Harbor Street Clinic\n12 Harbor Street, Portland"), from: item, in: library.context)
        await library.settle()
        XCTAssertEqual(item.category, .place)
        XCTAssertEqual(library.maps.queries, [])
    }

    /// The second to fourth picture of one share: the sheet shows only the first.
    func testALinkInAPictureTheSheetNeverShowedIsOpenedOnlyWithTheSave() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        var entry = InboxEntry(input: ShareInput(), hasPicture: true)
        entry.isUnseen = true
        try library.inbox.save(entry, picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        library.processor.drain(into: library.context)
        await library.settle()
        entry.input = ShareInput(text: signIn, origin: .picture).normalized()
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        let item = try library.onlyItem()
        XCTAssertEqual(item.sourceURL?.host, "example.com")
        let name = item.title

        library.processor.showing(item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
        XCTAssertEqual(item.title, name, "the page doesn't rename it")
        XCTAssertTrue(item.hasOwnPicture)
        await ImageStore.shared.remove(item.id)
    }

    func testSoIsOneThatArrivesWithItsWordsAlready() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        var entry = InboxEntry(input: ShareInput(text: signIn, origin: .picture).normalized())
        entry.isUnseen = true
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
    }

    func testOneWhoseLinkWasSavedBeforeIsStillASaveOfItsOwn() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let input = ShareInput(text: signIn, origin: .picture).normalized()
        let earlier = Item(title: "Sign in", sourceURL: input.url, status: .parsed)
        library.context.insert(earlier)
        try library.context.save()
        var entry = InboxEntry(input: input, hasPicture: true)
        entry.isUnseen = true
        try library.inbox.save(entry, picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        let items = try library.items()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first { $0.id == entry.id }?.hasOwnPicture, true)
        XCTAssertEqual(earlier.rawText, "", "nothing from the picture was added to it")
        await ImageStore.shared.remove(entry.id)
    }

    // MARK: A picture with a link in it stays a picture

    private func smallPicture() throws -> Data {
        try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200)))
    }

    private var linkOnly: ShareInput { ShareInput(text: "https://example.com/lemon-bars", origin: .picture).normalized() }

    /// The app imported the picture while the sheet was still reading it.
    func testALinkThatArrivesAloneAfterThePictureIsNotOpened() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        var entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try library.inbox.save(entry, picture: try smallPicture())
        library.processor.drain(into: library.context)
        await library.settle()
        entry.input = linkOnly
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)
        let item = try library.onlyItem()
        XCTAssertEqual(item.sourceURL, Sample.link)
        XCTAssertTrue(item.isHeld)
        XCTAssertTrue(item.hasOwnPicture)
        XCTAssertEqual(item.title, InboxEntry.pictureTitle)
        await ImageStore.shared.remove(item.id)
    }

    /// The sheet was stopped before it had worked anything out.
    func testAPictureWithOnlyALinkIsNotNamedAfterIt() async throws {
        let library = try TestLibrary()
        try library.inbox.save(InboxEntry(input: linkOnly, hasPicture: true), picture: try smallPicture())
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, InboxEntry.pictureTitle)
        XCTAssertEqual(library.web.requests, 0)
        await ImageStore.shared.remove(item.id)
    }

    /// The version before threw the picture away, and may have read the page already.
    func testAnEarlierVersionsEntryForALinkInAPictureOpensNothing() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let input = ShareInput(text: signIn, origin: .picture).normalized()
        var parsed = ExtractionPipeline.parse(input: input, metadata: nil, categoryOverride: .place)
        parsed.imageURL = URL(string: "https://example.com/preview.jpg")
        parsed.details.place = PlaceDetails(name: "Harbor Street Clinic", address: "12 Harbor Street")
        try library.inbox.save(InboxEntry(input: input, parsed: parsed))
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertTrue(item.isHeld)
        XCTAssertNil(item.imageURLString)
        XCTAssertNil(item.readAt)
        XCTAssertEqual(library.web.requests, 0)
        XCTAssertEqual(library.maps.queries, [])
    }

    func testAPictureOfAPostSavedAlreadyIsASaveOfItsOwn() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let earlier = Item(title: "My lemon bars", sourceURL: Sample.link, status: .parsed, note: "for Sunday")
        earlier.titleIsEdited = true
        library.context.insert(earlier)
        try library.context.save()
        let entry = InboxEntry(input: ShareInput(text: signIn, origin: .picture).normalized(), hasPicture: true)
        earlier.sourceURLString = entry.input.url?.absoluteString
        try library.context.save()
        try library.inbox.save(entry, picture: try smallPicture())
        library.processor.drain(into: library.context)
        await library.settle()
        let items = try library.items()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first { $0.id == entry.id }?.hasOwnPicture, true)
        XCTAssertEqual([earlier.title, earlier.note, earlier.rawText], ["My lemon bars", "for Sunday", ""])
        XCTAssertEqual(library.web.requests, 0)
        await ImageStore.shared.remove(entry.id)
    }

    func testAddingAPictureWithALinkKeepsThePicture() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let input = ShareInput(text: "Lemon bars https://example.com/lemon-bars", origin: .picture)
        let earlier = Item(title: "Lemon bars", sourceURL: Sample.link, status: .parsed)
        library.context.insert(earlier)
        try library.context.save()
        let item = try XCTUnwrap(library.processor.save(input, picture: try smallPicture(), into: library.context))
        await library.settle()
        XCTAssertNotEqual(item.id, earlier.id)
        XCTAssertTrue(item.hasOwnPicture)
        XCTAssertEqual(item.sourceURL, Sample.link)
        XCTAssertTrue(item.isHeld)
        XCTAssertEqual(library.web.requests, 0)
        await ImageStore.shared.remove(item.id)
    }

    func testAScreenshotAddedToABareLinkBecomesItsCover() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let bare = Item(title: "Web link", sourceURL: Sample.link, status: .parsed)
        let covered = Item(title: "Pasta", status: .parsed)
        covered.imageURLString = "https://example.com/pasta.jpg"
        library.context.insert(bare)
        library.context.insert(covered)
        library.processor.addScreenshot(pasta, picture: try smallPicture(), to: bare, in: library.context)
        library.processor.addScreenshot(pasta, picture: try smallPicture(), to: covered, in: library.context)
        await library.settle()
        XCTAssertTrue(bare.hasOwnPicture)
        XCTAssertNotEqual(bare.title, "Web link", "the page still names it")
        XCTAssertFalse(covered.hasOwnPicture)
        let kept = await library.processor.isKept(try smallPicture(), in: library.context)
        XCTAssertTrue(kept)
        await ImageStore.shared.remove(bare.id)
    }

    /// Such a save can't be what the same link, shared by the person, goes into, also once it has been opened.
    /// Until then no map shows its place.
    func testALinkSharedByThePersonNeverGoesIntoAPictureWithThatLink() async throws {
        let library = try TestLibrary()
        let input = ShareInput(text: "https://maps.apple.com/?q=Pier&ll=38.25,-9.5", origin: .picture).normalized()
        let url = try XCTUnwrap(input.url)
        let entry = InboxEntry(input: input, hasPicture: true)
        try library.inbox.save(entry, picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        // In the same go as the picture.
        try library.inbox.save(InboxEntry(createdAt: entry.createdAt.addingTimeInterval(1), input: ShareInput(url: url), name: "The pier"))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.items().count, 2)
        let picture = try XCTUnwrap(library.items().first { $0.id == entry.id })
        XCTAssertTrue(picture.isHeld)
        var parsed = picture.parsed
        parsed.details.place = PlaceDetails(name: "Pier", latitude: 38.25, longitude: -9.5)
        picture.apply(parsed)
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        picture.file(in: trip)
        XCTAssertNil(Stop.all(in: [picture], of: trip).first?.placed)

        /// Only the picture's save is there, and the link is added by hand.
        func addedAgain() async throws {
            UndoableDelete.erase(try library.items().filter { $0.id != entry.id }, in: library.context, saver: library.saver)
            library.processor.add(ShareInput(url: url), into: library.context)
            await library.settle()
            XCTAssertEqual(try library.items().count, 2, "a save of its own")
        }
        try await addedAgain()

        library.processor.showing(picture, in: library.context)
        await library.settle()
        XCTAssertNotNil(Stop.all(in: [picture], of: trip).first?.placed)
        try await addedAgain()
        await ImageStore.shared.remove(picture.id)
    }

    func testNorIntoAHeldSaveWithoutAPicture() async throws {
        let library = try TestLibrary()
        var entry = InboxEntry(input: ShareInput(text: signIn, origin: .picture).normalized())
        entry.isUnseen = true
        try library.inbox.save(entry)
        library.processor.drain(into: library.context)
        await library.settle()
        try library.inbox.save(InboxEntry(input: ShareInput(url: entry.input.url)))
        library.processor.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(try library.items().count, 2)
    }

    /// Drawing one asks Apple Maps about the place.
    func testAHeldSaveHasNoMapForItsCover() throws {
        let library = try TestLibrary()
        let item = Item(category: .place, title: "Pier", status: .parsed)
        library.context.insert(item)
        var parsed = item.parsed
        parsed.details.place = PlaceDetails(name: "Pier", latitude: 38.25, longitude: -9.5)
        item.apply(parsed)
        item.isHeld = true
        XCTAssertEqual(item.digest.glance.cover, .place)
        item.isHeld = false
        XCTAssertEqual(item.digest.glance.cover, .map(latitude: 38.25, longitude: -9.5))
    }

    func testAWebSaveWithNothingElseToSayIsUnderTheSitesName() {
        for category in [ItemCategory.recipe, .place, .product, .trip, .idea] {
            let url = URL(string: "https://www.example.com/signup")
            XCTAssertEqual(ParsedItem(category: category, title: "Party", platform: .web, sourceURL: url).subtitle, "example.com")
            XCTAssertEqual(ParsedItem(category: category, title: "Party", platform: .web).subtitle, "")
        }
    }

    func testAWebPageThatCantBeReadIsNotCalledAPost() {
        let web = Item(platform: .web, title: "Sign up", status: .failed)
        let post = Item(platform: .instagram, title: "Sign up", status: .failed)
        XCTAssertEqual(web.readProblem, "Couldn’t reach this page. \(AppInfo.name) will try again.")
        XCTAssertEqual(post.readProblem, "Couldn’t reach this post. \(AppInfo.name) will try again.")
        web.readFailures = 99
        XCTAssertEqual(web.readProblem, "Couldn’t read this page. To try once more, choose Read Again.")
    }
}
