import SwiftUI
import SwiftData
import ShareMeKit

enum LibraryFilter: Hashable {
    case all
    case favorites
    case category(ItemCategory)
    case collection(UUID)
}

/// A page on top of the library.
enum Route: Hashable {
    case item(Item)
    /// A recipe, with cooking already started.
    case cooking(Item)
    /// With the question of when already open.
    case planning(Item)
    case search

    var item: Item? {
        switch self {
        case .item(let item), .cooking(let item), .planning(let item): return item
        case .search: return nil
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(NotificationRouter.self) private var router
    @Environment(DeepReader.self) private var deepReader
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Item.createdAt, order: .reverse) private var allItems: [Item]
    @Query private var groceries: [GroceryEntry]

    @Query(sort: \ItemCollection.createdAt, order: .reverse) private var collections: [ItemCollection]

    @State private var filter: LibraryFilter = .all
    @State private var organizing: Item?
    @State private var showingAdd = false
    @State private var showingSettings = false
    @State private var showingGroceries = false
    @State private var showingInstagram = false
    @State private var showingAIQuestion = false
    @State private var catchingUp: CatchUpBatch?
    @State private var path: [Route] = []
    @State private var paywall: PaywallReason?
    @State private var isAskingDailyPick = false
    @State private var showingDailyPick = false
    @State private var movement = Movement()
    @State private var screen = Viewport()
    /// What the hero looks like, once it's there.
    @State private var heroLook: HeroLook?
    @State private var heroIsPast = false
    /// The color of the back button, which belongs to the stack and not to the page it's on.
    @State private var backTint: Color?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @State private var shownAt = Date.now

    /// Everything except an item that was just deleted and can still be brought back.
    private var items: [Item] { allItems.filter { $0.id != undoableDelete.pending?.id } }

    private var visibleItems: [Item] {
        switch filter {
        case .all: return items
        case .favorites: return items.filter(\.isFavorite)
        case .category(let category): return items.filter { $0.category == category }
        case .collection(let id): return items.filter { $0.collections?.contains { $0.id == id } == true }
        }
    }

    private var openCollection: ItemCollection? {
        guard case .collection(let id) = filter else { return nil }
        return collections.first { $0.id == id }
    }

    var body: some View {
        NavigationStack(path: $path) {
            root
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // An inset, so the last row can scroll clear of it.
                .safeAreaInset(edge: .bottom) { bottomBar }
                .background(Color.page)
                .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
                .navigationDestination(for: Route.self) { page($0).tint(Color.accentText) }
                .modifier(sheets)
                .modifier(DailyPickPrompt(items: items, isIdle: isIdle && paywall == nil, movement: movement,
                                          isAsking: $isAskingDailyPick, showing: $showingDailyPick))
                .modifier(SalesPrompt(isIdle: isIdle && !isAskingDailyPick, movement: movement, paywall: $paywall))
                .tint(Color.accentText)
                .animation(.snappy, value: filter)
                .animation(.snappy, value: items.count)
        }
        .tint(backTint ?? Color.accentText)
        .onChange(of: router.itemToOpen, initial: true) { _, destination in open(destination) }
        .onChange(of: router.catchUpOn, initial: true) { _, named in
            guard let named else { return }
            router.catchUpOn = nil
            catchUp(startingWith: named)
        }
        // The same item can be open more than once. Every page showing it has to go before its data does.
        .onChange(of: undoableDelete.pending?.id) { _, id in path.removeAll { $0.item.map { $0.id == id } ?? false } }
        .onChange(of: isShown) { _, shown in if shown { shownAt = .now } }
    }

    private var sheets: LibrarySheets {
        LibrarySheets(showingAdd: $showingAdd, showingSettings: $showingSettings, showingInstagram: $showingInstagram,
                      showingAIQuestion: $showingAIQuestion, showingGroceries: $showingGroceries, catchingUp: $catchingUp, organizing: $organizing)
    }

    // MARK: Parts

    @ViewBuilder
    private func page(_ route: Route) -> some View {
        switch route {
        case .item(let item): ItemDetailView(item: item, backTint: $backTint)
        case .cooking(let item): ItemDetailView(item: item, isCooking: true, backTint: $backTint)
        case .planning(let item): ItemDetailView(item: item, isPlanning: true, backTint: $backTint)
        case .search: SearchView(items: items).onAppear { backTint = nil }
        }
    }

    @ViewBuilder
    private var root: some View {
        if items.isEmpty {
            EmptyLibraryView(topInset: screen.topInset, heroIsPast: $heroIsPast, onAdd: { showingAdd = true },
                             onSample: { processor.add(ShareInput(text: PracticeSave.text(for: PracticeSave.category(for: AppConfig.interests))), into: context) },
                             onConnectInstagram: { showingInstagram = true })
                .toolbar { settingsButton(heroIsPast ? nil : .brand) }
        } else {
            library
        }
    }

    private func settingsButton(_ look: HeroLook?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { showingSettings = true } label: { BarIcon(symbol: "gearshape", look: look) }
                .accessibilityLabel("Settings")
        }
        .withoutGlass()
    }

