import UIKit
import SwiftUI
import UniformTypeIdentifiers
import ShareMeKit

/// Entry point of the share extension. Hosts a SwiftUI sheet.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        model.onFinish = { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        model.onCancel = { [weak self] in
            self?.extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
        }

        let host = UIHostingController(rootView: ShareSheetView(model: model).tint(Color.accentText))
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.start(with: items) }
    }

    /// Swiped away: what was typed a moment ago is stored now.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.store()
    }
}

/// State for the share sheet: save first, then enrich.
@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case reading
        case saved
        /// There was nothing here to save.
        case failed
        /// There was, and it couldn't be saved.
        case unsaved(Unsaved)
    }

    enum Unsaved: Equatable {
        /// There's no App Group. Trying again won't help.
        case noInbox
        case full, other

        init(_ error: Error) {
            var next: NSError? = error as NSError
            while let error = next {
                if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteOutOfSpaceError { self = .full; return }
                if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { self = .full; return }
                next = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
            self = error is SharedInbox.Missing ? .noInbox : .other
        }
    }

    var phase: Phase = .reading
    var preview: ParsedItem? {
        didSet { glance = preview.map { Glance($0) } }
    }
    private(set) var glance: Glance?
    var category: ItemCategory?
    /// The page hasn't said anything yet. If it can't be reached now, the app finds out later.
    var isLooking = true
    /// The page has had its chance to say what this is, whether it could be reached or not.
    private var hasLooked = false
    var note = "" {
        didSet { if note != oldValue { storeSoon() } }
    }
    /// What they call it, if they were asked.
    var name = "" {
        didSet { if name != oldValue { storeSoon() } }
    }
    /// Waits for the typing to pause. Nil when there's nothing left to store.
    @ObservationIgnored private var unstored: Task<Void, Never>?
    /// Nothing that was shared says what it is, so there's a question for it. It goes nowhere while there's an answer in it.
    /// One name for several pictures would be wrong for most of them.
    var asksName: Bool { others.isEmpty && hasLooked && (glance?.isUnnamed == true || !name.isEmpty) }
    /// Words were read in the picture the sheet shows.
    var pictureHasWords: Bool { entry?.hasPicture == true && entry?.input.origin == .picture }
    /// How many of the shared pictures are saved, each by itself, and how many couldn't be.
    private(set) var savedPictures = 0
    private(set) var missedPictures = 0
    var userChangedCategory = false

    /// The collections offered, and the one chosen, if any.
    let collections: [CollectionChoice]
    private(set) var collectionID: UUID?

    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}

    /// The post is safe, but the name, note and category aren't stored.
    var changesFailed = false

    /// What was shared, kept for another try.
    private var items: [NSExtensionItem] = []
    /// What the sheet shows.
    private var entry: InboxEntry?
    /// The other pictures that were shared with it.
    private var others: [InboxEntry] = []
    private var all: [InboxEntry] { [entry].compactMap { $0 } + others }
    /// What the page said, once it has been read.
    private var reading: Reading?
    /// Done or Cancel was tapped. The page may still be on its way, and must not change anything any more.
    private var isFinished = false
    private let inbox: SharedInbox
    private let pipeline: ExtractionPipeline
    private let readText: @MainActor (Data) async -> String?

    /// Extensions have limited time, so the page gets a short budget.
    init(inbox: SharedInbox = .forAppGroup(Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String),
         pipeline: ExtractionPipeline = ExtractionPipeline(fetcher: MetadataFetcher(timeout: 6)),
         readText: @escaping @MainActor (Data) async -> String? = { await ScreenshotReader.text(in: $0) }) {
        self.inbox = inbox
        collections = inbox.collectionChoices()
        self.pipeline = pipeline
        self.readText = readText
    }

    func start(with items: [NSExtensionItem]) async {
        self.items = items
        let shared = await Self.readInput(from: items)
        // When there's a link, the picture is just its preview.
        guard shared.input.url == nil else { return await save(shared.input) }
        // Each is a save of its own. They're all stored before any is read: reading takes a while and a lot of memory.
        let isAlone = (shared.input.text ?? "").isEmpty
        var stored: [(provider: NSItemProvider, id: UUID)] = []
        var missed = 0
        /// Why a picture couldn't be saved.
        var lost: Error?
        for provider in shared.pictures.prefix(4) {
            do {
                let data = try await Self.imageData(from: provider)
                guard let picture = await Task.detached(priority: .userInitiated, operation: { PictureLoader.ownCopy(of: data) }).value else {
                    missed += 1
                    continue
                }
                guard !isFinished else { return }
                // The sheet shows the first one only.
                let new = try put(shared.input, in: nil, picture: picture, isUnseen: entry != nil)
                if entry == nil { entry = new } else { others.append(new) }
                stored.append((provider, new.id))
            } catch {
                missed += 1
                lost = error
            }
            guard !isFinished else { return }
        }
        if entry == nil, let lost {
            phase = .unsaved(Unsaved(lost))
            return
        }
        savedPictures = stored.count
        missedPictures = missed
        // Stored is saved: Done works while their text is still being read.
        if entry != nil {
            sort()
            phase = .saved
        }
        var text: String?
        for (provider, id) in isAlone ? stored : [] {
            guard let data = try? await Self.imageData(from: provider) else { continue }
            let found = await readText(data)
            guard !isFinished else { return }
            guard let found else { continue }
            // The first is changed below, with the rest of what the sheet does.
            if id == entry?.id { text = found } else if let index = others.firstIndex(where: { $0.id == id }) {
                others[index] = (try? put(ShareInput(text: found, origin: .picture).normalized(), in: others[index])) ?? others[index]
            }
        }
        // The text in a screenshot can have a link too.
        await save(text.map { ShareInput(text: $0, origin: .picture).normalized() } ?? shared.input)
    }

    /// Puts `input` in the inbox, in an entry that's there already or in a new one. Throws if a new one can't be
    /// stored. One that's there and can't be changed now is stored again with Done.
    private func put(_ input: ShareInput, in old: InboxEntry?, picture: Data? = nil, isUnseen: Bool = false) throws -> InboxEntry {
        var entry = old ?? InboxEntry(input: input, hasPicture: picture != nil)
        if isUnseen { entry.isUnseen = true }
        entry.input = input
        // What was shared stays, whatever is read in it. An invite is a key, so a picture of one isn't kept.
        let losesPicture = old?.hasPicture == true && input.holdsInvite && !entry.isUnseen
        if losesPicture { entry.hasPicture = false }
        do {
            try inbox.save(entry, picture: picture)
            if losesPicture { inbox.removePicture(of: entry.id) }
        } catch {
            guard old != nil else { throw error }
        }
        return entry
    }

    /// `picture` is a small copy of one that was shared by itself.
    func save(_ input: ShareInput, picture: Data? = nil) async {
        guard !isFinished else { return }
        // 1. Save the raw share immediately: nothing is lost even if parsing is slow or fails.
        guard input.url != nil || !(input.text ?? "").isEmpty || picture != nil || entry != nil else {
            phase = .failed
            return
        }
        do { entry = try put(input, in: entry, picture: picture) } catch {
            phase = .unsaved(Unsaved(error))
            return
        }

        // Instant guess from the shared text alone, so the sheet never looks empty.
        sort()
        phase = .saved
        // The app opens an invite. There's nothing to read.
        guard !input.holdsInvite else {
            isLooking = false
            return
        }

        // A link in a picture isn't opened until the save is. The app gets what the words say.
        if let entry = self.entry, entry.hasLinkInPicture {
            isLooking = false
            hasLooked = true
            try? inbox.save(entry)
            return
        }

        // 2. Enrich with page metadata.
        let reading = await pipeline.read(input)
        guard !isFinished else { return }
        self.reading = reading
        isLooking = !reading.isFinal
        sort()
        hasLooked = true
        if let entry = self.entry { try? inbox.save(entry) }
    }

    /// Works out the details for the chosen category from what's known so far.
    private func sort() {
        guard let entry else { return }
        var words = entry.input
        if entry.hasLinkInPicture { words.url = nil }
        var parsed = ExtractionPipeline.parse(input: words, metadata: reading?.metadata,
                                              categoryOverride: userChangedCategory ? category : nil)
        if entry.hasPicture, words.text?.isEmpty != false { parsed.title = InboxEntry.pictureTitle }
        var shown = parsed
        if entry.hasLinkInPicture {
            // Not even a second link among the words.
            shown.sourceURL = nil
            (parsed.sourceURL, parsed.platform) = (entry.input.url, SourcePlatform.detect(from: entry.input.url))
        }
        // Only for the sheet: the file is gone once the app has it.
        if entry.hasPicture { shown.imageURL = inbox.pictureURL(for: entry.id) }
        preview = shown
        category = parsed.category
        // Without the page this is only a guess. Leaving it out tells the app to read the post itself.
        self.entry?.parsed = entry.hasLinkInPicture || reading?.isFinal == true ? parsed : nil
    }

    /// Only for a save that failed, so nothing is there twice.
    func tryAgain() async {
        guard case .unsaved = phase else { return }
        phase = .reading
        await start(with: items)
    }

    func select(_ category: ItemCategory) {
        userChangedCategory = true
        self.category = category
        sort()
        keep()
    }

    /// Chooses a collection, or takes the choice back. Stored at once, so it stays when the sheet is swiped away.
    func choose(_ id: UUID) {
        guard !isFinished else { return }
        collectionID = collectionID == id ? nil : id
        entry?.collectionID = collectionID
        for index in others.indices { others[index].collectionID = collectionID }
        keep()
    }

    private func storeSoon() {
        unstored?.cancel()
        unstored = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { keep() }
        }
    }

    /// For when the sheet goes away. With nothing new it writes nothing, so an entry the app has taken in stays gone.
    func store() {
        if unstored != nil { keep() }
    }

    /// Stores what they've added, so it stays when the sheet is swiped away. If it can't be written now, Done tries again.
    private func keep() {
        unstored?.cancel()
        unstored = nil
        guard !isFinished else { return }
        addChanges()
        for entry in all { try? inbox.save(entry) }
    }

    /// Puts the name, note and category into the entries, so whatever writes them next has these too.
    private func addChanges() {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        func add(to entry: inout InboxEntry) {
            entry.note = trimmed.isEmpty ? nil : trimmed
            entry.name = SaveName.typed(name)
            entry.categoryOverride = userChangedCategory ? category : nil
        }
        if entry != nil { add(to: &entry!) }
        for index in others.indices { add(to: &others[index]) }
    }

    func done() {
        addChanges()
        for entry in all {
            do { try inbox.save(entry) } catch {
                changesFailed = true
                return
            }
        }
        isFinished = true
        onFinish()
    }

    func cancel() {
        isFinished = true
        for entry in all { inbox.remove(entry.id) }
        onCancel()
    }

    /// Finds URLs, text and pictures in whatever the host app shared.
    static func readInput(from items: [NSExtensionItem]) async -> (input: ShareInput, pictures: [NSItemProvider]) {
        var url: URL?
        var texts: [String] = []
        var images: [NSItemProvider] = []
        for item in items {
            if let content = item.attributedContentText?.string, !content.isEmpty { texts.append(content) }
            for provider in item.attachments ?? [] {
                if url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let value = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) {
                    if let found = value as? URL, !found.isFileURL { url = found }
                    else if let data = value as? Data, let found = URL(dataRepresentation: data, relativeTo: nil) { url = found }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let value = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) {
                    if let string = value as? String { texts.append(string) }
                    else if let data = value as? Data, let string = String(data: data, encoding: .utf8) { texts.append(string) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    images.append(provider)
                }
            }
        }
        var unique: [String] = []
        for text in texts where !unique.contains(text) { unique.append(text) }
        let text = unique.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (ShareInput(url: url, text: text.isEmpty ? nil : text).normalized(), images)
    }

    /// Mapped, not loaded: a photo can be larger than the memory a share sheet gets. The system deletes the file
    /// afterwards, but what's mapped stays readable until it's let go.
    private static func imageData(from provider: NSItemProvider) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { file, error in
                continuation.resume(with: Result {
                    guard let file else { throw error ?? CocoaError(.fileReadUnknown) }
                    return try Data(contentsOf: file, options: .alwaysMapped)
                })
            }
        }
    }
}
