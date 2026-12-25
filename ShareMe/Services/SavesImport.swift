import Foundation
import SwiftData
import ShareMeKit

/// Brings in what someone saved on Instagram, from the file Instagram gave them. It belongs to the app and not to a page, so
/// leaving the page doesn't stop it. It's on disk too, so being closed doesn't either.
///
/// A save's caption is its words, and they're read here the same way as anything shared, so it has a name and can be found.
/// Nothing is fetched: hundreds of pages at once is no way to treat a site, and most would be refused. A post is read when
/// it's opened. See `InboxProcessor.readImported`.
@MainActor
@Observable
final class SavesImport {
    /// What there is to choose from.
    struct Found: Equatable {
        let export: InstagramExport
        /// The posts that are in the library already.
        let here: Set<String>
    }

    struct Filing: Codable, Hashable {
        let save: UUID, collection: UUID
    }

    /// One import, with all it takes to go on with it and to take it back.
    struct Job: Codable, Equatable {
        /// Every save it added has this as its `importID`.
        let id: UUID
        /// What's to be brought in. Emptied at the end. On disk it has a file of its own: with all its captions it's too much
        /// to write again at every step.
        fileprivate(set) var saves: [InstagramExport.Save]
        fileprivate(set) var total: Int
        fileprivate(set) var done = 0
        fileprivate(set) var added = 0
        /// In the library before.
        fileprivate(set) var here = 0
        /// Saves that were here before, and were put in collections.
        fileprivate(set) var filings: Set<Filing> = []
        /// Collections it made.
        fileprivate(set) var made: Set<UUID> = []
        /// The names it gave them.
        fileprivate(set) var madeNames: [UUID: String]?

        var isFinished: Bool { done >= total }
    }

    /// The saves still to come, and which import they belong to.
    private struct Listed: Codable {
        let job: UUID
        let saves: [InstagramExport.Save]
    }

    private(set) var isReading = false
    private(set) var found: Found?
    /// What was waiting when the page was closed with Done.
    @ObservationIgnored private var closed: (export: InstagramExport, at: Date)?
    private(set) var job: Job?
    private(set) var isRunning = false
    private(set) var isUndoing = false
    var problem: InstagramExport.Problem?
    /// A file was opened from another app, so its page should be shown.
    var isAsked = false

    static let step = 200

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let saver: LibrarySaver
    private var list: URL { file.deletingPathExtension().appendingPathExtension("list.json") }
    @ObservationIgnored private var stops = false
    /// Files other apps have handed over that aren't being read yet. Several come one at a time.
    @ObservationIgnored private var arrived: [URL] = []
    @ObservationIgnored private let isOn: @MainActor () -> Bool
    @ObservationIgnored private let now: () -> Date
    /// A newer copy than this may be on its way here.
    private static let keptFor: TimeInterval = 5 * 60

    init(saver: LibrarySaver, file: URL? = nil, isOn: @escaping @MainActor () -> Bool = { Features.isOn(.instagramImport) }, now: @escaping () -> Date = { Date.now }) {
        self.saver = saver
        self.isOn = isOn
        self.now = now
        let folder = AppConfig.isUITesting ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : URL.applicationSupportDirectory
        self.file = file ?? folder.appendingPathComponent("saves-import.json")
        job = Self.stored(Job.self, at: self.file)
        // Left from when the app was closed before reading them, also with the import switched off.
        emptyOld(keeping: [])
        guard let job, !job.isFinished else {
            try? FileManager.default.removeItem(at: list)
            return
        }
        // Switched off: what's in stays, and no captions wait on disk for it to come back.
        guard isOn() else {
            finish()
            return
        }
        if job.saves.isEmpty, let listed = Self.stored(Listed.self, at: list), listed.job == job.id { self.job?.saves = listed.saves }
        // Without all that was to come, what's in is all there will be.
        if self.job?.saves.count != job.total { finish() }
    }

    // MARK: Reading the file

    /// A file another app handed over, from the Files app or Mail.
    func receive(_ file: URL, in context: ModelContext) async {
        guard isOn() else { return Self.emptyInbox(keeping: []) }
        isAsked = true
        arrived.append(file)
        // The first one waits a moment for the others. A reading that's on its way takes what comes by itself.
        guard !isReading, arrived.count == 1 else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard isOn() else { return drop() }
        guard !isReading, !arrived.isEmpty else { return }
        let files = arrived
        arrived = []
        await open(files, in: context, areHandedOver: true)
    }