    private var library: some View {
        // Changes when the library comes back on screen, so the picks are chosen again for the time it is by then.
        _ = shownAt
        let today = filter == .all && Features.isOn(.picks) ? Today(items: items, now: AppConfig.now) : Today()
        let hasHero = !today.hero.isEmpty
        let barLook = hasHero && !heroIsPast ? heroLook : nil
        return ScrollViewReader { proxy in
            scroll(today)
                .onChange(of: filter) { _, new in
                    // Home's own rows go away with a filter on, so start from the tabs and not from wherever that leaves us.
                    if new != .all { proxy.scrollTo(Self.tabs, anchor: .top) }
                }
        }
        .ignoresSafeArea(.container, edges: hasHero ? .top : [])
        .barOverHero(title: "Your saves", look: barLook, showsLine: hasHero)
        .toolbar { settingsButton(barLook) }
    }

    private static let tabs = "tabs"

    private func scroll(_ today: Today) -> some View {
        let hasHero = !today.hero.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if hasHero {
                    let barBottom = screen.topInset
                    TodayHero(today: today, screen: screen, look: $heroLook, open: { path.append(.item($0)) }, cook: { path.append(.cooking($0)) })
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
                }
                if filter == .all, deepReader.isWaitingForAnswer {
                    AIQuestionRow { showingAIQuestion = true }.padding(.horizontal, Metrics.margin).padding(.top, hasHero ? 22 : 0)
                }
                TodayRows(today: today, onCatchUp: { catchUp() })
                FilterBar(selection: $filter, items: items, collections: Features.isOn(.collections) ? collections : [])
                    .padding(.top, today.isEmpty ? 0 : 14)
                    .id(Self.tabs)
                saves.padding(.top, 20)
            }
            .padding(.bottom, 24)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { [movement] _ in movement.last = .now }
        }
        .refreshable { processor.drain(into: context) }
    }

    private var saves: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let openCollection {
                CollectionHeader(collection: openCollection) { filter = .all }.padding(.horizontal, Metrics.margin)
            }
            rows(visibleItems)
        }
    }

    @ViewBuilder
    private func rows(_ visibleItems: [Item]) -> some View {
        if visibleItems.isEmpty {
            ContentUnavailableView("Nothing Here Yet", systemImage: "rectangle.stack",
                                   description: openCollection == nil ? nil : Text("Touch and hold anything in your library, then choose Collections."))
                .padding(.top, 40)
        } else {
            let columns = LibraryRows.columns(for: typeSize, width)
            LibraryRows(sections: LibraryLayout.sections(visibleItems, columns: columns, date: { $0.createdAt }, leads: { $0.imageURLString != nil }),
                        columns: columns) { organizing = $0 }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let pending = undoableDelete.pending {
                UndoBanner(title: pending.title) { undoableDelete.undo() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            let toBuy = groceries.count { !$0.isChecked }
            if !items.isEmpty || toBuy > 0 {
                // For people who cook, or who have a list already.
                let hasUse = !groceries.isEmpty || items.contains { $0.category == .recipe }
                HomeBar(groceries: Features.isOn(.groceries) && hasUse ? toBuy : nil, onGroceries: { showingGroceries = true },
                        onSearch: { path.append(.search) }, onAdd: { showingAdd = true })
            }
        }
    }

    // MARK: Actions

    private var isShown: Bool { scenePhase == .active && path.isEmpty }

    /// Home is showing and nothing is going on.
    private var isIdle: Bool {
        let isCovered = showingAdd || showingSettings || showingGroceries || showingInstagram || showingAIQuestion || organizing != nil || catchingUp != nil
        return isShown && !isCovered && filter == .all && undoableDelete.pending == nil && !processor.isProcessing && !deepReader.isWaitingForAnswer
    }

    private func catchUp(startingWith named: [UUID] = []) {
        let ids = Rediscovery.catchUp(in: items.filter { $0.status != .pending }.map(\.candidate), startingWith: named, now: AppConfig.now,
                                      limit: CatchUpView.batch)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let batch = ids.compactMap { byID[$0] }
        guard !batch.isEmpty else { return }
        showingDailyPick = false
        path = [] // an item let go must not be open underneath
        catchingUp = CatchUpBatch(items: batch)
    }

    /// Opens the item a reminder was about, on top of whatever was showing.
    private func open(_ destination: NotificationRouter.Destination?) {
        guard let destination else { return }
        router.itemToOpen = nil
        guard let item = items.first(where: { $0.id == destination.item }) else { return }
        (showingAdd, showingSettings, showingGroceries, showingInstagram) = (false, false, false, false)
        (organizing, catchingUp, showingAIQuestion, showingDailyPick, paywall) = (nil, nil, false, false, nil)
        path = [destination.action == .planIt ? .planning(item) : .item(item)]
        // Nil late at night, when it's a recipe to look at and no longer tonight's dinner.
        if destination.action == .makeItTonight, !item.isDone, let date = PlanOption.tonight.date(now: AppConfig.now) {
            Task { _ = await Reminders.plan(item, for: date) }
        }
    }
}

private struct LibrarySheets: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(DeepReader.self) private var deepReader
    @Binding var showingAdd: Bool
    @Binding var showingSettings: Bool
    @Binding var showingInstagram: Bool
    @Binding var showingAIQuestion: Bool
    @Binding var showingGroceries: Bool
    @Binding var catchingUp: CatchUpBatch?
    @Binding var organizing: Item?

    func body(content: Content) -> some View {
        content
            // Full height from the start: the keyboard is up at once, and a shorter sheet would jump, with Add under the finger.
            .sheet(isPresented: $showingAdd) { AddLinkSheet() }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingInstagram) { ConnectInstagramView() }
            .sheet(isPresented: $showingAIQuestion) {
                if let reader = deepReader.reader { AIQuestionView(reader: reader) { processor.readWaiting(in: context) } }
            }
            .sheet(isPresented: $showingGroceries) { GroceryListView() }
            .sheet(item: $catchingUp) { CatchUpView(items: $0.items) }
            .sheet(item: $organizing) { CollectionPicker(item: $0) }
    }
}

