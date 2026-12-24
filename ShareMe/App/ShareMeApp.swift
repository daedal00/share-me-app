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
    @State private var imports = PictureImport()
    @State private var savesImport: SavesImport
    @State private var undoableDelete: UndoableDelete
    @State private var instagram: InstagramInbox
    @State private var router: NotificationRouter
    @State private var suggestions: SuggestionStore
    @State private var shared: SharedCollections
    @State private var library: Result<ModelContainer, Error>

    init() {
        Appearance.apply()
        let library = Result { try LibraryStore.open() }
        _library = State(initialValue: library)
        if let container = try? library.get() {
            if AppConfig.hasArgument("-seedSampleData") { SampleData.insert(into: container.mainContext) }
            #if DEBUG
            if AppConfig.hasArgument("-showcase") { SampleData.insertShowcase(into: container.mainContext) }
            if AppConfig.hasArgument("-sampleLinks") { SampleData.insertLinks(into: container.mainContext) }
            if AppConfig.hasArgument("-sampleCollections") { SampleData.insertCollections(into: container.mainContext) }
            #endif
        }
        // Set before launch finishes, or the tap that opened the app is lost.
        let router = NotificationRouter()
        UNUserNotificationCenter.current().delegate = router
        Reminders.setUpCategories()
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
        _shared = State(initialValue: SharedCollections(store: store))
        _store = State(initialValue: store)
        _deepReader = State(initialValue: deepReader)
        let saver = LibrarySaver()
        let undoableDelete = UndoableDelete(saver: saver)
        _saver = State(initialValue: saver)
        _savesImport = State(initialValue: SavesImport(saver: saver))
        _undoableDelete = State(initialValue: undoableDelete)
        _processor = State(initialValue: InboxProcessor(deepReader: deepReader, saver: saver, undoableDelete: undoableDelete))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch library {
                case .success(let container):
                    RootView(shared: shared)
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
            .environment(instagram)
            .environment(router)
            .environment(suggestions)
            .tint(Color.accentText)
        }
    }
}

/// Shows onboarding once, then the library, and imports new shares whenever the app comes to the foreground.
struct RootView: View {
    let shared: SharedCollections
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(LibrarySaver.self) private var saver
    @Environment(SavesImport.self) private var savesImport
    @Environment(InstagramInbox.self) private var instagram
    @Environment(SuggestionStore.self) private var suggestions
    @Environment(NotificationRouter.self) private var router
    @State private var sharePreview: ShareModel? = SharePreview.fromLaunchArguments()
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
            sharePreview?.onFinish = {
                sharePreview = nil
                processor.drain(into: context)
            }
            sharePreview?.onCancel = { sharePreview = nil }
        }
        .task {
            Task.detached(priority: .utility) { ImageStore.shared.protectOlder() }
            await collectFromInstagram()
            if AppConfig.hasArgument("-importSampleScreenshot") { await SampleData.importScreenshot(with: processor, into: context) }
        }
        // Stops when the app is left, and goes on where it was the next time.
        .task(id: scenePhase == .active) {
            if scenePhase == .active, !AppConfig.isUITesting { await LibrarySearch.shared.readOldPictures() }
        }
        // The file with someone's saves, from the Files app or Mail.
        .onOpenURL { file in
            guard file.isFileURL, Features.isOn(.instagramImport) else { return }
            savesImport.isAsked = true
            Task { await savesImport.open([file], in: context) }
        }
        .sheet(item: $sharePreview) { model in
            ShareSheetView(model: model)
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
                DailyAlerts.clearDelivered()
                CollectionAlerts.refresh(in: context)
                Task {
                    let known = Features.shared.set
                    await Features.shared.refresh()
                    if Features.shared.set != known { CollectionAlerts.refresh(in: context) }
                    await suggestions.refresh()
                    await shared.opened()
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
        }
    }

    private func collectFromInstagram() async {
        if await instagram.collect() { processor.drain(into: context) }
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
        let model = ShareModel()
        model.preview = SampleData.items.first { $0.category == .idea }
        if AppConfig.hasArgument("-showcase") { model.preview?.imageURL = URL(string: "sample:nails") }
        model.category = model.preview?.category
        model.phase = .saved
        model.isLooking = false
        model.onFinish = {}
        model.onCancel = {}
        return model
    }
}

extension ShareModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
