import CoreData
import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// The models as they were in development builds, before the library had a version.
enum BeforeV1 {
    @Model
    final class Item {
        @Attribute(.unique) var id: UUID
        var createdAt: Date
        var categoryRaw: String
        var platformRaw: String
        var title: String
        var summary: String?
        var imageURLString: String?
        var sourceURLString: String?
        var author: String?
        var rawText: String
        var note: String?
        var isFavorite: Bool
        var isDone: Bool
        var statusRaw: String
        var detailsData: Data?
        var checkedIngredients: [Int]
        var servingsScale: Double = 1.0
        var collections: [ItemCollection]? = []
        var lastOpenedAt: Date?
        var openedBefore: Date?
        var plannedFor: Date?
        var restingUntil: Date?
        var titleIsEdited: Bool = false
        var recipeIsEdited: Bool = false

        init(title: String) {
            id = UUID()
            createdAt = .now
            categoryRaw = "recipe"
            platformRaw = "web"
            self.title = title
            rawText = ""
            isFavorite = true
            isDone = false
            statusRaw = "parsed"
            checkedIngredients = [1]
        }
    }

    @Model
    final class GroceryEntry {
        @Attribute(.unique) var id: UUID
        var text: String
        var recipeID: UUID?
        var recipeTitle: String?
        var isChecked: Bool
        var createdAt: Date

        init(text: String) {
            id = UUID()
            self.text = text
            isChecked = false
            createdAt = .now
        }
    }

    @Model
    final class ItemCollection {
        var id: UUID = UUID()
        var name: String = ""
        var createdAt: Date = Date.now
        @Relationship(inverse: \Item.collections) var items: [Item]? = []

        init(name: String) {
            self.name = name
        }
    }
}

