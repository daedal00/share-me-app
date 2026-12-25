import SwiftData
import XCTest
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
}
