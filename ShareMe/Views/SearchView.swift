import SwiftUI
import SwiftData
import ShareMeKit

/// Search on a page of its own, so the system's field has a plain bar to live in instead of a picture.
struct SearchView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(UndoableDelete.self) private var undoableDelete
    let items: [Item]
    /// Where the search began. What's in it comes first.
    var collection: ItemCollection?
    var collections: [ItemCollection] = []
    @State private var text = ""
    @State private var isActive = true
    @State private var organizing: Item?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var results: [Item] {
        guard collection != nil else { return LibrarySearch.shared.results(for: query, in: items) }
        // From a collection, that's what's in it until something is typed. Then it's searched on its own, so a better
        // match elsewhere can't push out what's here.
        let inside = items.filter(isInside)
        if query.isEmpty { return inside }
        let ids = Set(inside.map(\.id))
        return LibrarySearch.shared.results(for: query, in: inside) + LibrarySearch.shared.results(for: query, in: items.filter { !ids.contains($0.id) })
    }

    /// Found by name, to go straight to one.
    private var named: [ItemCollection] {
        query.isEmpty || collection != nil ? [] : collections.filter { $0.name.localizedStandardContains(query) }
    }

    private func isInside(_ item: Item) -> Bool { item.collections?.contains { $0.id == collection?.id } == true }

    private func rows(_ items: [Item]) -> some View {
        let columns = LibraryRows.columns(for: typeSize, width)
        return LibraryRows(sections: LibraryLayout.sections(items, columns: columns, grouped: false, date: { $0.createdAt }, leads: { _ in false }),
                           columns: columns) { organizing = $0 }
    }

    @ViewBuilder
    private func found(_ results: [Item]) -> some View {
        if let collection {
            let inside = results.filter(isInside), elsewhere = results.filter { !isInside($0) }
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
        } else {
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
            rows(results)
        }
    }

    private func heading(_ text: String) -> some View { SectionTitle(text).padding(.horizontal, Metrics.margin) }

    var body: some View {
        let results = results
        ScrollView {
            if results.isEmpty, !query.isEmpty, named.isEmpty {
                VStack(spacing: 6) {
                    // Still, because this comes and goes while someone types.
                    OlmiSeal(pose: .looking, width: 128).padding(.bottom, 14)
                    Text("No Results for “\(query)”").font(.display(.title2)).foregroundStyle(Color.ink)
                    Text("Check the spelling, or try another word.").foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 36)
            } else {
                VStack(alignment: .leading, spacing: 12) { found(results) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .bottom) {
            if let pending = undoableDelete.pending {
                UndoBanner(title: pending.title) { undoableDelete.undo() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.page)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, isPresented: $isActive, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(collection.map { "Search \($0.name)" } ?? "Names, places, notes, any word"))
        .sheet(item: $organizing) { CollectionPicker(item: $0) }
        .task(id: [organizing?.id] + items.map(\.id)) { await LibrarySearch.shared.refresh(items) }
    }
}
