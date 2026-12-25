import ShareMeKit
import SwiftData
import SwiftUI

/// Goes through saves that have no name, however they arrived, a few at a time, newest first: look at the post, say what it is.
/// Any of them can be skipped, and it can be left at any time.
struct NameAFewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Environment(LibrarySaver.self) private var saver
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Just these, when they were picked before this was opened.
    var only: Set<UUID>?
    /// Where it's about Instagram's file, only what came from there.
    var onlyImported = false
    /// Everything still without a name, when this was opened.
    @State private var waiting: [Item]?
    @State private var collection: UUID?
    @State private var batch: [Item] = []
    @State private var place = 0
    @State private var named = 0
    @State private var name = ""
    @State private var namedAt = Date.distantPast
    /// The save whose post is playing here.
    @State private var playing: UUID?
    /// Seen in this sitting, so the next few are others.
    @State private var seen = Set<UUID>()
    @FocusState private var isTyping: Bool

    static let few = 8

    private var item: Item? { place < batch.count ? batch[place] : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let item { question(item) } else if waiting != nil { summary }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .scrollDismissesKeyboard(.interactively)
            // In a bar, which stays above the keyboard at every text size.
            .floatingAtBottom {
                if item != nil {
                    ActionBar {
                        Button(typed == nil ? "Skip" : "Save Name") {
                            // "Skip" takes the place of "Save Name", and a second quick tap isn't meant for it.
                            if typed != nil || Date.now.timeIntervalSince(namedAt) > 0.5 { next() }
                        }
                            .buttonStyle(ActionButtonStyle(kind: typed == nil ? .quiet : .main))
                            .accessibilityIdentifier("nextToName")
                    }
                }
            }
            .navigationTitle(item == nil ? "Name a Few" : "\(place + 1) of \(batch.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: keep)
    }

    // MARK: One of them

    @ViewBuilder
    private func question(_ item: Item) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let hasPicture = item.imageURLString != nil, isShort = isTyping && (hasPicture || isLarge)
        let post = Features.isOn(.playPosts) ? PostEmbed(for: item.sourceURL) : nil
        let isPlaying = post != nil && playing == item.id
        // With the largest text the name box has to be on screen, so what can wait goes under it.
        // There's little room above the keyboard: only the picture stays while typing, and with the largest text nothing does.
        if !isShort, !isLarge, choices.count > 1 { collectionMenu }
        let showsPicture = hasPicture && !(isTyping && isLarge)
        // "View Post" in words is too large to lie on a low picture.
        let playsFromPicture = showsPicture && (!isLarge || post?.isVideo == true)
        if isPlaying, let post {
            // Stays while its name is typed, smaller, so what's being named is in sight. Never so tall that "Hide" is under the bar.
            PostPlayer(item: item, post: post) { playing = nil }
                .frame(maxHeight: isTyping ? 260 : 440)
                .id(item.id)
        } else if showsPicture {
            CoverView(item: item, height: isTyping ? 200 : isLarge ? 240 : 320, isWhole: true)
                .accessibilityHidden(true)
                .overlay(alignment: .bottomTrailing) {
                    if playsFromPicture, let post { playButton(post, of: item).padding(12) }
                }
        }
        // Where there's no picture to play from, it goes beside the way out, so nothing is pushed further down.
        let ways = HStack(spacing: 12) {
            // The player has its own.
            if !isPlaying, let url = item.sourceURL {
                Button { open(url) } label: { ActionLabel(item.platform.openLabel, symbol: "arrow.up.right") }
                    .buttonStyle(.quiet)
                    .accessibilityIdentifier("openToName")
            }
            if !isPlaying, !playsFromPicture, let post { playButton(post, of: item) }
        }
        if !isShort {
            VStack(alignment: .leading, spacing: 6) {
                // "Picture" over the picture says nothing.
                if !(showsPicture && item.digest.isUnnamed) { NameText(text: item.title, size: 46, line: 43) }
                let facts = facts(of: item, isDated: !isLarge)
                if !facts.isEmpty { Text(facts).foregroundStyle(Color.inkSecondary).accessibilityIdentifier("factsToName") }
                if !isLarge, let note = item.note?.nonEmpty { Text(note) }
            }
            if !isLarge { ways }
        }
        VStack(alignment: .leading, spacing: 12) {
            // The box's own example says what to type.
            if !isLarge { SectionTitle("What is it?") }
            TextField("What is it?", text: $name, prompt: .hint("Chrome nails, ramen place…"))
                .submitLabel(.next)
                .onSubmit(next)
                .focused($isTyping)
                .accessibilityIdentifier("nameField")
                // Or VoiceOver hears only the example. With the largest text there's no heading either.
                .accessibilityLabel("What is it?")
                .fieldStyle(isFocused: isTyping)
        }
        if !isShort, isLarge {
            if let note = item.note?.nonEmpty { Text(note) }
            ways
            if choices.count > 1 { collectionMenu }
        }
    }

    /// The button the save's own page has: round for a video, in words for what may be a photo.
    @ViewBuilder
    private func playButton(_ post: PostEmbed, of item: Item) -> some View {
        let play = { playing = item.id }
        let look = HeroLook.paper(.stone)
        if post.isVideo {
            Button(action: play) { Image(systemName: "play.fill") }
                .buttonStyle(PlayButtonStyle(look: look))
                .accessibilityLabel("Watch")
                .accessibilityIdentifier("showPost")
        } else {
            Button(action: play) { ActionLabel("View Post", symbol: "photo") }
                .buttonStyle(.quiet)
                .accessibilityIdentifier("showPost")
        }
    }

    private func facts(of item: Item, isDated: Bool) -> String {
        let names = (item.collections ?? []).map(\.name).sorted()
        let saved = isDated ? ["Saved \(SavedDate.phrase(item.createdAt, now: AppConfig.now))"] : []
        return (saved + names).joined(separator: " · ")
    }

    private var typed: String? { SaveName.typed(name) }

    private func open(_ url: URL) {
        guard !AppConfig.isUITesting else { return }
        openURL(url)
    }

    /// What's in the field belongs to the save it was typed for.
    private func keepTyped() {
        if let item, let typed {
            item.rename(to: typed)
            named += 1
            namedAt = .now
        }
        name = ""
    }

    private func next() {
        keepTyped()
        playing = nil
        withAnimation(.snappy) { place += 1 }
        if item == nil { save() }
    }

    // MARK: After a few

    @ViewBuilder
    private var summary: some View {
        let left = remaining.count
        PageTitle(Self.title(named: named, left: left),
                  left == 0 ? "The others can be named any time, from their cards." : "Search finds the ones with a name. The rest can stay as they are.")
        VStack(spacing: 10) {
            if left > 0 {
                Button("A Few More", action: begin).buttonStyle(.main).accessibilityIdentifier("nameMore")
            }
            if choices.count > 1 { collectionMenu }
        }
    }

    private static func title(named: Int, left: Int) -> String {
        if named == 0 { return left == 0 ? "Nothing left to name" : "That’s a few" }
        return named == 1 ? "1 has a name" : "\(named) have a name"
    }

    // MARK: Which ones

    private var remaining: [Item] {
        (waiting ?? []).filter { item in
            guard !seen.contains(item.id), !item.isDeleted, item.modelContext != nil, item.needsName else { return false }
            return collection == nil || item.collections?.contains { $0.id == collection } == true
        }
    }

    private var choices: [ItemCollection] {
        var known = Set<UUID>()
        return (waiting ?? []).flatMap { $0.collections ?? [] }.filter { known.insert($0.id).inserted }.sorted { $0.name < $1.name }
    }

    private var collectionMenu: some View {
        Menu {
            Picker("Collection", selection: Binding { collection } set: { choose($0) }) {
                Text("All Collections").tag(UUID?.none)
                ForEach(choices) { Text($0.name).tag(UUID?.some($0.id)) }
            }
        } label: {
            OptionLabel(text: choices.first { $0.id == collection }?.name ?? "All Collections", symbol: "rectangle.stack")
        }
        .menuStyle(.button)
        .buttonStyle(.option)
        .accessibilityIdentifier("nameCollection")
    }

    private func choose(_ new: UUID?) {
        keepTyped()
        save()
        playing = nil
        // What this few never got to, the one on screen with them, hasn't been seen.
        seen.subtract(batch.dropFirst(place).map(\.id))
        collection = new
        begin()
    }

    private func load() {
        guard waiting == nil else { return }
        waiting = Self.waiting(in: context, without: undoableDelete.pending?.id, only: only, onlyImported: onlyImported)
        begin()
    }

    /// Newest first. Without one that was just deleted and can still be brought back.
    static func waiting(in context: ModelContext, without deleted: UUID? = nil, only: Set<UUID>? = nil, onlyImported: Bool = false) -> [Item] {
        let all = try? context.saves(FetchDescriptor(predicate: #Predicate<Item> { !$0.titleIsEdited }, sortBy: [SortDescriptor(\Item.createdAt, order: .reverse)]))
        return (all ?? []).filter { $0.needsName && $0.id != deleted && only?.contains($0.id) != false && (!onlyImported || $0.importID != nil) }
    }

    private func begin() {
        batch = Array(remaining.prefix(Self.few))
        seen.formUnion(batch.map(\.id))
        place = 0
    }

    private func save() { saver.save(context) }

    /// However the sheet goes away, what was typed and not yet saved is still meant.
    private func keep() {
        if let item, let typed { item.rename(to: typed) }
        save()
    }
}
