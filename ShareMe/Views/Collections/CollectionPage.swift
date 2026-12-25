import PhotosUI
import SwiftData
import SwiftUI
import ShareMeKit

/// What comes up first on a collection's page.
enum CollectionOpening: Hashable {
    case page
    /// Just made: how it's shown can still be chosen, and it asks for a date.
    case starting
    /// One picture at a time.
    case looks
}

@MainActor
extension ItemCollection {
    /// What's in it, without something just deleted. New pictures come first, but a set and a route keep their order.
    func saves(without deleted: UUID? = nil) -> [Item] {
        let saves = (items ?? []).filter { !$0.isDeleted && $0.id != deleted }
        switch style.view {
        case .looks, .list: return saves.sorted { $0.createdAt > $1.createdAt }
        // Saving something again doesn't move it.
        case .haveWant: return saves.sorted { ($0.firstSavedAt ?? $0.createdAt) < ($1.firstSavedAt ?? $1.createdAt) }
        case .map:
            let byAge = saves.sorted { ($0.firstSavedAt ?? $0.createdAt) < ($1.firstSavedAt ?? $1.createdAt) }
            return ChosenOrder.arranged(byAge, by: stopOrder) { $0.id.uuidString }
        }
    }

    func summary(of saves: [Item]) -> String { CollectionText.summary(style, count: saves.count, done: saves.count { $0.isDone(in: self) }) }

    var title: String { CollectionText.title(name: name, companion: companion) }

    var dateText: String? { date.map { CollectionDay.phrase($0, hasTime: dateHasTime, now: AppConfig.now) } }
}

private struct ToName: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
}

