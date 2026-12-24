import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Ticking saves off in a collection, and changing your mind about a collection.
@MainActor
final class CollectionTicksTests: XCTestCase {
    private var library: TestLibrary!
    private var context: ModelContext { library.context }

    override func setUp() async throws { library = try TestLibrary() }

    override func tearDown() async throws {
        library.undoableDelete.commit(in: context)
        AppConfig.remindersDue = []
    }

    private func collection(_ name: String, _ word: DoneWord, _ items: [Item]) -> ItemCollection {
        let collection = ItemCollection(name: name, style: CollectionStyle(.haveWant, word))
        context.insert(collection)
        for item in items { item.file(in: collection) }
        return collection
    }

    private func item(_ title: String) -> Item {
        let item = Item(title: title, status: .parsed)
        context.insert(item)
        return item
    }

    func testHavingOneInACollectionSaysNothingAboutAnother() {
        let yuna = item("Yuna")
        let mine = collection("Mine", .have, [yuna]), sisters = collection("For my sister", .have, [yuna])
        yuna.markDone(true, in: mine)
        XCTAssertTrue(yuna.isDone(in: mine))
        XCTAssertFalse(yuna.isDone(in: sisters))
        XCTAssertFalse(yuna.isDone)
        XCTAssertTrue(yuna.candidate.isDone, "Home has no reason to bring it up")
        yuna.markDone(false, in: mine)
        XCTAssertFalse(yuna.isDone(in: mine))
        XCTAssertFalse(yuna.candidate.isDone)
    }

    func testBeingDoneWithItCountsUntilACollectionSaysOtherwise() {
        let charger = item("Charger")
        let lisbon = collection("Pack for Lisbon", .done, [charger]), seoul = collection("Pack for Seoul", .done, [charger])
        charger.markDone(true)
        XCTAssertTrue(charger.isDone(in: lisbon))
        charger.markDone(false, in: lisbon)
        XCTAssertFalse(charger.isDone(in: lisbon))
        XCTAssertTrue(charger.isDone(in: seoul))
        XCTAssertTrue(charger.isDone)
        charger.takeOut(of: lisbon)
        XCTAssertEqual(charger.notDoneIn, [])
    }

    func testHavingBeenThereIsTrueEverywhere() {
        let cafe = item("Café Quill")
        let weekend = collection("Weekend", .been, [cafe]), all = collection("Cafés", .been, [cafe])
        cafe.markDone(true, in: weekend)
        XCTAssertTrue(cafe.isDone)
        XCTAssertNotNil(cafe.doneAt)
        XCTAssertTrue(cafe.isDone(in: all))
        cafe.markDone(false, in: all)
        XCTAssertFalse(cafe.isDone(in: weekend))
    }

    func testTicksStayWhenTheCollectionIsShownAnotherWay() {
        let yuna = item("Yuna")
        let cards = collection("Cards", .have, [yuna])
        yuna.markDone(true, in: cards)
        cards.style = CollectionStyle(.looks, .tried)
        XCTAssertTrue(yuna.isDone(in: cards))
        yuna.markDone(false, in: cards)
        XCTAssertFalse(yuna.isDone(in: cards))
    }

    /// Shown another way, "Have it" becomes "Been there", which would be true everywhere.
    func testUntickingAfterTheSwitchSaysNothingAboutTheSaveElsewhere() {
        let mine = item("Mine"), done = item("Done"), both = item("Both")
        let list = collection("Cards", .have, [mine, done, both]), other = collection("Other", .been, [done, both])
        for item in [mine, both] { item.markDone(true, in: list) }
        for item in [done, both] { item.markDone(true) }
        for style in [CollectionStyle(.map, .been), CollectionStyle(.looks, .tried)] {
            list.style = style
            for item in [mine, done, both] {
                XCTAssertTrue(item.isDone(in: list), item.title)
                item.markDone(false, in: list)
                XCTAssertFalse(item.isDone(in: list), item.title)
                item.markDone(true, in: list)
            }
            for item in [mine, done, both] { item.markDone(false, in: list) }
            XCTAssertEqual([mine, done, both].map(\.isDone), [false, true, true])
            XCTAssertTrue(done.isDone(in: other))
            for item in [mine, done, both] { item.markDone(true, in: list) }
        }
        XCTAssertFalse(mine.isDone)
    }

    /// A packing list ticked off as such, then shown as a map: only the tick it had is its own.
    func testAPlainListShownAsAMap() {
        let cafe = item("Café Quill"), park = item("Park")
        let trip = collection("Lisbon", .done, [cafe, park])
        cafe.markDone(true, in: trip)
        cafe.markDone(true)
        trip.style = CollectionStyle(.map, .been)
        cafe.markDone(false, in: trip)
        XCTAssertFalse(cafe.isDone(in: trip))
        XCTAssertTrue(cafe.isDone)
        park.markDone(true, in: trip)
        XCTAssertTrue(park.isDone, "been there is been there")
        park.markDone(false, in: trip)
        XCTAssertFalse(park.isDone)
    }