@MainActor
final class LibraryStoreTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var url: URL { folder.appendingPathComponent("default.store") }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testVersion1LibraryOpensWithEverythingInIt() throws {
        try makeVersion1()
        let container = try LibraryStore.open(at: url)
        let item = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<ShareMe.Item>()).first)
        XCTAssertEqual(item.title, "Lemon Bars")
        XCTAssertEqual(item.details.recipe?.ingredients, ["2 lemons"])
        XCTAssertEqual(item.collections?.map(\.name), ["Picnic"])
        XCTAssertNotNil(item.firstSavedAt)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<ShareMe.GroceryEntry>()), 1)
    }

    private func makeVersion1() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let item = ShareMe.Item(category: .recipe, title: "Lemon Bars")
        item.details.recipe = RecipeDetails(ingredients: ["2 lemons"])
        let collection = ShareMe.ItemCollection(name: "Picnic")
        container.mainContext.insert(item)
        container.mainContext.insert(collection)
        item.collections = [collection]
        container.mainContext.insert(ShareMe.GroceryEntry(text: "2 lemons", recipe: item))
        try container.mainContext.save()
    }

    /// The version before kept no hold: a picture with words read in it was held until it was opened.
    func testAPictureNeverOpenedBeforeTheUpdateIsStillHeld() throws {
        let opened = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try makeStoreFromMain([
            "never opened": [:],
            "opened": ["lastOpenedAt": opened],
            "no words from it": ["originRaw": nil],
            "a page's picture": ["imageURLString": "https://example.com/preview.jpg"],
        ])
        func saves(_ container: ModelContainer) throws -> [String: ShareMe.Item] {
            Dictionary(uniqueKeysWithValues: try container.mainContext.fetch(FetchDescriptor<ShareMe.Item>()).map { ($0.title, $0) })
        }
        do {
            let container = try LibraryStore.open(at: url)
            let library = try saves(container)
            XCTAssertEqual(library.filter { $0.value.isHeld }.keys.sorted(), ["never opened"])
            XCTAssertEqual(library["never opened"]?.takesShares, false)
            // Opening it ends the hold, as `readImported` does.
            let save = try XCTUnwrap(library["never opened"])
            (save.lastOpenedAt, save.isHeld) = (opened, false)
            try container.mainContext.save()
        }
        let container = try LibraryStore.open(at: url)
        XCTAssertEqual(try saves(container)["never opened"]?.isHeld, false)
    }

    /// A library as the version before wrote it: these models without the fields added since. Each save is a picture of
    /// one's own with words read in it, apart from what's given for it.
    private func makeStoreFromMain(_ saves: [String: [String: Any?]]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A copy, since the one given out can't be changed.
        let current = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: LibrarySchemaV1.models))
        let model = try XCTUnwrap(current.copy() as? NSManagedObjectModel)
        let entity = try XCTUnwrap(model.entitiesByName["Item"])
        entity.properties.removeAll { ["isHeld", "isUnseen"].contains($0.name) }
        model.versionIdentifiers = ["1.0.0"]
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
                                                       options: [NSPersistentHistoryTrackingKey: true])
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        for (title, changes) in saves {
            let save = NSManagedObject(entity: entity, insertInto: context)
            let values: [String: Any?] = ["id": UUID(), "title": title, "imageURLString": ShareMe.Item.ownPicture,
                                          "originRaw": "picture", "rawText": "words", "statusRaw": "parsed"]
            for (key, value) in values.merging(changes, uniquingKeysWith: { $1 }) { save.setValue(value, forKey: key) }
        }
        try context.save()
        try coordinator.remove(store)
    }

    func testDevelopmentLibraryOpensAndCanBeMoved() throws {
        let old = folder.appendingPathComponent("group/default.store")
        try makeDevelopmentLibrary(at: old)
        try LibraryStore.copy(old, to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "the original stays")
        let container = try LibraryStore.open(at: url)
        let item = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<ShareMe.Item>()).first)
        XCTAssertEqual(item.title, "Lemon Bars")
        XCTAssertTrue(item.isFavorite)
        XCTAssertEqual(item.checkedIngredients, [1])
        XCTAssertEqual(item.collections?.map(\.name), ["Picnic"])
        XCTAssertNil(item.firstSavedAt)
        XCTAssertFalse(item.categoryIsChosen)
        XCTAssertEqual([item.doneIn, item.notDoneIn], [[], []])
        // Collections had only a name then.
        let collection = try XCTUnwrap(item.collections?.first)
        XCTAssertEqual(collection.style, CollectionStyle(.list, .done))
        XCTAssertNil(collection.viewRaw)
        XCTAssertNil(collection.date)
        XCTAssertNil(collection.remindAt)
        XCTAssertFalse(collection.dateHasTime)
        XCTAssertNil(collection.companion)
        XCTAssertEqual(collection.stopOrder, [])
        collection.style = CollectionStyle(.looks, .tried)
        collection.setDate(.now, hasTime: true)
        try container.mainContext.save()
    }

    func testCollectionsKeepHowTheyAreShown() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = Date(timeIntervalSinceReferenceDate: 800_000_040) // on the minute, which is as exact as it's kept
        do {
            let container = try LibraryStore.open(at: url)
            let collection = ShareMe.ItemCollection(name: "Nails", style: CollectionStyle(.looks, .tried))
            collection.setDate(date, hasTime: true, remindAt: date.addingTimeInterval(-3_600))
            collection.companion = "Dani"
            collection.stopOrder = ["b", "a"]
            container.mainContext.insert(collection)
            try container.mainContext.save()
        }
        let container = try LibraryStore.open(at: url)
        let collection = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<ShareMe.ItemCollection>()).first)
        XCTAssertEqual(collection.style, CollectionStyle(.looks, .tried))
        XCTAssertEqual(collection.date, date)
        XCTAssertTrue(collection.dateHasTime)
        XCTAssertEqual(collection.remindAt, date.addingTimeInterval(-3_600))
        XCTAssertEqual(collection.companion, "Dani")
        XCTAssertEqual(collection.stopOrder, ["b", "a"])
        collection.setDate(date)
        XCTAssertEqual(collection.date, Calendar.current.startOfDay(for: date))
        XCTAssertFalse(collection.dateHasTime)
        XCTAssertNil(collection.remindAt, "it was for the other date")
        XCTAssertEqual(collection.dateRaw, WrittenDate(date, hasTime: false).text, "a day, and not a moment")
    }

    private func makeDevelopmentLibrary(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = Schema([BeforeV1.Item.self, BeforeV1.GroceryEntry.self, BeforeV1.ItemCollection.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let item = BeforeV1.Item(title: "Lemon Bars")
        let collection = BeforeV1.ItemCollection(name: "Picnic")
        container.mainContext.insert(item)
        container.mainContext.insert(collection)
        item.collections = [collection]
        try container.mainContext.save()
    }

    func testExistingLibraryIsNeverReplacedByACopy() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent("old.store")
        try Data("old".utf8).write(to: old)
        try Data("new".utf8).write(to: url)
        try LibraryStore.copy(old, to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data("new".utf8))
    }

    func testDamagedLibraryIsReportedAndLeftAlone() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let damaged = Data(repeating: 0x41, count: 8192)
        try damaged.write(to: url)
        XCTAssertThrowsError(try LibraryStore.open(at: url))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }

    /// What iCloud sync would require. Checked now because it can't be fixed once people have libraries.
    func testModelsAreReadyForICloud() {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        XCTAssertEqual(schema.entities.count, 3)
        for entity in schema.entities {
            for attribute in entity.attributes {
                XCTAssertFalse(attribute.isUnique, "\(entity.name).\(attribute.name) is unique")
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name) needs a default")
            }
            for relationship in entity.relationships {
                XCTAssertTrue(relationship.isOptional, "\(entity.name).\(relationship.name) must be optional")
                let other = schema.entities.first { $0.name == relationship.destination }
                XCTAssertTrue(relationship.inverseName != nil || other?.relationships.contains { $0.inverseName == relationship.name } == true,
                              "\(entity.name).\(relationship.name) needs an inverse")
            }
        }
    }

    /// If this fails after the first release, don't change the list: add a version 2, with version 1 frozen beside it.
    func testVersion1HasNotChanged() {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        func fields(_ name: String) -> [String] {
            guard let entity = schema.entities.first(where: { $0.name == name }) else { return [] }
            return (entity.attributes.map(\.name) + entity.relationships.map(\.name)).sorted()
        }
        XCTAssertEqual(fields("Item"), [
            "author", "categoryIsChosen", "categoryRaw", "checkedIngredients", "collections", "createdAt", "detailsData", "doneAt", "doneIn",
            "firstSavedAt", "handFiled", "id", "imageURLString", "importID", "isDone", "isFavorite", "isHeld", "isUnseen", "lastOpenedAt", "notDoneIn", "note", "openedBefore", "originRaw", "pageTitle", "plannedFor",
            "platformRaw", "rawText", "readAt", "readFailedAt", "readFailures", "recipeIsEdited", "reelID", "restingUntil", "servingsScale",
            "sourceURLString", "statusRaw", "summary", "title", "titleIsEdited", "wordsAreAdded",
        ])
        XCTAssertEqual(fields("GroceryEntry"), ["createdAt", "id", "isChecked", "recipeID", "recipeTitle", "text"])
        XCTAssertEqual(fields("ItemCollection"), [
            "companion", "createdAt", "dateRaw", "doneWordRaw", "id", "items", "keepsOwnTicks", "name", "remindAt", "restingUntil", "stopOrder", "viewRaw",
        ])
    }
}
