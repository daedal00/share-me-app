import Foundation
import SwiftData
import ShareMeKit

/// The library as first released. Version 2 needs a frozen copy of these models in here first.
///
/// From then on, only add fields that are optional or have a default. Renaming or removing one takes a stage in
/// `LibraryMigrationPlan` and a test. No field may be unique, and every relationship is optional with an inverse,
/// which is what iCloud sync would require.
enum LibrarySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Item.self, GroceryEntry.self, ItemCollection.self] }
}

enum LibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LibrarySchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

/// Opens the library's file. Never deletes or replaces it: if it can't be opened, the caller has to say so.
enum LibraryStore {
    static func open() throws -> ModelContainer {
        if AppConfig.isUITesting { return try openInMemory() }
        let url = URL.applicationSupportDirectory.appendingPathComponent("default.store")
        // Development builds before version 1 kept it in the app group.
        if let group = AppConfig.appGroupIdentifier,
           let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            try copy(container.appendingPathComponent("Library/Application Support/default.store"), to: url)
        }
        return try open(at: url)
    }

    static func open(at url: URL) throws -> ModelContainer {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
        } catch where LibraryMigrationPlan.stages.isEmpty {
            // A plan refuses libraries from before version 1, which have no version. Without one, new fields are just added.
            container = try ModelContainer(for: schema, configurations: [configuration])
        }
        keepEarlierHolds(in: container)
        return container
    }

    /// Versions before `Item.isHeld` held a picture with words read in it until it was opened, without storing that.
    /// If this can't be stored, it's done at the next launch.
    private static func keepEarlierHolds(in container: ModelContainer) {
        let context = ModelContext(container)
        let own = Item.ownPicture, picture = WordsOrigin.picture.rawValue
        let unopened = FetchDescriptor<Item>(predicate: #Predicate {
            $0.imageURLString == own && $0.originRaw == picture && $0.lastOpenedAt == nil && !$0.isHeld
        })
        guard let items = try? context.fetch(unopened), !items.isEmpty else { return }
        for item in items { item.isHeld = true }
        try? context.save()
    }

    static func openInMemory() throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Copies a library that's in an older place, unless there's one in the new place already. The old one stays.
    static func copy(_ old: URL, to new: URL) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return }
        try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The library itself goes last and in one step, so an interrupted copy starts over next time.
        for suffix in ["-wal", ""] where files.fileExists(atPath: old.path + suffix) {
            let target = URL(fileURLWithPath: new.path + suffix), partial = URL(fileURLWithPath: new.path + suffix + ".copy")
            for leftover in [partial, target] where files.fileExists(atPath: leftover.path) { try files.removeItem(at: leftover) }
            try files.copyItem(at: URL(fileURLWithPath: old.path + suffix), to: partial)
            try files.moveItem(at: partial, to: target)
        }
    }
}