/// The items a catch-up session goes through, fixed when it starts.
struct CatchUpBatch: Identifiable {
    let id = UUID()
    let items: [Item]
}

/// Subtle press feedback, like App Store cards.
/// Shared actions for long-press menus and the detail screen.
struct ItemMenu: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(\.openURL) private var openURL
    @Environment(UndoableDelete.self) private var undoableDelete
    let item: Item
    var onOrganize: () -> Void

    var body: some View {
        Button {
            item.isFavorite.toggle()
        } label: {
            Label(item.isFavorite ? "Unfavorite" : "Favorite", systemImage: item.isFavorite ? "star.slash" : "star")
        }
        if let url = item.sourceURL {
            Button { openURL(url) } label: { Label(item.platform.openLabel, systemImage: "arrow.up.right.square") }
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        if !item.isDone, Features.isOn(.planning) {
            Menu {
                PlanOptions(isPlanned: item.plannedFor != nil) { date in Task { _ = await Reminders.plan(item, for: date) } }
            } label: {
                Label("Plan It", systemImage: "calendar.badge.plus")
            }
        }
        if Features.isOn(.collections) {
            Button(action: onOrganize) { Label("Collections", systemImage: "rectangle.stack.badge.plus") }
        }
        Menu {
            ForEach(ItemCategory.allCases) { category in
                Button {
                    processor.move(item, to: category, in: context)
                } label: {
                    Label(category.displayName, systemImage: category.symbolName)
                }
                .disabled(category == item.category)
            }
        } label: {
            Label("Move To", systemImage: "folder")
        }
        Divider()
        Button(role: .destructive) {
            undoableDelete.delete(item, in: context)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}
