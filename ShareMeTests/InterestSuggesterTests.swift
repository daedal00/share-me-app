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
