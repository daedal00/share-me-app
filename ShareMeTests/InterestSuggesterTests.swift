import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

@MainActor
final class InterestSuggesterTests: XCTestCase {
    private var library: TestLibrary!
    private var defaults: UserDefaults!
    private let suite = "interest-suggester-tests"

    override func setUp() async throws {
        library = try TestLibrary()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        library = nil
    }

    private var suggester: InterestSuggester { InterestSuggester(defaults: defaults) }

    @discardableResult
    private func save(_ count: Int, _ caption: String = "gel manicure #nails", status: ItemStatus = .parsed, age: Double = 0) throws -> [Item] {
        let items = (0..<count).map { number in
            let item = Item(createdAt: .now.addingTimeInterval((Double(-number) - age) * 60), platform: .instagram, title: "Reel from Instagram", status: status)
            item.rawText = caption
            library.context.insert(item)
            return item
        }
        try library.context.save()
        return items
    }

    private func refreshed(_ suggester: InterestSuggester, without names: [String] = []) async throws -> InterestSuggester.Offer? {
        await suggester.refresh(try library.items().sorted { $0.createdAt > $1.createdAt }, without: names)
        return suggester.offer(without: library.undoableDelete.pending?.id)
    }

    private func collections() throws -> [ItemCollection] {
        try library.context.fetch(FetchDescriptor<ItemCollection>()).filter { !$0.isDeleted }
    }

