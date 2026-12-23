import SwiftUI
import SwiftData
import ShareMeKit

/// Search on a page of its own, so the system's field has a plain bar to live in instead of a picture.
struct SearchView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(UndoableDelete.self) private var undoableDelete
    let items: [Item]
    @State private var text = ""
    @State private var isActive = true
    @State private var organizing: Item?

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var results: [Item] {
        let query = query
        return query.isEmpty ? items : items.filter { $0.searchableText.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let results = results
        let columns = LibraryRows.columns(for: typeSize, width)
        ScrollView {
            if results.isEmpty {
                ContentUnavailableView.search(text: query).padding(.top, 60)
            } else {
                LibraryRows(sections: LibraryLayout.sections(results, columns: columns, grouped: false, date: { $0.createdAt }, leads: { _ in false }),
                            columns: columns) { organizing = $0 }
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
        .searchable(text: $text, isPresented: $isActive, placement: .navigationBarDrawer(displayMode: .always), prompt: "Names, places, notes, any word")
        .sheet(item: $organizing) { CollectionPicker(item: $0) }
    }
}
