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
        var pause: AddingPause?
        /// Reading screenshots can take long enough to look away, so what came of them waits to be seen.
        var staysUntilClosed = false

        var isRunning: Bool { outcome.count < total }
        var progress: String { "Adding \(min(outcome.count + 1, total)) of \(total)…" }
    }

    private enum Result {
        case added(Item), repeated, unopened, unstored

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
    private struct Wait {
        let batch: UUID
        let isReading: Bool
        let why: AddingPause
    }

    /// Adding and reading can wait at once, so each has its own, and takes back only that.
    private var waits: [UUID: Wait] = [:]
    /// Every added picture whose words haven't been read yet, also after its line was closed.
    private var unreadPictures: Set<UUID> = []
    @ObservationIgnored private var last: Task<Void, Never>?
    /// Added pictures whose reading gave up, to be tried again.
    @ObservationIgnored private var gaveUp: [Item] = []
    @ObservationIgnored private let read: (UUID) async -> String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let lock: PhoneLock
    @ObservationIgnored private let conditions: @MainActor (_ isReading: Bool) -> AddingPause?
    @ObservationIgnored private let pauseStep: Duration
    private static let key = "unfinishedPictures"

    init(defaults: UserDefaults = AppConfig.perInstall, lock: PhoneLock = PhoneLock(),
         conditions: @escaping @MainActor (_ isReading: Bool) -> AddingPause? = { PictureImport.pauseNow(isReading: $0) }, pauseStep: Duration = .seconds(5),
         read: @escaping (UUID) async -> String? = { await ImageStore.shared.words(of: $0)?.text }) {
        self.read = read
        self.defaults = defaults
        self.lock = lock
        self.conditions = conditions
        self.pauseStep = pauseStep
        let left = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        interrupted = Dictionary(uniqueKeysWithValues: left.compactMap { id, count in UUID(uuidString: id).map { ($0, count) } })
    }

    static func pauseNow(isReading: Bool) -> AddingPause? {
        #if DEBUG
        // For pictures of the screens: no simulator runs low.
        if AppConfig.hasArgument("-picturesPaused"), isReading { return .lowBattery }
        #endif
        let device = UIDevice.current, process = ProcessInfo.processInfo
        device.isBatteryMonitoringEnabled = true
        let room = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let isOnScreen = UIApplication.shared.applicationState != .background
        return AddingPause.now(isReading: isReading, isOnScreen: isOnScreen, isHot: [.serious, .critical].contains(process.thermalState), isSavingPower: process.isLowPowerModeEnabled,
                               isCharging: device.batteryState == .charging || device.batteryState == .full, battery: Double(device.batteryLevel),
                               freeBytes: room?.volumeAvailableCapacityForImportantUsage)
    }

    private func waitForGoodMoment(_ id: UUID, isReading: Bool) async {
        let waiter = UUID()
        // Only if it did wait, or every picture would redraw the lines.
        defer { if waits[waiter] != nil { waits[waiter] = nil } }
        while !Task.isCancelled, let why = conditions(isReading) {
            waits[waiter] = Wait(batch: id, isReading: isReading, why: why)
            try? await Task.sleep(for: pauseStep)
        }
    }

    /// Why adding or reading is waiting, also once its line has been closed.
    var pause: AddingPause? { Self.reason(Array(waits.values)) }

    /// Adding's comes first: it's what the person is waiting for.
    private static func reason(_ waits: [Wait]) -> AddingPause? { (waits.first { !$0.isReading } ?? waits.first)?.why }

    /// Nil for the ones added to no collection.
    func status(of collection: ItemCollection?) -> Status? {
        let id = collection?.id ?? Self.noCollection
        var status = statuses[id]
        status?.pause = Self.reason(waits.values.filter { $0.batch == id })
        return status
    }

    /// Whether this picture's words are still to be read, so it may yet name itself.
    func isWaiting(_ id: UUID) -> Bool { unreadPictures.contains(id) }

    /// How many pictures search can't know yet: added ones still to be read, and ones still to be added.
    var leftToRead: Int { unreadPictures.count + statuses.values.reduce(0) { $0 + $1.total - $1.outcome.count } }

    /// Returns when these are done. A second batch waits for the first, and is counted with it until all of both are read.
    /// `load` gets one picture at a time, because 30 photos at full size wouldn't fit in memory.
    /// A paced batch, which may be hundreds, waits while the phone is hot, nearly full or low on power.
    func add<Source>(_ sources: [Source], to collection: ItemCollection?, with processor: InboxProcessor, in context: ModelContext, isPaced: Bool = false,
                     load: @escaping (Source) async -> Data?) async {
        guard !sources.isEmpty else { return }
        let id = collection?.id ?? Self.noCollection
        if let status = statuses[id], status.isRunning || !status.unreadYet.isEmpty {
            statuses[id]?.total += sources.count
        } else {
            statuses[id] = Status(total: sources.count)
        }
        if isPaced { statuses[id]?.staysUntilClosed = true }
        remember()
        let earlier = last
        let task = Task {
            await earlier?.value
            await run(sources, to: collection, id: id, with: processor, in: context, isPaced: isPaced, load: load)
        }
        last = task
        await task.value
    }

    private func run<Source>(_ sources: [Source], to collection: ItemCollection?, id: UUID, with processor: InboxProcessor, in context: ModelContext,
                             isPaced: Bool, load: (Source) async -> Data?) async {
        let time = BackgroundTime("Adding pictures")
        var new: [Item] = [], readEarly = 0
        func wasRead(_ picture: UUID) {
            statuses[id]?.unreadYet.remove(picture)
            unreadPictures.remove(picture)
        }
        // If the collection was deleted in the meantime, they're still pictures someone chose to keep.
        func home() -> ItemCollection? { collection.flatMap { $0.isDeleted || $0.modelContext == nil ? nil : $0 } }
        for (index, source) in sources.enumerated() {
            // Hundreds take a while to copy, so the first dozen are read before the rest, and there's soon something to
            // search. Not if reading has to wait: getting them all in comes first.
            while isPaced, index >= 12, readEarly < min(new.count, 12), conditions(true) == nil {
                await readText(of: [new[readEarly]], with: processor, in: context, after: wasRead)
                readEarly += 1
            }
            if isPaced { await waitForGoodMoment(id, isReading: false) }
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
                } else if let item = processor.add(small, to: home(), into: context, wordsReadByCaller: true) {
                    result = .added(item)
                } else {
                    result = .unstored
                }
                // Locked halfway: that's no fault of the picture, so it gets another try.
            } while result.isFailure && lock.isLocked()
            switch result {
            case .added(let item):
                statuses[id]?.outcome.added += 1
                statuses[id]?.added.append(item.id)
                statuses[id]?.unreadYet.insert(item.id)
                unreadPictures.insert(item.id)
                // Once for them all.
                if new.isEmpty, let home = home() { CollectionUse.used(home.id) }
                new.append(item)
            case .repeated: statuses[id]?.outcome.repeated += 1
            case .unopened: statuses[id]?.outcome.unopened += 1
            case .unstored: statuses[id]?.outcome.unstored += 1
            }
            remember()
        }
        // Reading takes longest, and every picture is safe by now.
        Task {
            await readText(of: Array(new.dropFirst(readEarly)), with: processor, in: context,
                           before: { if isPaced { await waitForGoodMoment(id, isReading: true) } }, after: wasRead)
            time.end()
        }
    }

    /// The ones whose reading gave up, once more. Called when the app comes back.
    func readAgain(with processor: InboxProcessor, in context: ModelContext) async {
        let again = gaveUp
        gaveUp = []
        await readText(of: again, with: processor, in: context)
    }

    private func readText(of items: [Item], with processor: InboxProcessor, in context: ModelContext, before: () async -> Void = {},
                          after: (UUID) -> Void = { _ in }) async {
        for item in items {
            await before()
            let id = item.id
            defer { after(id) }
            let text = await read(id)
            guard !item.isDeleted, item.modelContext != nil else { continue }
            if let text { processor.use(PictureWords(text: text), from: item, in: context) } else { gaveUp.append(item) }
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
        // One that couldn't be opened or stored isn't in either, and only the number of them can be kept.
        let running = statuses.filter(\.value.isRunning).mapValues { $0.total - $0.outcome.added - $0.outcome.repeated }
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
            // The picker hands over nothing that lasts, so only the person can choose them again.
            Text("\(AppInfo.name) was closed too early. Choose \(count == 1 ? "that 1" : "those \(count)") again. If you can’t tell which, choose them all: the ones already here are skipped.")
        }
    }
}