    func testUndoingMarkAllKeepsWhatWasTickedElsewhereSince() {
        let yuna = item("Yuna"), sion = item("Sion")
        let cards = collection("Cards", .have, [yuna, sion]), gifts = collection("Gifts", .have, [yuna])
        let undo = cards.markDone([yuna, sion])
        yuna.markDone(true, in: gifts)
        sion.markDone(true)
        undo()
        XCTAssertEqual(yuna.doneIn, [gifts.id.uuidString])
        XCTAssertFalse(yuna.isDone(in: cards))
        XCTAssertTrue(sion.isDone)
        XCTAssertEqual(sion.doneIn, [])
    }

    func testUndoingMarkAllWhereItCountsEverywhere() async throws {
        let cafe = item("Café Quill"), park = item("Park")
        let list = collection("Weekend", .been, [cafe, park]), cards = collection("Cards", .have, [cafe])
        let undo = list.markDone([cafe, park])
        cafe.markDone(true, in: cards)
        // Taken back and done again by hand.
        park.markDone(false)
        try await Task.sleep(for: .milliseconds(5))
        park.markDone(true)
        undo()
        XCTAssertFalse(cafe.isDone)
        XCTAssertNil(cafe.doneAt)
        XCTAssertTrue(cafe.isDone(in: cards))
        XCTAssertTrue(park.isDone)
        XCTAssertNotNil(park.doneAt)
    }

    func testMarkingAllCanBeUndone() {
        let yuna = item("Yuna"), sion = item("Sion")
        let cards = collection("Cards", .have, [yuna, sion])
        sion.markDone(true, in: cards)
        let takeBack = cards.markDone([yuna])
        library.undoableDelete.offer("Marked 1 as Have it", in: context) { takeBack() }
        XCTAssertEqual(library.undoableDelete.text, "Marked 1 as Have it")
        library.undoableDelete.undo()
        XCTAssertNil(library.undoableDelete.text)
        XCTAssertFalse(yuna.isDone(in: cards))
        XCTAssertTrue(sion.isDone(in: cards))
    }

    func testDeletingACollectionCanBeUndone() throws {
        let look = item("Chrome")
        let nails = collection("Nails", .have, [look])
        look.markDone(true, in: nails)
        let remindAt = Date.now.addingTimeInterval(4 * 86_400)
        nails.setDate(Calendar.current.date(byAdding: .day, value: 5, to: .now), remindAt: remindAt)
        CollectionAlerts.refresh(in: context)
        XCTAssertEqual(AppConfig.remindersDue.count, 1)

        library.undoableDelete.delete(nails, in: context)
        XCTAssertEqual(library.undoableDelete.pendingCollection?.id, nails.id)
        XCTAssertEqual(AppConfig.remindersDue, [], "nothing comes for it in the meantime")
        library.undoableDelete.undo()
        XCTAssertNil(library.undoableDelete.pendingCollection)
        XCTAssertEqual(AppConfig.remindersDue.count, 1)
        XCTAssertTrue(look.isDone(in: nails))

        library.undoableDelete.delete(nails, in: context)
        library.undoableDelete.commit(in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ItemCollection>()), 0)
        XCTAssertEqual(AppConfig.remindersDue, [])
        XCTAssertEqual(try library.onlyItem().title, "Chrome")
        XCTAssertEqual(look.doneIn, [])
    }

    /// Only one thing at a time waits, so the first is deleted when the second is.
    func testDeletingASaveAfterACollection() throws {
        let look = item("Chrome")
        let nails = collection("Nails", .tried, [look])
        library.undoableDelete.delete(nails, in: context)
        library.undoableDelete.delete(look, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ItemCollection>()), 0)
        XCTAssertEqual(UndoableDelete.pendingID, look.id)
        XCTAssertNil(UndoableDelete.pendingCollectionID)
        library.undoableDelete.undo()
        XCTAssertEqual(try library.onlyItem().id, look.id)
    }

    func testWantListLeavesNotesOut() {
        let yuna = item("Yuna")
        yuna.note = "Want, max $20"
        let sion = item("Sion")
        let cards = collection("Cards", .have, [yuna, sion])
        sion.markDone(true, in: cards)
        let list = WantList(cards, saves: cards.saves())
        XCTAssertEqual(list.wants.map(\.name), ["Yuna"])
        XCTAssertEqual(list.text, "Cards, still looking for:\n• Yuna")
    }
}
