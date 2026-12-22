import SwiftUI
import SwiftData
import ShareMeKit

enum LibraryFilter: Hashable {
    case all
    case favorites
    case category(ItemCategory)
    case collection(UUID)
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(NotificationRouter.self) private var router
    @Environment(DeepReader.self) private var deepReader
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Item.createdAt, order: .reverse) private var allItems: [Item]
    @Query(filter: #Predicate<GroceryEntry> { !$0.isChecked }) private var groceries: [GroceryEntry]

    @Query(sort: \ItemCollection.createdAt, order: .reverse) private var collections: [ItemCollection]

    @State private var filter: LibraryFilter = .all
    @State private var organizing: Item?
    @State private var searchText = ""
    @State private var showingAdd = false
    @State private var showingSettings = false
    @State private var showingGroceries = false
    @State private var showingInstagram = false
    @State private var showingAIQuestion = false
    @State private var catchingUp: CatchUpBatch?
    @State private var path: [Item] = []
    @State private var shownAt = Date.now

    /// Everything except an item that was just deleted and can still be brought back.
    private var items: [Item] { allItems.filter { $0.id != undoableDelete.pending?.id } }

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private var visibleItems: [Item] {
        let filtered: [Item]
        switch filter {
        case .all: filtered = items
        case .favorites: filtered = items.filter(\.isFavorite)
        case .category(let category): filtered = items.filter { $0.category == category }
        case .collection(let id): filtered = items.filter { $0.collections?.contains { $0.id == id } == true }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return filtered }
        return filtered.filter { $0.searchableText.localizedCaseInsensitiveContains(query) }
    }

    private var openCollection: ItemCollection? {
        guard case .collection(let id) = filter else { return nil }
        return collections.first { $0.id == id }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if items.isEmpty {
                    EmptyLibraryView(onAdd: { showingAdd = true }, onConnectInstagram: { showingInstagram = true })
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            FilterBar(selection: $filter, items: items, collections: Features.isOn(.collections) ? collections : [])
                            if filter == .all, !isSearching, deepReader.isWaitingForAnswer {
                                AIQuestionRow { showingAIQuestion = true }.padding(.horizontal)
                            }
                            if filter == .all, !isSearching, Features.isOn(.picks) {
                                RediscoveryRow(items: items, shownAt: shownAt, onCatchUp: catchUp)
                            }
                            if let openCollection {
                                CollectionHeader(collection: openCollection) { filter = .all }
                                    .padding(.horizontal)
                            }
                            if visibleItems.isEmpty, openCollection != nil, !isSearching {
                                ContentUnavailableView("Nothing Here Yet", systemImage: "rectangle.stack",
                                                       description: Text("Touch and hold anything in your library, then choose Collections."))
                                    .padding(.top, 40)
                            } else if visibleItems.isEmpty {
                                noResults
                            } else {
                                grid
                            }
                        }
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.immediately)
                    .refreshable { processor.drain(into: context) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // An inset, not an overlay, so it sits above the search field that iOS 26 puts at the bottom.
            .safeAreaInset(edge: .bottom) {
                if let pending = undoableDelete.pending {
                    UndoBanner(title: pending.title) { undoableDelete.undo() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .background(Color.page)
            .navigationTitle("ShareMe")
            .searchable(text: $searchText, prompt: "Search recipes, places, links")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if Features.isOn(.groceries) {
                        Button { showingGroceries = true } label: {
                            Image(systemName: groceries.isEmpty ? "cart" : "cart.fill")
                        }
                        .accessibilityLabel("Groceries")
                        .accessibilityIdentifier("groceriesButton")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingAdd = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Link")
                    .accessibilityIdentifier("addButton")
                }
            }
            .navigationDestination(for: Item.self) { item in
                ItemDetailView(item: item)
            }
            .sheet(isPresented: $showingAdd) {
                AddLinkSheet()
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $showingInstagram) { ConnectInstagramView() }
            .sheet(isPresented: $showingAIQuestion) {
                if let reader = deepReader.reader { AIQuestionView(reader: reader) { processor.readWaiting(in: context) } }
            }
            .sheet(item: $catchingUp) { CatchUpView(items: $0.items) }
            .onChange(of: router.itemToOpen, initial: true) { _, id in open(id) }
            .onChange(of: router.showsCatchUp, initial: true) { _, wanted in
                guard wanted else { return }
                router.showsCatchUp = false
                catchUp()
            }
            .sheet(item: $organizing) { CollectionPicker(item: $0) }
            .sheet(isPresented: $showingGroceries) {
                GroceryListView()
            }
            .animation(.snappy, value: filter)
            .animation(.snappy, value: items.count)
        }
        // The same item can be open more than once. Every page showing it has to go before its data does.
        .onChange(of: undoableDelete.pending?.id) { _, id in path.removeAll { $0.id == id } }
        .onChange(of: isShown) { _, shown in if shown { shownAt = .now } }
    }

    private var isShown: Bool { scenePhase == .active && path.isEmpty }

    private func catchUp() {
        let ids = Rediscovery.forgotten(in: items.filter { $0.status != .pending }.map(\.candidate), now: AppConfig.now).prefix(CatchUpView.batch)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let batch = ids.compactMap { byID[$0] }
        guard !batch.isEmpty else { return }
        path = [] // an item let go must not be open underneath
        catchingUp = CatchUpBatch(items: batch)
    }

    /// Opens the item a reminder was about, on top of whatever was showing.
    private func open(_ id: UUID?) {
        guard let id else { return }
        router.itemToOpen = nil
        guard let item = items.first(where: { $0.id == id }) else { return }
        (showingAdd, showingSettings, showingGroceries, showingInstagram) = (false, false, false, false)
        (organizing, catchingUp, showingAIQuestion) = (nil, nil, false)
        path = [item]
    }

    /// Grouped by when things were saved, once there's more than one group to show.
    private var grid: some View {
        let groups = isSearching ? [] : DateSection.group(visibleItems) { $0.createdAt }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: Metrics.gridSpacing)],
                         spacing: Metrics.gridSpacing) {
            if groups.count < 2 {
                cards(visibleItems)
            } else {
                ForEach(groups, id: \.section) { group in
                    Section {
                        cards(group.items)
                    } header: {
                        Text(group.section.title())
                            .font(.display(.title2))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, group.section == groups.first?.section ? 0 : 12)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
        .padding(.horizontal)
    }

    private func cards(_ items: [Item]) -> some View {
        ForEach(items) { item in
            NavigationLink(value: item) {
                ItemCard(item: item)
            }
            .buttonStyle(CardButtonStyle())
            .contextMenu { ItemMenu(item: item) { organizing = item } }
        }
    }

    private var noResults: some View {
        ContentUnavailableView.search(text: searchText)
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
    }
}

/// The items a catch-up session goes through, fixed when it starts.
struct CatchUpBatch: Identifiable {
    let id = UUID()
    let items: [Item]
}

/// Subtle press feedback, like App Store cards.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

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
