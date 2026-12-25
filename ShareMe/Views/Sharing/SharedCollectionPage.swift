import SwiftData
import SwiftUI
import ShareMeKit

/// A collection that several people add to. It looks like one's own, and says quietly who did what.
struct SharedCollectionPage: View {
    private enum Sheet: String, Identifiable {
        case people, invite, saves, map
        var id: String { rawValue }
    }

    private enum Naming { case collection, me }

    /// Chosen to go in. They're looked at first.
    private struct Adding: Identifiable {
        let id = UUID()
        let saves: [SharedOffer.Save]
    }

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Sharing.self) private var sharing
    @Environment(LibrarySaver.self) private var saver
    @Environment(UndoableDelete.self) private var undoableDelete
    @Query private var collections: [ItemCollection]
    let id: UUID
    /// Everything saved, to add from.
    let library: [Item]
    /// The back button's color, which has to suit what's behind it.
    @Binding var backTint: Color?
    /// Shows another page in place of this one. Nil is Home.
    let onGo: (Route?) -> Void

    @State private var screen = Viewport()
    @State private var heroIsPast = false
    @State private var sheet: Sheet?
    @State private var chosen: [SharedOffer.Save] = []
    @State private var adding: Adding?
    @State private var isAskingAboutTicks = false
    @State private var isLeaving = false
    /// Said among the people, and asked about once that sheet has gone.
    @State private var wantsToLeave = false
    @State private var removing: SharedDisplay.Post?
    @State private var report: SharedReport?
    @State private var problem: String?
    @State private var hasCopied = false
    @State private var naming: Naming?
    @State private var draft = ""

    var body: some View {
        if let shared = sharing[id] {
            page(shared).task(id: id) { await sharing.watch(id) }
        } else {
            ContentUnavailableView("Not Here Any More", systemImage: "person.2").onAppear { backTint = nil }
        }
    }

    private func page(_ shared: SharedDisplay) -> some View {
        let stops = shared.style.view == .map ? shared.stops : []
        let barLook = heroIsPast ? nil : stops.isEmpty ? HeroLook.paper(shared.style.view.paper) : HeroLook.paper(scheme == .dark ? .sea : .stone)
        return asking(sheets(contents(shared, stops), shared, stops), shared)
            .floatingAtBottom { bar(shared) }
            .background(Color.page)
            .barOverHero(title: shared.name, look: barLook)
            .toolbarRole(.editor)
            .toolbar { toolbar(shared, barLook) }
            .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
            .onChange(of: barLook, initial: true) { _, look in backTint = look.map { BarIcon.ink($0) } ?? .ink }
            .onAppear { backTint = barLook.map { BarIcon.ink($0) } ?? .ink }
            .sensoryFeedback(.success, trigger: hasCopied) { _, new in new }
    }

    private func sheets(_ content: some View, _ shared: SharedDisplay, _ stops: [PlacedStop]) -> some View {
        content
            .sheet(item: $sheet) {
                if wantsToLeave { (wantsToLeave, isLeaving) = (false, true) }
                if !chosen.isEmpty { (chosen, adding) = ([], Adding(saves: chosen)) }
            } content: { sheet in
                switch sheet {
                case .people: PeopleSheet(id: id) { wantsToLeave = true }
                case .invite: InviteSheet(id: id)
                case .saves: SavePicker(inside: inside(shared), library: library, footnote: "Your notes and photos stay with you.", next: "Continue") { chosen = SharedCopies.saves($0) }
                case .map: StopsMapSheet(name: shared.name, stops: stops)
                }
            }
            .sheet(item: $adding) { adding in
                AddToSharedSheet(name: shared.name, saves: adding.saves, room: room(shared)) { offer in
                    change { try await $0.add(offer, to: id) }
                }
            }
            .modifier(Reporting(shared: shared, report: $report))
    }

    private func asking(_ content: some View, _ shared: SharedDisplay) -> some View {
        content
            .modifier(LeaveQuestion(shared: shared, isAsking: $isLeaving) { leave(shared, keepingCopy: $0) })
            .modifier(TicksQuestion(shared: shared, isAsking: $isAskingAboutTicks) { goOn(shared, withDone: $0) })
            .confirmationDialog("Remove for everyone?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { post in
                Button("Remove", role: .destructive) { change { try await $0.remove(post, from: id) } }
            } message: { _ in
                Text("Nobody sees it here any more. Copies in your libraries stay.")
            }
            .alert("Didn’t Work", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .alert(naming == .me ? "Your Name" : "Rename for Everyone", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { what in
                TextField("Name", text: $draft)
                Button("Cancel", role: .cancel) {}
                Button(what == .me ? "Continue" : "Save") { named(what, shared) }.disabled(what == .me && draft.personName == nil)
            } message: { what in
                if what == .me { Text("Everyone in the collection sees it. You’re asked only once.") }
            }
    }

    // MARK: Contents

    private func contents(_ shared: SharedDisplay, _ stops: [PlacedStop]) -> some View {
        let barBottom = screen.topInset
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if stops.isEmpty { header(shared) } else { StopsMap(stops: stops, topInset: screen.topInset) { sheet = .map } }
                }
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    if !stops.isEmpty { mapTitle(shared) }
                    PeopleRow(shared: shared) { sheet = .people }
                    notice(shared)
                    copied(shared)
                    if shared.hidesPictures, !shared.isOver, !shared.isPaused { hiddenPictures }
                    saves(shared)
                }
                .padding(.horizontal, Metrics.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.page, in: .rect(topLeadingRadius: stops.isEmpty ? 0 : 22, topTrailingRadius: stops.isEmpty ? 0 : 22, style: .continuous))
                .padding(.top, stops.isEmpty ? 0 : -22)
            }
            .foregroundStyle(Color.ink)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: .top)
        .refreshable {
            await sharing.service.sync(id)
            await sharing.refresh()
        }
        .animation(reduceMotion ? Feel.calm : .snappy, value: shared)
    }

    private func header(_ shared: SharedDisplay) -> some View {
        let look = HeroLook.paper(shared.style.view.paper), height = screen.topInset + 176
        return HeroView(look: look, picture: nil, size: HeroSize(height: height, picture: 0, melt: 0, paper: height), topInset: screen.topInset) {
            VStack(alignment: .leading, spacing: 12) {
                NameText(text: shared.name, size: 72, line: 64, tracking: -1.8, maxLines: 3, minimumScale: 0.55, ink: UIColor(hex: look.inkHex))
                    .accessibilityIdentifier("sharedName")
                Text(shared.summary).font(.callout.weight(.medium))
            }
        }
    }

    private func mapTitle(_ shared: SharedDisplay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            NameText(text: shared.name, size: 46, line: 42, tracking: -1, maxLines: 3, minimumScale: 0.6).accessibilityIdentifier("sharedName")
            Text(shared.summary).font(.callout).foregroundStyle(Color.inkSecondary)
        }
        .padding(.top, 22)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func saves(_ shared: SharedDisplay) -> some View {
        let actions = SharedPostActions(canChange: shared.canChange) { post in
            change { try await $0.mark(post, done: !post.isDone, in: id) }
        } remove: {
            removing = $0
        } report: {
            report = $0
        }
        if shared.posts.isEmpty {
            Text(shared.canChange ? "Nothing here yet. Whatever you add, everyone here sees." : "There was nothing in it.").foregroundStyle(Color.inkSecondary).padding(.top, 24)
        } else {
            switch shared.style.view {
            case .looks, .haveWant: SharedGrid(shared: shared, actions: actions)
            case .map, .list: SharedRows(shared: shared, actions: actions)
            }
            if shared.canChange {
                Text("Everyone here sees what you add and tick off, with your name. Your notes and photos stay with you.")
                    .font(.footnote)
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.top, 16)
            }
        }
    }

    private var hiddenPictures: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { change { try await $0.showPictures(true, in: id) } } label: { OptionLabel(text: "Show Their Pictures", symbol: "photo", leadsOn: false) }
                .buttonStyle(.option)
                .accessibilityIdentifier("showPictures")
            Text("They come from Instagram, TikTok and the like, which can see that you looked.").font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 8)
        }
    }

    // MARK: How it's doing

    @ViewBuilder
    private func notice(_ shared: SharedDisplay) -> some View {
        if let notice = sharing.notice(for: shared) {
            NoticeCard(notice: notice) {
                switch notice.way {
                case .tryAgain: Button("Try Again") { change { try await $0.tryAgain(id) } }.accessibilityIdentifier("tryAgain")
                case .seePeople: Button("See Who’s Here") { sheet = .people }
                // These are the page's main button.
                case .startAgain, .saveCopy, nil: EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private func copied(_ shared: SharedDisplay) -> some View {
        if hasCopied {
            Label { Text("Saved to your library. Only you see that copy.") } icon: {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.done)
            }
            .padding(.top, 16)
            .accessibilityIdentifier("copySaved")
        }
    }

    // MARK: Buttons

    private var besideMain: ActionButtonStyle { ActionButtonStyle(kind: .quiet, fills: false) }

    private func bar(_ shared: SharedDisplay) -> some View {
        ActionBar {
            if shared.canStartAgain {
                Button { goOn(shared) } label: { ActionLabel(sharing.next(after: shared) == nil ? "Start a New One" : "Open the New One", isBusy: sharing.isWorking, spinner: .white) }
                    .buttonStyle(.main)
                    .busy(sharing.isWorking)
                    .accessibilityIdentifier("startAgain")
                Button("Save a Copy") { saveCopy(shared) }.buttonStyle(besideMain).busy(sharing.isWorking)
            } else if !shared.canChange, shared.state != .needsUpdate {
                copyButton(shared)
                if sharing.canStart {
                    Button(sharing.next(after: shared) == nil ? "Share Again" : "Open the New One") { goOn(shared) }
                        .buttonStyle(besideMain)
                        .busy(sharing.isWorking)
                        .accessibilityHint("Starts a new shared collection of your own with the same saves")
                        .accessibilityIdentifier("shareAgain")
                }
            } else if shared.canChange {
                Button { sheet = .saves } label: { ActionLabel("Add Your Saves", symbol: "plus") }
                    .buttonStyle(.main)
                    .accessibilityIdentifier("addToShared")
                // With large text two buttons leave no room for the saves. It's in the menu and under People too.
                if shared.canInvite, !typeSize.isAccessibilitySize { Button("Invite") { sheet = .invite }.buttonStyle(besideMain).accessibilityLabel("Invite Someone").accessibilityIdentifier("invite") }
            } else {
                copyButton(shared)
            }
        }
    }

    @ViewBuilder
    private func copyButton(_ shared: SharedDisplay) -> some View {
        // Not one that's just been deleted.
        if let copy = SharedCopies.collection(for: shared, in: collections.filter { $0.id != undoableDelete.pendingCollection?.id }), hasCopied, Features.isOn(.interests) {
            Button("Open Your Copy") { onGo(.collection(copy, .page)) }.buttonStyle(.main).accessibilityIdentifier("openCopy")
        } else {
            Button(hasCopied ? "Saved" : "Save a Copy") { saveCopy(shared) }
                .buttonStyle(.main)
                .disabled(hasCopied)
                .accessibilityIdentifier("saveCopy")
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ shared: SharedDisplay, _ look: HeroLook?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu { options(shared) } label: { BarIcon(symbol: "ellipsis", look: look) }.accessibilityLabel("Collection Options")
        }
        .withoutGlass()
    }

    @ViewBuilder
    private func options(_ shared: SharedDisplay) -> some View {
        Button { sheet = .people } label: { Label("People", systemImage: "person.2") }
        if shared.canInvite { Button { sheet = .invite } label: { Label("Invite Someone", systemImage: "person.badge.plus") } }
        Button { saveCopy(shared) } label: { Label("Save a Copy", systemImage: "square.and.arrow.down") }
        if shared.showsPictures, shared.canChange {
            Button { change { try await $0.showPictures(false, in: id) } } label: { Label("Hide Their Pictures", systemImage: "photo") }
        }
        if shared.isMine, shared.canChange {
            Divider()
            Picker(selection: Binding { shared.style.view } set: { view in show(view, shared) }) {
                ForEach(CollectionView.shown) { Label($0.title, systemImage: $0.symbolName).tag($0) }
            } label: {
                Label("Show As, for Everyone", systemImage: "square.grid.2x2")
            }
            .pickerStyle(.menu)
            Button {
                draft = shared.name
                naming = .collection
            } label: {
                Label("Rename for Everyone", systemImage: "pencil")
            }
        }
        Divider()
        if let offered = SharedReport.offered(.collection, in: shared) { ReportButton { report = offered } }
        if shared.isOver {
            Button(role: .destructive) { forget(shared) } label: { Label("Remove From This iPhone", systemImage: "trash") }
        } else {
            Button(role: .destructive) { isLeaving = true } label: {
                Label(shared.isMine ? "Stop Sharing" : "Leave", systemImage: shared.isMine ? "person.2.slash" : "rectangle.portrait.and.arrow.right")
            }
        }
    }

    // MARK: Actions

    private func change(_ work: @escaping (any SharingService) async throws -> Void) {
        Task { problem = await sharing.change(id, work) }
    }

    private func show(_ view: CollectionView, _ shared: SharedDisplay) {
        guard view != shared.style.view else { return }
        change { try await $0.show(id, as: .showing(view, name: shared.name)) }
    }

    /// Those that are here already, from this library or the same post from someone else.
    private func inside(_ shared: SharedDisplay) -> Set<UUID> {
        let posts = Set(shared.posts.compactMap { PostIdentity.key(for: $0.content.url) }), sources = Set(shared.posts.compactMap(\.source))
        return Set(library.filter { item in sources.contains(item.id) || PostIdentity.key(for: item.sourceURL).map(posts.contains) == true }.map(\.id))
    }

    private func room(_ shared: SharedDisplay) -> Int { SharedOffer.most - shared.posts.reduce(0) { $0 + $1.ids.count } }

    @discardableResult
    private func saveCopy(_ shared: SharedDisplay) -> Bool {
        let isSaved = SharedCopies.save(shared, into: context, saver: saver, undoing: undoableDelete) != nil
        withAnimation(reduceMotion ? Feel.calm : .snappy) { hasCopied = isSaved }
        return isSaved
    }

    /// - Parameter withDone: nil when they haven't been asked yet.
    private func goOn(_ shared: SharedDisplay, withDone: Bool? = nil) {
        // Without the keys, nobody remembers who this person was.
        if shared.state == .withoutKeys, AppConfig.sharedName == nil, sharing.next(after: shared) == nil {
            draft = ""
            naming = .me
            return
        }
        if withDone == nil, sharing.next(after: shared) == nil, shared.posts.contains(where: \.isDone) {
            isAskingAboutTicks = true
            return
        }
        Task {
            do {
                if let new = try await sharing.continueInNew(shared, withDone: withDone == true, myName: SharedNameField.known) { onGo(.shared(new)) }
            } catch {
                problem = SharedWords.problem(error, while: .sharing)
            }
        }
    }

    private func named(_ what: Naming, _ shared: SharedDisplay) {
        guard let name = draft.trimmedName else { return }
        switch what {
        case .collection: change { try await $0.rename(id, to: name) }
        case .me:
            guard let name = name.personName else { return }
            AppConfig.sharedName = String(name.prefix(SharedNameField.longest))
            Task {
                // Once the question about the name has gone, or the next one would be lost.
                try? await Task.sleep(for: .seconds(0.6))
                goOn(shared)
            }
        }
    }

    /// What's here is taken away only once the copy is safe.
    private func leave(_ shared: SharedDisplay, keepingCopy: Bool) {
        guard !keepingCopy || saveCopy(shared) else { return }
        Task {
            do {
                try await sharing.once {
                    try await sharing.service.leave(id)
                    if let left = try await sharing.service.all().first(where: { $0.id == id }) { try await sharing.service.forget(left) }
                }
                forgetPictures(shared)
                onGo(nil)
            } catch {
                problem = SharedWords.problem(error, while: .changing)
            }
        }
    }

    /// A copy in the library has the same picture, under the same ID.
    private func forgetPictures(_ shared: SharedDisplay) {
        guard let kept = try? context.fetch(FetchDescriptor<Item>()) else { return }
        let ids = Set(shared.posts.filter { $0.source == nil }.map(\.pictureID)).subtracting(kept.map(\.id))
        Task { for id in ids { await ImageStore.shared.remove(id) } }
    }

    private func forget(_ shared: SharedDisplay) {
        Task {
            do {
                try await sharing.once { try await sharing.service.forget(shared) }
                forgetPictures(shared)
                onGo(nil)
            } catch {
                problem = SharedWords.problem(error, while: .changing)
            }
        }
    }
}

/// Leaving, or stopping for everyone, with the chance to keep a copy first.
private struct LeaveQuestion: ViewModifier {
    let shared: SharedDisplay
    @Binding var isAsking: Bool
    let onLeave: (_ keepingCopy: Bool) -> Void

    func body(content: Content) -> some View {
        // Not a confirmation dialog: that one cuts off long words and large text, and shows no Cancel.
        content.alert(shared.isMine ? "Stop sharing “\(shared.name)”?" : "Leave “\(shared.name)”?", isPresented: $isAsking) {
            Button(shared.isMine ? "Save a Copy and Stop" : "Save a Copy and Leave") { onLeave(true) }
            Button(shared.isMine ? "Stop Sharing" : "Leave", role: .destructive) { onLeave(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(SharedWords.leaving(shared))
        }
    }
}

/// Whether what's ticked off goes along to a new one. Some of it may be what others did.
private struct TicksQuestion: ViewModifier {
    let shared: SharedDisplay
    @Binding var isAsking: Bool
    let onAnswer: (_ withDone: Bool) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("Share what’s ticked off too?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Leave It Out") { onAnswer(false) }
            Button("Share It Too") { onAnswer(true) }
        } message: {
            Text("“\(shared.style.doneWord.label)” is on \(shared.posts.filter(\.isDone).count), and some of that may be from others. The people you invite would see it with your name.")
        }
    }
}

/// Who's in it, as faces without pictures.
private struct PeopleRow: View {
    let shared: SharedDisplay
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                HStack(spacing: -8) { ForEach(shared.people.prefix(4)) { PersonCircle(name: $0.name, size: 32) } }.accessibilityHidden(true)
                Text(SharedWords.with(shared) ?? "Only you so far").font(.callout.weight(.medium)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Chevron()
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 60))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows who’s here")
        .accessibilityIdentifier("sharedPeople")
    }
}

/// Someone's first letter.
struct PersonCircle: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Text(name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Color.ink)
            .frame(width: size, height: size)
            .background(Color.track, in: .circle)
            .overlay { Circle().strokeBorder(Color.page, lineWidth: 2) }
            .accessibilityHidden(true)
    }
}
