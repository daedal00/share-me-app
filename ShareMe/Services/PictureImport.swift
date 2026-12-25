import SwiftData
import SwiftUI
import UIKit
import ShareMeKit

/// Adds pictures, to a collection or just to the library, one after the other, each as a save of its own. It belongs to the app and not to a page,
/// so leaving the page doesn't stop it, and coming back shows how far it is. Pictures the app was closed on are counted, to
/// say so the next time.
@MainActor
@Observable
final class PictureImport {
    struct Status: Equatable {
        var total = 0
        var outcome = AddedPictures()
        /// The saves these became, and those of them whose words haven't been read yet.
        var added: [UUID] = []
        var unreadYet: Set<UUID> = []

        var isRunning: Bool { outcome.count < total }
        var progress: String { "Adding \(min(outcome.count + 1, total)) of \(total)…" }
    }

    private enum Result {
        case added(Item, Data), repeated, unopened, unstored

        var isFailure: Bool {
            switch self {
            case .added, .repeated: return false
            case .unopened, .unstored: return true
            }
        }
    }

    /// Stands for pictures that go to no collection.
    private static let noCollection = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// How many pictures the app was closed on, by collection. Kept until the person has seen it.
    private(set) var interrupted: [UUID: Int]
    private var statuses: [UUID: Status] = [:]
    @ObservationIgnored private var last: Task<Void, Never>?
    /// Added pictures whose reading gave up, to be tried again.
    @ObservationIgnored private var unread: [(item: Item, picture: Data)] = []
    @ObservationIgnored private let read: (Data) async -> String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let lock: PhoneLock
    private static let key = "unfinishedPictures"

    init(defaults: UserDefaults = AppConfig.perInstall, lock: PhoneLock = PhoneLock(),
         read: @escaping (Data) async -> String? = { await ScreenshotReader.reading(in: $0) }) {
        self.read = read
        self.defaults = defaults
        self.lock = lock
        let left = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        interrupted = Dictionary(uniqueKeysWithValues: left.compactMap { id, count in UUID(uuidString: id).map { ($0, count) } })
    }

    /// Nil for the ones added to no collection.
    func status(of collection: ItemCollection?) -> Status? { statuses[collection?.id ?? Self.noCollection] }

    /// Returns when these are done. A second batch waits for the first.
    /// `load` gets one picture at a time, because 30 photos at full size wouldn't fit in memory.
    func add<Source>(_ sources: [Source], to collection: ItemCollection?, with processor: InboxProcessor, in context: ModelContext,
                     load: @escaping (Source) async -> Data?) async {
        guard !sources.isEmpty else { return }
        let id = collection?.id ?? Self.noCollection
        if statuses[id]?.isRunning == true { statuses[id]?.total += sources.count } else { statuses[id] = Status(total: sources.count) }
        remember()
        let earlier = last
        let task = Task {
            await earlier?.value
            await run(sources, to: collection, id: id, with: processor, in: context, load: load)
        }
        last = task
        await task.value
    }

    private func run<Source>(_ sources: [Source], to collection: ItemCollection?, id: UUID, with processor: InboxProcessor, in context: ModelContext,
                             load: (Source) async -> Data?) async {
        let time = BackgroundTime("Adding pictures")
        var new: [(item: Item, picture: Data)] = []
        // If the collection was deleted in the meantime, they're still pictures someone chose to keep.
        func home() -> ItemCollection? { collection.flatMap { $0.isDeleted || $0.modelContext == nil ? nil : $0 } }
        for source in sources {
            var result: Result
            repeat {
                await lock.open()
                result = .unopened
                guard let data = await load(source),
                      let small = await Task.detached(priority: .userInitiated, operation: { PictureLoader.ownCopy(of: data) }).value else { continue }
                // What's there already can't be compared while it's locked.
                await lock.open()
                var isRepeat = false
                // With no collection to look in, anywhere in the library counts.
                if collection == nil {
                    isRepeat = await processor.isKept(small, in: context)
                } else if let home = home() {
                    isRepeat = await processor.isKept(small, in: home)
                }
                if isRepeat {
                    result = .repeated
                } else if let item = processor.add(small, to: home(), into: context) {
                    result = .added(item, small)
                } else {
                    result = .unstored
                }
                // Locked halfway: that's no fault of the picture, so it gets another try.
            } while result.isFailure && lock.isLocked()
            switch result {
            case .added(let item, let small):
                statuses[id]?.outcome.added += 1
                statuses[id]?.added.append(item.id)
                statuses[id]?.unreadYet.insert(item.id)
                // Once for them all.
                if new.isEmpty, let home = home() { CollectionUse.used(home.id) }
                new.append((item, small))
            case .repeated: statuses[id]?.outcome.repeated += 1
            case .unopened: statuses[id]?.outcome.unopened += 1
            case .unstored: statuses[id]?.outcome.unstored += 1
            }
            remember()
        }
        // Reading takes longest, and every picture is safe by now.
        Task {
            await readText(of: new, with: processor, in: context) { statuses[id]?.unreadYet.remove($0) }
            time.end()
        }
    }

    /// The ones whose reading gave up, once more. Called when the app comes back.
    func readAgain(with processor: InboxProcessor, in context: ModelContext) async {
        let again = unread
        unread = []
        await readText(of: again, with: processor, in: context)
    }

    private func readText(of pictures: [(item: Item, picture: Data)], with processor: InboxProcessor, in context: ModelContext,
                          after: (UUID) -> Void = { _ in }) async {
        for (item, picture) in pictures {
            let id = item.id
            defer { after(id) }
            let text = await read(picture)
            // Its words may be there already, from being read for search.
            guard !item.isDeleted, item.modelContext != nil, item.rawText.isEmpty else { continue }
            if let text { processor.addPictureText(text, to: item, in: context) } else { unread.append((item, picture)) }
        }
    }

    /// Once it has been seen. One that's still going stays.
    func forget(_ collection: UUID?) {
        let id = collection ?? Self.noCollection
        if statuses[id]?.isRunning == false { statuses[id] = nil }
    }

    func forgetInterrupted() {
        interrupted = [:]
        remember()
    }

    /// Written before and after every picture, because nothing says when the app is about to be closed.
    private func remember() {
        let running = statuses.filter(\.value.isRunning).mapValues { $0.total - $0.outcome.count }
        let left = running.merging(interrupted, uniquingKeysWith: +)
        if left.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(Dictionary(uniqueKeysWithValues: left.map { ($0.key.uuidString, $0.value) }), forKey: Self.key)
        }
    }
}

/// Asks iOS for a little longer after the app is left.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        // iOS calls this on the main thread, and closes an app that doesn't end what it asked for.
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in MainActor.assumeIsolated { self?.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Says, the next time the app opens, that it was closed before every picture was in.
struct InterruptedPictures: ViewModifier {
    @Environment(PictureImport.self) private var imports
    let collections: [ItemCollection]
    let onOpen: (ItemCollection) -> Void

    func body(content: Content) -> some View {
        let count = imports.interrupted.values.reduce(0, +)
        let collection = collections.first { imports.interrupted[$0.id] != nil }
        content.alert(count == 1 ? "1 Picture Wasn’t Added" : "\(count) Pictures Weren’t Added",
                      isPresented: Binding { !imports.interrupted.isEmpty } set: { if !$0 { imports.forgetInterrupted() } }) {
            if let collection { Button("Open \(collection.name)") { onOpen(collection) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(AppInfo.name) was closed too early. Choose them again: the ones already there are skipped.")
        }
    }
}
