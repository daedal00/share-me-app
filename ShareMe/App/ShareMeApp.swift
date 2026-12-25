import ShareMeKit
import SwiftUI
import SwiftData
import UserNotifications

@main
struct ShareMeApp: App {
    @State private var store: ProStore
    @State private var deepReader: DeepReader
    @State private var processor: InboxProcessor
    @State private var saver: LibrarySaver
    @State private var imports = SampleData.pictureImport()
    @State private var savesImport: SavesImport
    @State private var undoableDelete: UndoableDelete
    @State private var widget: CollectionWidget
    @State private var instagram: InstagramInbox
    @State private var router: NotificationRouter
    @State private var suggestions: SuggestionStore
    @State private var sharing: Sharing
    @State private var library: Result<ModelContainer, Error>

    init() {
        Appearance.apply()
        let library = Result { try LibraryStore.open() }
        _library = State(initialValue: library)
        if let container = try? library.get() {
            if AppConfig.hasArgument("-seedSampleData") { SampleData.insert(into: container.mainContext) }
            #if DEBUG
            if AppConfig.hasArgument("-showcase") { SampleData.insertShowcase(into: container.mainContext) }
            if AppConfig.hasArgument("-sampleNails") { SampleData.insertNails(into: container.mainContext) }
            if AppConfig.hasArgument("-sampleLinks") { SampleData.insertLinks(into: container.mainContext) }
            if AppConfig.hasArgument("-sampleCollections") { SampleData.insertCollections(into: container.mainContext) }
            if AppConfig.hasArgument("-messyLibrary") { SampleData.insertMessyLibrary(into: container.mainContext) }
            if AppConfig.hasArgument("-samplePlanned") { SampleData.planARecipe(in: container.mainContext) }
            // Before the share sheet's preview, which reads them as it's made.
            if AppConfig.hasArgument("-previewShareSheet") { CollectionChoice.write(to: AppConfig.inbox, from: container.mainContext, shared: [], deleting: nil) }
            #endif
        }
        // Set before launch finishes, or the tap that opened the app is lost.
        let router = NotificationRouter()
        UNUserNotificationCenter.current().delegate = router
        Reminders.setUpCategories()
        Reminders.dropPlansIfSwitchedOff()
        router.context = try? library.get().mainContext
        #if DEBUG
        // Stands in for a tap on a reminder, which a test can't wait for.
        if AppConfig.hasArgument("-tapReminder"), let all = try? router.context?.fetch(FetchDescriptor<ItemCollection>()) {
            router.collectionToOpen = all.first { $0.date != nil && $0.style.view == .map }?.id
        }
        #endif
        _router = State(initialValue: router)
        let store = ProStore()
        let deepReader = DeepReader(store: store)
        _suggestions = State(initialValue: SuggestionStore(store: store))
        _instagram = State(initialValue: InstagramInbox(store: store))
        #if DEBUG
        let sample = AppConfig.isUITesting ? SampleSharing() : nil
        let sharing = Sharing(service: sample ?? SharedCollections(store: store))
        if AppConfig.hasArgument("-openShared") { sharing.toOpen = sample?.first }
        if AppConfig.hasArgument("-openInvite"), sharing.isOn { sharing.joining = Sharing.Joining(invite: SharedInvite()) }
        // Stands in for a tap on a link.
        if AppConfig.hasArgument("-tapInvite"), let link = sharing.service.linkSites.first.flatMap({ SharedInvite().link(on: $0) }) { sharing.openLink(link) }
        #else
        let sharing = Sharing(service: SharedCollections(store: store))
        #endif
        _sharing = State(initialValue: sharing)
        _store = State(initialValue: store)
        _deepReader = State(initialValue: deepReader)
        let saver = LibrarySaver()
        let undoableDelete = UndoableDelete(saver: saver)
        _saver = State(initialValue: saver)
        _savesImport = State(initialValue: SavesImport(saver: saver))
        _undoableDelete = State(initialValue: undoableDelete)
        _widget = State(initialValue: CollectionWidget.forApp(undoableDelete))
        let processor = InboxProcessor(deepReader: deepReader, saver: saver, undoableDelete: undoableDelete)
        processor.takesInvite = { sharing.open($0) }
        // If they can't be read, the sheet's list is all there is, and no share is left waiting.
        processor.sharedCollections = { sharing.wasAsked ? sharing.collections : nil }
        _processor = State(initialValue: processor)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch library {
                case .success(let container):
                    RootView()
                        .modelContainer(container)
                case .failure(let error):
                    LibraryUnavailableView(error: error) { library = Result { try LibraryStore.open() } }
                }
            }
            .environment(store)
            .environment(deepReader)
            .environment(processor)
            .environment(imports)
            .environment(savesImport)
            .environment(saver)
            .environment(undoableDelete)
            .environment(widget)
            .environment(instagram)
            .environment(router)
            .environment(suggestions)
            .environment(sharing)
            .tint(Color.accentText)
        }
    }
}

