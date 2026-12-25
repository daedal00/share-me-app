import Foundation
import MapKit
import OSLog
import SwiftData
import SwiftUI
import ShareMeKit

private extension Item {
    var collectionIDs: Set<UUID> { Set((collections ?? []).map(\.id)) }
}

/// Moves shares from the App Group inbox into the library and finishes parsing them.
@MainActor
@Observable
final class InboxProcessor {
    private(set) var isProcessing = false
    private var inFlight = Set<UUID>()
    private var isRetrying = false
    /// Imported saves that were opened since the app was.
    private var opened = Set<UUID>()
    /// The saves whose pages are on screen.
    @ObservationIgnored private var onScreen = Set<ObjectIdentifier>()
    private let attempts: ReadAttempts
    /// Shares that are in the library but may not be on disk yet, so a second try doesn't import them twice.
    private var unsaved: [UUID: InboxEntry] = [:]
    /// What the latest shares gave their saves. Written down only with the library, so it says what's on disk.
    @ObservationIgnored private let given: GivenByShares
    /// Added pictures whose words are read by whoever added them, so they aren't read here as well. Any that's missed
    /// is read the next time the app is opened, like any unread picture.
    @ObservationIgnored private var readByCaller = Set<UUID>()
    /// Items that would have been sent to be read by AI, had the person been asked.
    private var waiting = Set<UUID>()
    /// Takes a shared text that's an invite. It's a key, so it isn't kept as a save unless more came with it.
    @ObservationIgnored var takesInvite: (String) -> Bool = { _ in false }
    /// The shared collections, so that no share is filed in one. Nil while they haven't been read.
    @ObservationIgnored var sharedCollections: () -> [SharedDisplay]? = { [] }
    private let deepReader: DeepReader?
    private let saver: LibrarySaver
    private let undoableDelete: UndoableDelete?
    private let inbox: SharedInbox
    private let pictures: ImageStore
    private let network: NetworkStatus
    private let pipeline: ExtractionPipeline
    /// Finds a place on Apple Maps.
    private let locate: (PlaceDetails) async -> PlaceDetails?

    init(deepReader: DeepReader?, saver: LibrarySaver, undoableDelete: UndoableDelete? = nil, inbox: SharedInbox = AppConfig.inbox,
         pictures: ImageStore = .shared, network: NetworkStatus? = nil, pipeline: ExtractionPipeline = ExtractionPipeline(), attempts: ReadAttempts? = nil,
         locate: ((PlaceDetails) async -> PlaceDetails?)? = nil, given: GivenByShares? = nil) {
        self.given = given ?? .shared
        self.locate = locate ?? { await InboxProcessor.located($0) }
        self.deepReader = deepReader
        self.saver = saver
        self.undoableDelete = undoableDelete
        self.inbox = inbox
        self.pictures = pictures
        self.network = network ?? NetworkStatus()
        self.pipeline = pipeline
        let folder = AppConfig.isUITesting ? FileManager.default.temporaryDirectory : URL.applicationSupportDirectory
        self.attempts = attempts ?? ReadAttempts(file: folder.appendingPathComponent("reads.json"))
    }

    /// Imports everything the share extension left for us, and reads what couldn't be read before. Safe to call repeatedly.
    func drain(into context: ModelContext) {
        network.onReturn = { [weak self] in self?.readUnreached(in: context) }
        // Earlier versions kept it in the settings.
        AppConfig.perInstall.removeObject(forKey: "givenByShares")
        importShares(into: context)
        resumeInterrupted(in: context)
        readUnreached(in: context)
        // Also lets go of what's over a day old.
        if saver.save(context) { given.keep() }
    }

    /// Being closed while off screen is no crash.
    func pause() { attempts.pause() }
    func resume() { attempts.resume() }

