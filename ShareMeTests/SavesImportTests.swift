import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Bringing in saves from Instagram's file. All of them are invented.
@MainActor
final class SavesImportTests: XCTestCase {
    private var library: TestLibrary!
    private var file: URL!
    private var imports: SavesImport!
    private let now = Date.now
    private let day: Double = 86_400

    override func setUp() async throws {
        library = try TestLibrary()
        file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/saves-import.json")
        imports = SavesImport(saver: library.saver, file: file)
    }

    override func tearDown() async throws { (library, imports) = (nil, nil) }

    private func saves(_ count: Int, in collections: [String] = []) -> [InstagramExport.Save] {
        (0..<count).map { number in
            InstagramExport.Save(url: URL(string: "https://www.instagram.com/reel/D\(number)x/")!, savedAt: now.addingTimeInterval(Double(-number - 10) * 3600),
                                 author: "mina.makes", collections: collections.isEmpty ? [] : [collections[number % collections.count]])
        }
    }

    private func collections() throws -> [ItemCollection] { try library.context.fetch(FetchDescriptor<ItemCollection>()) }

    /// Something saved here, with words to know it by.
    private func addOwn(_ title: String, at address: String = "https://www.instagram.com/reel/Own1/") -> Item {
        let item = Item(createdAt: now.addingTimeInterval(-20 * day), platform: .instagram, title: title, sourceURL: URL(string: address), status: .parsed)
        item.rawText = title
        library.context.insert(item)
        return item
    }

    // MARK: What arrives

    func testKeepsDatesAccountsAndCollections() async throws {
        let nails = ItemCollection(name: "nails ")
        library.context.insert(nails)
        await imports.start(saves(4, in: ["Nails", "Road trip"]), in: library.context)

        let items = try library.items().sorted { $0.createdAt > $1.createdAt }
        XCTAssertEqual(items.count, 4)
        XCTAssertEqual(items[0].createdAt.timeIntervalSince(now), -36_000, accuracy: 1)
        XCTAssertEqual(items[0].firstSavedAt, items[0].createdAt)
        XCTAssertEqual(items[0].title, "Reel by @mina.makes")
        XCTAssertEqual(items[0].author, "@mina.makes")
        XCTAssertTrue(items.allSatisfy { $0.needsName && $0.isSetAside && $0.isLinkOnly })
        XCTAssertEqual(try collections().map(\.name).sorted(), ["Road trip", "nails "], "joins the one that was there")
        XCTAssertEqual(nails.items?.count, 2)
        XCTAssertEqual(imports.job?.added, 4)
        XCTAssertEqual(library.web.requests, 0)
    }

    func testWhatIsHereIsOnlyFiled() async throws {
        let own = addOwn("Chrome nails", at: "https://www.instagram.com/p/D0x/?igsh=abc")
        try library.context.save()
        let export = InstagramExport(saves: saves(3, in: ["Nails"]), collections: ["Nails"])
        imports.show(export, in: library.context)
        XCTAssertEqual(imports.found?.here.count, 1)
        await imports.start(export.saves, in: library.context)
        XCTAssertEqual(try library.items().count, 3)
        XCTAssertEqual(own.title, "Chrome nails")
        XCTAssertEqual(own.collections?.map(\.name), ["Nails"])
        XCTAssertEqual([imports.job?.added, imports.job?.here], [2, 1])
        // Again: nothing twice.
        await imports.start(export.saves, in: library.context)
        XCTAssertEqual(try library.items().count, 3)
        XCTAssertEqual(try collections().count, 1)
    }

    /// Also counts the work: the library is gone through once, not once for every save.
    func testThousandsAtOnce() async throws {
        let before = LibraryWork.soFar.savesFetched, start = Date.now
        await imports.start(saves(3_000, in: (1...9).map { "Collection \($0)" }), in: library.context)
        XCTAssertEqual(LibraryWork.soFar.savesFetched - before, 0)
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 60)
        XCTAssertEqual(try library.items().count, 3_000)
        XCTAssertEqual(try collections().count, 9)
        XCTAssertEqual(imports.job?.isFinished, true)

        // Opening the app doesn't go and read them.
        library.processor.drain(into: library.context)
        XCTAssertFalse(library.processor.isProcessing)
        XCTAssertEqual(library.web.requests, 0)

