import ImageIO
import UIKit
import XCTest
import ShareMeKit
@testable import ShareMe

@MainActor
final class ShareModelTests: XCTestCase {
    private let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let web = TestLibrary.Web()
    private var model: ShareModel { ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) }
    private let input = ShareInput(url: Sample.link)

    /// Starts a save and waits until the sheet shows it, while the page is still on its way.
    private func startSaving(_ model: ShareModel) async -> Task<Void, Never> {
        web.page = Sample.recipePage
        web.delay = .milliseconds(200)
        let task = Task { await model.save(input) }
        for _ in 0..<200 where model.phase == .reading { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.phase, .saved)
        return task
    }

    func testCancelledShareDoesNotComeBack() async {
        let model = model
        let saving = await startSaving(model)
        model.cancel()
        await saving.value
        XCTAssertTrue(inbox.isEmpty)
    }

    func testDoneBeforeThePageArrivesKeepsNoteAndCategory() async {
        let model = model
        let saving = await startSaving(model)
        model.note = "for Ana"
        model.select(.trip)
        model.done()
        await saving.value
        let entry = inbox.entries().first
        XCTAssertEqual(entry?.note, "for Ana")
        XCTAssertEqual(entry?.categoryOverride, .trip)
        XCTAssertNil(entry?.parsed, "the app reads it")
    }

    /// The app opens it, so its page isn't looked at.
    func testAnInviteIsLeftForTheApp() async throws {
        web.page = Sample.recipePage
        let model = model, link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example"))))
        await model.save(ShareInput(url: link))
        XCTAssertFalse(model.isLooking)
        model.done()
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url, link)
        XCTAssertNil(entry.parsed)
    }

    func testAsksWhatItIsOnlyWhenNothingSaysSo() async {
        let reel = ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/"))
        let nameless = model
        XCTAssertFalse(nameless.asksName)
        await nameless.save(reel)
        XCTAssertTrue(nameless.asksName, "the page couldn’t be reached")
        nameless.name = " Red nails\n"
        nameless.select(.product)
        XCTAssertTrue(nameless.asksName)
        nameless.done()
        XCTAssertEqual(inbox.entries().first?.name, "Red nails")

        let captioned = model
        await captioned.save(ShareInput(url: reel.url, text: "Cherry nails for spring"))
        XCTAssertFalse(captioned.asksName)
        web.page = Sample.recipePage
        let read = model
        await read.save(input)
        XCTAssertFalse(read.asksName)
    }

    /// The question never comes up while the page may still answer it, and Done never waits for an answer.
    func testDoneWithoutAnAnswer() async {
        let waiting = model
        let saving = await startSaving(waiting)
        XCTAssertFalse(waiting.asksName)
        waiting.done()
        await saving.value
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertNil(inbox.entries().first?.name)
    }

    func testUnreachedPageIsLeftForTheApp() async {
        let model = model
        await model.save(input)
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertNil(inbox.entries().first?.parsed)
        XCTAssertNotNil(model.preview)
    }

    func testChoosingACategoryReadsItsDetails() async {
        web.page = Sample.recipePage
        let model = model
        await model.save(input)
        XCTAssertEqual(model.category, .recipe)
        model.select(.idea)
        model.select(.recipe)
        model.done()
        XCTAssertEqual(inbox.entries().first?.parsed?.details.recipe?.ingredients.count, 2)
    }

    func testMissingAppGroupNeverSaysSaved() async {
        let inbox = SharedInbox.forAppGroup(nil)
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web))
        await model.save(input)
        XCTAssertEqual(model.phase, .unsaved(.noInbox))
        inbox.entries().forEach { inbox.remove($0.id) }
    }

    // MARK: What's added, stored as it's typed

    /// Longer than the sheet waits after a key.
    private func pause() async { try? await Task.sleep(for: .milliseconds(900)) }

    func testWhatIsTypedIsStoredWithoutDone() async {
        let model = model
        await model.save(ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/")))
        model.name = "Red"
        model.name = "Red nails "
        model.note = " for Ana"
        await pause()
        XCTAssertEqual(inbox.entries().map(\.name), ["Red nails"])
        XCTAssertEqual(inbox.entries().map(\.note), ["for Ana"])
        XCTAssertNotEqual(model.preview?.title, "Red nails", "not sorted or read by a half typed name")
        model.name = ""
        await pause()
        XCTAssertEqual(inbox.entries().map(\.name), [nil])
    }

    func testWhatIsTypedIsStoredAtOnceWhenTheSheetGoesAway() async {
        let model = model
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800))])
        model.note = "for spring"
        model.store()
        XCTAssertEqual(inbox.entries().map(\.note), ["for spring", "for spring"])
    }

    func testAChosenCategoryIsStoredAtOnce() async {
        let model = model
        await model.save(input)
        model.select(.trip)
        XCTAssertEqual(inbox.entries().map(\.categoryOverride), [.trip])
    }

    func testNothingIsWrittenAfterDontSave() async {
        let model = model
        await model.save(input)
        model.note = "for Ana"
        model.cancel()
        model.store()
        model.name = "Lemon bars"
        model.select(.trip)
        await pause()
        XCTAssertTrue(inbox.isEmpty)
    }

    /// Going away with nothing new to say doesn't bring back what the app has taken in, after Done or without it.
    func testGoingAwayWithNothingNewWritesNothing() async {
        let model = model
        await model.save(input)
        model.note = "for Ana"
        await pause()
        inbox.entries().forEach { inbox.remove($0.id) }
        model.store()
        XCTAssertTrue(inbox.isEmpty)
        model.note = "for Ben"
        model.done()
        inbox.entries().forEach { inbox.remove($0.id) }
        model.store()
        await pause()
        XCTAssertTrue(inbox.isEmpty)
    }

    func testTypedAfterTheAppAlreadyHasTheSave() async throws {
        let library = try TestLibrary()
        let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: web))
        await model.save(input)
        library.processor.drain(into: library.context)
        await library.settle()
        model.name = "Lemon bars"
        model.note = "for Ana"
        model.store()
        library.processor.drain(into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, "Lemon bars")
        XCTAssertEqual(item.note, "for Ana")
    }

    // MARK: The app took the save in while the sheet was still open

    /// A sheet on a shared link, whose save the app already has.
    private func taken(_ library: TestLibrary) async -> ShareModel {
        let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: web))
        await model.save(input)
        await take(library)
        return model
    }

    private func take(_ library: TestLibrary, with processor: InboxProcessor? = nil) async {
        (processor ?? library.processor).drain(into: library.context)
        await library.settle()
    }

    private func type(_ model: ShareModel, name: String, note: String, into library: TestLibrary, with processor: InboxProcessor? = nil) async {
        model.name = name
        model.note = note
        model.store()
        await take(library, with: processor)
    }

    func testHalfThenAllIsOneNameAndOneNote() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        await type(model, name: "Lem", note: "for", into: library)
        await type(model, name: "Lemon bars", note: "for Ana", into: library)
        var item = try library.onlyItem()
        XCTAssertEqual(item.title, "Lemon bars")
        XCTAssertEqual(item.note, "for Ana")
        await type(model, name: "Lime bars", note: "Ben", into: library)
        item = try library.onlyItem()
        XCTAssertEqual(item.title, "Lime bars")
        XCTAssertEqual(item.note, "Ben")
    }

    func testEmptiedAgainTakesThemBack() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        let before = try library.onlyItem().title
        await type(model, name: "Lem", note: "for", into: library)
        await type(model, name: "", note: "", into: library)
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, before)
        XCTAssertFalse(item.titleIsEdited)
        XCTAssertNil(item.note)
    }

    func testARenameInTheAppStays() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        await type(model, name: "Lem", note: "", into: library)
        try library.onlyItem().rename(to: "Sunday bake")
        await type(model, name: "Lemon bars", note: "", into: library)
        XCTAssertEqual(try library.onlyItem().title, "Sunday bake")
        await type(model, name: "", note: "", into: library)
        XCTAssertEqual(try library.onlyItem().title, "Sunday bake")
    }

    func testANoteWrittenInTheAppStays() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        await type(model, name: "", note: "for", into: library)
        try library.onlyItem().note = "for\nbuy lemons"
        await type(model, name: "", note: "for Ana", into: library)
        XCTAssertEqual(try library.onlyItem().note, "for Ana\nbuy lemons")
        // Rewritten: theirs stays as it is, and what was typed since isn't lost.
        try library.onlyItem().note = "ask Ben"
        await type(model, name: "", note: "for Ana and Jo", into: library)
        XCTAssertEqual(try library.onlyItem().note, "ask Ben\nfor Ana and Jo")
    }

    func testTheAppKilledInBetween() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        await type(model, name: "Lem", note: "for", into: library)
        let relaunched = InboxProcessor(deepReader: nil, saver: library.saver, inbox: library.inbox, network: library.network,
                                        pipeline: ExtractionPipeline(fetcher: library.web), attempts: ReadAttempts(file: library.readsFile),
                                        given: GivenByShares(file: GivenByShares.shared.file))
        await type(model, name: "Lemon bars", note: "for Ana", into: library, with: relaunched)
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, "Lemon bars")
        XCTAssertEqual(item.note, "for Ana")
    }

    /// The share is of a post that was saved before, so it's that save the sheet adds to.
    func testHalfThenAllOnAPostSavedBefore() async throws {
        let library = try TestLibrary()
        let post = ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/"))
        library.processor.add(post, into: library.context)
        await library.settle()
        let first = try library.onlyItem()
        first.rename(to: "Red nails")
        first.note = "from May"
        let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: web))
        await model.save(post)
        await take(library)
        await type(model, name: "Che", note: "for", into: library)
        await type(model, name: "Cherry", note: "for Ana", into: library)
        let item = try library.onlyItem()
        XCTAssertEqual(item.title, "Red nails")
        // Two names of their own: neither is lost.
        XCTAssertEqual(item.note, "from May\nfor Ana\nCherry")
    }

    /// A note that was there already isn't the sheet's to change.
    func testTheirOwnWordsAreNotReplaced() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        try library.onlyItem().note = "for Ana"
        await type(model, name: "", note: "for", into: library)
        await type(model, name: "", note: "Ben", into: library)
        XCTAssertEqual(try library.onlyItem().note, "for Ana\nBen")
    }

    // MARK: What a share leaves behind

    private func collection(_ name: String, in library: TestLibrary) throws -> ItemCollection {
        let collection = ItemCollection(name: name)
        library.context.insert(collection)
        try library.context.save()
        return collection
    }

    private func names(_ item: Item) -> [String] { (item.collections ?? []).map(\.name).sorted() }

    func testACollectionTakenBackAfterTheAppHasTheSaveIsLeft() async throws {
        let library = try TestLibrary()
        let a = try collection("A", in: library), b = try collection("B", in: library)
        let model = await taken(library)
        for (tap, expected) in [(a, ["A"]), (b, ["B"]), (b, [])] {
            model.choose(tap.id)
            await take(library)
            XCTAssertEqual(names(try library.onlyItem()), expected)
        }
    }

    /// Changed in the app since: what's there is theirs.
    func testCollectionsChangedInTheAppStay() async throws {
        let library = try TestLibrary()
        let a = try collection("A", in: library), b = try collection("B", in: library), c = try collection("C", in: library)
        let model = await taken(library)
        model.choose(a.id)
        await take(library)
        try library.onlyItem().choose(c, isIn: true)
        model.choose(a.id)
        await take(library)
        XCTAssertEqual(names(try library.onlyItem()), ["A", "C"])
        model.choose(b.id)
        await take(library)
        try library.onlyItem().choose(b, isIn: false)
        await type(model, name: "", note: "for Ana", into: library)
        XCTAssertEqual(names(try library.onlyItem()), ["A", "C"], "taken out in the app, so it isn’t filed again")
    }

    /// It was in that collection before this share, so taking the choice back isn't taking it out.
    func testACollectionTheSaveWasInAlreadyIsKept() async throws {
        let library = try TestLibrary()
        let a = try collection("A", in: library)
        library.processor.add(input, to: a, into: library.context)
        await library.settle()
        let model = await taken(library)
        model.choose(a.id)
        await take(library)
        model.choose(a.id)
        await take(library)
        XCTAssertEqual(names(try library.onlyItem()), ["A"])
    }

    private func deleted(_ library: TestLibrary) async throws -> ShareModel {
        let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: web), readText: { _ in nil })
        await model.save(ShareInput(), picture: try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 300, height: 200))))
        await take(library)
        library.undoableDelete.delete(try library.onlyItem(), in: library.context)
        library.undoableDelete.commit(in: library.context)
        return model
    }

    func testTypingAfterThePictureWasDeletedKeepsTheWords() async throws {
        for (name, note, title) in [("Red nails", "", "Red nails"), ("", "for Ana", "for Ana")] {
            let library = try TestLibrary()
            let model = try await deleted(library)
            await type(model, name: name, note: note, into: library)
            let item = try library.onlyItem()
            XCTAssertEqual(item.title, title)
            XCTAssertEqual(item.note, note.isEmpty ? nil : note)
            XCTAssertFalse(item.hasOwnPicture)
            XCTAssertTrue(library.inbox.isEmpty)
            await type(model, name: "", note: "for Jo", into: library)
            XCTAssertNotEqual(try library.onlyItem().title, InboxEntry.pictureTitle, "there’s no picture to call it that")
        }
    }

    func testChoosingAfterThePictureWasDeletedSavesNothing() async throws {
        let library = try TestLibrary()
        let model = try await deleted(library)
        model.select(.trip)
        await take(library)
        XCTAssertEqual(try library.items().count, 0)
        XCTAssertTrue(library.inbox.isEmpty)
    }

    func testWhatAnEarlierVersionLeftInTheSettingsIsRemoved() async throws {
        let library = try TestLibrary()
        AppConfig.perInstall.set(Data("Secret name".utf8), forKey: "givenByShares")
        let model = await taken(library)
        await type(model, name: "Secret name", note: "for Ana", into: library)
        XCTAssertNil(AppConfig.perInstall.object(forKey: "givenByShares"))
    }

    func testNamesAndNotesGoWithTheirSave() async throws {
        let library = try TestLibrary()
        let model = await taken(library)
        await type(model, name: "Secret name", note: "for the move", into: library)
        func stored() -> String { (try? String(contentsOf: GivenByShares.shared.file, encoding: .utf8)) ?? "" }
        XCTAssertTrue(stored().contains("Secret name"))

        // Taking a delete back leaves it, and the sheet still replaces its words.
        library.undoableDelete.delete(try library.onlyItem(), in: library.context)
        library.undoableDelete.undo()
        await type(model, name: "Lemon bars", note: "for the move", into: library)
        XCTAssertEqual(try library.onlyItem().title, "Lemon bars")

        library.undoableDelete.delete(try library.onlyItem(), in: library.context)
        library.undoableDelete.commit(in: library.context)
        XCTAssertFalse(stored().contains("Lemon bars"))
        XCTAssertFalse(stored().contains("for the move"))
    }

    func testWhatSharesGaveIsKeptForADay() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/given.json")
        let given = GivenByShares(file: file)
        var old = Given(entry: UUID(), item: UUID(), note: "old")
        old.at = Date(timeIntervalSinceNow: -90_000)
        given.latest = [old, Given(entry: UUID(), item: UUID(), note: "new")]
        given.keep()
        XCTAssertEqual(GivenByShares(file: file).latest.map(\.note), ["new"])
    }

    func testAFileThatCannotBeReadIsNotWrittenOver() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("half a".utf8).write(to: file)
        let given = GivenByShares(file: file)
        given.latest = [Given(entry: UUID(), item: UUID(), note: "new")]
        given.keep()
        given.forget([UUID()])
        XCTAssertEqual(try Data(contentsOf: file), Data("half a".utf8))

        // Nothing in it is wanted after a day.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: file.path)
        given.keep()
        XCTAssertEqual(GivenByShares(file: file).latest.map(\.note), ["new"])
    }

    /// Typing, storing, taking in, Done and swiping away, in any order: no save lost or doubled, and nothing typed lost.
    func testAnyOrderLosesAndDoublesNothing() async throws {
        var random = Seeded(state: 20261225)
        let library = try TestLibrary()
        let folders = [try collection("A", in: library), try collection("B", in: library)]
        for round in 0..<150 {
            let before = try library.items().count
            let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: web))
            let isPicture = Bool.random(using: &random)
            if isPicture {
                await model.save(ShareInput(), picture: Data("picture \(round)".utf8))
            } else {
                await model.save(ShareInput(url: URL(string: "https://example.com/post-\(round)")))
            }
            var name = "", note = "", chosen: UUID?, steps: [Int] = []
            steps: for _ in 0..<Int.random(in: 1...8, using: &random) {
                let step = Int.random(in: 0..<6, using: &random)
                steps.append(step)
                switch step {
                case 0: name = "Name \(round) \(steps.count)"; model.name = name
                case 1: note = "Note \(round) \(steps.count)"; model.note = note
                case 2: model.store()
                case 3: await take(library)
                case 4:
                    let id = folders[Int.random(in: 0..<2, using: &random)].id
                    chosen = chosen == id ? nil : id
                    model.choose(id)
                default:
                    model.done()
                    break steps
                }
            }
            model.store()
            await take(library)
            let all = try library.items()
            XCTAssertEqual(all.count, before + 1, "round \(round): \(steps)")
            XCTAssertTrue(library.inbox.isEmpty, "round \(round): \(steps)")
            let mine = all.filter { ($0.title.hasPrefix("Name \(round) ") || $0.note?.hasPrefix("Note \(round) ") == true) }
            guard !name.isEmpty || !note.isEmpty else { continue }
            XCTAssertEqual(mine.count, 1, "round \(round): \(steps)")
            if !name.isEmpty { XCTAssertEqual(mine.first?.title, name, "round \(round): \(steps)") }
            XCTAssertEqual(mine.first?.note, note.isEmpty ? nil : note, "round \(round): \(steps)")
            XCTAssertEqual((mine.first?.collections ?? []).map(\.id), [chosen].compactMap { $0 }, "round \(round): \(steps)")
        }
        await library.settle()
    }

    // MARK: A save that fails

    /// The inbox's folder is a file here, so nothing can be written to it until that's gone.
    func testTryAgainReallyTriesAgain() async throws {
        for provider in [NSItemProvider(item: "Lemon bars" as NSString, typeIdentifier: "public.plain-text"), photoProvider()] {
            try Data().write(to: inbox.directory)
            let model = model
            await model.start(with: [item(provider)])
            XCTAssertEqual(model.phase, .unsaved(.other))
            await model.tryAgain()
            XCTAssertEqual(model.phase, .unsaved(.other), "it still can’t be written")
            try FileManager.default.removeItem(at: inbox.directory)
            await model.tryAgain()
            XCTAssertEqual(model.phase, .saved)
            XCTAssertEqual(inbox.entries().count, 1)
            try FileManager.default.removeItem(at: inbox.directory)
        }
    }

    /// The system copies a picture before handing it over, which a full phone can't do. There was something to save.
    func testPictureThatCannotBeHandedOverIsNotNothing() async {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { done in
            done(nil, CocoaError(.fileWriteOutOfSpace))
            return nil
        }
        let model = model
        await model.start(with: [item(provider)])
        XCTAssertEqual(model.phase, .unsaved(.full))
    }

    // MARK: Pictures

    func testPictureWithoutWordsIsSaved() async throws {
        let model = model
        let picture = try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo()))
        await model.save(ShareInput(), picture: picture)
        XCTAssertEqual(model.phase, .saved)
        XCTAssertFalse(model.isLooking)
        XCTAssertEqual(model.preview?.imageURL?.isFileURL, true, "the sheet shows it")
        model.note = "for spring"
        model.done()
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.note, "for spring")
        XCTAssertEqual(entry.parsed?.title, "Picture")
        XCTAssertNil(entry.parsed?.imageURL, "the file is gone once the app has it")
        XCTAssertEqual(try inbox.picture(for: entry), picture)
    }

    func testCancelledPictureIsGone() async throws {
        let model = model
        await model.save(ShareInput(), picture: Data("picture".utf8))
        let entry = try XCTUnwrap(inbox.entries().first)
        model.cancel()
        XCTAssertTrue(inbox.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.pictureURL(for: entry.id).path))
    }

    func testNothingAtAllIsStillNothingToSave() async {
        let model = model
        await model.save(ShareInput())
        XCTAssertEqual(model.phase, .failed)
        XCTAssertTrue(inbox.isEmpty)
    }

    private func photoProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { done in
            done(Sample.photo(), nil)
            return nil
        }
        return provider
    }

    /// Told apart by their width.
    private func photoProvider(width: Int) -> NSItemProvider {
        NSItemProvider(item: Sample.photo(width: width, height: 600) as NSData, typeIdentifier: "public.jpeg")
    }

    private func brokenProvider() -> NSItemProvider {
        NSItemProvider(item: Data("not a picture".utf8) as NSData, typeIdentifier: "public.jpeg")
    }

    private var pictureFiles: Int {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: inbox.directory.path)) ?? []
        return all.filter { $0.hasSuffix(".jpg") }.count
    }

    // MARK: Several pictures

    func testEveryPictureIsASaveOfItsOwn() async throws {
        let model = model
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800), photoProvider(width: 900))])
        XCTAssertEqual(model.phase, .saved)
        XCTAssertEqual(model.savedPictures, 3)
        XCTAssertEqual(inbox.entries().count, 3)
        XCTAssertEqual(Set(try inbox.entries().map { try XCTUnwrap(inbox.picture(for: $0)) }).count, 3)
        model.note = "for spring"
        model.select(.product)
        model.done()
        XCTAssertEqual(inbox.entries().map(\.note), Array(repeating: "for spring", count: 3))
        XCTAssertEqual(inbox.entries().map(\.categoryOverride), Array(repeating: .product, count: 3))
    }

    func testCancelLeavesNoneOfSeveralPictures() async {
        let model = model
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800), photoProvider(width: 900))])
        model.cancel()
        XCTAssertTrue(inbox.isEmpty)
        XCTAssertEqual(pictureFiles, 0)
    }

    func testOnePictureFailingKeepsTheOthers() async {
        let model = model
        await model.start(with: [item(brokenProvider(), photoProvider(width: 800), photoProvider(width: 900))])
        XCTAssertEqual(model.phase, .saved)
        XCTAssertEqual(inbox.entries().count, 2)
        XCTAssertEqual(pictureFiles, 2)
        XCTAssertEqual(model.savedPictures, 2)
        XCTAssertEqual(model.missedPictures, 1)
    }

    func testEveryPictureGetsItsOwnText() async {
        var read = 0
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            read += 1
            return "Screenshot \(read)"
        }
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800))])
        XCTAssertEqual(inbox.entries().compactMap(\.input.text), ["Screenshot 1", "Screenshot 2"])
        // Words in a picture are as private as the picture, in every one of them.
        XCTAssertEqual(inbox.entries().map(\.input.origin), [.picture, .picture])
    }

    /// The sheet shows the first. The app holds what's read in the others until their pages are opened.
    func testPicturesTheSheetDoesNotShowAreMarked() async {
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "Lemon bars https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800), photoProvider(width: 900))])
        model.done()
        XCTAssertEqual(inbox.entries().map(\.isUnseen), [false, true, true])
    }

    /// A link in a picture doesn't take its place, whether the sheet showed it or not.
    func testSeveralPicturesStayPicturesWhenTheyHaveALink() async throws {
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "Lemon bars https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800), photoProvider(width: 900))])
        model.done()
        let entries = inbox.entries()
        XCTAssertEqual(entries.map(\.input.url), Array(repeating: Sample.link, count: 3))
        XCTAssertEqual(entries.map(\.hasPicture), [true, true, true])
        for entry in entries { XCTAssertNotNil(try inbox.picture(for: entry)) }
        XCTAssertEqual(pictureFiles, 3)
        XCTAssertEqual(web.requests, 0)
    }

    private func item(_ providers: NSItemProvider...) -> NSExtensionItem {
        let item = NSExtensionItem()
        item.attachments = providers
        return item
    }

    /// The system's text reader can stall. Nobody waits for it longer than its limit, and a late answer changes nothing.
    func testReadingThatStallsIsGivenUp() async {
        let late = DispatchSemaphore(value: 0), started = Date()
        var gaveUp = false
        let stalled = await FirstAnswer<String>.within(0.2, orElse: { gaveUp = true }) {
            late.wait()
            return "too late"
        }
        XCTAssertNil(stalled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        late.signal()
        for _ in 0..<50 where !gaveUp { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(gaveUp)

        let quick = await FirstAnswer<String>.within(30, orElse: { XCTFail("it answered") }) { "Lemon bars" }
        XCTAssertEqual(quick, "Lemon bars")
    }

    func testDoneWorksWhileThePictureIsStillBeingRead() async {
        var done: () -> Void = {}
        var phase: ShareModel.Phase?
        var model: ShareModel!
        model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            phase = model.phase
            model.note = "for Ana"
            done()
            return "Almond, milky pink"
        }
        done = { model.done() }
        await model.start(with: [item(photoProvider(width: 700), photoProvider(width: 800))])
        XCTAssertEqual(phase, .saved, "stored, so Done is on")
        XCTAssertEqual(inbox.entries().map(\.note), ["for Ana", "for Ana"])
        XCTAssertEqual(pictureFiles, 2)
    }

    // MARK: Readings that take too long

    /// An app that's suspended runs nothing, its timer included. That time isn't the reading's fault.
    func testTimeSpentSuspendedDoesNotCount() async {
        ReadingClock.queue.suspend()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { ReadingClock.queue.resume() }
        let answer = await FirstAnswer<String>.within(0.5, orElse: {}) {
            Thread.sleep(forTimeInterval: 1.2)
            return "read"
        }
        XCTAssertEqual(answer, "read")
    }

    /// Every stuck reading holds a thread. The limit still has to work when they're all held.
    func testLimitHoldsWhenManyReadingsAreStuck() async {
        let hold = DispatchSemaphore(value: 0)
        let all = expectation(description: "every one gave up")
        all.expectedFulfillmentCount = 90
        for _ in 0..<90 {
            Task.detached {
                _ = await FirstAnswer<String>.within(0.2, orElse: {}) {
                    hold.wait()
                    return nil
                }
                all.fulfill()
            }
        }
        await fulfillment(of: [all], timeout: 15)
        for _ in 0..<90 { hold.signal() }
    }

    /// A few stuck readings stop new ones, until one is good or the app comes back.
    func testStalledReadingsAreCountedAfresh() async {
        let stalls = Stalls()
        for _ in 0..<3 { stalls.stalled() }
        XCTAssertFalse(stalls.mayTry)
        stalls.startOver()
        XCTAssertTrue(stalls.mayTry)
    }

    func testScreenshotsAreLeftAloneAfterSeveralStalls() async {
        for _ in 0..<3 { _ = await ScreenshotReader.reading(in: Sample.photo(), limit: 0) }
        XCTAssertFalse(ScreenshotReader.stalls.mayTry)
        ScreenshotReader.stalls.startOver()
    }

    /// Much the way Photos hands one over.
    func testPictureFromAnotherAppIsRead() async throws {
        let model = model
        await model.start(with: [item(photoProvider())])
        XCTAssertEqual(model.phase, .saved)
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertNil(entry.input.url)
        XCTAssertNil(entry.input.text)
        XCTAssertNil(Sample.properties(try XCTUnwrap(inbox.picture(for: entry)))[kCGImagePropertyGPSDictionary])
    }

    func testPictureNextToALinkIsOnlyAPreview() async throws {
        let link = NSItemProvider(item: "Lemon bars https://example.com/lemon-bars" as NSString, typeIdentifier: "public.plain-text")
        await model.start(with: [item(photoProvider(), link)])
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url, Sample.link)
        XCTAssertFalse(entry.hasPicture)
    }

    func testPictureIsSafeBeforeItsTextIsRead() async throws {
        let inbox = inbox
        var waiting: [InboxEntry] = []
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            waiting += inbox.entries()
            return "Almond, milky pink"
        }
        await model.start(with: [item(photoProvider(), photoProvider())])
        let before = waiting.prefix(2)
        XCTAssertEqual(before.count, 2, "both were there when the first was read")
        XCTAssertTrue(before.allSatisfy(\.isOnlyPicture))
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(inbox.entries().count, 2)
        XCTAssertEqual(entry.id, before.first?.id)
        XCTAssertEqual(entry.input.text, "Almond, milky pink")
        XCTAssertNotNil(try inbox.picture(for: entry))
    }

    /// It may be a chat, a poster or a mail: the picture is what was saved, and nobody has looked at the link yet.
    func testAPictureWithALinkStaysAPictureAndTheLinkIsNotOpened() async throws {
        web.page = Sample.recipePage
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "Lemon bars https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider())])
        model.done()
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url, Sample.link)
        XCTAssertEqual(entry.input.origin, .picture)
        XCTAssertTrue(entry.hasPicture)
        XCTAssertNotNil(try inbox.picture(for: entry))
        XCTAssertEqual(web.requests, 0)
        XCTAssertEqual(entry.parsed?.sourceURL, Sample.link)
        XCTAssertEqual(model.preview?.title, "Lemon bars")
        XCTAssertNil(model.preview?.sourceURL)
        XCTAssertEqual(model.preview?.imageURL, inbox.pictureURL(for: entry.id))
        XCTAssertFalse(model.isLooking)
    }

    func testAPictureWithNothingButALinkIsNotNamedAfterIt() async throws {
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider())])
        XCTAssertEqual(model.preview?.title, InboxEntry.pictureTitle)
        XCTAssertTrue(model.asksName)
        XCTAssertEqual(inbox.entries().first?.parsed?.title, InboxEntry.pictureTitle)
        XCTAssertEqual(web.requests, 0)
    }

    func testAnInviteInAPictureIsStillLeftForTheApp() async throws {
        let link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example"))))
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "Join us \(link.absoluteString)" }
        await model.start(with: [item(photoProvider())])
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertFalse(entry.hasPicture)
        XCTAssertEqual(web.requests, 0)
    }

    /// From the sheet into the library, through a relaunch, to the save's page.
    func testALinkFromASharedPictureIsOpenedOnlyWithTheSave() async throws {
        let library = try TestLibrary()
        library.web.page = Sample.recipePage
        let model = ShareModel(inbox: library.inbox, pipeline: ExtractionPipeline(fetcher: library.web)) { _ in "Lemon bars https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider())])
        model.done()
        library.processor.drain(into: library.context)
        await library.settle()
        let saved = try library.onlyItem()
        XCTAssertTrue(saved.hasOwnPicture)
        XCTAssertEqual(saved.sourceURL, Sample.link)
        XCTAssertEqual(saved.title, "Lemon bars")
        XCTAssertTrue(saved.isHeld)

        let relaunched = InboxProcessor(deepReader: nil, saver: library.saver, inbox: library.inbox, network: library.network,
                                        pipeline: ExtractionPipeline(fetcher: library.web), attempts: ReadAttempts(file: library.readsFile))
        relaunched.drain(into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 0)

        relaunched.showing(saved, in: library.context)
        for _ in 0..<500 where relaunched.isProcessing { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(library.web.requests, 1)
        XCTAssertTrue(saved.hasOwnPicture)
        XCTAssertEqual(saved.title, "Lemon bars", "the page doesn't rename it")
        await ImageStore.shared.remove(saved.id)
    }

    func testCancelledWhileItsTextIsRead() async {
        var cancel: () -> Void = {}
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            cancel()
            return "Almond, milky pink"
        }
        cancel = { model.cancel() }
        await model.start(with: [item(photoProvider())])
        XCTAssertTrue(inbox.isEmpty)
    }
}