    /// Files chosen or opened by the person: the zip, or what's inside it.
    func open(_ files: [URL], in context: ModelContext, areHandedOver: Bool = false) async {
        guard !files.isEmpty, !isReading else { return Self.removeCopies(files) }
        isReading = true
        // One that was being read when the app was closed is still there.
        emptyOld(keeping: files + arrived)
        var files = files, areHandedOver = areHandedOver
        var result = await Task.detached(priority: .userInitiated) { [files] in Self.read(files) }.value
        // Handed over meanwhile. Posts and collections belong together, so they're all read again.
        while !arrived.isEmpty, isOn() {
            files += arrived
            arrived = []
            areHandedOver = true
            result = await Task.detached(priority: .userInitiated) { [files] in Self.read(files) }.value
        }
        Self.removeCopies(files)
        isReading = false
        guard isOn() else { return drop() }
        // With one that's still waiting to be brought in: posts and collections may come one at a time. One that was closed
        // is only joined by what another app hands over soon after.
        var earlier = found?.export
        if earlier == nil, areHandedOver, let closed, now().timeIntervalSince(closed.at) < Self.keptFor { earlier = closed.export }
        switch result {
        case .success(let export): show(earlier?.joined(export) ?? export, in: context)
        case .failure(let failure):
            guard var waiting = earlier else { return problem = failure }
            // It says what to do instead, which a count of files doesn't.
            if failure == .tooLarge { problem = failure }
            // One with no saves in it was read all right.
            if failure != .noSaves { waiting.unreadFiles += files.count }
            show(waiting, in: context)
        }
    }

    /// Switched off before what was handed over got read.
    private func drop() {
        Self.removeCopies(arrived)
        arrived = []
        isAsked = false
    }

    func show(_ export: InstagramExport, in context: ModelContext) {
        guard let library = try? context.saves() else { return }
        let known = Set(library.compactMap { PostIdentity.key(for: $0.sourceURL) })
        found = Found(export: export, here: known.intersection(export.saves.map(\.key)))
        closed = nil
    }

    /// Back: the file wasn't the one.
    func forgetFound() { (found, closed) = (nil, nil) }

    /// Done: the page starts over next time. Instagram's files may be shared here one at a time, so see `open`.
    func closePage() {
        if let found { closed = (found.export, now()) }
        found = nil
    }