        await imports.undo(in: library.context)
        XCTAssertEqual(try library.items().count, 0)
        XCTAssertEqual(try collections().count, 0)
        XCTAssertNil(imports.job)
    }

    // MARK: Going on

    func testGoesOnAfterTheAppWasClosed() async throws {
        let count = SavesImport.step * 3, context = library.context
        let running = Task { await imports.start(saves(count, in: ["Nails"]), in: context) }
        while (imports.job?.done ?? 0) < SavesImport.step { try await Task.sleep(for: .milliseconds(2)) }
        // As it was on disk halfway.
        let halfway = try Data(contentsOf: file), words = try Data(contentsOf: list)
        imports.stop()
        await running.value
        XCTAssertLessThan(try library.items().count, count)
        XCTAssertEqual(imports.job?.isFinished, true, "stopped where it was")

        try halfway.write(to: file)
        try words.write(to: list)
        let next = SavesImport(saver: library.saver, file: file)
        XCTAssertEqual(next.job?.isFinished, false)
        await next.resume(in: context)
        XCTAssertEqual(try library.items().count, count)
        XCTAssertEqual(next.job?.added, count)
        await next.undo(in: context)
        XCTAssertEqual(try library.items().count, 0)
        XCTAssertEqual(try collections().count, 0)
    }

    func testAFullPhoneLosesNothing() async throws {
        library.disk.isFull = true
        await imports.start(saves(5), in: library.context)
        XCTAssertEqual(imports.job?.isFinished, false)
        XCTAssertTrue(library.saver.showsProblem)
        library.disk.isFull = false
        await imports.resume(in: library.context)
        XCTAssertEqual(try library.items().count, 5)
        XCTAssertEqual(imports.job?.added, 5)
    }

    // MARK: Undo

    func testUndoLeavesWhatWasThereAndWhatWasUsed() async throws {
        let own = addOwn("Chrome nails", at: "https://www.instagram.com/reel/D0x/"), nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        await imports.start(saves(6, in: ["Nails", "Road trip"]), in: library.context)
        let named = try XCTUnwrap(library.items().first { $0.sourceURLString?.contains("D3x") == true })
        named.rename(to: "Lighthouse")
        await imports.undo(in: library.context)
        XCTAssertEqual(try library.items().map(\.title).sorted(), ["Chrome nails", "Lighthouse"])
        XCTAssertEqual(own.collections?.count, 0)
        XCTAssertEqual(try collections().map(\.name).sorted(), ["Nails", "Road trip"], "one was there, and one has something in it")
    }

    /// The one whose address is `D<number>x`.
    private func saved(_ number: Int) throws -> Item { try XCTUnwrap(library.items().first { $0.sourceURLString?.contains("/D\(number)x/") == true }) }

    private func left() throws -> [String] { try library.items().compactMap { $0.sourceURL?.lastPathComponent }.sorted() }

    private func collection(_ name: String) throws -> ItemCollection { try XCTUnwrap(collections().first { $0.name == name }) }

    func testUndoKeepsWhatThePersonFiledOrTookOut() async throws {
        await imports.start(saves(6, in: ["Nails", "Road trip"]), in: library.context)
        let wedding = ItemCollection(name: "Wedding")
        library.context.insert(wedding)
        // Into one of their own, into one the import also uses, out of one, and out and back.
        try saved(0).file(in: wedding)
        try saved(1).file(in: try collection("Nails"))
        try saved(2).takeOut(of: try collection("Nails"))
        try saved(3).takeOut(of: try collection("Road trip"))
        try saved(3).file(in: try collection("Road trip"))
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x", "D1x", "D2x", "D3x"])
    }

    func testUndoKeepsWhatIsOnTheGroceryListOrPutOff() async throws {
        await imports.start(saves(3), in: library.context)
        library.context.insert(GroceryEntry(text: "1 lemon", recipe: try saved(0)))
        library.context.insert(GroceryEntry(text: "Milk"))
        try saved(1).rest()
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x", "D1x"])
    }

    func testUndoKeepsWhatWasInADeletedCollection() async throws {
        await imports.start(saves(4, in: ["Nails", "Road trip"]), in: library.context)
        let deleting = UndoableDelete(saver: library.saver)
        deleting.delete(try collection("Nails"), isShared: false, in: library.context)
        deleting.commit(in: library.context)
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x", "D2x"])
    }

    func testUndoLeavesAFilingThePersonMadeTheirOwn() async throws {
        let own = addOwn("Chrome nails", at: "https://www.instagram.com/reel/D0x/")
        let other = addOwn("Gel nails", at: "https://www.instagram.com/reel/D2x/"), wedding = ItemCollection(name: "Wedding")
        library.context.insert(wedding)
        other.file(in: wedding)
        await imports.start(saves(3, in: ["Nails"]), in: library.context)
        own.takeOut(of: try collection("Nails"))
        own.file(in: try collection("Nails"))
        await imports.undo(in: library.context)
        XCTAssertEqual(own.collections?.map(\.name), ["Nails"], "put back by hand")
        XCTAssertEqual(other.collections?.map(\.name), ["Wedding"], "what the import did is undone")
    }

    func testUndoKeepsACollectionThePersonRenamed() async throws {
        await imports.start(saves(4, in: ["Nails", "Road trip"]), in: library.context)
        try collection("Nails").name = "Summer nails"
        await imports.undo(in: library.context)
        XCTAssertEqual(try library.items().count, 0)
        XCTAssertEqual(try collections().map(\.name), ["Summer nails"])
    }

    /// What's done with a save while Undo is still going counts too.
    func testUndoKeepsWhatIsStarredOrPutOnTheListWhileItRuns() async throws {
        let count = SavesImport.step * 5, context = library.context
        await imports.start(saves(count), in: context)
        let undoing = Task { await imports.undo(in: context) }
        while try library.items().count == count { try await Task.sleep(for: .milliseconds(2)) }
        let still = try library.items()
        XCTAssertGreaterThan(still.count, 1)
        for (number, item) in still.enumerated() {
            if number % 2 == 0 { item.isFavorite = true } else { context.insert(GroceryEntry(text: "1 lemon", recipe: item)) }
        }
        await undoing.value
        XCTAssertEqual(try library.items().count, still.count)
    }

    func testUndoKeepsACollectionThePersonSetUp() async throws {
        let names = ["Dated", "Company", "Look", "Order", "Left alone"]
        await imports.start(saves(10, in: names), in: library.context)
        try collection("Dated").setDate(now.addingTimeInterval(30 * day))
        try collection("Company").companion = "Dani"
        try collection("Look").style = CollectionStyle(.list, .done)
        try collection("Order").stopOrder = try collection("Order").saves().map(\.id.uuidString)
        await imports.undo(in: library.context)
        XCTAssertEqual(try collections().map(\.name).sorted(), ["Company", "Dated", "Look", "Order"])
        XCTAssertEqual(try collections().map { $0.items?.count }, [2, 2, 2, 2])
        XCTAssertEqual(try library.items().count, 8)
    }

    /// "Where is this one?", for a save that was a place already.
    func testUndoKeepsAPlaceThePersonPutOnTheMap() async throws {
        await imports.start(saves(2), in: library.context)
        try saved(0).category = .place
        try saved(0).setPlace(PlaceDetails(name: "Tide Cafe"), named: "Tide Cafe")
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x"])
    }

    /// Shared here just before an import that has no dates, and taken in only after it.
    func testUndoKeepsWhatWasSharedJustBeforeTheImport() async throws {
        let shared = InboxEntry(createdAt: Date.now.addingTimeInterval(-60), input: ShareInput(url: URL(string: "https://www.instagram.com/reel/D0x/")))
        try library.inbox.save(shared)
        await imports.start([InstagramExport.Save(url: URL(string: "https://www.instagram.com/reel/D0x/")!),
                             InstagramExport.Save(url: URL(string: "https://www.instagram.com/reel/D1x/")!)], in: library.context)
        library.web.refuses = true
        library.processor.drain(into: library.context)
        await library.settle()
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x"])
    }

    /// Keep in Catch Up leaves no other mark than these two. One only opened goes.
    func testUndoKeepsWhatWasKeptInCatchUp() async throws {
        await imports.start(saves(2), in: library.context)
        try saved(0).lastOpenedAt = now
        try saved(0).openedBefore = now
        try saved(1).lastOpenedAt = now
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D0x"])
    }

    // MARK: Home

    func testDoesNotBuryHome() async throws {
        let own = (0..<6).map { addOwn("Own \($0)", at: "https://www.instagram.com/reel/Own\($0)/") }
        await imports.start(saves(500), in: library.context)
        let all = try library.items().sorted { $0.createdAt > $1.createdAt }
        let home = HomeContents(all: all, without: nil, collections: [], now: now)
        let shown = (home.today.hero + home.today.others).map(\.item) + home.today.unfinished + home.today.forgotten
        XCTAssertFalse(shown.isEmpty)
        XCTAssertTrue(shown.allSatisfy { $0.importID == nil })
        XCTAssertEqual(Set(all.candidates.map(\.id)), Set(own.map(\.id)), "no picks and no reminders")

        for filter in [LibraryFilter.all, .category(.idea)] {
            let sections = HomeContents.sections(home.items, in: filter, columns: 2, now: now)
            XCTAssertEqual(sections.last?.title, "From Instagram")
            XCTAssertEqual(sections.last?.count, 500)
            XCTAssertEqual(sections.dropLast().map(\.count).reduce(0, +), 6)
        }

        // A name brings it in among the others.
        let one = try XCTUnwrap(all.first { $0.importID != nil })
        one.rename(to: "Zebra nails")
        XCTAssertEqual(HomeContents.sections(home.items, in: .all, columns: 2, now: now).last?.count, 499)
    }

    /// Deleting the collection they came in says nothing about each of them.
    func testDeletingAnImportedCollectionLeavesItsNamelessSavesSetAside() async throws {
        await imports.start(saves(4, in: ["Nails"]), in: library.context)
        let deleting = UndoableDelete(saver: library.saver)
        deleting.delete(try collection("Nails"), isShared: false, in: library.context)
        deleting.commit(in: library.context)
        XCTAssertEqual(try library.items().map(\.isSetAside), [true, true, true, true])
        // One put in a collection by hand is among the others.
        let wedding = ItemCollection(name: "Wedding")
        library.context.insert(wedding)
        try saved(0).file(in: wedding)
        XCTAssertFalse(try saved(0).isSetAside)
    }

    func testAloneTheyAreTheLibrary() async throws {
        await imports.start(saves(20), in: library.context)
        let all = try library.items().sorted { $0.createdAt > $1.createdAt }
        XCTAssertFalse(HomeContents.sections(all, in: .all, columns: 2, now: now).contains { $0.isAside })
    }

    // MARK: With captions

    private let orzo = "Lemon orzo\n\nIngredients\n1 cup orzo\n2 cups broth\n1 lemon\n\nMethod\n1. Toast the orzo.\n2. Add broth and simmer."

    private func saves(captioned captions: [String?], in collections: [String] = [], hashtags: [String] = []) -> [InstagramExport.Save] {
        captions.enumerated().map { number, caption in
            InstagramExport.Save(url: URL(string: "https://www.instagram.com/reel/W\(number)x/")!, savedAt: now.addingTimeInterval(Double(-number - 10) * 3600),
                                 author: "mina.makes", collections: collections, caption: caption, hashtags: caption == nil ? hashtags : [])
        }
    }

    private func item(_ number: Int) throws -> Item { try XCTUnwrap(library.items().first { $0.sourceURLString?.contains("W\(number)x") == true }) }

    func testCaptionsAreTheSavesWords() async throws {
        await imports.start(saves(captioned: [orzo, "Chrome tips 💅 ask for a milky base #nails", nil], in: ["Nails"], hashtags: ["pottery"]), in: library.context)
        let recipe = try item(0), tips = try item(1), tagged = try item(2)
        XCTAssertEqual([recipe.title, tips.title, tagged.title], ["Lemon orzo", "Chrome tips", "Reel by @mina.makes"])
        XCTAssertEqual(recipe.category, .recipe)
        XCTAssertEqual(recipe.details.recipe?.ingredients.count, 3)
        XCTAssertEqual(tips.rawText, "Chrome tips 💅 ask for a milky base #nails")
        XCTAssertEqual(tagged.rawText, "#pottery")
        XCTAssertEqual([recipe, tips, tagged].map(\.author), Array(repeating: "@mina.makes", count: 3))
        XCTAssertEqual([recipe, tips, tagged].map { $0.collections?.map(\.name) }, Array(repeating: ["Nails"], count: 3), "as they filed it")
        XCTAssertEqual(try collections().count, 1)
        XCTAssertNil(recipe.readAt)
        XCTAssertEqual(library.web.requests, 0)
    }

    /// The caption came with it. The picture still has to be fetched.
    func testACaptionedSaveIsReadWhenOpenedAndKeepsItsTypedName() async throws {
        await imports.start(saves(captioned: ["Chrome tips for short nails"]), in: library.context)
        let save = try item(0)
        save.rename(to: "Zebra")
        library.web.page = LinkMetadata(url: save.sourceURL!, title: "Something else entirely", description: "Something else entirely, step by step.")
        library.processor.readImported(save, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
        XCTAssertEqual(save.title, "Zebra")
        XCTAssertTrue(save.rawText.contains("Chrome tips for short nails"))
    }

    /// The page stays usable, and the captions are written to disk once and not at every step.
    func testThousandsWithCaptions() async throws {
        let many = saves(captioned: (0..<3_000).map { "\(orzo)\n\nNumber \($0). " + String(repeating: "A few more words about it. ", count: 30) })
        var longest = 0.0, isDone = false
        let watch = Task {
            var last = Date.now
            while !isDone {
                try? await Task.sleep(for: .milliseconds(10))
                longest = max(longest, Date.now.timeIntervalSince(last))
                last = .now
            }
        }
        let start = Date.now
        await imports.start(many, in: library.context)
        isDone = true
        await watch.value
        print("3,000 with captions: \(Date.now.timeIntervalSince(start)) s, longest hold \(longest) s")
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 120)
        XCTAssertLessThan(longest, 1)
        XCTAssertEqual(try library.items().count, 3_000)
        XCTAssertEqual(try item(2_999).title, "Lemon orzo")
    }

    func testGoesOnWithItsCaptions() async throws {
        let count = SavesImport.step * 3, context = library.context
        let many = saves(captioned: Array(repeating: "Chrome tips for short nails", count: count))
        let running = Task { await imports.start(many, in: context) }
        while (imports.job?.done ?? 0) < SavesImport.step { try await Task.sleep(for: .milliseconds(2)) }
        let halfway = try Data(contentsOf: file), words = try Data(contentsOf: list)
        imports.stop()
        await running.value
        XCTAssertFalse(String(decoding: halfway, as: UTF8.self).contains("Chrome tips"), "not written again at every step")
        try halfway.write(to: file)
        try words.write(to: list)
        await SavesImport(saver: library.saver, file: file).resume(in: context)
        XCTAssertEqual(try library.items().filter { $0.title == "Chrome tips for short nails" }.count, count)
    }

    func testOnlyThoseWithoutANameAreSetAside() async throws {
        await imports.start(saves(captioned: [orzo, "Chrome tips for short nails", nil, "✨✨"]), in: library.context)
        XCTAssertEqual(try (0..<4).map { try item($0).isSetAside }, [false, false, true, true])
        XCTAssertEqual(try (0..<4).map { try item($0).needsName }, [false, false, true, true])
        // Words from the file are nothing the person did.
        await imports.undo(in: library.context)
        XCTAssertEqual(try library.items().count, 0)
    }

    func testUndoKeepsWhatThePersonChanged() async throws {
        await imports.start(saves(captioned: [orzo, orzo, "Chrome tips for short nails", nil, "Glaze test tiles"]), in: library.context)
        library.web.refuses = true
        try item(0).checkedIngredients = [1]
        try item(1).servingsScale = 2
        library.processor.addCaption("Ask for a milky base", to: try item(2), in: library.context)
        library.processor.addCaption("Green glaze on stoneware", to: try item(3), in: library.context)
        await library.settle()
        await imports.undo(in: library.context)
        XCTAssertEqual(try library.items().compactMap { $0.sourceURL?.lastPathComponent }.sorted(), ["W0x", "W1x", "W2x", "W3x"])
    }

    // MARK: What stays on disk

    private var list: URL { file.deletingPathExtension().appendingPathExtension("list.json") }
    private var isListed: Bool { FileManager.default.fileExists(atPath: list.path) }

    func testCaptionsLeaveTheDiskWhenTheImportIsDoneOrStopped() async throws {
        await imports.start(saves(captioned: ["Chrome tips"]), in: library.context)
        XCTAssertFalse(isListed, "done")

        let context = library.context
        let running = Task { await imports.start(saves(SavesImport.step * 3), in: context) }
        while (imports.job?.done ?? 0) < SavesImport.step { try await Task.sleep(for: .milliseconds(2)) }
        imports.stop()
        await running.value
        XCTAssertFalse(isListed, "stopped on the way")

        library.disk.isFull = true
        await imports.start(saves(5, in: ["Nails"]), in: context)
        XCTAssertTrue(isListed, "still to come")
        imports.stop()
        XCTAssertFalse(isListed, "stopped while waiting")
    }

    func testCaptionsLeaveTheDiskWhenTheImportIsSwitchedOff() async throws {
        library.disk.isFull = true
        await imports.start(saves(5), in: library.context)
        let next = SavesImport(saver: library.saver, file: file, isOn: { false })
        XCTAssertFalse(isListed)
        XCTAssertEqual(next.job?.isFinished, true)
    }

    func testAnOldListIsNotUsedForANewImport() async throws {
        library.disk.isFull = true
        await imports.start(saves(captioned: ["One import"]), in: library.context)
        let old = try Data(contentsOf: list)
        await imports.start(saves(captioned: ["The next one"]), in: library.context)
        // As if the new list had never been written.
        try old.write(to: list)
        XCTAssertEqual(SavesImport(saver: library.saver, file: file).job?.isFinished, true)
        XCTAssertFalse(isListed)
    }

    // MARK: Copies from other apps

    /// As iOS leaves a file another app hands over.
    private func handedOver(_ text: String = "My saves") throws -> URL {
        let folder = URL.documentsDirectory.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(UUID().uuidString).json")
        try Data(text.utf8).write(to: file)
        return file
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private let postsFile = #"{"saved_saved_media":[{"title":"mina.makes","string_map_data":{"Saved on":{"href":"https://www.instagram.com/reel/C1a/","timestamp":1700000000}}}]}"#
    private let collectionsFile = #"{"saved_saved_collections":[{"title":"Collection","string_map_data":{"Name":{"value":"Nails"}}},{"string_map_data":{"Name":{"href":"https://www.instagram.com/p/C2b/","value":"mina.makes"}}}]}"#

    private func assertBothWereRead(_ copies: [URL], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(imports.found?.export.saves.count, 2, file: file, line: line)
        XCTAssertEqual(imports.found?.export.collections, ["Nails"], file: file, line: line)
        XCTAssertNil(imports.problem, file: file, line: line)
        XCTAssertFalse(copies.contains(where: exists), file: file, line: line)
    }

    func testFilesHandedOverTogetherAreReadTogether() async throws {
        let copies = [try handedOver(postsFile), try handedOver(collectionsFile)], context = library.context
        let first = Task { await imports.receive(copies[0], in: context) }
        let second = Task { await imports.receive(copies[1], in: context) }
        await first.value
        await second.value
        assertBothWereRead(copies)
    }

    func testAFileHandedOverWhileAnotherIsReadWaitsItsTurn() async throws {
        // Long enough to still be reading.
        let first = try handedOver(postsFile + String(repeating: " ", count: 5_000_000)), context = library.context
        let reading = Task { await imports.receive(first, in: context) }
        while !imports.isReading { await Task.yield() }
        let second = try handedOver(collectionsFile)
        await imports.receive(second, in: context)
        await reading.value
        assertBothWereRead([first, second])
    }

    func testCopiesAreRemovedAlsoThoseLeftFromBefore() async throws {
        let leftOver = try handedOver(), file = try handedOver()
        imports = anHourLater()
        await imports.open([file], in: library.context)
        XCTAssertFalse(exists(file))
        XCTAssertFalse(exists(leftOver))
    }

    func testACopyThatArrivesWhileAnotherIsReadIsRemoved() async throws {
        let first = try handedOver(), context = library.context
        let reading = Task { await imports.open([first], in: context) }
        while !imports.isReading { await Task.yield() }
        let second = try handedOver()
        await imports.open([second], in: context)
        XCTAssertFalse(exists(second))
        await reading.value
    }

    func testACopyIsRemovedWhileTheImportIsSwitchedOff() async throws {
        let off = SavesImport(saver: library.saver, file: file, isOn: { false })
        let copy = try handedOver()
        await off.receive(copy, in: library.context)
        XCTAssertFalse(exists(copy))
        XCTAssertFalse(off.isAsked)
        XCTAssertNil(off.problem)
    }

    // MARK: A second file

    func testASecondFileHandedOverLaterIsNotDeletedUnread() async throws {
        let first = try handedOver(postsFile), second = try handedOver(collectionsFile)
        await imports.receive(first, in: library.context)
        XCTAssertTrue(exists(second), "it hasn't been handed over yet")
        await imports.receive(second, in: library.context)
        assertBothWereRead([first, second])
    }

    func testASecondFileJoinsTheResultThatIsShowing() async throws {
        let first = try handedOver(postsFile)
        await imports.receive(first, in: library.context)
        let second = try handedOver(collectionsFile)
        await imports.receive(second, in: library.context)
        assertBothWereRead([first, second])
        // Put away, so the next one is on its own.
        imports.forgetFound()
        await imports.receive(try handedOver(postsFile), in: library.context)
        XCTAssertEqual(imports.found?.export.saves.count, 1)
    }

    func testADamagedSecondFileIsSaidAndTheResultStays() async throws {
        await imports.receive(try handedOver(postsFile), in: library.context)
        await imports.receive(try handedOver(#"{"saved_saved_collections":[{"ti"#), in: library.context)
        XCTAssertEqual(imports.found?.export.saves.count, 1)
        XCTAssertEqual(imports.found?.export.unreadFiles, 1)
        XCTAssertNil(imports.problem)
    }

    func testClosingWithDoneDropsWhatWasWaiting() async throws {
        await imports.receive(try handedOver(postsFile), in: library.context)
        imports.closePage()
        XCTAssertNil(imports.found)
        // Chosen on the page: the right file, after the wrong one was closed.
        await imports.open([try handedOver(collectionsFile)], in: library.context)
        XCTAssertEqual(imports.found?.export.saves.map(\.url.lastPathComponent), ["C2b"])
    }

    func testAFileHandedOverSoonAfterDoneStillJoins() async throws {
        await imports.receive(try handedOver(postsFile), in: library.context)
        imports.closePage()
        let second = try handedOver(collectionsFile)
        await imports.receive(second, in: library.context)
        assertBothWereRead([second])
    }

    func testAFileHandedOverLongAfterDoneIsOnItsOwn() async throws {
        var later: TimeInterval = 0
        imports = SavesImport(saver: library.saver, file: file, now: { Date.now.addingTimeInterval(later) })
        await imports.receive(try handedOver(postsFile), in: library.context)
        imports.closePage()
        later = 3600
        await imports.receive(try handedOver(collectionsFile), in: library.context)
        XCTAssertEqual(imports.found?.export.saves.count, 1)
    }

    func testBackLeavesNothingToJoin() async throws {
        await imports.receive(try handedOver(postsFile), in: library.context)
        imports.closePage()
        await imports.receive(try handedOver(postsFile), in: library.context)
        imports.forgetFound()
        await imports.receive(try handedOver(collectionsFile), in: library.context)
        XCTAssertEqual(imports.found?.export.saves.count, 1)
    }

    func testATooLargeSecondFileSaysWhatToDoAndTheResultStays() async throws {
        await imports.receive(try handedOver(postsFile), in: library.context)
        await imports.receive(try handedOver(String(repeating: " ", count: 61_000_000)), in: library.context)
        XCTAssertEqual(imports.problem, .tooLarge)
        XCTAssertEqual(imports.found?.export.saves.count, 1)
        XCTAssertEqual(imports.found?.export.unreadFiles, 1)
    }

    // MARK: Old copies and switching off

    /// As if the files that are there now had waited a while.
    private func anHourLater(isOn: @escaping @MainActor () -> Bool = { true }) -> SavesImport {
        SavesImport(saver: library.saver, file: file, isOn: isOn, now: { Date.now.addingTimeInterval(3600) })
    }

    func testOldCopiesGoAtLaunch() throws {
        for isOn in [true, false] {
            let copy = try handedOver()
            _ = SavesImport(saver: library.saver, file: file, isOn: { isOn })
            XCTAssertTrue(exists(copy), "it may be what opened the app")
            _ = anHourLater(isOn: { isOn })
            XCTAssertFalse(exists(copy), "\(isOn)")
        }
    }

    private final class Switch { var isOn = true }

    private func switched(_ feature: Switch) -> SavesImport { SavesImport(saver: library.saver, file: file, isOn: { feature.isOn }) }

    func testSwitchedOffWhileWaitingForMoreNothingIsRead() async throws {
        let feature = Switch(), imports = switched(feature), copy = try handedOver(postsFile), context = library.context
        let receiving = Task { await imports.receive(copy, in: context) }
        while !imports.isAsked { await Task.yield() }
        feature.isOn = false
        await receiving.value
        XCTAssertNil(imports.found)
        XCTAssertFalse(imports.isAsked)
        XCTAssertFalse(exists(copy))
    }

    func testSwitchedOffWhileReadingNothingIsOffered() async throws {
        let feature = Switch(), imports = switched(feature), context = library.context
        let copy = try handedOver(postsFile + String(repeating: " ", count: 5_000_000))
        let reading = Task { await imports.open([copy], in: context) }
        while !imports.isReading { await Task.yield() }
        feature.isOn = false
        await reading.value
        XCTAssertNil(imports.found)
        XCTAssertNil(imports.problem)
        XCTAssertFalse(exists(copy))
    }

    func testSwitchedOffOnTheWayItStopsAndWhatCameInCanBeUndone() async throws {
        let feature = Switch(), imports = switched(feature), context = library.context, count = SavesImport.step * 5
        let running = Task { await imports.start(saves(count), in: context) }
        while (imports.job?.done ?? 0) < SavesImport.step { try await Task.sleep(for: .milliseconds(2)) }
        feature.isOn = false
        await running.value
        XCTAssertEqual(imports.job?.isFinished, true)
        XCTAssertLessThan(try library.items().count, count)
        XCTAssertEqual(try library.items().count, imports.job?.added)
        XCTAssertFalse(isListed)
        await imports.undo(in: context)
        XCTAssertEqual(try library.items().count, 0)
    }

    func testSwitchedOffItDoesNotStartOrCarryOn() async throws {
        let feature = Switch(), imports = switched(feature)
        library.disk.isFull = true
        await imports.start(saves(5), in: library.context)
        library.disk.isFull = false
        feature.isOn = false
        await imports.resume(in: library.context)
        XCTAssertEqual(imports.job?.isFinished, true)
        XCTAssertFalse(isListed)
        let before = imports.job
        await imports.start(saves(3), in: library.context)
        XCTAssertEqual(imports.job, before)
    }

    /// The file's times can be a little ahead.
    func testNothingIsDatedAfterNow() async throws {
        let ahead = InstagramExport.Save(url: URL(string: "https://www.instagram.com/reel/D1x/")!, savedAt: now.addingTimeInterval(20 * 3600), collections: ["Nails"])
        await imports.start([ahead], in: library.context)
        let item = try saved(1)
        XCTAssertLessThanOrEqual(item.createdAt, Date.now)
        XCTAssertLessThanOrEqual(try collection("Nails").createdAt, Date.now)
        // So sharing it again counts as doing something with it.
        library.web.refuses = true
        library.processor.add(ShareInput(text: "https://www.instagram.com/reel/D1x/"), into: library.context)
        await library.settle()
        await imports.undo(in: library.context)
        XCTAssertEqual(try left(), ["D1x"])
    }

    func testImportingAgainGivesWordsToASaveWithNone() async throws {
        await imports.start(saves(captioned: [nil, nil, nil]), in: library.context)
        try item(1).rename(to: "Zebra")
        // Its page was reached, and had nothing to say.
        library.web.page = LinkMetadata(url: try item(2).sourceURL!)
        library.processor.readImported(try item(2), in: library.context)
        await library.settle()
        let caption = "Chrome tips for short nails"
        await imports.start(saves(captioned: [caption, caption, caption]), in: library.context)
        XCTAssertEqual(try (0..<3).map { try item($0).rawText }, [caption, "", caption])
        XCTAssertEqual(try (0..<3).map { try item($0).title }, [caption, "Zebra", caption])
        XCTAssertNil(try item(0).origin)
        // Words that are there already stay.
        await imports.start(saves(captioned: ["Something else", nil, nil]), in: library.context)
        XCTAssertEqual(try item(0).rawText, caption)
        XCTAssertEqual(try library.items().count, 3)
    }

    /// The file has captions from private accounts too, so none of them counts as the page's words.
    func testAnImportedCaptionIsAskedAboutBeforeItIsShared() async throws {
        let caption = "Chrome tips for short nails at the studio on Harbor Street"
        await imports.start(saves(captioned: [caption]), in: library.context)
        XCTAssertNil(try item(0).origin)
        let part = try XCTUnwrap(SharedOffer(SharedCopies.saves(try library.items())).parts.first)
        XCTAssertTrue(part.hasMore)
        XCTAssertFalse(part.isWhole)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(part.content), as: UTF8.self).contains("Harbor"))
    }

    // MARK: Reading

    func testIsReadWhenOpenedAndKeepsItsNameIfThereIsNothing() async throws {
        await imports.start(saves(3), in: library.context)
        library.web.refuses = true
        let item = try XCTUnwrap(library.items().first)
        library.processor.readImported(item, in: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
        XCTAssertEqual(item.title, "Reel by @mina.makes")
        XCTAssertTrue(item.isSetAside)
        library.processor.readImported(item, in: library.context)
        XCTAssertFalse(library.processor.isProcessing, "once is enough")

        library.web.refuses = false
        library.web.page = LinkMetadata(url: item.sourceURL!, title: "Zebra nails with chrome tips", description: "Zebra nails with chrome tips, step by step for beginners.")
        let other = try XCTUnwrap(library.items().first { $0.id != item.id })
        library.processor.readImported(other, in: library.context)
        await library.settle()
        XCTAssertFalse(other.needsName)
        XCTAssertFalse(other.isSetAside)
    }

    func testSavingOneAgainReadsIt() async throws {
        await imports.start(saves(2), in: library.context)
        library.web.refuses = true
        library.processor.add(ShareInput(text: "https://www.instagram.com/reel/D1x/?igsh=abc"), into: library.context)
        await library.settle()
        XCTAssertEqual(library.web.requests, 1)
        XCTAssertEqual(try library.items().filter { $0.isSetAside }.count, 1)
    }

    // MARK: Packed zips

    /// Linux, where the other tests of the reader run, has nothing to unpack with.
    func testUnpacksAZip() async throws {
        await imports.open([try zip("UEsDBBQAAAAIAAAAIVy9iMalXQEAANUUAAAuAAAAeW91cl9pbnN0YWdyYW1fYWN0aXZpdHkvc2F2ZWQvc2F2ZWRfcG9zdHMuanNvbr3XQW6DMBCF4asgryPIzCQhybZH6LKqkFXcxGpMEFilUsTdC23Xb9fHwgLhsf7VJ3i40X+GtvldU2ijd+fi5eFyzLew3LoUO18m/xFGtyncmIfYXZrk+6b1ed37cM/rbHHvfh6uQ3hfx6459+O5qqZpKmM3Zn8ZfCrf7qkaQrhVT9uvaj0vxxSWl6lfZqTe/l3zPG+K/28Q0CCkBgUNSmow0GCkhh1o2JEa9qBhT2o4gIYDqaEGDTWp4QgajqSGE2g4sYwCUAoNSiClsKQUQKWwqBRgpbCsFIClsLAUoKWwtBTApbC4FOClsLwUAKawwBQgprDEVCCmssRUIKbSvi2BmMoSU4GYyhJTgZjKElOBmMoSU4GYyhJTgZjKElOBmMoSU4GYyhLTgJjGEtOAmMYS04CYRvsdB2IaS0wDYhpLTANiGktMA2IaS0wDYhpLTANiGktMA2LaKubr/A1QSwMEFAAAAAgAAAAhXKuhLIUSAAAAEAAAACsAAAB5b3VyX2luc3RhZ3JhbV9hY3Rpdml0eS9tZXNzYWdlcy9pbmJveC5qc29uq1YqKMosSyxJVbIqKSpNrQUAUEsBAhQDFAAAAAgAAAAhXL2IxqVdAQAA1RQAAC4AAAAAAAAAAAAAAIABAAAAAHlvdXJfaW5zdGFncmFtX2FjdGl2aXR5L3NhdmVkL3NhdmVkX3Bvc3RzLmpzb25QSwECFAMUAAAACAAAACFcq6EshRIAAAAQAAAAKwAAAAAAAAAAAAAAgAGpAQAAeW91cl9pbnN0YWdyYW1fYWN0aXZpdHkvbWVzc2FnZXMvaW5ib3guanNvblBLBQYAAAAAAgACALUAAAAEAgAAAAA=")], in: library.context)
        XCTAssertNil(imports.problem)
        XCTAssertEqual(imports.found?.export.saves.count, 40)
        XCTAssertEqual(imports.found?.export.saves.first?.title, "Reel by @mina.makes")
    }

    /// Says it's 100 bytes, and unpacks to 700,000.
    func testStopsAZipThatGrows() async throws {
        await imports.open([try zip("UEsDBBQAAAAIAAAAIVwN6UVUuAIAAGQAAAAWAAAAc2F2ZWQvc2F2ZWRfcG9zdHMuanNvbu3BMQEAAADCoCrrn9IM/kABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADwGFBLAQIUAxQAAAAIAAAAIVwN6UVUuAIAAGQAAAAWAAAAAAAAAAAAAACAAQAAAABzYXZlZC9zYXZlZF9wb3N0cy5qc29uUEsFBgAAAAABAAEARAAAAOwCAAAAAA==")], in: library.context)
        XCTAssertEqual(imports.problem, .damaged)
        XCTAssertNil(imports.found)
    }

    private func zip(_ base64: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).zip")
        try XCTUnwrap(Data(base64Encoded: base64)).write(to: file)
        return file
    }
}
