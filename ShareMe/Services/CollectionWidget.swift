import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import WidgetKit
import ShareMeKit

/// Keeps the Home Screen widget's copies (`WidgetShelf`) in step with the library. There are none until the person
/// chooses a collection, and `update` takes away whatever may no longer be shown.
@MainActor
@Observable
final class CollectionWidget {
    private(set) var chosen: UUID? {
        didSet { defaults.set(chosen?.uuidString, forKey: Self.key) }
    }
    /// Nil without an App Group: then there's nothing a widget could read.
    private let folder: URL?
    private let undoableDelete: UndoableDelete
    private let defaults: UserDefaults
    private let words: (UUID) -> PictureWords?
    private let picture: (UUID) -> Data?
    private let prepare: ([(id: UUID, url: URL?)]) async -> Void
    private let reload: () -> Void
    /// Pictures already asked to be fetched and read, so one that can't be isn't asked for again and again.
    @ObservationIgnored private var asked: Set<UUID> = []
    @ObservationIgnored private var watched: ModelContext?

    private static let key = "widgetCollection", pixels = 300

    var isAvailable: Bool { folder != nil }

    /// The one the app uses. Tests of the app keep their copies to themselves.
    static func forApp(_ undoableDelete: UndoableDelete) -> CollectionWidget {
        let group = AppConfig.isUITesting ? FileManager.default.temporaryDirectory
            : AppConfig.appGroupIdentifier.flatMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))
        return CollectionWidget(folder: group.map(WidgetShelf.folder), undoableDelete: undoableDelete, defaults: AppConfig.perInstall,
                                words: { ImageStore.shared.words(for: [$0])[$0] }, picture: { ImageStore.shared.data(for: $0) },
                                prepare: { missing in
                                    for (id, url) in missing {
                                        _ = await ImageStore.shared.picture(for: id, from: url)
                                        await ImageStore.shared.readWords(of: id)
                                    }
                                },
                                reload: { WidgetCenter.shared.reloadTimelines(ofKind: WidgetShelf.kind) })
    }

    /// - Parameters:
    ///   - words: what has been read in an item's picture. Nil if it hasn't been looked at, or can't be now.
    ///   - picture: the stored picture.
    ///   - prepare: stores and reads pictures that aren't yet.
    init(folder: URL?, undoableDelete: UndoableDelete, defaults: UserDefaults,
         words: @escaping (UUID) -> PictureWords?, picture: @escaping (UUID) -> Data?,
         prepare: @escaping ([(id: UUID, url: URL?)]) async -> Void = { _ in }, reload: @escaping () -> Void = {}) {
        self.folder = folder
        self.undoableDelete = undoableDelete
        self.defaults = defaults
        self.words = words
        self.picture = picture
        self.prepare = prepare
        self.reload = reload
        chosen = defaults.string(forKey: Self.key).flatMap(UUID.init(uuidString:))
    }

    /// Nil turns it off.
    func choose(_ collection: ItemCollection?, in context: ModelContext) {
        chosen = collection?.id
        asked = []
        update(in: context)
    }

    /// The same as `update`, again after every change to what it was worked out from.
    func watch(_ context: ModelContext) {
        guard watched !== context else { return }
        watched = context
        follow(context)
    }

    private func follow(_ context: ModelContext) {
        withObservationTracking { update(in: context) } onChange: { [weak self] in
            Task { @MainActor in self?.follow(context) }
        }
    }

    /// Writes now what the widget may show.
    func update(in context: ModelContext) {
        guard let folder else { return }
        guard let chosen else { return clear(folder) }
        guard let all = try? context.fetch(FetchDescriptor<ItemCollection>()) else { return }
        guard let collection = all.first(where: { $0.id == chosen && !$0.isDeleted }) else {
            self.chosen = nil
            return clear(folder)
        }
        // Kept chosen: it's back with an Undo, or when collections are.
        guard Features.isOn(.collections), Features.isOn(.interests), undoableDelete.pendingCollection?.id != chosen else { return clear(folder) }
        write(collection, to: folder)
    }

    private func write(_ collection: ItemCollection, to folder: URL) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let before = Set((try? files.contentsOfDirectory(atPath: folder.path)) ?? [])
        var names: [String] = [], missing: [(id: UUID, url: URL?)] = []
        var changed = false
        for item in collection.saves(without: undoableDelete.pending?.id) where item.imageURLString != nil {
            guard names.count < 4 else { break }
            let read = words(item.id)
            let said = [item.title, item.rawText, item.summary ?? "", item.note ?? "", read?.text ?? ""] + (item.collections ?? []).map(\.name)
            guard !SearchIndex.isAboutPrivateSubject(said, category: item.category) else { continue }
            let data = picture(item.id)
            // Named after the size of the picture it's from, so a new picture gets a new copy. While the phone is locked
            // neither can be read, and a copy that's there was looked at when it was made.
            let name = data.map { "\(item.id.uuidString)-\($0.count).jpg" } ?? before.first { $0.hasPrefix(item.id.uuidString) }
            if let name, before.contains(name) {
                names.append(name)
            } else if read != nil, let name, let data, copy(data, to: folder.appendingPathComponent(name)) {
                names.append(name)
                changed = true
            } else if asked.insert(item.id).inserted {
                // Not before it's known what's in it.
                missing.append((item.id, item.imageURL))
            }
        }
        for stale in before.subtracting(names + [WidgetShelf.fileName]) {
            try? files.removeItem(at: folder.appendingPathComponent(stale))
            changed = true
        }
        let shelf = WidgetShelf(id: collection.id, name: collection.name, pictures: names)
        let file = folder.appendingPathComponent(WidgetShelf.fileName)
        if (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(WidgetShelf.self, from: $0) }) != shelf {
            // An old name mustn't stay if the new one can't be written.
            if (try? JSONEncoder().encode(shelf).write(to: file, options: [.atomic, .completeFileProtection])) == nil { try? files.removeItem(at: file) }
            changed = true
        }
        if changed { reload() }
        guard !missing.isEmpty, let context = collection.modelContext else { return }
        Task {
            await prepare(missing)
            update(in: context)
        }
    }

    private func copy(_ data: Data, to file: URL) -> Bool {
        let small = NSMutableData()
        guard let image = PictureLoader.thumbnail(of: data, maximumPixels: Self.pixels),
              let destination = CGImageDestinationCreateWithData(small as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) && (try? (small as Data).write(to: file, options: [.atomic, .completeFileProtection])) != nil
    }

    private func clear(_ folder: URL) {
        guard FileManager.default.fileExists(atPath: folder.path), (try? FileManager.default.removeItem(at: folder)) != nil else { return }
        reload()
    }
}