    private nonisolated static func read(_ files: [URL]) -> Result<InstagramExport, InstagramExport.Problem> {
        let opened = files.filter { $0.startAccessingSecurityScopedResource() }
        defer { for file in opened { file.stopAccessingSecurityScopedResource() } }
        let ready = files.map { file in
            // One that's only in iCloud is downloaded first.
            var ready = file
            NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges, error: nil) { ready = $0 }
            return ready
        }
        do { return .success(try InstagramExport.read(ready)) } catch { return .failure(error as? InstagramExport.Problem ?? .damaged) }
    }

    /// iOS puts a copy of what another app hands over in here, and leaves it to us to remove.
    private nonisolated static var inbox: URL { URL.documentsDirectory.appendingPathComponent("Inbox") }

    private nonisolated static func removeCopies(_ files: [URL]) {
        let folder = inbox.resolvingSymlinksInPath().path + "/"
        for file in files where file.resolvingSymlinksInPath().path.hasPrefix(folder) { try? FileManager.default.removeItem(at: file) }
    }

    private nonisolated static func emptyInbox(keeping files: [URL], addedBefore limit: Date = .distantFuture) {
        let kept = Set(files.map { $0.resolvingSymlinksInPath().path })
        let copies = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? []
        removeCopies(copies.filter { copy in
            // When it got here. A copy keeps the dates of the file it was made from.
            let added = (try? copy.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
            return !kept.contains(copy.resolvingSymlinksInPath().path) && (added ?? .distantPast) < limit
        })
    }

    /// Not those just handed over: they may not have been passed on to us yet.
    private func emptyOld(keeping files: [URL]) {
        Self.emptyInbox(keeping: files, addedBefore: now().addingTimeInterval(-Self.keptFor))
    }

    // MARK: Bringing in

    func start(_ saves: [InstagramExport.Save], in context: ModelContext) async {
        guard !isRunning, !isUndoing, !saves.isEmpty, isOn() else { return }
        found = nil
        let id = UUID()
        job = Job(id: id, saves: saves, total: saves.count)
        store(Listed(job: id, saves: saves), at: list)
        write()
        await run(in: context)
    }

    /// Goes on where it was when the app was closed.
    func resume(in context: ModelContext) async {
        guard let job, !job.isFinished, !isUndoing else { return }
        // Switched off: what's in by now is all there will be.
        guard isOn() else { return isRunning ? () : finish() }
        await run(in: context)
    }

    /// What's in by then stays, and can be undone.
    func stop() {
        if isRunning { stops = true } else { finish() }
    }

    private func finish() {
        // Read first: reading `job` while writing into it stops the app.
        let done = job?.done ?? 0
        job?.total = done
        job?.saves = []
        write()
        // Its captions aren't needed any more.
        try? FileManager.default.removeItem(at: list)
    }

    private func run(in context: ModelContext) async {
        guard !isRunning, let job, !job.isFinished, let library = try? context.saves(), let collections = try? context.fetch(FetchDescriptor<ItemCollection>()) else { return }
        isRunning = true
        stops = false
        let time = BackgroundTime("Bringing saves")
        defer {
            isRunning = false
            time.end()
        }
        var shelf = Shelf(library, collections, for: job)
        while var next = self.job, !next.isFinished, !stops, isOn() {
            let part = Array(next.saves[next.done..<min(next.done + Self.step, next.saves.count)])
            // Away from the page: thousands of captions take a while to go through.
            let read = await Task.detached(priority: .userInitiated) { part.map { $0.words == nil ? nil : $0.parsed } }.value
            if stops || !isOn() { break }
            for (save, parsed) in zip(part, read) { shelf.put(save, parsed, into: context, &next) }
            // First what it takes to undo this, in case the app is closed in between. What's done twice is only counted once.
            self.job?.filings = next.filings
            self.job?.made = next.made
            self.job?.madeNames = next.madeNames
            write()
            // The person has been told. It goes on when the app is opened again, or when they ask.
            guard saver.save(context) else { return }
            next.done += part.count
            self.job = next
            write()
            // Lets the page show how far it is.
            try? await Task.sleep(for: .milliseconds(20))
        }
        if stops || !isOn() || self.job?.isFinished == true { finish() }
    }

    private func write() {
        guard var kept = job else {
            for url in [file, list] { try? FileManager.default.removeItem(at: url) }
            return
        }
        kept.saves = []
        store(kept, at: file)
    }

    private func store(_ value: some Encodable, at url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func stored<Value: Decodable>(_ type: Value.Type, at url: URL) -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    // MARK: Undo

    /// Takes out what the last import added. Saves the person has done something with since then stay, and so do the
    /// collections they're in, those they renamed, and those they set up, with what's in them.
    func undo(in context: ModelContext) async {
        guard let job, !isRunning, !isUndoing, let library = try? context.saves() else { return }
        isUndoing = true
        defer { isUndoing = false }
        let collections = (try? context.fetch(FetchDescriptor<ItemCollection>())) ?? []
        let byID = Dictionary(collections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let filings = Dictionary(grouping: job.filings, by: \.save)
        for item in library {
            for filing in filings[item.id] ?? [] where !item.handFiled.contains(filing.collection.uuidString) {
                if let collection = byID[filing.collection] { item.takeOut(of: collection, byHand: false) }
            }
        }
        /// Collections it made that the person has set up. They stay, with what's in them.
        func isInOneSetUp(_ item: Item) -> Bool {
            item.collections?.contains { job.made.contains($0.id) && $0.isSetUp } == true
        }
        /// Those the person has done nothing with. Without the grocery list that can't be told, so none.
        func untouched(_ items: some Sequence<Item>) -> [Item] {
            guard let groceries = try? context.fetch(FetchDescriptor<GroceryEntry>()) else { return [] }
            let onList = Set(groceries.compactMap(\.recipeID))
            return items.filter {
                // Kept in Catch Up, or opened on two days: more than a look.
                !$0.isDeleted && $0.modelContext != nil && !$0.wasWorkedOn && $0.openedBefore == nil && !onList.contains($0.id) && !isInOneSetUp($0)
            }
        }
        let unwanted = untouched(library.filter { $0.importID == job.id })
        for start in stride(from: 0, to: unwanted.count, by: Self.step) {
            // Asked again: the person may have done something with one since this began.
            let part = untouched(unwanted[start..<min(start + Self.step, unwanted.count)])
            UndoableDelete.erase(part, in: context, saver: saver)
            try? await Task.sleep(for: .milliseconds(20))
        }
        for id in job.made {
            guard let collection = byID[id], !collection.isDeleted, collection.modelContext != nil, collection.name == job.madeNames?[id] else { continue }
            if collection.items?.isEmpty != false, !collection.isSetUp { context.delete(collection) }
        }
        // Otherwise it can be tried again.
        guard saver.save(context) else { return }
        self.job = nil
        write()
    }
}

/// Finds what's in the library already, without asking it for every save.
@MainActor
private struct Shelf {
    private var saves: [String: Item]
    private var collections: [String: ItemCollection]
    /// When something was last put in each collection.
    private var latest: [String: Date] = [:]

    init(_ library: [Item], _ collections: [ItemCollection], for job: SavesImport.Job) {
        // One that's being deleted will be gone in a moment, whatever is in it by then.
        saves = Dictionary(library.filter { $0.id != UndoableDelete.pendingID }.compactMap { item in PostIdentity.key(for: item.sourceURL).map { ($0, item) } },
                           uniquingKeysWith: { first, _ in first })
        self.collections = Dictionary(collections.filter { $0.id != UndoableDelete.pendingCollectionID }.sorted { $0.createdAt < $1.createdAt }.map { (Self.key($0.name), $0) },
                                      uniquingKeysWith: { first, _ in first })
        for save in job.saves {
            guard let date = save.savedAt else { continue }
            for name in save.collections { latest[Self.key(name)] = max(latest[Self.key(name)] ?? date, date) }
        }
    }

    private static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    mutating func put(_ save: InstagramExport.Save, _ read: ParsedItem?, into context: ModelContext, _ job: inout SavesImport.Job) {
        let homes = save.collections.map { collection($0, in: context, &job) }
        if let item = saves[save.key], !item.isDeleted, item.modelContext != nil {
            // Its own, when the app was closed before this was written down.
            let isOwn = item.importID == job.id
            if let read { give(read, to: item) }
            job.count(isNew: isOwn)
            for home in homes where item.collections?.contains(where: { $0.id == home.id }) != true {
                item.file(in: home, byHand: false)
                if !isOwn { job.note(item, in: home) }
            }
            return
        }
        let item = Item(createdAt: min(save.savedAt ?? AppConfig.now, AppConfig.now), platform: .instagram, title: save.title, sourceURL: save.url, status: .parsed)
        item.author = save.author.map { $0.contains(" ") ? $0 : "@\($0)" }
        item.importID = job.id
        // Nothing was reached, so it's still read when opened.
        if let read { item.apply(read, reachedLink: false) }
        context.insert(item)
        if !homes.isEmpty { item.collections = homes }
        saves[save.key] = item
        job.count(isNew: true)
    }

    /// The words the file has for a save that has none, unless the person has changed it.
    private func give(_ read: ParsedItem, to item: Item) {
        guard item.rawText.isEmpty, item.status != .pending, !item.titleIsEdited, !item.recipeIsEdited, !item.categoryIsChosen, !item.wordsAreAdded else { return }
        let isNameless = item.needsName
        item.apply(read, reachedLink: false, isFinal: item.status == .parsed)
        // A page that was reached and had no words keeps all it said, its lack of words too.
        guard item.rawText.isEmpty else { return }
        item.rawText = read.rawText
        item.mix(in: read.origin)
        if isNameless { item.title = read.title }
    }

    private mutating func collection(_ name: String, in context: ModelContext, _ job: inout SavesImport.Job) -> ItemCollection {
        let key = Self.key(name)
        if let known = collections[key], !known.isDeleted, known.modelContext != nil { return known }
        // Shown as a list: without pictures there's nothing to show any other way.
        let new = ItemCollection(name: name)
        // As old as what's in it, so a dozen old ones don't come before the one made last week.
        new.createdAt = min(latest[key] ?? AppConfig.now, AppConfig.now)
        context.insert(new)
        collections[key] = new
        job.note(made: new)
        return new
    }
}

private extension SavesImport.Job {
    mutating func count(isNew: Bool) { if isNew { added += 1 } else { here += 1 } }
    mutating func note(_ item: Item, in collection: ItemCollection) { filings.insert(SavesImport.Filing(save: item.id, collection: collection.id)) }
    mutating func note(made collection: ItemCollection) {
        made.insert(collection.id)
        madeNames = (madeNames ?? [:]).merging([collection.id: collection.name]) { _, new in new }
    }
}

extension Item {
    /// The person did more with it than look.
    var wasWorkedOn: Bool { isChanged || !handFiled.isEmpty }

    /// The same, apart from what it was put in or taken out of.
    private var isChanged: Bool {
        titleIsEdited || recipeIsEdited || categoryIsChosen || isFavorite || isDoneAnywhere || plannedFor != nil || note?.nonEmpty != nil
            || wordsAreAdded || !checkedIngredients.isEmpty || servingsScale != 1 || createdAt != firstSavedAt
            || restingUntil != nil
    }

    /// Came in with many others, and nothing says what it is. It's kept apart from what was saved here, and out of picks and
    /// reminders, until it has a name or the person does something with it.
    @MainActor
    var isSetAside: Bool {
        // Filing counts while it's in a collection the person put it in: deleting the one it came in says nothing about it.
        guard importID != nil, !isChanged, collections?.contains(where: { handFiled.contains($0.id.uuidString) }) != true else { return false }
        // Also while it's being read: one with a name doesn't move away for that.
        return digest.isUnnamed || digest.saysOnlyWho
    }
}
