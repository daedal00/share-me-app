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
    var note = ""
    /// What they call it, if they were asked.
    var name = ""
    /// Nothing that was shared says what it is, so there's a question for it. It goes nowhere while there's an answer in it.
    var asksName: Bool { hasLooked && (glance?.isUnnamed == true || !name.isEmpty) }
    var userChangedCategory = false

    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}

    /// The post is safe, but the name, note and category aren't stored.
    var changesFailed = false

    /// What was shared, kept for another try.
    private var items: [NSExtensionItem] = []
    private var entry: InboxEntry?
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
        self.pipeline = pipeline
        self.readText = readText
    }

    func start(with items: [NSExtensionItem]) async {
        self.items = items
        let shared = await Self.readInput(from: items)
        // When there's a link, the picture is just its preview.
        guard shared.input.url == nil else { return await save(shared.input) }
        // On their own: keep the first, and read the text in them.
        let isAlone = (shared.input.text ?? "").isEmpty
        var texts: [String] = []
        /// Why a picture couldn't be had.
        var lost: Error?
        for provider in shared.pictures.prefix(isAlone ? 4 : 1) {
            let data: Data
            do { data = try await Self.imageData(from: provider) } catch {
                lost = error
                continue
            }
            if entry == nil, let picture = await Task.detached(priority: .userInitiated, operation: { PictureLoader.ownCopy(of: data) }).value {
                guard !isFinished else { return }
                // Reading takes a while and a lot of memory. Whatever happens then, the picture is safe.
                do { try store(shared.input, picture: picture) } catch {
                    phase = .unsaved(Unsaved(error))
                    return
                }
            }
            if isAlone, let found = await readText(data), !texts.contains(found) { texts.append(found) }
            guard !isFinished else { return }
        }
        if entry == nil, isAlone, texts.isEmpty, let lost {
            phase = .unsaved(Unsaved(lost))
            return
        }
        // The text in a screenshot can have a link too.
        await save(texts.isEmpty ? shared.input : ShareInput(text: texts.joined(separator: "\n")).normalized())
    }

    /// Puts what's shared in the inbox, or changes what's there already. Throws if it isn't there.
    private func store(_ input: ShareInput, picture: Data?) throws {
        let isThere = entry != nil
        var entry = entry ?? InboxEntry(input: input, hasPicture: picture != nil)
        entry.input = input
        // A link brings its own.
        let losesPicture = isThere && entry.hasPicture && input.url != nil
        if losesPicture { entry.hasPicture = false }
        do {
            try inbox.save(entry, picture: picture)
            if losesPicture { inbox.removePicture(of: entry.id) }
        } catch {
            guard isThere else { throw error }
        }
        self.entry = entry // stored again with Done, if it couldn't be now
    }

    /// `picture` is a small copy of one that was shared by itself.
    func save(_ input: ShareInput, picture: Data? = nil) async {
        guard !isFinished else { return }
        // 1. Save the raw share immediately: nothing is lost even if parsing is slow or fails.
        guard input.url != nil || !(input.text ?? "").isEmpty || picture != nil || entry != nil else {
            phase = .failed
            return
        }
        do { try store(input, picture: picture) } catch {
            phase = .unsaved(Unsaved(error))
            return
        }

        // Instant guess from the shared text alone, so the sheet never looks empty.
        sort()
        phase = .saved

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
        var parsed = ExtractionPipeline.parse(input: entry.input, metadata: reading?.metadata,
                                              categoryOverride: userChangedCategory ? category : nil)
        if entry.isOnlyPicture { parsed.title = InboxEntry.pictureTitle }
        var shown = parsed
        // Only for the sheet: the file is gone once the app has it.
        if entry.hasPicture { shown.imageURL = inbox.pictureURL(for: entry.id) }
        preview = shown
        category = parsed.category
        // Without the page this is only a guess. Leaving it out tells the app to read the post itself.
        self.entry?.parsed = reading?.isFinal == true ? parsed : nil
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
    }

    func done() {
        if var entry {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.note = trimmed.isEmpty ? nil : trimmed
            entry.name = SaveName.typed(name)
            entry.categoryOverride = userChangedCategory ? category : nil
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
        if let entry { inbox.remove(entry.id) }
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