/// Shows onboarding once, then the library, and imports new shares whenever the app comes to the foreground.
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(InboxProcessor.self) private var processor
    @Environment(PictureImport.self) private var imports
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(CollectionWidget.self) private var widget
    @Environment(LibrarySaver.self) private var saver
    @Environment(SavesImport.self) private var savesImport
    @Environment(InstagramInbox.self) private var instagram
    @Environment(SuggestionStore.self) private var suggestions
    @Environment(NotificationRouter.self) private var router
    @Environment(Sharing.self) private var sharing
    @State private var sharePreview: ShareModel? = SharePreview.fromLaunchArguments()
    // The share sheet's preview says it itself.
    @State private var sharingIsBroken = AppConfig.inbox.isMissing && !AppConfig.hasArgument("-previewShareSheet")
    @State private var onboarding = AppConfig.isUITesting ? AppConfig.hasArgument("-showOnboarding") : !AppConfig.onboardingDone

    var body: some View {
        ZStack {
            if onboarding {
                OnboardingView { withAnimation(.smooth) { onboarding = false } }
                    .transition(.opacity)
            } else {
                LibraryView()
                    .transition(.opacity)
            }
        }
        .onAppear {
            router.context = context
            processor.drain(into: context)
            widget.watch(context)
            sharePreview?.onFinish = {
                sharePreview = nil
                processor.drain(into: context)
            }
            sharePreview?.onCancel = { sharePreview = nil }
        }
        .task {
            Task.detached(priority: .utility) { ImageStore.shared.protectOlder() }
            await sharing.refresh()
            // Those with a collection chosen have waited for that.
            processor.drain(into: context)
            await collectFromInstagram()
            offerCollections()
            if AppConfig.hasArgument("-importSampleScreenshot") { await SampleData.importScreenshot(with: processor, into: context) }
        }
        // Stops when the app is left, and goes on where it was the next time.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active, !AppConfig.isUITesting else { return }
            await processor.useWordsAlreadyRead(in: context)
            await LibrarySearch.shared.readOldPictures { processor.use($1, from: $0, in: context) }
        }
        // The file with someone's saves, from the Files app or Mail, and the widgets' links.
        .onOpenURL { url in
            guard url.isFileURL else { return router.open(url, duringWelcome: onboarding) }
            Task { await savesImport.receive(url, in: context) }
        }
        .sheet(item: $sharePreview) { model in
            ShareSheetView(model: model)
        }
        .modifier(InvitesOnTop(onboarding: $onboarding))
        .alert("Can’t Get Shares", isPresented: $sharingIsBroken) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(AppInfo.name) can’t receive what you share from other apps. Add links and pictures here instead, and check for an update.")
        }
        .alert("Couldn’t Save", isPresented: Binding(get: { saver.showsProblem }, set: { saver.showsProblem = $0 })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your latest changes aren’t stored yet. Your iPhone may be full. Free up some space, then come back: \(AppInfo.name) tries again when you open it. Until then, don’t close it in the app switcher.")
        }
        .preferredColorScheme(AppConfig.hasArgument("-forceDarkMode") ? .dark : nil)
        .onChange(of: scenePhase) { before, phase in
            switch phase {
            case .active:
                processor.resume()
                processor.drain(into: context)
                Task { await collectFromInstagram() }
                Task { await savesImport.resume(in: context) }
                PictureReader.stalls.startOver()
                ScreenshotReader.stalls.startOver()
                Task { await imports.readAgain(with: processor, in: context) }
                DailyAlerts.clearDelivered()
                CollectionAlerts.refresh(in: context)
                Task {
                    let known = Features.shared.set
                    await Features.shared.refresh()
                    if Features.shared.set != known {
                        CollectionAlerts.refresh(in: context)
                        Reminders.dropPlansIfSwitchedOff()
                    }
                    await suggestions.refresh()
                    await sharing.opened()
                    offerCollections()
                }
            case .inactive:
                // The app can be closed from here without going to the background first.
                processor.pause()
                saver.save(context)
                // On the way back in, that's done once it's active.
                if before == .active { CollectionAlerts.refresh(in: context) }
            case .background:
                processor.pause()
                let isDeleting = undoableDelete.pending != nil || undoableDelete.pendingCollection != nil
                undoableDelete.commit(in: context)
                saver.save(context)
                // One may have come while the app was open.
                DailyAlerts.clearDelivered()
                // Done a moment ago, unless something is gone for good only now.
                if before == .active || isDeleting { CollectionAlerts.refresh(in: context) }
                Reminders.iOSAsked = false
                Task { await Reminders.refreshWeekly(in: context) }
            default: break
            }
            // The sheet is used from other apps, so this is when it has to be up to date.
            if phase != .active { offerCollections() }
            // What changed without the app hearing of it, such as a picture that arrived.
            widget.update(in: context)
        }
    }

    private func offerCollections() {
        // Until it's known which are shared, what was written before holds.
        guard sharing.isKnown else { return }
        CollectionChoice.write(to: AppConfig.inbox, from: context, shared: sharing.collections, deleting: UndoableDelete.pendingCollectionID)
    }

    private func collectFromInstagram() async {
        if await instagram.collect() { processor.drain(into: context) }
    }
}

