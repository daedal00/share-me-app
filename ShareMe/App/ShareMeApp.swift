import SwiftUI
import SwiftData
import UserNotifications

@main
struct ShareMeApp: App {
    @State private var store: ProStore
    @State private var deepReader: DeepReader
    @State private var processor: InboxProcessor
    @State private var saver: LibrarySaver
    @State private var undoableDelete: UndoableDelete
    @State private var instagram: InstagramInbox
    @State private var router: NotificationRouter
    @State private var suggestions: SuggestionStore
    @State private var library: Result<ModelContainer, Error>

    init() {
        Appearance.apply()
        let library = Result { try LibraryStore.open() }
        _library = State(initialValue: library)
        if AppConfig.hasArgument("-seedSampleData"), let container = try? library.get() {
            SampleData.insert(into: container.mainContext)
        }
        // Set before launch finishes, or the tap that opened the app is lost.
        let router = NotificationRouter()
        UNUserNotificationCenter.current().delegate = router
        Reminders.hideTitlesWhenLocked()
        _router = State(initialValue: router)
        let store = ProStore()
        let deepReader = DeepReader(store: store)
        _suggestions = State(initialValue: SuggestionStore(store: store))
        _instagram = State(initialValue: InstagramInbox(store: store))
        _store = State(initialValue: store)
        _deepReader = State(initialValue: deepReader)
        let saver = LibrarySaver()
        let undoableDelete = UndoableDelete(saver: saver)
        _saver = State(initialValue: saver)
        _undoableDelete = State(initialValue: undoableDelete)
        _processor = State(initialValue: InboxProcessor(deepReader: deepReader, saver: saver, undoableDelete: undoableDelete))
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
            .environment(saver)
            .environment(undoableDelete)
            .environment(instagram)
            .environment(router)
            .environment(suggestions)
            .tint(Color.brand)
        }
    }
}

/// Shows onboarding once, then the library, and imports new shares whenever the app comes to the foreground.
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(LibrarySaver.self) private var saver
    @Environment(ProStore.self) private var store
    @Environment(InstagramInbox.self) private var instagram
    @Environment(SuggestionStore.self) private var suggestions
    @State private var sharePreview: ShareModel? = SharePreview.fromLaunchArguments()
    @State private var onboarding = AppConfig.isUITesting ? AppConfig.hasArgument("-showOnboarding") : !AppConfig.onboardingDone
    @State private var paywall: PaywallReason?
    @State private var showingWelcomeOffer = false

    var body: some View {
        ZStack {
            if onboarding {
                OnboardingView(onFinish: finishOnboarding)
                    .transition(.opacity)
            } else {
                LibraryView()
                    .transition(.opacity)
            }
        }
        .onAppear {
            processor.drain(into: context)
            sharePreview?.onFinish = { sharePreview = nil }
            sharePreview?.onCancel = { sharePreview = nil }
        }
        .task {
            await collectFromInstagram()
            if AppConfig.hasArgument("-importSampleScreenshot") { await SampleData.importScreenshot(with: processor, into: context) }
            if AppConfig.hasArgument("-showPaywall") { paywall = .settings }
        }
        .sheet(item: $sharePreview) { model in
            ShareSheetView(model: model)
        }
        .sheet(item: $paywall, onDismiss: offerWelcomePrice) { reason in
            PaywallView(reason: reason)
        }
        .sheet(isPresented: $showingWelcomeOffer) {
            WelcomeOfferView()
                .presentationDetents([.fraction(0.65), .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color(.systemBackground))
        }
        .alert("Couldn’t Save", isPresented: Binding(get: { saver.showsProblem }, set: { saver.showsProblem = $0 })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your latest changes aren’t stored yet. Your iPhone may be full. Free up some space, then come back: ShareMe tries again when you open it. Until then, don’t close it in the app switcher.")
        }
        .preferredColorScheme(AppConfig.hasArgument("-forceDarkMode") ? .dark : nil)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                processor.drain(into: context)
                Task { await collectFromInstagram() }
                Task {
                    await Features.shared.refresh()
                    await suggestions.refresh()
                }
            case .inactive:
                // The app can be closed from here without going to the background first.
                saver.save(context)
            case .background:
                undoableDelete.commit(in: context)
                saver.save(context)
                Task { await Reminders.refreshWeekly(in: context) }
            default: break
            }
        }
    }

    private func collectFromInstagram() async {
        if await instagram.collect() { processor.drain(into: context) }
    }

    private func finishOnboarding() {
        withAnimation(.smooth) { onboarding = false }
        // Never show a paywall that has nothing to sell, for example with no connection.
        if Features.isOn(.pro), !store.isPro, !store.offers.isEmpty { paywall = .onboarding }
    }

    private func offerWelcomePrice() {
        guard Features.isOn(.pro), !store.isPro, store.offers[.welcome] != nil, AppConfig.isUITesting || !AppConfig.welcomeOfferShown else { return }
        AppConfig.welcomeOfferShown = true
        showingWelcomeOffer = true
    }
}

/// Shows the share extension's sheet inside the app, for UI tests and design review.
enum SharePreview {
    @MainActor
    static func fromLaunchArguments() -> ShareModel? {
        guard AppConfig.hasArgument("-previewShareSheet") else { return nil }
        let model = ShareModel()
        model.preview = SampleData.items.first
        model.category = model.preview?.category
        model.phase = .saved
        model.onFinish = {}
        model.onCancel = {}
        return model
    }
}

extension ShareModel: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
