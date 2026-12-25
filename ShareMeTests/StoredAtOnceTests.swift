import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// A star, a plan or a tick is on disk as soon as it's made, not when iOS gets round to it.
@MainActor
final class StoredAtOnceTests: XCTestCase {
    private var library: TestLibrary!

    override func setUp() async throws { library = try TestLibrary() }

    private func saved() throws -> Item {
        let item = Item(category: .recipe, title: "Banana bread")
        library.context.insert(item)
        try library.context.save()
        return item
    }

    /// What another launch would find.
    private func stored<T: PersistentModel>(_: T.Type = T.self) throws -> [T] {
        try ModelContext(library.container).fetch(FetchDescriptor<T>())
    }

    func testAStar() throws {
        let item = try saved()
        item.toggleFavorite()
        XCTAssertEqual(try stored(Item.self).map(\.isFavorite), [true])
        item.toggleFavorite()
        XCTAssertEqual(try stored(Item.self).map(\.isFavorite), [false])
    }

    func testAPlanAndNotNow() async throws {
        let item = try saved()
        let tomorrow = Date.now.addingTimeInterval(86_400)
        _ = await Reminders.plan(item, for: tomorrow)
        XCTAssertNotNil(try stored(Item.self).first?.plannedFor)
        item.rest()
        XCTAssertNil(try stored(Item.self).first?.plannedFor)
        XCTAssertNotNil(try stored(Item.self).first?.restingUntil)
    }

    func testTicksOnARecipeAndTheGroceryList() throws {
        let item = try saved()
        item.toggleIngredient(1)
        XCTAssertEqual(try stored(Item.self).map(\.checkedIngredients), [[1]])

        GroceryEntry.add(["3 bananas", "2 eggs"], for: item, in: library.context)
        XCTAssertEqual(try stored(GroceryEntry.self).count, 2)
        let entries = try library.context.fetch(FetchDescriptor<GroceryEntry>())
        GroceryEntry.check(entries, true)
        XCTAssertEqual(try stored(GroceryEntry.self).map(\.isChecked), [true, true])
        GroceryEntry.remove(entries, in: library.context)
        XCTAssertEqual(try stored(GroceryEntry.self).count, 0)
    }

    func testMadeIt() throws {
        let item = try saved()
        item.markDone(true)
        XCTAssertEqual(try stored(Item.self).map(\.isDone), [true])
        item.markDone(false)
        XCTAssertEqual(try stored(Item.self).map(\.isDone), [false])
    }

    func testTicksInACollectionOneAndAll() throws {
        let item = try saved(), collection = ItemCollection(name: "Bakes")
        library.context.insert(collection)
        item.file(in: collection)
        try library.context.save()
        // Ticks in a list are its own, so they're asked about there.
        func ticked() throws -> [Bool] { try stored(Item.self).map { $0.isDone(in: collection) } }
        item.markDone(true, in: collection)
        XCTAssertEqual(try ticked(), [true])
        item.markDone(false, in: collection)
        XCTAssertEqual(try ticked(), [false])

        let takeBack = collection.markDone([item])
        XCTAssertEqual(try ticked(), [true])
        takeBack()
        XCTAssertEqual(try ticked(), [false])
    }

    private func storedNames() throws -> [[String]] {
        try stored(Item.self).map { ($0.collections ?? []).map(\.name) }
    }

    func testChoosingACollectionByHand() throws {
        let item = try saved(), collection = ItemCollection(name: "Bakes")
        // As the list of collections makes a new one.
        library.context.insert(collection)
        item.choose(collection, isIn: true)
        XCTAssertEqual(try storedNames(), [["Bakes"]])
        item.choose(collection, isIn: false)
        XCTAssertEqual(try storedNames(), [[]])
        collection.add([item])
        XCTAssertEqual(try storedNames(), [["Bakes"]])
    }

    func testYesToASuggestionAndItsUndo() async throws {
        let suite = "stored-at-once-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        for _ in 0..<InterestSuggestion.minimum {
            library.context.insert(Item(title: "gel manicure #nails", status: .parsed))
        }
        try library.context.save()
        let suggester = InterestSuggester(defaults: defaults)
        await suggester.refresh(try library.items(), without: [])
        let offer = try XCTUnwrap(suggester.offer(without: nil))

        suggester.accept(offer, leaving: [], into: nil, in: library.context, undo: library.undoableDelete)
        XCTAssertEqual(try storedNames(), Array(repeating: ["Nails"], count: InterestSuggestion.minimum))
        library.undoableDelete.undo()
        XCTAssertEqual(try storedNames(), Array(repeating: [], count: InterestSuggestion.minimum))
        XCTAssertEqual(try stored(ItemCollection.self).count, 0)
    }
}