/// A collection, shown as pictures, as a set to complete, on a map or as a list.
struct CollectionPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(InboxProcessor.self) private var processor
    @Environment(PictureImport.self) private var imports
    @Environment(Sharing.self) private var sharing
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(CollectionWidget.self) private var widget
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let collection: ItemCollection
    /// Everything saved, to add from.
    let library: [Item]
    let opening: CollectionOpening
    /// The back button's color, which has to suit what's behind it.
    @Binding var backTint: Color?

    @State private var screen = Viewport()
    @State private var heroIsPast = false
    @State private var isStarting: Bool
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var addingLink = false
    @State private var naming: ToName?
    @State private var sheet: CollectionSheet?
    @State private var look: LookStart?
    @State private var hasShownLooks = false
    @State private var hasOffered = false
    /// What was saved before and fits, while the row about it is there.
    @State private var fitting: [UUID] = []
    @State private var renaming = false
    @State private var askingWidget = false
    @State private var draft = ""

    init(collection: ItemCollection, library: [Item], opening: CollectionOpening, backTint: Binding<Color?>) {
        self.collection = collection
        self.library = library
        self.opening = opening
        _backTint = backTint
        _isStarting = State(initialValue: opening == .starting)
    }

    var body: some View {
        // Reading anything from a collection that's gone would crash.
        if collection.isDeleted || collection.modelContext == nil {
            ContentUnavailableView("Deleted", systemImage: "trash")
        } else {
            content
        }
    }

    private var style: CollectionStyle { collection.style }
    private var adding: PictureImport.Status? { imports.status(of: collection) }
    private var isAdding: Bool { adding?.isRunning == true }

    /// There's something saved that isn't in here yet.
    private var hasMoreSaves: Bool {
        let inside = Set((collection.items ?? []).map(\.id))
        return library.contains { !inside.contains($0.id) }
    }

    private var content: some View {
        let saves = collection.saves(without: undoableDelete.pending?.id)
        let stops = style.view == .map ? Stop.all(in: saves, of: collection) : []
        let hasMap = stops.contains { $0.placed != nil }
        let barLook = heroIsPast ? nil : hasMap ? mapLook : HeroLook.paper(style.view.paper)
        return page(saves, stops, hasMap: hasMap)
            .floatingAtBottom { bottom(saves, stops) }
            .background(Color.page)
            .barOverHero(title: collection.name, look: barLook)
            .toolbarRole(.editor)
            .toolbar { toolbar(barLook) }
            .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
            .onChange(of: barLook, initial: true) { _, look in backTint = look.map { BarIcon.ink($0) } ?? .ink }
            .onAppear {
                backTint = barLook.map { BarIcon.ink($0) } ?? .ink
                if opening == .looks, !hasShownLooks, let first = saves.first {
                    hasShownLooks = true
                    look = LookStart(id: first.id)
                }
            }
            .onDisappear { imports.forget(collection.id) }
            // Again after a new name, which something else fits.
            .task(id: collection.name) { await offerSaves() }
            .modifier(CollectionPresentations(collection: collection, library: library, sheet: $sheet, look: $look, addingLink: $addingLink, onAddSaves: add, onOfferDone: closeOffer))
            .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: 30, selectionBehavior: .ordered, matching: .images)
            .sheet(item: $naming) { NameAFewView(only: $0.ids) }
            .onChange(of: photos) { _, chosen in
                guard !chosen.isEmpty else { return }
                photos = []
                add(chosen) { try? await $0.loadTransferable(type: Data.self) }
            }
            .alert("Rename Collection", isPresented: $renaming) {
                TextField("Name", text: $draft)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { collection.rename(to: name) }
                }
            }
            .alert("Show on Home Screen", isPresented: $askingWidget) {
                Button("Cancel", role: .cancel) {}
                Button("Show") { widget.choose(collection, in: context) }
            } message: {
                // A plain string: the app's name is filled in.
                Text("Its pictures can also be seen where widgets show on a locked phone. To see it, add the " + AppInfo.name + " widget to your Home Screen.")
            }
            .sensoryFeedback(.success, trigger: isAdding) { was, isRunning in was && !isRunning }
    }

    /// Bars over a map need a light or a dark backing, like the map itself.
    private var mapLook: HeroLook { .paper(scheme == .dark ? .sea : .stone) }

    // MARK: Page

    private func page(_ saves: [Item], _ stops: [Stop], hasMap: Bool) -> some View {
        let barBottom = screen.topInset
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if hasMap {
                        StopsMap(stops: stops.compactMap(\.placed), topInset: screen.topInset) { sheet = .map }
                    } else {
                        header(saves)
                    }
                }
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    if hasMap { mapTitle(saves) }
                    chooser(saves)
                    added
                    CollectionDateRow(collection: collection) { sheet = .date(isAsking: false) }
                    if let shared = sharing.shared(from: collection.id) { SharedVersionRow(shared: shared) }
                    // Right above the other way to the saves, when that's there.
                    offerRow.padding(.bottom, saves.isEmpty ? 0 : 14)
                    if saves.isEmpty {
                        if hasMoreSaves {
                            Button { sheet = .saves } label: { OptionLabel(text: "Choose From Your Saves", symbol: "square.stack") }
                                .buttonStyle(.option)
                                .accessibilityIdentifier("chooseSaves")
                                .padding(.bottom, 14)
                        }
                        EmptySlots(view: style.view, onAdd: addPictures)
                    } else {
                        self.saves(saves, stops)
                    }
                }
                .padding(.horizontal, Metrics.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.page, in: .rect(topLeadingRadius: hasMap ? 22 : 0, topTrailingRadius: hasMap ? 22 : 0, style: .continuous))
                .padding(.top, hasMap ? -22 : 0)
            }
            .foregroundStyle(Color.ink)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private func header(_ saves: [Item]) -> some View {
        let look = HeroLook.paper(style.view.paper)
        let height = screen.topInset + 176
        return HeroView(look: look, picture: nil, size: HeroSize(height: height, picture: 0, melt: 0, paper: height), topInset: screen.topInset) {
            VStack(alignment: .leading, spacing: 12) {
                NameText(text: collection.name, size: 72, line: 64, tracking: -1.8, maxLines: 3, minimumScale: 0.55, ink: UIColor(hex: look.inkHex))
                    .accessibilityIdentifier("collectionName")
                if !saves.isEmpty { Text(collection.summary(of: saves)).font(.callout.weight(.medium)) }
            }
        }
    }

    private func mapTitle(_ saves: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            NameText(text: collection.name, size: 46, line: 42, tracking: -1, maxLines: 3, minimumScale: 0.6)
                .accessibilityIdentifier("collectionName")
            Text(collection.summary(of: saves)).font(.callout).foregroundStyle(Color.inkSecondary)
        }
        .padding(.top, 22)
        .padding(.bottom, 8)
    }

    /// Says only that there's something: whoever looks on sees no name and no picture until it's tapped.
    @ViewBuilder
    private var offerRow: some View {
        let inside = Set((collection.items ?? []).map(\.id))
        let offered = fitting.filter { id in !inside.contains(id) && library.contains { $0.id == id } }
        if !offered.isEmpty {
            Button { sheet = .offered(offered) } label: { OptionLabel(text: "You also saved some that fit", symbol: "rectangle.stack.badge.plus") }
                .buttonStyle(.option)
                .accessibilityIdentifier("offeredSaves")
        }
    }

    /// What was typed only suggests a view, so the others are one tap away while it's new.
    @ViewBuilder
    private func chooser(_ saves: [Item]) -> some View {
        if saves.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                CollectionViewPicker(selection: style.view, onSelect: show)
                Text(style.view.explanation).foregroundStyle(Color.inkSecondary)
            }
            .padding(.top, 18)
            .padding(.bottom, 18)
        }
    }

    @ViewBuilder
    private var added: some View {
        if let adding {
            PicturesAdded(status: adding, isHaveWant: style.view == .haveWant) { naming = ToName(ids: $0) }
                .padding(.top, 16)
                // Under the button comes the collection's own.
                .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func saves(_ saves: [Item], _ stops: [Stop]) -> some View {
        switch style.view {
        case .looks: LookGrid(collection: collection, saves: saves) { look = LookStart(id: $0.id) }
        case .haveWant: HaveWantGrid(collection: collection, saves: saves)
        case .map: StopRows(collection: collection, stops: stops) { sheet = .place($0) }
        case .list: CheckRows(collection: collection, saves: saves)
        }
    }

    // MARK: Bar

    private func bottom(_ saves: [Item], _ stops: [Stop]) -> some View {
        VStack(spacing: 0) {
            if let text = undoableDelete.text {
                UndoBanner(text: text) { undoableDelete.undo() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            ActionBar {
                if saves.isEmpty {
                    Button(action: addPictures) { ActionLabel("Add From Your Photos", symbol: "photo.on.rectangle", isBusy: isAdding, spinner: .white) }
                        .buttonStyle(.main)
                        .busy(isAdding)
                        .accessibilityIdentifier("addPictures")
                    if isStarting {
                        Button("Skip") {
                            isStarting = false
                            sheet = .date(isAsking: true)
                        }
                        .buttonStyle(besideMain)
                        .accessibilityIdentifier("skipPictures")
                    } else {
                        Button("Link") { addingLink = true }.buttonStyle(besideMain).accessibilityLabel("Add a Link")
                    }
                } else {
                    actions(saves, stops)
                }
            }
        }
        .animation(reduceMotion ? Feel.calm : .snappy, value: undoableDelete.text)
    }

    private var besideMain: ActionButtonStyle { ActionButtonStyle(kind: .quiet, fills: false) }

    @ViewBuilder
    private func actions(_ saves: [Item], _ stops: [Stop]) -> some View {
        switch style.view {
        case .looks:
            Button { look = LookStart(id: saves[0].id) } label: { ActionLabel("Show Full Screen", symbol: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(.main)
                .accessibilityIdentifier("showFullScreen")
            addMenu(besideMain)
        case .haveWant:
            if saves.allSatisfy({ $0.isDone(in: collection) }) {
                addMenu(.main)
            } else {
                let list = WantList(collection, saves: saves)
                ShareLink(item: list, message: Text(list.text), preview: SwiftUI.SharePreview("\(collection.name), still looking for")) { ActionLabel("Send Want List", symbol: "square.and.arrow.up") }
                    .buttonStyle(.main)
                    .accessibilityIdentifier("sendWantList")
                addMenu(besideMain)
            }
        case .map:
            if let next = stops.first(where: { $0.coordinate != nil && !$0.isDone }), let number = next.number {
                Button { next.place?.openInMaps(named: next.item.title, openURL) } label: { ActionLabel("Directions to \(number)", symbol: "location.fill") }
                    .buttonStyle(.main)
                    .accessibilityHint(next.name)
                Button(style.doneWord.action) { withAnimation(reduceMotion ? Feel.calm : .snappy) { next.item.markDone(true, in: collection) } }
                    .buttonStyle(besideMain)
                    .accessibilityHint(next.name)
            } else {
                addMenu(.main)
            }
        case .list:
            addMenu(.main)
        }
    }

    private func addMenu(_ look: ActionButtonStyle) -> some View {
        Menu { addOptions } label: { ActionLabel("Add") }
            .menuStyle(.button)
            .buttonStyle(look)
            .busy(isAdding)
            .accessibilityIdentifier("addToCollection")
    }

    @ViewBuilder
    private var addOptions: some View {
        Button(action: addPictures) { Label("From Your Photos", systemImage: "photo.on.rectangle") }
        Button { addingLink = true } label: { Label("A Link or Note", systemImage: "link") }
        if hasMoreSaves {
            Button { sheet = .saves } label: { Label("From Your Saves", systemImage: "square.stack") }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ look: HeroLook?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 0) {
                NavigationLink(value: Route.search(collection)) { BarIcon(symbol: "magnifyingglass", look: look, hasBacking: false) }
                    .accessibilityLabel("Search \(collection.name)")
                    .accessibilityIdentifier("searchCollection")
                Menu { options } label: { BarIcon(symbol: "ellipsis", look: look, hasBacking: false) }
                    .accessibilityLabel("Collection Options")
            }
            .background { BarBacking(shape: Capsule(), look: look) }
        }
        .withoutGlass()
    }

    @ViewBuilder
    private var options: some View {
        Picker(selection: Binding { style.view } set: { show($0) }) {
            ForEach(CollectionView.shown) { Label($0.title, systemImage: $0.symbolName).tag($0) }
        } label: {
            Label("Show As", systemImage: "square.grid.2x2")
        }
        .pickerStyle(.menu)
        if style.view == .haveWant, collection.items?.contains(where: { !$0.isDone(in: collection) }) == true {
            Button(action: haveAll) { Label("Mark All as \(style.doneWord.label)", systemImage: "checkmark.circle") }
        }
        if style.view == .map, collection.items?.filter({ $0.digest.details.place?.latitude != nil }).count ?? 0 > 1 {
            Button { sheet = .order } label: { Label("Change the Order", systemImage: "arrow.up.arrow.down") }
        }
        if collection.items?.isEmpty == false {
            // Works with sharing off: it's only a message.
            Button { sheet = .send } label: { Label("Send as Text", systemImage: "square.and.arrow.up") }
        }
        Divider()
        addOptions
        Button { sheet = .date(isAsking: false) } label: {
            Label(collection.date == nil && collection.companion == nil ? "Add a Date" : "Change the Date", systemImage: "calendar")
        }
        Button {
            draft = collection.name
            renaming = true
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        if widget.isAvailable {
            if widget.chosen == collection.id {
                Button { widget.choose(nil, in: context) } label: { Label("Remove From Home Screen", systemImage: "minus.square") }
            } else {
                Button { askingWidget = true } label: { Label("Show on Home Screen", systemImage: "plus.square.on.square") }
            }
        }
        if sharing.canStart, sharing.shared(from: collection.id) == nil, collection.items?.isEmpty == false {
            Divider()
            Button { sheet = .share } label: { Label("Share With Others", systemImage: "person.badge.plus") }
        }
        Divider()
        // LibraryView closes its page.
        Button(role: .destructive) { undoableDelete.delete(collection, isShared: sharing.shared(from: collection.id) != nil, in: context) } label: { Label("Delete Collection", systemImage: "trash") }
    }

    // MARK: Actions

    private func show(_ view: CollectionView) {
        guard view != style.view else { return }
        withAnimation(reduceMotion ? Feel.calm : Feel.select) { collection.style = .showing(view, name: collection.name) }
    }

    /// Quicker than one at a time, when all of them were just added.
    private func haveAll() {
        let wanted = collection.saves(without: undoableDelete.pending?.id).filter { !$0.isDone(in: collection) }
        let takeBack = withAnimation(reduceMotion ? Feel.calm : .snappy) { collection.markDone(wanted) }
        undoableDelete.offer("Marked \(wanted.count) as \(style.doneWord.label)", in: context) { takeBack() }
    }

    private func addPictures() {
        #if DEBUG
        // The system's picker runs outside the app, where a test can't rely on what's in it.
        if AppConfig.hasArgument("-samplePhotos") {
            add(SampleData.photos(for: style.view)) { SampleData.photo($0) }
            return
        }
        #endif
        choosingPhotos = true
    }

    private func add<Source>(_ sources: [Source], load: @escaping (Source) async -> Data?) {
        Task {
            await imports.add(sources, to: collection, with: processor, in: context, load: load)
            if imports.status(of: collection)?.outcome.added ?? 0 > 0 { await finishStarting() }
        }
    }

    /// After a collection is started, its page says if something saved before fits, until that's used or refused.
    private func offerSaves() async {
        let id = collection.id.uuidString
        if opening == .starting, !hasOffered {
            hasOffered = true
            AppConfig.offeringSaves.insert(id)
        }
        guard AppConfig.offeringSaves.contains(id) else { return }
        await LibrarySearch.shared.refresh(library)
        guard !Task.isCancelled, collection.modelContext != nil else { return }
        let inside = Set((collection.items ?? []).map(\.id))
        let found = await LibrarySearch.shared.belonging(to: collection.name, in: library.filter { !inside.contains($0.id) })
        guard !Task.isCancelled else { return }
        fitting = found.map(\.id)
    }

    private func closeOffer() {
        AppConfig.offeringSaves.remove(collection.id.uuidString)
        fitting = []
    }

    private func add(_ saves: [Item]) {
        withAnimation(reduceMotion ? Feel.calm : .snappy) { collection.add(saves) }
        Task { await finishStarting() }
    }

    /// The first ones are in, so it asks for a date.
    private func finishStarting() async {
        guard isStarting else { return }
        isStarting = false
        // Long enough to see that they arrived.
        try? await Task.sleep(for: .seconds(1.2))
        guard !collection.isDeleted, collection.modelContext != nil else { return }
        if collection.date == nil, sheet == nil, look == nil { sheet = .date(isAsking: true) }
    }
}

extension CollectionView {
    /// In the order people see them.
    static let shown: [CollectionView] = [.looks, .haveWant, .map, .list]
}

// MARK: - What can be on top of it

enum CollectionSheet: Identifiable, Equatable {
    case date(isAsking: Bool)
    case place(Item)
    case map
    case order
    case saves
    /// The picker again, from the row about what fits.
    case offered([UUID])
    case share
    case send

    var id: String {
        switch self {
        case .date: return "date"
        case .place(let item): return item.id.uuidString
        case .map: return "map"
        case .order: return "order"
        case .saves: return "saves"
        case .offered: return "offered"
        case .share: return "share"
        case .send: return "send"
        }
    }

    static func == (a: CollectionSheet, b: CollectionSheet) -> Bool { a.id == b.id }
}

/// Where in the pictures to start.
struct LookStart: Identifiable {
    let id: UUID
}

private struct CollectionPresentations: ViewModifier {
    @Environment(UndoableDelete.self) private var undoableDelete
    let collection: ItemCollection
    let library: [Item]
    @Binding var sheet: CollectionSheet?
    @Binding var look: LookStart?
    @Binding var addingLink: Bool
    let onAddSaves: ([Item]) -> Void
    let onOfferDone: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .date(let isAsking): CollectionDateSheet(collection: collection, isAsking: isAsking)
                case .place(let item): PlacePrompt(item: item)
                case .map: StopsMapSheet(name: collection.name, stops: Stop.all(in: collection.saves(without: undoableDelete.pending?.id), of: collection).compactMap(\.placed))
                case .order: StopOrderSheet(collection: collection)
                case .saves: SavePicker(inside: Set((collection.items ?? []).map(\.id)), library: library, name: collection.name, onAdd: onAddSaves)
                case .offered(let ids):
                    SavePicker(inside: Set((collection.items ?? []).map(\.id)), library: library, name: collection.name, offering: ids, onRefuse: onOfferDone) {
                        onOfferDone()
                        onAddSaves($0)
                    }
                case .share: ShareCollectionSheet(collection: collection, saves: collection.saves(without: undoableDelete.pending?.id))
                case .send:
                    let saves = SharedCopies.saves(collection.saves(without: undoableDelete.pending?.id))
                    ActivitySheet(text: SharedOffer.message(name: collection.name, saves: saves)).presentationDetents([.medium, .large])
                }
            }
            .sheet(isPresented: $addingLink) { AddLinkSheet(collection: collection) }
            .fullScreenCover(item: $look) { LookViewer(collection: collection, start: $0.id) }
    }
}

// MARK: - Parts

/// The four ways to show a collection, with the chosen one on a tile that slides.
struct CollectionViewPicker: View {
    let selection: CollectionView
    let onSelect: (CollectionView) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tile

    private var isStrong: Bool { contrast == .increased }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    ForEach(CollectionView.shown) { view in ChoiceRow(title: view.title, isSelected: selection == view) { onSelect(view) } }
                }
            } else {
                HStack(spacing: 0) { ForEach(CollectionView.shown) { part($0) } }
                    .padding(4)
                    .frame(minHeight: 68)
                    .background(Color.track, in: .rect(cornerRadius: 20, style: .continuous))
                    .overlay { if isStrong { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.controlRing, lineWidth: 1) } }
            }
        }
        .animation(reduceMotion ? Feel.calm : Feel.select, value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func part(_ view: CollectionView) -> some View {
        let isSelected = selection == view
        return Button { onSelect(view) } label: {
            VStack(spacing: 4) {
                Image(systemName: view.symbolName)
                    .font(.system(size: 19, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentText : .inkSecondary)
                    .frame(height: 24)
                    .accessibilityHidden(true)
                Text(view.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.ink : .inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background { if isSelected { thumb } }
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(view.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let drawn = shape.fill(Color.thumb)
            .shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
            .overlay { if isStrong { shape.strokeBorder(Color.ink, lineWidth: 2) } }
        if reduceMotion { drawn } else { drawn.matchedGeometryEffect(id: "tile", in: tile) }
    }
}

/// When it's for and who with, if either is known.
struct CollectionDateRow: View {
    let collection: ItemCollection
    let onChange: () -> Void

    var body: some View {
        if collection.date != nil || collection.companion != nil {
            Button(action: onChange) {
                HStack(spacing: 0) {
                    Image(systemName: collection.date == nil ? "person" : "calendar").font(.system(size: 19)).frame(minWidth: 36, alignment: .leading).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        if let date = collection.dateText { Text(date).font(.headline) }
                        if let companion = collection.companion { Text("With \(companion)").font(.subheadline).foregroundStyle(Color.inkSecondary) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if let remindAt = collection.remindAt, remindAt > AppConfig.now {
                        Image(systemName: "bell.fill").font(.system(size: 15)).foregroundStyle(Color.inkSecondary).padding(.trailing, 10).accessibilityLabel("Reminder on")
                    }
                    Chevron()
                }
                .foregroundStyle(Color.ink)
            }
            .buttonStyle(RowButtonStyle(minHeight: 64))
            .accessibilityHint("Changes the date")
            .accessibilityIdentifier("collectionDate")
        }
    }
}

/// Where the saves will go. The first one adds some.
struct EmptySlots: View {
    let view: CollectionView
    let onAdd: () -> Void

    var body: some View {
        switch view {
        case .looks:
            HStack(alignment: .top, spacing: Metrics.columnGap) {
                VStack(spacing: Metrics.columnGap) {
                    first(height: 204)
                    slot(height: 150)
                }
                VStack(spacing: Metrics.columnGap) {
                    slot(height: 164)
                    slot(height: 190)
                }
            }
        case .haveWant:
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Want")
                HStack(spacing: 10) {
                    first(height: 148)
                    slot(height: 148)
                    slot(height: 148)
                }
                SectionTitle("Have").padding(.top, 12)
                HStack(spacing: 10) { ForEach(0..<3, id: \.self) { _ in slot(height: 148) } }
            }
        case .map: first(height: 280, symbol: "mappin.and.ellipse")
        case .list:
            VStack(spacing: Metrics.columnGap) {
                first(height: 72)
                slot(height: 72)
                slot(height: 72)
            }
        }
    }

    private func outline(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: Metrics.coverRadius, style: .continuous).strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
    }

    private func slot(height: CGFloat) -> some View { outline(.line).frame(height: height).frame(maxWidth: .infinity).accessibilityHidden(true) }

    private func first(height: CGFloat, symbol: String = "plus") -> some View {
        Button(action: onAdd) {
            outline(.controlRing)
                .overlay { Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Color.ink) }
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Add From Your Photos")
    }
}