/// Over everything, so an invite works for someone who has only just got the app.
private struct InvitesOnTop: ViewModifier {
    @Environment(Sharing.self) private var sharing
    @Binding var onboarding: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding { sharing.joining } set: { sharing.joining = $0 }) { joining in
                JoinSheet(invite: joining.invite) { id in
                    AppConfig.onboardingDone = true
                    onboarding = false
                    sharing.show(id)
                }
            }
            .onOpenURL { sharing.openLink($0) }
    }
}

/// Shows the share extension's sheet inside the app, for UI tests and design review.
enum SharePreview {
    @MainActor
    static func fromLaunchArguments() -> ShareModel? {
        guard AppConfig.hasArgument("-previewShareSheet") else { return nil }
        // Nothing can be read, so all there is to go by is the link. Done puts it in the library.
        if AppConfig.hasArgument("-onlyALink") {
            let model = ShareModel(inbox: AppConfig.inbox, pipeline: ExtractionPipeline(fetcher: nil))
            Task { await model.save(ShareInput(url: URL(string: "https://www.instagram.com/reel/C5three/"))) }
            return model
        }
        #if DEBUG
        if AppConfig.hasArgument("-shareFails") { return failing() }
        if AppConfig.hasArgument("-shareScreenshot") { return sharingAScreenshot() }
        if AppConfig.hasArgument("-sharePictures") { return sharing(["cherries", "coast", "cookies"]) }
        if AppConfig.hasArgument("-onePictureFails") { return sharing(["cherries", nil, "cookies"]) }
        #endif
        let model = ShareModel(inbox: AppConfig.inbox)
        // A full phone can't be arranged, so this only shows what it says.
        if AppConfig.hasArgument("-phoneFull") {
            model.phase = .unsaved(.full)
            model.onCancel = {}
            return model
        }
        model.preview = SampleData.items.first { $0.category == .idea }
        if AppConfig.hasArgument("-showcase") { model.preview?.imageURL = URL(string: "sample:nails") }
        model.category = model.preview?.category
        model.phase = .saved
        model.isLooking = false
        model.onFinish = {}
        model.onCancel = {}
        return model
    }

    #if DEBUG
    /// Sample pictures, handed over as another app does. Nil is one that can't be opened.
    @MainActor
    private static func sharing(_ names: [String?]) -> ShareModel {
        let model = ShareModel(inbox: AppConfig.inbox, pipeline: ExtractionPipeline(fetcher: nil)) { _ in nil }
        let item = NSExtensionItem()
        item.attachments = names.map { name in
            let file = name.flatMap { Bundle.main.url(forResource: "Sample-\($0)", withExtension: "jpg") }
            let data = file.flatMap { try? Data(contentsOf: $0) } ?? Data("not a picture".utf8)
            return NSItemProvider(item: data as NSData, typeIdentifier: "public.jpeg")
        }
        Task { await model.start(with: [item]) }
        return model
    }

    /// A screenshot full of words, drawn here.
    @MainActor
    private static func sharingAScreenshot() -> ShareModel {
        let words = "Garden party on Saturday\nBring a chair and a plate\nSign up by Friday"
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 1300), format: format).jpegData(withCompressionQuality: 0.9) { drawn in
            UIColor.white.setFill()
            drawn.fill(CGRect(x: 0, y: 0, width: 600, height: 1300))
            for (index, line) in words.split(separator: "\n").enumerated() {
                String(line).draw(at: CGPoint(x: 40, y: 160 + 130 * index), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.black])
            }
        }
        let model = ShareModel(inbox: AppConfig.inbox, pipeline: ExtractionPipeline(fetcher: nil)) { _ in words }
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(item: data as NSData, typeIdentifier: "public.jpeg")]
        Task { await model.start(with: [item]) }
        return model
    }

    /// The inbox's folder is a file, so saving really fails.
    @MainActor
    private static func failing() -> ShareModel {
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent("blocked-inbox")
        try? Data().write(to: blocked)
        let model = ShareModel(inbox: SharedInbox(directory: blocked), pipeline: ExtractionPipeline(fetcher: nil))
        let text = NSExtensionItem()
        text.attachments = [NSItemProvider(item: "Lemon bars" as NSString, typeIdentifier: "public.plain-text")]
        Task { await model.start(with: [text]) }
        return model
    }
    #endif
}

extension ShareModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
