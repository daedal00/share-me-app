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
        case failed
    }

    var phase: Phase = .reading
    var preview: ParsedItem? {
        didSet { glance = preview.map { Glance($0) } }
    }
    private(set) var glance: Glance?
    var category: ItemCategory?
    /// The page hasn't said anything yet. If it can't be reached now, the app finds out later.
    var isLooking = true
    var note = ""
    var userChangedCategory = false

    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}

    /// The post is safe, but the note and category aren't stored.
    var changesFailed = false

    private var entry: InboxEntry?
    /// What the page said, once it has been read.
    private var reading: Reading?
    /// Done or Cancel was tapped. The page may still be on its way, and must not change anything any more.
    private var isFinished = false
    private let inbox: SharedInbox
    private let pipeline: ExtractionPipeline

    /// Extensions have limited time, so the page gets a short budget.
    init(inbox: SharedInbox = .forAppGroup(Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String),
         pipeline: ExtractionPipeline = ExtractionPipeline(fetcher: MetadataFetcher(timeout: 6))) {
        self.inbox = inbox
        self.pipeline = pipeline
    }

    func start(with items: [NSExtensionItem]) async {
        let shared = await Self.readInput(from: items)
        await save(shared.input, picture: shared.picture)
    }

    /// `picture` is a small copy of one that was shared by itself.
    func save(_ input: ShareInput, picture: Data? = nil) async {
        guard !isFinished else { return }
        guard input.url != nil || !(input.text ?? "").isEmpty || picture != nil else {
            phase = .failed
            return
        }

        // 1. Save the raw share immediately: nothing is lost even if parsing is slow or fails.
        let entry = InboxEntry(input: input, hasPicture: picture != nil)
        do { try inbox.save(entry, picture: picture) } catch { phase = .failed; return }
        self.entry = entry

        // Instant guess from the shared text alone, so the sheet never looks empty.
        sort()
        phase = .saved

        // 2. Enrich with page metadata.
        let reading = await pipeline.read(input)
        guard !isFinished else { return }
        self.reading = reading
        isLooking = !reading.isFinal
        sort()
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

    func select(_ category: ItemCategory) {
        userChangedCategory = true
        self.category = category
        sort()
    }

    func done() {
        if var entry {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.note = trimmed.isEmpty ? nil : trimmed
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

    /// Reads URLs, text and pictures from whatever the host app shared.
    static func readInput(from items: [NSExtensionItem]) async -> (input: ShareInput, picture: Data?) {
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
        // On their own: read the text in them, and keep the first. When there's a link, the picture is just its preview.
        var picture: Data?
        let isAlone = texts.isEmpty
        if url == nil, ShareInput(text: texts.joined(separator: "\n")).normalized().url == nil {
            for provider in images.prefix(isAlone ? 4 : 1) {
                guard let data = await imageData(from: provider) else { continue }
                if picture == nil { picture = await Task.detached(priority: .userInitiated) { PictureLoader.ownCopy(of: data) }.value }
                if isAlone, let found = await ScreenshotReader.text(in: data) { texts.append(found) }
            }
        }
        var unique: [String] = []
        for text in texts where !unique.contains(text) { unique.append(text) }
        let text = unique.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let input = ShareInput(url: url, text: text.isEmpty ? nil : text).normalized()
        // The text in a screenshot can have a link too.
        return (input, input.url == nil ? picture : nil)
    }

    /// Mapped, not loaded: a photo can be larger than the memory a share sheet gets. The system deletes the file
    /// afterwards, but what's mapped stays readable until it's let go.
    private static func imageData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { file, _ in
                continuation.resume(returning: file.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) })
            }
        }
    }
}
