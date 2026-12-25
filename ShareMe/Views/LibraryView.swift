import SwiftUI
import SwiftData
import ShareMeKit

enum LibraryFilter: Hashable {
    case all
    case favorites
    /// What nothing says anything about, and nobody has named.
    case unnamed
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
    case collection(ItemCollection, CollectionOpening)
    case shared(UUID)
    case sharedPost(UUID, SharedID)
    /// Everything, or what's in a collection first.
    case search(ItemCollection?)

    var item: Item? {
        switch self {
        case .item(let item), .cooking(let item), .planning(let item): return item
        case .collection, .search, .shared, .sharedPost: return nil
        }
    }

    var collection: ItemCollection? {
        switch self {
        case .collection(let collection, _): return collection
        case .search(let collection): return collection
        case .item, .cooking, .planning, .shared, .sharedPost: return nil
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(CollectionWidget.self) private var widget
    @Environment(NotificationRouter.self) private var router
    @Environment(DeepReader.self) private var deepReader
    @Environment(PictureImport.self) private var imports
    @Environment(Sharing.self) private var sharing
    @Environment(SavesImport.self) private var savesImport
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Item.createdAt, order: .reverse) private var allItems: [Item]
    @Query private var groceries: [GroceryEntry]

    @Query(sort: \ItemCollection.createdAt, order: .reverse) private var allCollections: [ItemCollection]

    @State private var filter: LibraryFilter = .all
    /// How far someone new has come.
    @AppStorage(IntroStep.key, store: AppConfig.perInstall) private var intro: IntroStep?
    @State private var organizing: Item?
    @State private var suggester = InterestSuggester()
    /// What the sheet was opened with, so nothing moves under a finger in it.
    @State private var asked: AskedCollection?
    @State private var showingAdd = false
    /// Just added here, and said so for a little while: in a long library it's out of sight.
    @State private var added: JustAdded?
    @State private var startingCollection = false
    @State private var showingSettings = false
    @State private var showingHowToShare = false
    @State private var showingGroceries = false
    @State private var showingInstagram = false
    @State private var bringing: BringPage?
    @State private var showingAIQuestion = false
    @State private var catchingUp: CatchUpBatch?
    @State private var path: [Route] = []
    @State private var paywall: PaywallReason? = AppConfig.hasArgument("-showPaywall") ? .settings : nil
    @State private var isAskingDailyPick = false
    @State private var showingDailyPick = false
    @State private var movement = Movement()
    /// Goes up when the person scrolls or opens something.
    @State private var movedOn = 0
    @State private var screen = Viewport()
    @State private var top = HomeTopState()
    @State private var keptHome = Kept<HomeContents.Key, HomeContents>()
    @State private var keptSections = Kept<HomeContents.SectionsKey, [LibraryLayout.Section<Item>]>()
    /// The color of the back button, which belongs to the stack and not to the page it's on.
    @State private var backTint: Color?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @State private var shownAt = Date.now
    /// What the collections are ordered by, as it was when Home came into view, so none moves under a finger.
    @State private var usedWhenShown = CollectionUse.last

    private var home: HomeContents {
        let deleted = undoableDelete.pending?.id, now = AppConfig.now
        // Collections have covers of their own above the tabs, so they don't need tabs too.
        let tabs = Features.isOn(.collections) && !hasInterests ? ownCollections : []
        return keptHome.value(for: .init(all: allItems, without: deleted, collections: tabs, now: now)) {
            HomeContents(all: allItems, without: deleted, collections: tabs, now: now)
        }
    }

    private var items: [Item] { home.items }

    private var collections: [ItemCollection] { allCollections.filter { $0.id != undoableDelete.pendingCollection?.id } }

    /// One that's shared is there once, under Shared. It comes back when the sharing ends or pauses.
    private var ownCollections: [ItemCollection] { collections.filter { !sharing.isOn || sharing.shared(from: $0.id) == nil } }

    private var openCollection: ItemCollection? {
        guard case .collection(let id) = filter else { return nil }
        return collections.first { $0.id == id }
    }

    // In parts, because the compiler gives up on one long chain.
    var body: some View {
        stackOpeningShared
            .tint(backTint ?? Color.accentText)
            .onChange(of: router.itemToOpen, initial: true) { _, destination in open(destination) }
            .onChange(of: router.collectionToOpen, initial: true) { _, id in openCollection(id) }
            .onChange(of: router.catchUpOn, initial: true) { _, named in
                guard let named else { return }
                router.catchUpOn = nil
                catchUp(startingWith: named)
            }
            .onChange(of: router.searchAsked, initial: true) { _, asked in if asked { openSearch() } }
            .onChange(of: router.collectionAsked, initial: true) { _, asked in if asked { openWidgetCollection() } }
            // The same item can be open more than once. Every page showing it has to go before its data does.
            .onChange(of: undoableDelete.pending?.id) { _, id in if let id { close { $0.item?.id == id } } }
            .onChange(of: undoableDelete.pendingCollection?.id) { _, id in if let id { close { $0.collection?.id == id } } }
            .onChange(of: savesImport.isAsked, initial: true) { _, asked in if asked { bringSaves() } }
            .onChange(of: isShown) { _, shown in if shown { shownAt = .now } }
            // A task, so that shares taken in as the app comes back are counted.
            .task(id: isShown) { if isShown { usedWhenShown = CollectionUse.last } }
            .task(id: suggestionKey) { await suggest() }
            .sheet(item: $asked) { asked in
                InterestSuggestionSheet(offer: asked.offer, existing: asked.existing) { left in
                    suggester.accept(asked.offer, leaving: left, into: asked.existing, in: context, undo: undoableDelete)
                } onNo: {
                    suggester.decline(asked.offer, in: context, undo: undoableDelete)
                }
            }
    }

    private func close(_ shouldClose: (Route) -> Bool) { path.removeAll(where: shouldClose) }

    private var stackOpeningShared: some View {
        stack.onChange(of: sharing.toOpen, initial: true) { _, id in
            guard let id else { return }
            sharing.toOpen = nil
            closeSheets()
            path = [.shared(id)]
        }
        .onChange(of: sharing.isComing) { _, isComing in
            guard isComing else { return }
            closeSheets()
            path = []
        }
    }

    private var stack: some View {
        let home = home
        return NavigationStack(path: $path) {
            root(home)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // An inset, so the last row can scroll clear of it.
                .safeAreaInset(edge: .bottom) { bottomBar(home) }
                .background(Color.page)
                .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
                .navigationDestination(for: Route.self) { page($0).tint(Color.accentText) }
                .modifier(sheets)
                .modifier(DailyPickPrompt(used: home.used, changes: home.changes, isIdle: isIdle && paywall == nil, movement: movement,
                                          isAsking: $isAskingDailyPick, showing: $showingDailyPick))
                .modifier(InterruptedPictures(collections: collections) { path = [.collection($0, .page)] })
                .paywallSheet($paywall)
                .tint(Color.accentText)
                .animation(.snappy, value: filter)
                .animation(.snappy, value: home.items.count)
                .animation(.snappy, value: added)
                .onChange(of: path) { if !path.isEmpty, imports.status(of: nil) != nil { movedOn += 1 } }
                .task(id: added) {
                    guard added != nil else { return }
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled { added = nil }
                }
        }
    }

    private var sheets: LibrarySheets {
        LibrarySheets(showingHowToShare: $showingHowToShare, showingAdd: $showingAdd, added: $added, startingCollection: $startingCollection, showingSettings: $showingSettings, showingInstagram: $showingInstagram, bringing: $bringing,
                      showingAIQuestion: $showingAIQuestion, showingGroceries: $showingGroceries, catchingUp: $catchingUp, organizing: $organizing) { collection, opening in
            path = [.collection(collection, opening)]
        }
    }

    // MARK: Parts

    @ViewBuilder
    private func page(_ route: Route) -> some View {
        switch route {
        case .item(let item): ItemDetailView(item: item, library: items, backTint: $backTint)
        case .cooking(let item): ItemDetailView(item: item, library: items, isCooking: true, backTint: $backTint)
        case .planning(let item): ItemDetailView(item: item, library: items, isPlanning: true, backTint: $backTint)
        case .collection(let collection, let opening):
            CollectionPage(collection: collection, library: items, opening: opening, backTint: $backTint)
        case .shared(let id): SharedCollectionPage(id: id, library: items, backTint: $backTint) { path = $0.map { [$0] } ?? [] }.id(id)
        case .sharedPost(let id, let post): SharedPostPage(id: id, postID: post, backTint: $backTint)
        case .search(let collection): SearchView(items: items, collection: collection, collections: hasInterests ? collections : []).onAppear { backTint = nil }
        }
    }

    @ViewBuilder
    private func root(_ home: HomeContents) -> some View {
        if home.items.isEmpty, !hasInterests || collections.isEmpty, sharing.collections.isEmpty {
            EmptyLibraryView(topInset: screen.topInset, heroIsPast: Bindable(top).isPast, onAdd: { showingAdd = true },
                             onStartCollection: hasInterests ? { startingCollection = true } : nil,
                             onScreenshots: { sources in
                                 intro = IntroStep.after(intro, .addedScreenshots)
                                 Task {
                                     await imports.add(sources, to: nil, with: processor, in: context, isPaced: true) { await $0() }
                                     if let outcome = imports.status(of: nil)?.outcome { AccessibilityNotification.Announcement(outcome.message).post() }
                                 }
                             },
                             onSample: { processor.add(ShareInput(text: PracticeSave.text(for: PracticeSave.category(for: AppConfig.interests))), into: context) },
                             onConnectInstagram: { showingInstagram = true }, onBringSaves: { bringing = .saves })
                .modifier(HomeTopBar(top: top, title: nil, hasHero: true) { showingSettings = true })
        } else {
            library(home)
        }
    }

    private func library(_ home: HomeContents) -> some View {
        // Changes when the library comes back on screen, so the picks are chosen again for the time it is by then.
        _ = shownAt
        let leading = hasInterests && filter == .all ? ItemCollection.leading(collections, without: undoableDelete.pending?.id) : nil
        var today = filter == .all ? home.today : Today()
        if leading != nil { today.makeRoom() }
        let hasHero = leading != nil || !today.hero.isEmpty
        return ScrollViewReader { [today] proxy in
            scroll(home, today, leading: leading)
                // A collection comes or goes above the suggestion's row, and the lazy list can lose its place: the row
                // is put back where it was, if it was on screen.
                .onChange(of: suggester.made?.id) {
                    let anchor = movement.rowAnchor
                    guard (0...1).contains(anchor) else { return }
                    Task { proxy.scrollTo(Self.suggestionID, anchor: UnitPoint(x: 0.5, y: anchor)) }
                }
                .onChange(of: filter) { _, new in
                    // Home's own rows go away with a filter on, so start from the tabs and not from wherever that leaves us.
                    if new != .all { proxy.scrollTo(Self.tabs, anchor: .top) }
                }
        }
        .ignoresSafeArea(.container, edges: hasHero ? .top : [])
        .modifier(HomeTopBar(top: top, title: "Your saves", hasHero: hasHero) { showingSettings = true })
    }

    private static let tabs = "tabs", suggestionID = "suggestion"

    private func scroll(_ home: HomeContents, _ today: Today, leading: ItemCollection?) -> some View {
        let hasHero = leading != nil || !today.hero.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if hasHero {
                    let barBottom = screen.topInset
                    Group {
                        if let leading {
                            CollectionHero(collection: leading, saves: leading.saves(without: undoableDelete.pending?.id), screen: screen, look: Bindable(top).look) {
                                path.append(.collection(leading, $0))
                            }
                        } else {
                            TodayHero(today: today, screen: screen, look: Bindable(top).look, open: { path.append(.item($0)) }, cook: { path.append(.cooking($0)) })
                        }
                    }
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { [top] in top.isPast = $0 }
                }
                if filter == .all, deepReader.isWaitingForAnswer {
                    AIQuestionRow { showingAIQuestion = true }.padding(.horizontal, Metrics.margin).padding(.top, hasHero ? 22 : 0)
                }
                if hasInterests, filter == .all {
                    CollectionShelf(collections: ownCollections.usedLastFirst(usedWhenShown), deleted: undoableDelete.pending?.id) { startingCollection = true }
                        .padding(.top, hasHero ? 26 : 4)
                }
                if sharing.isOn || !sharing.collections.isEmpty, filter == .all { SharedShelf().padding(.top, 12).padding(.bottom, 14) }
                if !home.items.isEmpty {
                    FilterBar(selection: $filter, tabs: home.tabs)
                        .padding(.top, filter == .all && (hasHero || hasInterests) ? 14 : 0)
                        .id(Self.tabs)
                    saves(home, today).padding(.top, 20)
                }
            }
            // The last one got a name, and its tab is gone.
            .onChange(of: home.tabs.contains { $0.filter == .unnamed }) { _, any in if !any, filter == .unnamed { filter = .all } }
            .padding(.bottom, 24)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { [movement] _ in
                // Once for each scroll, and only while there's a line for it to move.
                if Date.now.timeIntervalSince(movement.last) > 0.5, imports.status(of: nil) != nil { movedOn += 1 }
                movement.last = .now
            }
            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY > -1 } action: { [movement] in movement.isAtTop = $0 }
        }
        .refreshable { processor.drain(into: context) }
    }

    /// Never with another question.
    private var suggestion: InterestSuggester.Offer? {
        guard hasInterests, !deepReader.isWaitingForAnswer, !savesImport.isRunning else { return nil }
        return suggester.offer(without: undoableDelete.pending?.id)
    }

    private var madeCollection: (collection: ItemCollection, isNew: Bool)? {
        guard hasInterests, let made = suggester.made, let collection = ownCollections.first(where: { $0.id == made.id }) else { return nil }
        return (collection, made.isNew)
    }

    private func offerRow(_ offer: InterestSuggester.Offer) -> some View {
        let existing = ownCollections.first { offer.interest.isNamed($0.name) }
        return InterestSuggestionRow(offer: offer, existing: existing) { asked = AskedCollection(offer: offer, existing: existing) }
    }

    /// Below the first saves, so it doesn't push them down.
    private func suggestionRow(@ViewBuilder _ row: () -> some View) -> some View {
        row()
            .overlay(alignment: .top) { Hairline() }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, 36 - Metrics.rowGap)
            .onGeometryChange(for: CGFloat.self) { row in
                let shown = row.bounds(of: .scrollView)?.height ?? 0
                return shown > row.size.height ? row.frame(in: .scrollView).minY / (shown - row.size.height) : 0
            } action: { [movement] in movement.rowAnchor = $0 }
            .id(Self.suggestionID)
    }

    /// Worked out again each time Home is left in peace after something may have changed.
    private var suggestionKey: [AnyHashable] {
        [hasInterests && isIdle && asked == nil, items.count, items.first?.id, collections.map(\.id)]
    }

    private func suggest() async {
        guard hasInterests, isIdle, asked == nil else { return }
        // Several changes often come together.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        // Filing into a shared collection would send the save to the others.
        let shared = collections.filter { sharing.isOn && sharing.shared(from: $0.id) != nil }.map(\.name)
        // The row comes and changes only while Home is at the very top and untouched, so no card moves from under a finger.
        await suggester.refresh(items, without: shared) { movement.isStillAtTop(since: shownAt) }
    }

    private func saves(_ home: HomeContents, _ today: Today) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let openCollection {
                CollectionHeader(collection: openCollection) { filter = .all }.padding(.horizontal, Metrics.margin)
            }
            if filter == .unnamed {
                Button { bringing = .names } label: { OptionLabel(text: "Name a Few", symbol: "pencil") }
                    .buttonStyle(.option)
                    .padding(.horizontal, Metrics.margin)
                    .accessibilityIdentifier("nameAFewUnnamed")
            }
            rows(home, today)
        }
    }

    @ViewBuilder
    private func rows(_ home: HomeContents, _ today: Today) -> some View {
        let columns = LibraryRows.columns(for: typeSize, width), now = AppConfig.now
        let sections = keptSections.value(for: .init(home.items, in: filter, columns: columns, now: now)) {
            HomeContents.sections(home.items, in: filter, columns: columns, now: now)
        }
        if sections.isEmpty {
            ContentUnavailableView("Nothing Here Yet", systemImage: "rectangle.stack",
                                   description: openCollection == nil ? nil : Text("Touch and hold anything in your library, then choose Collections."))
                .padding(.top, 40)
        } else if filter == .all {
            firstSavesAndTheRest(sections, columns: columns, today: today)
        } else {
            libraryRows(sections, columns: columns)
        }
    }

    private func libraryRows(_ sections: [LibraryLayout.Section<Item>], columns: Int) -> some View {
        LibraryRows(sections: sections, columns: columns, onNameAFew: { bringing = .importedNames }) { organizing = $0 }
    }

    private func sectionRows(_ sections: [LibraryLayout.Section<Item>], columns: Int, continues: Bool = false, gap: CGFloat = 0) -> some View {
        SectionRows(sections: sections, columns: columns, continues: continues, gap: gap, onNameAFew: { bringing = .importedNames }) { organizing = $0 }
    }

    /// The newest saves come first. The other ways back into the library wait below them. All of it is one lazy stack,
    /// so the space above each part is what it needs less the space between rows.
    private func firstSavesAndTheRest(_ sections: [LibraryLayout.Section<Item>], columns: Int, today: Today) -> some View {
        let cut = LibraryLayout.cut(sections)
        var today = today
        today.leaveOut(Set(cut.first.flatMap(\.rows).flatMap(\.items).map(\.id)))
        let offer = suggestion, made = madeCollection
        let isBroken = offer != nil || made != nil || today.hasRows
        let needsHeading = cut.isMidSection && isBroken
        return LazyVStack(alignment: .leading, spacing: Metrics.rowGap) {
            sectionRows(cut.first, columns: columns)
            // One view for both, or the lazy list keeps showing the question.
            if offer != nil || made != nil {
                suggestionRow {
                    if let made { InterestMadeRow(collection: made.collection, isNew: made.isNew) { openCollection(made.collection.id) } }
                    else if let offer { offerRow(offer) }
                }
            }
            if today.hasRows { TodayRows(today: today, followsSuggestion: offer != nil || made != nil) { catchUp() } }
            if needsHeading {
                SectionTitle("More saves").padding(.horizontal, Metrics.margin).padding(.top, 36 - Metrics.rowGap).padding(.bottom, 12 - Metrics.rowGap)
            }
            sectionRows(cut.rest, columns: columns, continues: true, gap: isBroken && !needsHeading ? 36 - Metrics.rowGap : 0)
        }
    }

    @ViewBuilder
    private func bottomBar(_ home: HomeContents) -> some View {
        VStack(spacing: 8) {
            if let text = undoableDelete.text {
                UndoBanner(text: text) { undoableDelete.undo() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let item = home.items.first(where: { $0.id == added?.item }) {
                UndoBanner(text: "Saved “\(item.title)”", button: "Open", identifier: "openAdded") {
                    added = nil
                    path = [.item(item)]
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let status = imports.status(of: nil) {
                PicturesAdded(status: status, movedOn: movedOn, onName: { bringing = .these($0) }, onClose: {
                    intro = IntroStep.after(intro, .closed)
                    imports.forget(nil)
                }, onFind: { path.append(.search(nil)) }, onShare: { showingHowToShare = true }, intro: intro)
                    .font(.subheadline)
                    // With the largest text it would cover Home, which it floats over.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thickMaterial, in: .rect(cornerRadius: 26, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .frame(maxWidth: 520)
            }
            let toBuy = Features.isOn(.groceries) ? groceries.count { !$0.isChecked } : 0
            if !home.items.isEmpty || toBuy > 0 || (hasInterests && !collections.isEmpty) {
                // For people who cook, or who have a list already.
                let hasUse = !groceries.isEmpty || home.hasRecipes
                HomeBar(groceries: Features.isOn(.groceries) && hasUse ? toBuy : nil, onGroceries: { showingGroceries = true },
                        onSearch: { path.append(.search(nil)) }, onAdd: { showingAdd = true })
            }
        }
    }

    // MARK: Actions

    private var hasInterests: Bool { Features.isOn(.collections) && Features.isOn(.interests) }

    private var isShown: Bool { scenePhase == .active && path.isEmpty }

    /// Home is showing and nothing is going on.
    private var isIdle: Bool {
        let isCovered = showingHowToShare || showingAdd || startingCollection || showingSettings || showingGroceries || showingInstagram || showingAIQuestion || organizing != nil || catchingUp != nil || bringing != nil || asked != nil
        return isShown && !isCovered && imports.interrupted.isEmpty && !savesImport.isRunning && filter == .all && undoableDelete.text == nil && !processor.isProcessing && !deepReader.isWaitingForAnswer
    }

    private func catchUp(startingWith named: [UUID] = []) {
        guard Features.isOn(.catchUp) else { return }
        let ids = Rediscovery.catchUp(in: items.filter { $0.status != .pending }.candidates, startingWith: named, now: AppConfig.now,
                                      limit: Rediscovery.sitting)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let batch = ids.compactMap { byID[$0] }
        guard !batch.isEmpty else { return }
        showingDailyPick = false
        path = [] // an item let go must not be open underneath
        catchingUp = CatchUpBatch(items: batch)
    }

    private func closeSheets() {
        (showingAdd, showingSettings, showingGroceries, showingInstagram, showingHowToShare) = (false, false, false, false, false)
        (organizing, catchingUp, showingAIQuestion, showingDailyPick, paywall, startingCollection) = (nil, nil, false, false, nil, false)
        (bringing, asked) = (nil, nil)
    }

    /// The Home Screen widget: the collection chosen for it, whatever was showing. As with search below, a sheet with
    /// something unsaved in it stays.
    private func openWidgetCollection() {
        router.collectionAsked = false
        guard !OnScreen.holdsSomethingUnsaved, hasInterests, let id = widget.chosen, id != undoableDelete.pendingCollection?.id,
              let collection = collections.first(where: { $0.id == id }) else { return }
        let isCovered = OnScreen.isCovered
        // Already there.
        if !isCovered, case .collection(let shown, _) = path.last, shown.id == id { return }
        closeSheets()
        sharing.joining = nil
        if isCovered { path = [] }
        Task {
            // A page can't come while a sheet is still going down.
            if isCovered { try? await Task.sleep(for: .seconds(0.7)) }
            path = [.collection(collection, .page)]
        }
    }

    /// The lock screen button: search with the keyboard up, whatever was showing. A sheet with something unsaved in
    /// it stays, and then nothing else happens.
    private func openSearch() {
        router.searchAsked = false
        guard !OnScreen.holdsSomethingUnsaved else { return }
        let isCovered = OnScreen.isCovered
        // Already searching: what's typed stays.
        if !isCovered, case .search = path.last {
            Task { await OnScreen.focusSearch() }
            return
        }
        closeSheets()
        sharing.joining = nil
        if isCovered { path = [] }
        Task {
            // The keyboard doesn't come up while a sheet is still going down.
            if isCovered { try? await Task.sleep(for: .seconds(0.7)) }
            path = [.search(nil)]
            await OnScreen.focusSearch()
        }
    }

    /// A file came from another app, whatever was showing.
    private func bringSaves() {
        savesImport.isAsked = false
        guard bringing != .saves else { return }
        let isCovered = !isIdle
        closeSheets()
        path = []
        Task {
            // A sheet can't come up while another is still going down.
            if isCovered { try? await Task.sleep(for: .seconds(0.7)) }
            bringing = .saves
        }
    }

    private func openCollection(_ id: UUID?) {
        guard let id else { return }
        router.collectionToOpen = nil
        guard hasInterests, let collection = collections.first(where: { $0.id == id }) else { return }
        closeSheets()
        path = [.collection(collection, .page)]
    }

    /// Opens the item a reminder was about, on top of whatever was showing.
    private func open(_ destination: NotificationRouter.Destination?) {
        guard let destination else { return }
        router.itemToOpen = nil
        guard let item = items.first(where: { $0.id == destination.item }) else { return }
        closeSheets()
        path = [destination.action == .planIt ? .planning(item) : .item(item)]
        // Nil late at night, when it's a recipe to look at and no longer tonight's dinner.
        if destination.action == .makeItTonight, Features.isOn(.planning), !item.isDone, let date = PlanOption.tonight.date(now: AppConfig.now) {
            Task { _ = await Reminders.plan(item, for: date) }
        }
    }
}

/// New each time something is added, so the same save added again gets the line's full time.
private struct JustAdded: Equatable {
    let item: UUID
    let id = UUID()
}

private struct AskedCollection: Identifiable {
    let id = UUID()
    let offer: InterestSuggester.Offer
    let existing: ItemCollection?
}

/// Bringing in Instagram's file, and naming what has no name.
private enum BringPage: Hashable, Identifiable {
    case saves, names, importedNames
    /// Names for just these.
    case these(Set<UUID>)
    var id: Self { self }
}

private struct LibrarySheets: ViewModifier {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(DeepReader.self) private var deepReader
    @Binding var showingHowToShare: Bool
    @Binding var showingAdd: Bool
    @Binding var added: JustAdded?
    @Binding var startingCollection: Bool
    @Binding var showingSettings: Bool
    @Binding var showingInstagram: Bool
    @Binding var bringing: BringPage?
    @Binding var showingAIQuestion: Bool
    @Binding var showingGroceries: Bool
    @Binding var catchingUp: CatchUpBatch?
    @Binding var organizing: Item?
    let onStartCollection: (ItemCollection, CollectionOpening) -> Void

    func body(content: Content) -> some View {
        content
            // Full height from the start: the keyboard is up at once, and a shorter sheet would jump, with Add under the finger.
            .sheet(isPresented: $showingAdd) {
                AddLinkSheet { item in
                    added = JustAdded(item: item.id)
                    AccessibilityNotification.Announcement("Saved \(item.title)").post()
                }
            }
            .sheet(isPresented: $showingHowToShare, onDismiss: { AppConfig.introStep = IntroStep.after(AppConfig.introStep, .closed) }) { HowToShareView() }
            .sheet(isPresented: $startingCollection) { StartCollection(onStart: onStartCollection) }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingInstagram) { ConnectInstagramView() }
            .sheet(item: $bringing) { page in
                switch page {
                case .saves: BringSavesView()
                case .names: NameAFewView()
                case .importedNames: NameAFewView(onlyImported: true)
                case .these(let ids): NameAFewView(only: ids)
                }
            }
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
            item.toggleFavorite()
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