    /// What's asked about shows the saves' pictures, so every field counts, also what was seen in the picture.
    func testASaveThatIsPrivateInAnyFieldIsLeftOutOfTheOffer() async throws {
        let store = ImageStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let items = try save(10)
        items[0].author = "@ivf.diaries"
        items[1].details = ItemDetails(place: PlaceDetails(name: "Fertility clinic"))
        let suggester = InterestSuggester(defaults: defaults, pictures: store)
        var offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.saves.map(\.id), items.dropFirst(2).map(\.id))
        // Read after it was first offered.
        store.keep(PictureWords(text: "Your HIV test result"), for: items[2].id)
        offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.saves.map(\.id), items.dropFirst(3).map(\.id))
    }

    /// Words brought in with an import count, though the save has no name of its own.
    func testImportedCaptionsAreSuggested() async throws {
        let items = try save(9)
        for item in items { item.importID = UUID() }
        let offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.interest.name, "Nails")
        XCTAssertEqual(offer?.saves.map(\.id), items.map(\.id))
    }

    func testOnlySavesInNoCollectionAndNeverTakenOutOfOne() async throws {
        let items = try save(8)
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        items[0].file(in: trip)
        items[1].file(in: trip)
        items[1].takeOut(of: trip)
        var offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.saves.count, 6)
        items[2].file(in: trip)
        offer = try await refreshed(suggester)
        XCTAssertNil(offer)
    }

    /// What was filed or deleted since it was worked out isn't asked about.
    func testAnOfferLeavesOutWhatChangedSince() async throws {
        let items = try save(8), suggester = suggester
        _ = try await refreshed(suggester)
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        items[0].file(in: trip)
        XCTAssertEqual(suggester.offer(without: items[1].id)?.saves.count, 6)
        items[2].file(in: trip)
        XCTAssertNil(suggester.offer(without: items[1].id), "five aren't enough")
    }

    func testYesMakesTheCollectionWithoutTheOnesLeftOutAndUndoTakesItBack() async throws {
        let items = try save(9), suggester = suggester
        let found = try await refreshed(suggester)
        let offer = try XCTUnwrap(found)
        suggester.accept(offer, leaving: [items[0].id, items[1].id], into: nil, in: library.context, undo: library.undoableDelete)

        let nails = try XCTUnwrap(try collections().first)
        XCTAssertEqual(nails.name, "Nails")
        XCTAssertEqual(nails.style, CollectionStyle.suggested(for: "Nails"))
        XCTAssertEqual(Set((nails.items ?? []).map(\.id)), Set(items.dropFirst(2).map(\.id)))
        XCTAssertEqual(library.undoableDelete.text, "Made “Nails” with 7 saves")
        XCTAssertNil(suggester.offer(without: nil))

        library.undoableDelete.undo()
        XCTAssertTrue(try collections().isEmpty)
        XCTAssertTrue(items.allSatisfy { $0.handFiled.isEmpty && ($0.collections ?? []).isEmpty })
        let again = try await refreshed(self.suggester)
        XCTAssertEqual(again?.saves.count, 9, "the ones left out too")
    }

    func testOnesLeftOutAreNotAskedAboutAgain() async throws {
        let items = try save(14)
        let first = suggester, found = try await refreshed(first)
        first.accept(try XCTUnwrap(found), leaving: Set(items.prefix(7).map(\.id)), into: nil, in: library.context, undo: library.undoableDelete)
        let after = try await refreshed(suggester)
        XCTAssertNil(after)
    }

    func testACollectionWithThatNameTakesThemAndStaysAfterUndo() async throws {
        let nails = ItemCollection(name: "nails")
        library.context.insert(nails)
        let items = try save(7)
        items[0].file(in: nails)
        let suggester = suggester, found = try await refreshed(suggester)
        suggester.accept(try XCTUnwrap(found), leaving: [], into: nails, in: library.context, undo: library.undoableDelete)
        XCTAssertEqual(try collections().count, 1)
        XCTAssertEqual(nails.items?.count, 7)
        XCTAssertEqual(library.undoableDelete.text, "Added 6 saves to “nails”")
        library.undoableDelete.undo()
        XCTAssertEqual(nails.items?.map(\.id), [items[0].id])
        XCTAssertEqual(try collections().count, 1)
    }

    func testWorkingItOutAgainAfterOneOfTheOfferedWasErased() async throws {
        let items = try save(9), suggester = suggester
        _ = try await refreshed(suggester)
        UndoableDelete.erase([items[0]], in: library.context, saver: library.saver)
        let offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.saves.count, 8)
    }

    /// As when one is let go in Catch Up while Undo still shows.
    func testUndoAfterOneWasErased() async throws {
        let items = try save(9), suggester = suggester
        let found = try await refreshed(suggester)
        suggester.accept(try XCTUnwrap(found), leaving: [], into: nil, in: library.context, undo: library.undoableDelete)
        UndoableDelete.erase([items[0]], in: library.context, saver: library.saver)
        library.undoableDelete.undo()
        XCTAssertTrue(try collections().isEmpty)
        XCTAssertEqual(try library.items().count, 8)
        XCTAssertTrue(try library.items().allSatisfy { $0.handFiled.isEmpty && ($0.collections ?? []).isEmpty })
    }

    func testUndoAfterTheCollectionWasErased() async throws {
        try save(9)
        let suggester = suggester, found = try await refreshed(suggester)
        suggester.accept(try XCTUnwrap(found), leaving: [], into: nil, in: library.context, undo: library.undoableDelete)
        library.context.delete(try XCTUnwrap(try collections().first))
        try library.context.save()
        library.undoableDelete.undo()
        XCTAssertTrue(try collections().isEmpty)
        XCTAssertTrue(try library.items().allSatisfy { $0.handFiled.isEmpty })
    }

    /// What was picked from a list that's older than a deletion.
    func testAddingLeavesOutOneThatWasErased() throws {
        let items = try save(2), trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        UndoableDelete.erase([items[0]], in: library.context, saver: library.saver)
        trip.add(items)
        XCTAssertEqual(trip.items?.map(\.id), [items[1].id])
    }

    private func sorted(_ suggester: InterestSuggester) async throws -> Int {
        let before = LibraryWork.soFar.savesSorted
        _ = try await refreshed(suggester)
        return LibraryWork.soFar.savesSorted - before
    }

    func testOnlyWhatIsNewOrChangedIsWorkedOutAgain() async throws {
        let items = try save(20), suggester = suggester
        var work = try await sorted(suggester)
        XCTAssertEqual(work, 20)
        work = try await sorted(suggester)
        XCTAssertEqual(work, 0, "nothing changed")

        try save(1, "#balayage", age: -1)
        work = try await sorted(suggester)
        XCTAssertEqual(work, 1, "a new one")

        items[0].rawText = "#balayage"
        items[1].title = "Balayage"
        items[2].note = "for May"
        items[3].category = .product
        work = try await sorted(suggester)
        XCTAssertEqual(work, 4)
        // The answers kept are the ones it goes by.
        XCTAssertEqual(suggester.offer(without: nil)?.saves.contains { $0.id == items[0].id }, false)
    }

    func testWhatIsSaidNoToNeedsNoNewWork() async throws {
        try save(9)
        try save(6, "#balayage")
        let suggester = suggester, found = try await refreshed(suggester)
        suggester.decline(try XCTUnwrap(found), in: library.context, undo: library.undoableDelete)
        let work = try await sorted(suggester)
        XCTAssertEqual(work, 0)
        XCTAssertEqual(suggester.offer(without: nil)?.interest.id, "hair")
    }

    /// Undo is at the bottom of the screen, often with Home scrolled down to where the row was.
    func testUndoPutsTheRowBackAtOnce() async throws {
        try save(9)
        let suggester = suggester, found = try await refreshed(suggester)
        let offer = try XCTUnwrap(found)
        suggester.accept(offer, leaving: [offer.saves[0].id], into: nil, in: library.context, undo: library.undoableDelete)
        library.undoableDelete.undo()
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9)
        suggester.decline(offer, in: library.context, undo: library.undoableDelete)
        XCTAssertNil(suggester.offer(without: nil))
        library.undoableDelete.undo()
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9)
    }

    /// Nothing may push the saves down under a finger.
    func testTheRowComesAndChangesOnlyWhenItMay() async throws {
        try save(9)
        let suggester = suggester, items = try library.items()
        var mayShow = false
        let pass = Task { await suggester.refresh(items, without: [], when: { mayShow }) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(suggester.offer(without: nil))
        mayShow = true
        await pass.value
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9)

        mayShow = false
        try save(1, age: -1)
        let more = try library.items()
        let next = Task { await suggester.refresh(more, without: [], when: { mayShow }) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9, "as it was")
        // Home was left: it gives up.
        next.cancel()
        await next.value
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9)
    }

    /// The row doesn't leave the list under a finger: it says what was made until it may change.
    func testTheRowSaysWhatWasMadeUntilItMayChange() async throws {
        try save(9)
        let suggester = suggester, found = try await refreshed(suggester)
        let offer = try XCTUnwrap(found)
        suggester.accept(offer, leaving: [], into: nil, in: library.context, undo: library.undoableDelete)
        XCTAssertEqual(suggester.made?.id, try collections().first?.id)
        XCTAssertEqual(suggester.made?.isNew, true)
        library.undoableDelete.undo()
        XCTAssertNil(suggester.made)

        suggester.accept(offer, leaving: [], into: nil, in: library.context, undo: library.undoableDelete)
        let items = try library.items()
        var mayShow = false
        let pass = Task { await suggester.refresh(items, without: [], when: { mayShow }) }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(suggester.made, "as it was")
        mayShow = true
        await pass.value
        XCTAssertNil(suggester.made, "nothing more to ask, and Home is left in peace")
    }

    func testStillAtTheTop() {
        let movement = Movement(), now = Date.now
        XCTAssertTrue(movement.isStillAtTop(since: now.addingTimeInterval(-5), now: now))
        XCTAssertFalse(movement.isStillAtTop(since: now, now: now), "just shown")
        movement.last = now.addingTimeInterval(-0.2)
        XCTAssertFalse(movement.isStillAtTop(since: now.addingTimeInterval(-5), now: now), "just scrolled")
        movement.last = now.addingTimeInterval(-5)
        movement.isAtTop = false
        XCTAssertFalse(movement.isStillAtTop(since: now.addingTimeInterval(-5), now: now))
    }

    /// Taking them out one at a time takes four times as long for each, with four times as many.
    func testUndoOfALargeSuggestionIsQuick() throws {
        func time(_ count: Int, existing: Bool) throws -> TimeInterval {
            let library = try TestLibrary()
            let items = (0..<count).map { number in
                let item = Item(title: "Save \(number)", status: .parsed)
                library.context.insert(item)
                return item
            }
            let collection = existing ? ItemCollection(name: "Nails") : nil
            var own: Item?
            if let collection {
                library.context.insert(collection)
                own = Item(title: "Already there", status: .parsed)
                library.context.insert(own!)
                own!.file(in: collection)
            }
            try library.context.save()
            let offer = InterestSuggester.Offer(interest: try XCTUnwrap(Interest.all.first { $0.id == "nails" }), saves: items)
            suggester.accept(offer, leaving: [], into: collection, in: library.context, undo: library.undoableDelete)
            try library.context.save()
            let start = Date()
            library.undoableDelete.undo()
            try library.context.save()
            let time = Date().timeIntervalSince(start)
            let after = try library.items()
            XCTAssertTrue(after.filter { $0.id != own?.id }.allSatisfy { $0.handFiled.isEmpty && ($0.collections ?? []).isEmpty })
            let collections = try library.context.fetch(FetchDescriptor<ItemCollection>())
            XCTAssertEqual(collections.flatMap { $0.items ?? [] }.map(\.id), own.map { [$0.id] } ?? [])
            print("SPEED undo of a suggestion of \(count), into one there already: \(existing): \(time) s")
            return time
        }
        for existing in [false, true] {
            let few = try time(750, existing: existing), many = try time(3000, existing: existing)
            XCTAssertLessThan(many, few * 9)
        }
    }

    func testNoIsKeptAfterARestartAndCanBeUndone() async throws {
        try save(9)
        let first = suggester, found = try await refreshed(first)
        first.decline(try XCTUnwrap(found), in: library.context, undo: library.undoableDelete)
        XCTAssertNil(first.offer(without: nil))
        var after = try await refreshed(suggester)
        XCTAssertNil(after, "a new one, as after a restart")
        XCTAssertEqual(library.undoableDelete.text, "Won’t ask about Nails again")
        library.undoableDelete.undo()
        after = try await refreshed(suggester)
        XCTAssertEqual(after?.interest.id, "nails")
    }

    /// Adding to a collection others are in would send them the saves.
    func testAnInterestCanBeSkippedByName() async throws {
        try save(9)
        try save(6, "#balayage")
        let offer = try await refreshed(suggester, without: ["NAILS"])
        XCTAssertEqual(offer?.interest.id, "hair")
    }

    func testAPendingSaveIsNotCounted() async throws {
        try save(5)
        try save(3, status: .pending)
        let offer = try await refreshed(suggester)
        XCTAssertNil(offer)
    }

    /// The main thread is never held long enough to be seen.
    func testThreeThousandSavesDoNotHoldUpHome() async throws {
        try save(2_000, "a long caption about nothing in particular, with #fyp and some more words to read through", age: 2_000)
        try save(1_000, "gel manicure #nails")
        let items = try library.items().sorted { $0.createdAt > $1.createdAt }
        let clock = ContinuousClock()
        var longest = Duration.zero, isDone = false
        let ticker = Task { @MainActor in
            var last = clock.now
            while !isDone {
                try? await Task.sleep(for: .milliseconds(1))
                longest = max(longest, clock.now - last)
                last = clock.now
            }
        }
        await Task.yield()
        let start = clock.now, suggester = suggester
        await suggester.refresh(items, without: [])
        let taken = clock.now - start
        isDone = true
        await ticker.value
        print("INTEREST 3,000 saves: \(taken), longest wait for the main thread \(longest)")
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 1_000)
        // Many times what it takes, for a busy Mac.
        XCTAssertLessThan(longest, .seconds(1))
    }

    private let longCaption = String(repeating: "a long caption about nothing in particular, with #fyp and some more words to read through. ", count: 30)

    private func cpuTime() -> Duration { .nanoseconds(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) }

    /// As when Home is left.
    func testCancellingStopsTheWorkItself() async throws {
        try save(1_000, longCaption)
        let items = try library.items(), suggester = suggester
        let pass = Task { await suggester.refresh(items, without: []) }
        try await Task.sleep(for: .milliseconds(500))
        let clock = ContinuousClock(), cancelled = clock.now
        pass.cancel()
        await pass.value
        // The pass had seconds left.
        XCTAssertLessThan(clock.now - cancelled, .seconds(1))
        let before = cpuTime()
        try await Task.sleep(for: .seconds(1))
        XCTAssertLessThan(cpuTime() - before, .milliseconds(300))
        XCTAssertNil(suggester.offer(without: nil))
    }

    func testANewPassTakesTheOldOnesPlace() async throws {
        try save(1_000, longCaption)
        try save(9, age: -1)
        let items = try library.items().sorted { $0.createdAt > $1.createdAt }, suggester = suggester
        let clock = ContinuousClock()
        var firstEnded: ContinuousClock.Instant?
        let first = Task {
            await suggester.refresh(items, without: [])
            firstEnded = clock.now
        }
        try await Task.sleep(for: .milliseconds(500))
        let restarted = clock.now
        await suggester.refresh(items, without: [])
        let secondEnded = clock.now
        await first.value
        let stopped = try XCTUnwrap(firstEnded)
        XCTAssertLessThan(stopped - restarted, .seconds(1), "it was stopped")
        XCTAssertLessThan(stopped, secondEnded)
        XCTAssertEqual(suggester.offer(without: nil)?.saves.count, 9)
    }

    func testOnlyTheNewestThousandInNoCollectionAreLookedAt() async throws {
        try save(9, age: 2_000)
        let newer = try save(1_000, "nothing in particular")
        var offer = try await refreshed(suggester)
        XCTAssertNil(offer)

        // Filed ones take none of those places.
        let trip = ItemCollection(name: "Trip")
        library.context.insert(trip)
        for item in newer { item.file(in: trip) }
        try library.context.save()
        offer = try await refreshed(suggester)
        XCTAssertEqual(offer?.saves.count, 9)
    }
}
