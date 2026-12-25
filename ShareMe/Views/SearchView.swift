import SwiftUI
import SwiftData
import ShareMeKit

/// Search on a page of its own, so the system's field has a plain bar to live in instead of a picture.
struct SearchView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(UndoableDelete.self) private var undoableDelete
    @Environment(PictureImport.self) private var imports
    let items: [Item]
    /// Where the search began. What's in it comes first.
    var collection: ItemCollection?
    var collections: [ItemCollection] = []
    @State private var text = ""
    @State private var isActive = true
    @State private var organizing: Item?
    /// The ones without a name, while they're being looked through.
    @State private var looking: Looking?
    /// The kept search whose save is being picked.
    @State private var sought: Sought?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var search: (items: [Item], isWeak: Bool) {
        guard collection != nil else { return LibrarySearch.shared.find(query, in: items) }
        // From a collection, that's what's in it until something is typed. Then it's searched on its own, so a better
        // match elsewhere can't push out what's here.
        let inside = items.filter(isInside)
        if query.isEmpty { return (inside, false) }
        let ids = Set(inside.map(\.id))
        let here = LibrarySearch.shared.find(query, in: inside), there = LibrarySearch.shared.find(query, in: items.filter { !ids.contains($0.id) })
        return (here.items + there.items, here.isWeak && there.isWeak)
    }

    /// Found by name, to go straight to one.
    private var named: [ItemCollection] {
        query.isEmpty || collection != nil ? [] : collections.filter { $0.name.localizedStandardContains(query) }
    }

    private func isInside(_ item: Item) -> Bool { item.collections?.contains { $0.id == collection?.id } == true }

    /// Four results, or as many as fill their rows.
    private var first: Int {
        let columns = LibraryRows.columns(for: typeSize, width)
        return (4 + columns - 1) / columns * columns
    }

    /// Said while there are pictures search can't know yet.
    private var stillReading: String? {
        let left = imports.leftToRead
        guard left > 0 else { return nil }
        return ["\(AppInfo.name) still has \(left == 1 ? "1 picture" : "\(left) pictures") to read.", imports.pause?.readingWaits].compactMap { $0 }.joined(separator: " ")
    }

    nonisolated static func lookedThrough(_ count: Int) -> String {
        "\(AppInfo.name) looked through \(count == 1 ? "your 1 save" : "all \(count.formatted()) saves"). Try another word, or maybe it was never saved."
    }

    /// Under a search that found nothing at all.
    private var nothingAdvice: String {
        // Not while reading waits for something: then nothing is coming.
        if let stillReading { return imports.pause == nil ? "\(stillReading) This page looks again by itself." : stillReading }
        // "All" is only true once every link and picture has been read.
        guard !items.isEmpty, LibrarySearch.shared.isAllRead, !items.contains(where: { $0.status == .pending }) else { return "Check the spelling, or try another word." }
        return Self.lookedThrough(items.count)
    }

    /// With nothing typed, what there is to type.
    private var question: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("What do you remember about it?")
            Text(["A name, a price, any word in it.", stillReading].compactMap { $0 }.joined(separator: " ")).foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, 12)
    }

    private func rows(_ items: some Collection<Item>, isRest: Bool = false) -> some View {
        let columns = LibraryRows.columns(for: typeSize, width)
        return LibraryRows(sections: LibraryLayout.sections(Array(items), columns: columns, grouped: false, isRest: isRest, date: { $0.createdAt }, leads: { _ in false }),
                           columns: columns) { organizing = $0 }
    }

    /// Over results that aren't surely it. A price nothing fits is said first, so what's shown isn't taken to fit.
    @ViewBuilder
    private func closestHeading(miss: String?) -> some View {
        if let miss { Text("Nothing \(miss)").foregroundStyle(Color.inkSecondary).padding(.horizontal, Metrics.margin) }
        heading("Closest matches")
    }

    @ViewBuilder
    private func found(_ results: [Item], isWeak: Bool, miss: String?, unnamed: [Item], keeping: String?) -> some View {
        // Most right answers are here too, so it's a heading and not a warning.
        let closest = (isWeak || miss != nil) && !results.isEmpty
        if let collection {
            let inside = results.filter(isInside), elsewhere = results.filter { !isInside($0) }
            if closest { closestHeading(miss: miss) }
            heading("In \(collection.name)")
            if inside.isEmpty {
                Text(query.isEmpty ? "Nothing here yet" : "Nothing here for “\(query)”").foregroundStyle(Color.inkSecondary).padding(.horizontal, Metrics.margin)
            } else {
                rows(inside)
            }
            if !elsewhere.isEmpty {
                heading("Everywhere else").padding(.top, 16)
                rows(elsewhere)
            }
            // Under all of it, so it stands between nothing that was found.
            if !unnamed.isEmpty { offer(unnamed).padding(.top, 16) }
            if let keeping { KeepLooking(words: keeping).padding(.top, 16) }
        } else {
            if query.isEmpty {
                question
                StillLookingList(onSearch: { text = $0 }) { sought = Sought(id: $0) }
            }
            if !named.isEmpty {
                VStack(spacing: 0) {
                    ForEach(named) { collection in
                        NavigationLink(value: Route.collection(collection, .page)) { OptionLabel(text: collection.name, symbol: collection.style.view.symbolName, isBold: true) }
                            .buttonStyle(.option)
                            .accessibilityLabel("Collection: \(collection.name)")
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            if closest { closestHeading(miss: miss) }
            rows(results.prefix(first))
            if let keeping { KeepLooking(words: keeping).padding(.vertical, 8) }
            if !unnamed.isEmpty { offer(unnamed).padding(.vertical, 8) }
            rows(results.dropFirst(first), isRest: true)
        }
    }

    /// When a search may have missed, the reason is often a save that nothing is known about.
    private func offer(_ unnamed: [Item]) -> some View {
        let count = unnamed.count, when = SearchIndex.savedAround(query) == nil ? "" : " from around then"
        return VStack(alignment: .leading, spacing: 4) {
            Text(count == 1 ? "1 save\(when) has no name yet" : "\(count) saves\(when) have no name yet").font(.headline)
            Button { looking = Looking(ids: Set(unnamed.map(\.id))) } label: { OptionLabel(text: count == 1 ? "Look at It" : "Look Through Them", symbol: "pencil") }
                .buttonStyle(.option)
                .accessibilityIdentifier("lookThrough")
        }
        // Also where the rest around it is centered.
        .multilineTextAlignment(.leading)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
    }

    /// With the largest text the keyboard leaves room for little: no seal, and the way back before the advice.
    @ViewBuilder
    private func nothing(_ unnamed: [Item], keeping: String?) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        VStack(spacing: 6) {
            // Still, because this comes and goes while someone types.
            if !isLarge { OlmiSeal(pose: .looking, width: 128).padding(.bottom, 14) }
            Text(stillReading == nil ? "Nothing for “\(query)”" : "Nothing yet for “\(query)”").font(.display(.title2)).foregroundStyle(Color.ink)
                .padding(.horizontal, isLarge ? Metrics.margin : 0)
            if isLarge, !unnamed.isEmpty { offer(unnamed).padding(.vertical, 8) }
            if isLarge, let keeping { KeepLooking(words: keeping).padding(.vertical, 8).multilineTextAlignment(.leading) }
            Text(nothingAdvice)
                .foregroundStyle(Color.inkSecondary)
                .padding(.horizontal, isLarge ? Metrics.margin : 0)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, isLarge ? 0 : Metrics.margin)
        .padding(.top, isLarge ? 8 : 36)
        // Larger than this and the button is under the keyboard.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        if !isLarge, let keeping { KeepLooking(words: keeping).padding(.top, 28) }
        if !isLarge, !unnamed.isEmpty { offer(unnamed).padding(.top, 28) }
    }

    private func heading(_ text: String) -> some View { SectionTitle(text).padding(.horizontal, Metrics.margin) }

    var body: some View {
        let (results, isWeak) = search
        // With nothing found and pictures still being read, most of those without a name are only waiting.
        let unnamed = isWeak && !(results.isEmpty && stillReading != nil) ? LibrarySearch.shared.unnamed(in: items, around: query) : []
        let miss = results.isEmpty ? nil : LibrarySearch.shared.priceNothingFits(query, in: results)
        let missed = results.isEmpty ? named.isEmpty : isWeak || miss != nil
        // Not while there are pictures to read: it may be in one of them. A date or a price may not fit what's found later.
        let keepable = missed && stillReading == nil ? SearchIndex.wordsToKeep(query) : ""
        let keeping = keepable.isEmpty ? nil : keepable
        ScrollView {
            if results.isEmpty, !query.isEmpty, named.isEmpty {
                nothing(unnamed, keeping: keeping)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    found(results, isWeak: isWeak, miss: miss, unnamed: unnamed, keeping: keeping)
                    if !query.isEmpty, let stillReading {
                        Text(stillReading).font(.footnote).foregroundStyle(Color.inkSecondary).padding(.horizontal, Metrics.margin)
                    }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear { StillLooking.shared.read() }
        .onChange(of: query) { if !query.isEmpty { AppConfig.introStep = IntroStep.after(AppConfig.introStep, .searched) } }
        .safeAreaInset(edge: .bottom) {
            if let text = undoableDelete.text {
                UndoBanner(text: text) { undoableDelete.undo() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.page)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SolidBarAtLargeText(title: "Search"))
        .searchable(text: $text, isPresented: $isActive, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(collection.map { "Search \($0.name)" } ?? "Names, places, notes, any word"))
        .sheet(item: $organizing) { CollectionPicker(item: $0) }
        .sheet(item: $looking) { NameAFewView(only: $0.ids) }
        .sheet(item: $sought) { sought in
            SavePicker(inside: [], library: items, footnote: "Tap the one you found.", picksOne: true) { picked in
                guard let item = picked.first, let context = item.modelContext else { return }
                let undo = StillLooking.shared.found(sought.id, as: item)
                undoableDelete.offer("“\(sought.id)” now finds it", in: context, undo: undo)
            }
        }
        // Again when one gets a name or is read, so the same search finds it at once.
        .task(id: [organizing?.id as AnyHashable, StillLooking.shared.words] + LibrarySearch.changes(in: items, unread: imports.leftToRead)) { await LibrarySearch.shared.refresh(items) }
    }
}

private struct Sought: Identifiable {
    let id: String
}

private struct Looking: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
}