    /// A share leaves the inbox only once the library is safely on disk.
    private func importShares(into context: ModelContext) {
        let unreadable = inbox.unreadable()
        if !unreadable.isEmpty { Logger.library.error("\(unreadable.count) shares can’t be read, and stay in the inbox") }
        inbox.removeStrayPictures()
        var entries = inbox.entries()
        // If the library can't be read, everything would look new and be saved twice.
        guard !entries.isEmpty, let library = try? context.saves() else { return }
        var byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let posts: [(String, Item)] = library.compactMap { item in item.takesShares ? PostIdentity.key(for: item.sourceURL).map { ($0, item) } : nil }
        var byPost = Dictionary(posts, uniquingKeysWith: { first, _ in first })
        var byReel = Dictionary(library.compactMap { item in item.reelID.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        given.read()
        var byGiven = Dictionary(given.latest.map { ($0.entry, $0) }, uniquingKeysWith: { _, last in last })
        var new: [(item: Item, isRead: Bool)] = []
        /// Shares that wait in the inbox, whole, for the next time: a picture couldn't be copied, or see below.
        var held = Set<UUID>()
        /// The collections shares went into, the latest last.
        var filedIn: [UUID] = []

        // The sheet's list may be out of date, so what may be chosen is asked again.
        let shared = sharedCollections()
        let collections = CollectionChoice.mayBeChosen((try? context.fetch(FetchDescriptor<ItemCollection>())) ?? [],
                                                       shared: shared ?? [], deleting: UndoableDelete.pendingCollectionID)
        for arrival in entries where unsaved[arrival.id] != arrival {
            // Until it's known which are shared, a share with a collection chosen waits.
            if shared == nil, arrival.collectionID != nil {
                held.insert(arrival.id)
                continue
            }
            if takesInvite([arrival.input.text, arrival.input.url?.absoluteString].compactMap { $0 }.joined(separator: "\n")), !arrival.holdsMoreThanInvite {
                unsaved[arrival.id] = arrival
                continue
            }
            let entry = arrival.withoutInviteSecret
            // A short link the extension has already followed is known by the post it led to.
            let post = PostIdentity.key(for: entry.parsed?.sourceURL ?? entry.input.url)
            let filed: Item
            var gave = byGiven[entry.id] ?? Given(entry: entry.id, item: entry.id)
            // It may be a save of the same post that was here before, under another number.
            if let item = byID[entry.id] ?? byGiven[entry.id].flatMap({ byID[$0.item] }) {
                filed = item
                // The app got here before the share sheet was done.
                bring(entry, to: item, gave: &gave, in: context)
                // The words in a picture are read after it's saved, and may have a link among them. The picture stays.
                let link = item.sourceURL == nil ? entry.input.url : nil
                if let link { item.sourceURLString = link.absoluteString }
                if link != nil, entry.hasLinkInPicture {
                    item.origin = .picture
                    hold(item)
                }
                if item.hasOwnPicture, item.rawText.isEmpty, let text = entry.input.text {
                    if entry.input.origin == .picture { addPictureText(text, to: item, in: context) } else { addCaption(text, to: item, in: context) }
                } else if link != nil {
                    item.readAt = nil
                    reparse(item, in: context)
                }
                if let category = entry.categoryOverride, !item.categoryIsChosen { move(item, to: category, in: context) }
            // A picture is a save of its own, whatever post its link is of, and so is one nobody has seen.
            } else if !entry.isUnseen, !entry.hasPicture, let item = post.flatMap({ byPost[$0] }) ?? entry.reelID.flatMap({ byReel[$0] }) {
                filed = item
                item.reelID = item.reelID ?? entry.reelID
                gave.item = item.id
                (gave.name, gave.note) = (entry.name, entry.note)
                (gave.collection, gave.had) = (nil, nil)
                noting(&gave, on: item) {
                    saveAgain(item, input: entry.input, note: entry.note, name: entry.name, category: entry.categoryOverride, at: entry.createdAt, in: context)
                }
            } else {
                let hasPicture: Bool
                do { hasPicture = try copyPicture(of: entry) } catch {
                    Logger.library.error("A shared picture can’t be copied, and stays in the inbox")
                    held.insert(entry.id)
                    continue
                }
                var kept = entry
                // Its save was deleted in the app, and then the share sheet wrote the entry again. Only words are left.
                if entry.hasPicture, !hasPicture {
                    guard entry.name != nil || entry.note != nil || entry.input.text?.isEmpty == false else {
                        unsaved[arrival.id] = arrival
                        continue
                    }
                    (kept.hasPicture, kept.parsed) = (false, nil)
                }
                let made = Self.item(from: kept)
                if hasPicture { made.item.imageURLString = Item.ownPicture }
                // Words from a picture still wait to be opened.
                if entry.hasPicture, entry.input.origin == .picture { made.item.isHeld = true }
                context.insert(made.item)
                filed = made.item
                new.append(made)
                byID[entry.id] = made.item
                (gave.item, gave.name, gave.note) = (entry.id, entry.name, entry.note)
                (gave.collection, gave.had) = (nil, nil)
                gave.was = entry.name == nil ? nil : kept.parsed?.title ?? Self.title(for: kept, link: made.item.sourceURL)
                if let post, made.item.takesShares { byPost[post] = made.item }
                if let reel = entry.reelID { byReel[reel] = made.item }
            }
            // Only when the choice is a new one, so a save taken out in the app isn't filed again.
            if entry.collectionID != gave.collection {
                // Taken back or changed in the sheet. Unless its collections were changed in the app since, it leaves the old one.
                if gave.had == filed.collectionIDs, let old = collections.first(where: { $0.id == gave.collection }) { filed.takeOut(of: old) }
                (gave.collection, gave.had) = (nil, nil)
                // Shared or deleted in the meantime: the save just stays in the library.
                if let id = entry.collectionID, let collection = collections.first(where: { $0.id == id }) {
                    let wasIn = filed.collectionIDs.contains(id)
                    filed.file(in: collection)
                    (gave.collection, gave.had) = (id, wasIn ? nil : filed.collectionIDs)
                    filedIn.removeAll { $0 == id }
                    filedIn.append(id)
                    if filed.id == entry.id { CollectionUse.arrived(filed.id, in: id) }
                }
            }
            // One that gave nothing to the save of its own number is found without this.
            if gave.name != nil || gave.note != nil || gave.collection != nil || gave.item != gave.entry || byGiven[entry.id] != nil {
                gave.at = .now
                byGiven[entry.id] = gave
                remember(gave)
            }
            unsaved[arrival.id] = arrival
        }

        filedIn.forEach(CollectionUse.used)
        entries.removeAll { held.contains($0.id) }
        if saver.save(context) {
            given.keep()
            entries.forEach(inbox.removeIfUnchanged)
            unsaved = [:]
        }
        // Even a parse made in the extension gets a second, deeper pass (Apple Intelligence, geocoding).
        // Still new after crashing the app: the library couldn't be saved, so it came from the inbox again.
        let givenUp = Set(attempts.plan(for: new.map(\.item.id)).givenUp)
        for (item, _) in new where givenUp.contains(item.id) { item.status = .parsed }
        let toRead = new.filter { !givenUp.contains($0.item.id) }
        attempts.began(toRead.map(\.item.id))
        for (item, isRead) in toRead {
            process(item, alreadyRead: isRead, isGuess: true, in: context)
        }
    }

    /// A later version of a share the app already took in: what it gave before gives way to what it says now.
    /// What the person has changed in the app since then stays.
    private func bring(_ entry: InboxEntry, to item: Item, gave: inout Given, in context: ModelContext) {
        gave.item = item.id
        if entry.note != gave.note {
            if let old = gave.note, let note = Self.replacing(old, with: entry.note, in: item.note) {
                (item.note, gave.note) = (note.nonEmpty, entry.note)
            } else if let note = entry.note, item.note?.contains(note) != true {
                Self.addNote(note, to: item)
                gave.note = note
            } else {
                gave.note = nil
            }
        }
        guard entry.name != gave.name else { return }
        if let old = gave.name, gave.nameIsInNote {
            guard let note = Self.replacing(old, with: entry.name, in: item.note) else { return }
            (item.note, gave.name, gave.nameIsInNote) = (note.nonEmpty, entry.name, entry.name != nil)
        } else if let old = gave.name, let was = gave.was {
            // Renamed in the app since: theirs stays.
            guard item.title == old else { return }
            gave.name = entry.name
            if let name = entry.name { return item.rename(to: name) }
            (item.title, item.titleIsEdited, gave.was) = (was, false, nil)
            // The page was read while it had the name, so its own title was never taken.
            if entry.parsed == nil, item.status != .pending, !item.isHeld { reparse(item, in: context) }
        } else if let name = entry.name {
            if !item.titleIsEdited {
                (gave.name, gave.was) = (name, item.title)
                item.rename(to: name)
            } else if item.id != entry.id {
                // Two names of their own: neither is lost.
                gave.name = name
                gave.nameIsInNote = item.note?.contains(name) != true
                Self.addNote(name, to: item)
            }
        }
    }

    /// Adds to a save that was here before, and notes what of `gave` that really gave it: not what it had already.
    private func noting(_ gave: inout Given, on item: Item, adding: () -> Void) {
        let title = item.title, note = item.note
        adding()
        if let new = gave.note, note?.contains(new) == true { gave.note = nil }
        (gave.was, gave.nameIsInNote) = (nil, false)
        guard let name = gave.name else { return }
        if item.title != title {
            gave.was = title
        } else if note?.contains(name) != true, item.note?.contains(name) == true {
            gave.nameIsInNote = true
        } else {
            gave.name = nil
        }
    }

    /// `note` with the lines that are `old` turned into `new`, or taken out. Nil if `old` isn't there as it was.
    private static func replacing(_ old: String, with new: String?, in note: String?) -> String? {
        var lines = (note ?? "").components(separatedBy: "\n")
        let gone = old.components(separatedBy: "\n")
        guard lines.count >= gone.count,
              let at = (0...(lines.count - gone.count)).last(where: { Array(lines[$0..<$0 + gone.count]) == gone }) else { return nil }
        lines.replaceSubrange(at..<at + gone.count, with: new.map { [$0] } ?? [])
        return lines.joined(separator: "\n")
    }

    private func remember(_ gave: Given) {
        given.latest.removeAll { $0.entry == gave.entry }
        given.latest.append(gave)
    }

    private func copyPicture(of entry: InboxEntry) throws -> Bool {
        guard let picture = try inbox.picture(for: entry) else { return false }
        try pictures.keep(picture, for: entry.id)
        return true
    }

    private static func title(for entry: InboxEntry, link: URL?) -> String {
        if entry.hasPicture, entry.input.text?.isEmpty != false { return InboxEntry.pictureTitle }
        if entry.reelID != nil, link == nil, entry.input.text == nil { return "Reel from Instagram" }
        // Only a note is left of a picture that was deleted.
        if link == nil, entry.input.text?.isEmpty != false, let note = entry.note { return placeholderTitle(for: ShareInput(text: note)) }
        return placeholderTitle(for: entry.input)
    }

    private static func item(from entry: InboxEntry) -> (item: Item, isRead: Bool) {
        let link = entry.parsed?.sourceURL ?? entry.input.url
        let item = Item(id: entry.id, createdAt: entry.createdAt, category: entry.categoryOverride ?? .idea,
                        platform: entry.platform ?? SourcePlatform.detect(from: link),
                        title: title(for: entry, link: link), sourceURL: link, note: entry.note)
        item.reelID = entry.reelID
        item.isUnseen = entry.isUnseen
        // Words from a picture, and any link among them, wait for the save to be opened.
        item.isHeld = entry.input.origin == .picture && (entry.hasPicture || entry.isUnseen) || entry.hasLinkInPicture
        // Reading it later doesn't replace what they called it.
        if let name = entry.name { item.rename(to: name) }
        item.categoryIsChosen = entry.categoryOverride != nil
        guard var parsed = entry.parsed else {
            item.rawText = entry.input.text ?? ""
            item.origin = entry.input.origin
            return (item, false)
        }
        // Read as something else: its details are the wrong kind, so it has to be read again.
        guard entry.categoryOverride == nil || entry.categoryOverride == parsed.category else {
            item.rawText = parsed.rawText
            (item.origin, item.pageTitle) = (parsed.origin, parsed.pageTitle)
            return (item, false)
        }
        // An earlier version may have read the page. Its picture isn't asked for either.
        if item.isHeld { parsed.imageURL = nil }
        item.apply(parsed, reachedLink: !item.isHeld)
        return (item, true)
    }

    /// Picks up items that were still being read when the app was last closed, except any that keep crashing it.
    private func resumeInterrupted(in context: ModelContext) {
        let pending = ItemStatus.pending.rawValue
        let waiting = (try? context.saves(FetchDescriptor(predicate: #Predicate<Item> { $0.statusRaw == pending }))) ?? []
        read(waiting, in: context)
    }

    /// Reads posts saved with no connection, or on one too slow, a few at a time.
    private func readUnreached(in context: ModelContext) {
        guard network.isOnline, inFlight.isEmpty, !isRetrying else { return }
        let failed = ItemStatus.failed.rawValue
        let unread = (try? context.saves(FetchDescriptor(predicate: #Predicate<Item> { $0.statusRaw == failed },
                                                        sortBy: [SortDescriptor(\Item.createdAt, order: .reverse)]))) ?? []
        let due = unread.filter { ReadRetry.isDue(failures: $0.readFailures, lastTried: $0.readFailedAt, now: .now) }
        read(Array(due.prefix(ReadRetry.batch)), in: context)
    }

    /// Reads items nobody asked for just now. One that may have crashed the app is read alone, and one that
    /// keeps doing it isn't read again.
    private func read(_ waiting: [Item], in context: ModelContext) {
        let items = Dictionary(waiting.filter { !inFlight.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let plan = attempts.plan(for: Array(items.keys))
        let givenUp = plan.givenUp.compactMap { items[$0] }
        for item in givenUp { item.status = .parsed } // a plain saved link, which isn't picked up again
        if !givenUp.isEmpty, saver.save(context) { for item in givenUp { attempts.ended(item.id) } }
        attempts.began(plan.together)
        for item in plan.together.compactMap({ items[$0] }) { process(item, in: context) }
        let suspects = plan.oneByOne.compactMap { items[$0] }
        guard !suspects.isEmpty, !isRetrying else { return }
        isRetrying = true
        Task {
            for item in suspects where !item.isDeleted && item.modelContext != nil && item.status != .parsed {
                await process(item, in: context)?.value
            }
            isRetrying = false
            readUnreached(in: context)
        }
    }

    /// Adds something pasted or typed inside the app, or a picture chosen there. False if the picture couldn't be
    /// stored: then nothing was added.
    @discardableResult
    func add(_ input: ShareInput, picture: Data? = nil, to collection: ItemCollection? = nil, into context: ModelContext) -> Bool {
        save(input, picture: picture, to: collection, into: context) != nil
    }

    /// The same, giving the save it became: a new one, or the one that was already here.
    func save(_ input: ShareInput, picture: Data? = nil, to collection: ItemCollection? = nil, into context: ModelContext) -> Item? {
        let normalized = input.withoutInviteSecret.normalized()
        if let collection { CollectionUse.used(collection.id) }
        // A link read in the picture doesn't take its place, so that's a save of its own.
        let isPictureLink = picture != nil && normalized.origin == .picture
        if !isPictureLink, let existing = Self.existing(normalized.url, in: context) {
            if let collection { existing.file(in: collection) }
            giveCover(picture, to: existing)
            saveAgain(existing, input: normalized, note: nil, category: nil, at: .now, in: context)
            saver.save(context)
            return existing
        }
        // Also next to a typed or pasted link: a picture someone chose is theirs to keep.
        return add(InboxEntry(input: normalized, collectionID: collection?.id, hasPicture: picture != nil),
                   picture: picture, to: collection, into: context)
    }

    /// Adds one of several pictures, as a save of its own. Nil if it couldn't be stored: then it isn't here at all.
    /// With `wordsReadByCaller`, the picture isn't read here.
    func add(_ picture: Data, to collection: ItemCollection?, into context: ModelContext, wordsReadByCaller: Bool = false) -> Item? {
        add(InboxEntry(input: ShareInput(), collectionID: collection?.id, hasPicture: true), picture: picture, to: collection, into: context,
            wordsReadByCaller: wordsReadByCaller)
    }

    /// Whether this picture was added to the collection before. One that's being deleted may be wanted again.
    func isKept(_ picture: Data, in collection: ItemCollection) async -> Bool {
        guard let context = collection.modelContext else { return false }
        return await saves(showing: picture, in: context).contains { $0.collections?.contains { $0.id == collection.id } == true }
    }

    /// The same, anywhere in the library.
    func isKept(_ picture: Data, in context: ModelContext) async -> Bool {
        await !saves(showing: picture, in: context).isEmpty
    }

    /// The files are compared first, away from the main thread, and only what matches is fetched: usually nothing.
    private func saves(showing picture: Data, in context: ModelContext) async -> [Item] {
        let pictures = pictures
        let ids = await Task.detached { pictures.copies(of: picture) }.value.filter { $0 != UndoableDelete.pendingID }
        guard !ids.isEmpty else { return [] }
        return ((try? context.saves(FetchDescriptor<Item>(predicate: #Predicate { ids.contains($0.id) }))) ?? []).filter(\.hasOwnPicture)
    }

    private func add(_ entry: InboxEntry, picture: Data?, to collection: ItemCollection?, into context: ModelContext,
                     wordsReadByCaller: Bool = false) -> Item? {
        let picture = entry.hasPicture ? picture : nil
        if let picture {
            do { try pictures.keep(picture, for: entry.id) } catch { return nil }
        }
        let item = Self.item(from: entry).item
        if picture != nil { item.imageURLString = Item.ownPicture }
        context.insert(item)
        if let collection { item.file(in: collection) }
        if !saver.save(context) {
            if (try? inbox.save(entry, picture: picture)) != nil {
                // Survives the app being closed. The next drain sees it's already here.
                unsaved[entry.id] = entry
            } else if picture != nil {
                // It would be gone the next time. The person still has the picture, so it's better to say so now.
                if let collection { item.takeOut(of: collection) }
                context.delete(item)
                Task { [pictures] in await pictures.remove(entry.id) }
                return nil
            }
        }
        if wordsReadByCaller { readByCaller.insert(item.id) }
        process(item, in: context)
        return item
    }

    /// Reads the post again because the person asked to.
    func reparse(_ item: Item, in context: ModelContext) {
        startOver(item)
        item.status = .pending
        (item.readFailures, item.readFailedAt) = (0, nil)
        process(item, in: context)
    }

    /// The save's page came on screen, which ends its hold.
    func showing(_ item: Item, in context: ModelContext) {
        onScreen.insert(ObjectIdentifier(item))
        readImported(item, in: context)
    }

    /// The save's page went away.
    func left(_ item: Item) {
        onScreen.remove(ObjectIdentifier(item))
    }

    /// Words from a picture have just arrived. Unless its page is open, they wait for that.
    private func hold(_ item: Item) {
        if !onScreen.contains(ObjectIdentifier(item)) { item.isHeld = true }
    }

    /// Reads a save that was held, or that came from Instagram's file, now that someone is looking at it. One from the file
    /// is read once each time the app is opened, since Instagram may say no.
    func readImported(_ item: Item, in context: ModelContext) {
        if item.isHeld {
            item.isHeld = false
            saver.save(context)
            return readReleased(item, in: context)
        }
        guard item.importID != nil, item.readAt == nil, item.status == .parsed, item.sourceURL != nil,
              opened.insert(item.id).inserted else { return }
        reparse(item, in: context)
    }

    /// The reading a held save didn't get: its link, or else AI for words that are all there is.
    private func readReleased(_ item: Item, in context: ModelContext) {
        // One still being read is seen to when that ends.
        guard !inFlight.contains(item.id) else { return }
        if item.sourceURL != nil, item.readAt == nil {
            reparse(item, in: context)
        } else if deepReader?.isAutomatic == true {
            process(item, alreadyRead: true, in: context)
        }
    }

    /// Files an item under another category and reads it again, so the details that category needs fill in.
    func move(_ item: Item, to category: ItemCategory, in context: ModelContext) {
        withAnimation { item.category = category }
        item.categoryIsChosen = true
        reparse(item, in: context)
    }

    /// Reads one item on a server because the person asked to. Throws `DeepReader.Failure`.
    func deepRead(_ item: Item, in context: ModelContext) async throws {
        guard let deepReader else { throw DeepReader.Failure.unavailable }
        let category = item.category
        let better = try await deepReader.read(SmartExtractor.input(for: item.parsed), category: category == .idea ? nil : category)
        // Moved while this was on its way: that reads the post again itself.
        guard !item.isDeleted, item.modelContext != nil, item.category == category else { return }
        withAnimation(.snappy) { item.apply(SmartExtractor.combine(better, over: item.parsed)) }
        if item.category == .place { await Self.resolveCoordinates(for: item, locate: locate) }
        saver.save(context)
    }

    /// Adds words the site didn't pass on, then reads the item again.
    /// - Parameter origin: where they come from, if not from the person.
    func addCaption(_ text: String, from origin: WordsOrigin? = nil, to item: Item, in context: ModelContext) {
        let caption = SharedInvite.withoutSecrets(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caption.isEmpty else { return }
        item.rawText = item.rawText.isEmpty ? caption : "\(caption)\n\n\(item.rawText)"
        item.mix(in: origin)
        item.wordsAreAdded = true
        // Whatever the page gave was too little to protect from the caption.
        item.readAt = nil
        saver.save(context)
        reparse(item, in: context)
    }

    /// The words in a screenshot the person chose for this save.
    /// A save with no cover keeps the screenshot as one.
    /// - Parameter picture: a small copy of it.
    func addScreenshot(_ text: String, picture: Data?, to item: Item, in context: ModelContext) {
        giveCover(picture, to: item)
        addCaption(text, to: item, in: context)
    }

    /// Keeps a picture the person chose as the save's cover, if it has none.
    private func giveCover(_ picture: Data?, to item: Item) {
        if item.imageURLString == nil, let picture, (try? pictures.keep(picture, for: item.id)) != nil {
            item.imageURLString = Item.ownPicture
        }
    }

    /// Sends what was held back until there was a yes. `except` is an item already being read by hand.
    func readWaiting(except: UUID? = nil, in context: ModelContext) {
        let ids = waiting.subtracting([except].compactMap { $0 })
        waiting = []
        guard !ids.isEmpty else { return }
        for item in (try? context.saves()) ?? [] where ids.contains(item.id) && item.status != .pending {
            // One whose link hasn't been reached still needs that too.
            process(item, alreadyRead: item.status == .parsed, in: context)
        }
    }

    /// The same post shared twice is one item, not two.
    private static func existing(_ url: URL?, in context: ModelContext, where isWanted: (Item) -> Bool = { _ in true }) -> Item? {
        guard let key = PostIdentity.key(for: url) else { return nil }
        // The store finds the few it could be. Going through the whole library here would add up when hundreds come together.
        var few: [Item]?
        if let part = PostIdentity.commonPart(of: url) {
            few = try? context.saves(FetchDescriptor(predicate: #Predicate<Item> { $0.sourceURLString?.localizedStandardContains(part) == true }))
        }
        return (few ?? (try? context.saves()))?.first { PostIdentity.key(for: $0.sourceURL) == key && $0.takesShares && isWanted($0) }
    }

    /// The item already here for the post a short link turned out to lead to. Nil if the new one has been
    /// opened or changed in the meantime: then it stays, rather than vanish from under someone. A name is no such
    /// change, since the share sheet asks for one, and it goes along, as does a collection chosen there.
    /// An item with a picture of its own stays too, or the picture would be lost. Also nil if either is being
    /// deleted, since nobody asked for that one back.
    private static func earlier(than item: Item, at url: URL?, in context: ModelContext) -> Item? {
        guard !PostIdentity.namesPost(item.sourceURL), PostIdentity.namesPost(url),
              !item.hasOwnPicture, item.lastOpenedAt == nil, item.plannedFor == nil, !item.isFavorite, !item.isDone,
              !item.recipeIsEdited,
              (item.collections ?? []).allSatisfy({ CollectionUse.didArrive(item.id, in: $0.id) }), UndoableDelete.pendingID != item.id else { return nil }
        let id = item.id
        return existing(url, in: context) { $0.id != id && $0.id != UndoableDelete.pendingID }
    }

    private func saveAgain(_ item: Item, input: ShareInput, note: String?, name: String? = nil, category: ItemCategory?, at date: Date, in context: ModelContext) {
        // Just deleted, and wanted after all.
        if undoableDelete?.pending?.id == item.id { undoableDelete?.undo() }
        // One from an import with no date is as new as the import, though it may have been shared here before that.
        item.firstSavedAt = min(item.firstSavedAt ?? date, date)
        item.createdAt = max(item.createdAt, date)
        item.restingUntil = nil
        Self.addNote(note, to: item)
        if let name, name != item.title {
            // Two names of their own: neither is lost.
            if item.titleIsEdited { Self.addNote(name, to: item) } else { item.rename(to: name) }
        }
        var needsReading = item.status == .failed
        // Until now it was one of hundreds. This one they want.
        if item.importID != nil, item.readAt == nil { needsReading = true }
        // Sent from Instagram without its link the first time.
        if item.sourceURL == nil, let url = input.url {
            item.sourceURLString = url.absoluteString
            needsReading = true
        }
        if let text = input.text, !TextTools.contains(item.rawText, text) {
            if ReadQuality.needsCaption(item.parsed) {
                addCaption(text, from: input.origin, to: item, in: context)
            } else {
                item.mix(in: input.origin)
                item.rawText = [item.rawText, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
                needsReading = needsReading || ReadQuality.assess(item.parsed) != .complete
            }
        }
        if let category, category != item.category {
            move(item, to: category, in: context)
        } else if needsReading {
            reparse(item, in: context)
        }
    }

    /// The person asked, so earlier readings that never ended don't count.
    private func startOver(_ item: Item) {
        if !inFlight.contains(item.id) { attempts.ended(item.id) }
    }

    private static func addNote(_ note: String?, to item: Item) {
        guard let note, !note.isEmpty, item.note?.contains(note) != true else { return }
        item.note = [item.note, note].compactMap { $0 }.joined(separator: "\n")
    }

    /// `isGuess` means nobody has seen the item's category yet, so a closer look may still change it.
    @discardableResult
    private func process(_ item: Item, alreadyRead: Bool = false, isGuess: Bool = false, in context: ModelContext) -> Task<Void, Never>? {
        guard !inFlight.contains(item.id) else { return nil }
        attempts.began(item.id)
        inFlight.insert(item.id)
        isProcessing = true
        let id = item.id, category = item.category, text = item.rawText
        let input = ShareInput(url: item.sourceURL, text: text.isEmpty ? nil : text, origin: item.origin)
        let snapshot = alreadyRead ? item.parsed : nil
        // Without `readAt`, it's a guess from the shared text alone.
        let isSettled = item.categoryIsChosen || (item.readAt != nil && !isGuess && category != .idea)
        let override = isSettled ? category : nil
        // Nobody has seen these words, so until the save is opened they open no link and go nowhere.
        let isHeld = item.isHeld
        // Nothing to ask a server for when the person wrote the recipe.
        let reader = isHeld || category == .recipe && item.recipeIsEdited ? nil : deepReader

        return Task {
            let extractor = SmartExtractor(pipeline: isHeld ? ExtractionPipeline(fetcher: nil) : pipeline)
            var reading: Reading
            if let snapshot {
                reading = Reading(item: await extractor.refine(snapshot, categoryOverride: override, deepReader: reader))
            } else {
                reading = await extractor.extract(input, categoryOverride: override, deepReader: reader)
            }
            inFlight.remove(id)
            isProcessing = !inFlight.isEmpty
            defer { readUnreached(in: context) }
            // Only once the result is stored, so a crash while using it counts too. If it's being read again by
            // now, that reading is the one to finish.
            defer { if !inFlight.contains(id) { attempts.ended(id) } }
            guard !item.isDeleted, item.modelContext != nil else { return }
            // Moved, or saved again with more text or its link, while it was being read: what came back is out of date.
            let isOutdated = item.category != category || item.rawText != text || item.sourceURL != input.url || (item.categoryIsChosen && override == nil)
            guard !isOutdated else {
                attempts.ended(id)
                process(item, in: context)
                return
            }
            // A caption sent from Instagram has no link to say where it came from, but we know.
            if reading.item.platform == .text { reading.item.platform = item.platform }
            // There was nothing to read, so nothing to name it after either. A link in a picture is no name for it.
            if input.url == nil && text.isEmpty || isHeld && item.hasOwnPicture && input.normalized().text == nil { reading.item.title = item.title }
            // The file from Instagram said whose it is, which is more than the link does.
            if item.importID != nil, SaveName.isMissing(in: reading.item) { reading.item.title = item.title }
            if let earlier = Self.earlier(than: item, at: reading.item.sourceURL, in: context) {
                // The page's own words are only news to an item that never got them.
                let (words, origin) = ReadQuality.needsCaption(earlier.parsed) ? (reading.item.rawText, reading.item.origin) : (text, input.origin)
                var gave = given.latest.last { $0.item == id } ?? Given(entry: id, item: id)
                gave.item = earlier.id
                // The collection the share put it in is still the sheet's to take back, if it's new to the earlier save too.
                let isSheets = gave.had == item.collectionIDs && !(gave.collection.map(earlier.collectionIDs.contains) ?? false)
                noting(&gave, on: earlier) {
                    saveAgain(earlier, input: ShareInput(text: words.isEmpty ? nil : words, origin: origin), note: item.note,
                              name: item.titleIsEdited ? item.title : nil, category: item.categoryIsChosen ? item.category : nil, at: item.createdAt, in: context)
                }
                for collection in item.collections ?? [] { earlier.file(in: collection) }
                gave.had = isSheets ? earlier.collectionIDs : nil
                remember(gave)
                // The short link may have waited offline while the post was saved another way.
                earlier.firstSavedAt = [earlier.firstSavedAt, item.firstSavedAt].compactMap { $0 }.min()
                // Goes last: its note, text and category are with the earlier one by now.
                UndoableDelete.erase([item], in: context, saver: saver)
                if saver.save(context) { given.keep() }
                return
            }
            if !isHeld, deepReader?.isWaitingForAnswer == true, ReadQuality.assess(reading.item) != .complete { waiting.insert(id) }
            // A held one hasn't been read yet, as far as opening it goes.
            item.apply(reading.item, keepCategory: override != nil, reachedLink: reading.reachedLink && !isHeld, isFinal: isHeld || reading.isFinal)
            if !isHeld, !reading.isFinal, network.isOnline {
                item.readFailures += 1
                item.readFailedAt = .now
            }
            // Now, while the address still works.
            let picture = item.imageURL
            Task {
                await ImageStore.shared.fetch(id, from: picture)
                if !readByCaller.contains(id), let words = await ImageStore.shared.readWords(of: id) { use(words, from: item, in: context) }
            }
            if !isHeld, item.category == .place { await Self.resolveCoordinates(for: item, locate: locate) }
            saver.save(context)
            // Opened while this was going on.
            if isHeld, !item.isHeld { readReleased(item, in: context) }
        }
    }

    /// The text in a save's own picture, if nothing was read from it before: whoever shared it may not have waited for that.
    func use(_ words: PictureWords, from item: Item, in context: ModelContext) {
        guard !item.isDeleted, item.modelContext != nil, item.hasOwnPicture, item.rawText.isEmpty else { return }
        let caption = ScreenshotText.caption(from: words.text.components(separatedBy: "\n"))
        guard !caption.isEmpty else { return }
        addPictureText(caption, to: item, in: context)
    }

    /// Adds the words read in a save's picture to one that had none.
    func addPictureText(_ text: String, to item: Item, in context: ModelContext) {
        // These are all its words, unless the person wrote a recipe for it.
        if !item.recipeIsEdited { item.origin = .picture }
        hold(item)
        addCaption(text, from: .picture, to: item, in: context)
    }

    /// Pictures whose words, read already, gave nothing to add. Not looked at again until the next launch.
    private var nothingRead: Set<UUID> = []

    /// For pictures whose reading ended after the app was closed, or just before.
    func useWordsAlreadyRead(in context: ModelContext) async {
        let own = Item.ownPicture
        let bare = (try? context.fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.imageURLString == own && $0.rawText == "" }))) ?? []
        let unknown = bare.filter { !nothingRead.contains($0.id) }
        guard !unknown.isEmpty else { return }
        let ids = unknown.map(\.id), pictures = pictures
        let words = await Task.detached(priority: .utility) { pictures.words(for: ids) }.value
        var taken = 0
        for (id, item) in zip(ids, unknown) {
            guard let words = words[id], !item.isDeleted, item.modelContext != nil else { continue }
            use(words, from: item, in: context)
            if item.rawText.isEmpty {
                nothingRead.insert(id)
                continue
            }
            taken += 1
            if taken % 10 == 0 {
                // Lets the list scroll.
                try? await Task.sleep(for: .milliseconds(10))
                if Task.isCancelled { return }
            }
        }
    }

    func use(_ words: PictureWords, from id: UUID, in context: ModelContext) {
        let found = try? context.fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.id == id })).first
        if let found { use(words, from: found, in: context) }
    }

    static func placeholderTitle(for input: ShareInput) -> String {
        if let text = input.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(60))
        }
        if let url = input.url { return ExtractionPipeline.placeholderTitle(for: url) }
        return "New item"
    }

    /// Finds a map pin for places that only came with a name ("Joe's Pizza, Brooklyn").
    static func resolveCoordinates(for item: Item, locate: (PlaceDetails) async -> PlaceDetails? = { await InboxProcessor.located($0) }) async {
        guard let place = item.details.place, place.latitude == nil, let found = await locate(place) else { return }
        // Read again: the details may have been edited or replaced during the search.
        guard !item.isDeleted, item.modelContext != nil else { return }
        var details = item.details
        guard details.place?.searchQuery == place.searchQuery else { return }
        details.place = found
        item.details = details
    }

    /// The place with its pin. Nil if there's no such place, or no connection.
    static func located(_ place: PlaceDetails) async -> PlaceDetails? {
        guard let query = place.searchQuery else { return nil }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        guard let mapItem = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        var place = place
        let coordinate = mapItem.placemark.coordinate
        place.latitude = coordinate.latitude
        place.longitude = coordinate.longitude
        if place.address == nil { place.address = mapItem.placemark.title }
        if place.city == nil { place.city = mapItem.placemark.locality }
        return place
    }
}