final class OwnCopyTests: XCTestCase {
    func testCopyIsSmallUprightAndSaysNothingAboutWhereItWasTaken() throws {
        let photo = Sample.photo()
        XCTAssertNotNil(Sample.properties(photo)[kCGImagePropertyGPSDictionary], "the test needs one that does")
        let copy = Sample.properties(try XCTUnwrap(PictureLoader.ownCopy(of: photo)))
        XCTAssertNil(copy[kCGImagePropertyGPSDictionary])
        XCTAssertNil((copy[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertEqual(copy[kCGImagePropertyPixelHeight] as? Int, 1600, "on its side before")
        XCTAssertLessThan(try XCTUnwrap(copy[kCGImagePropertyPixelWidth] as? Int), 1100)
        XCTAssertEqual(copy[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testWhatIsNotAPictureOrTooLargeIsRefused() {
        XCTAssertNil(PictureLoader.ownCopy(of: Data("not a picture".utf8)))
        XCTAssertNil(PictureLoader.ownCopy(of: Data()))
        XCTAssertNil(PictureLoader.ownCopy(of: Data(count: 60_000_001)))
    }

    func testALargePhotoIsReadScaledDown() throws {
        let copy = try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 8064, height: 6048), in: .shareSheet))
        XCTAssertEqual(Sample.properties(copy)[kCGImagePropertyPixelHeight] as? Int, 1600)
    }

    func testAProgressivePhotoNeedsRoomWhateverItsBlocksSay() throws {
        let image = try XCTUnwrap(UIImage(data: Sample.photo(width: 5000, height: 4000))?.cgImage)
        let result = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(result as CFMutableData, "public.jpeg" as CFString, 1, nil))
        let progressive = [kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true]] as CFDictionary
        CGImageDestinationAddImage(destination, image, progressive)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var photo = result as Data
        try XCTSkipIf(photo.range(of: Data([0xFF, 0xC2])) == nil, "this system doesn't write them")
        // Without its JFIF block, which is optional.
        if photo[2] == 0xFF, photo[3] == 0xE0 { photo.removeSubrange(2..<(4 + Int(photo[4]) << 8 + Int(photo[5]))) }
        XCTAssertNil(PictureLoader.ownCopy(of: photo, in: .shareSheet))
        XCTAssertNotNil(PictureLoader.ownCopy(of: photo, in: .app))
    }

    func testWhatHasToBeOpenedWholeNeedsRoom() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 5000, height: 4000), format: format).pngData { _ in }
        XCTAssertNil(PictureLoader.ownCopy(of: large, in: .shareSheet))
        XCTAssertNotNil(PictureLoader.ownCopy(of: large, in: .app))
    }

    func testReadingTextHasTheSameLimits() async {
        let text = await ScreenshotReader.text(in: Data(count: 60_000_001))
        XCTAssertNil(text)
    }
}

/// The same numbers every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
