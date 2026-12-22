import SwiftUI
import SwiftData
import ShareMeKit

/// Things in the library about the same subject as the one being read.
struct MoreLikeThis: View {
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    let item: Item
    @State private var similar: [Item] = []

    var body: some View {
        // Not a Group: with nothing to show yet, a Group would never run the task below.
        VStack(spacing: 0) {
            if !similar.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle("More like this").padding(.horizontal, Metrics.margin)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: Metrics.columnGap) {
                            ForEach(similar) { SavedLink(item: $0, height: 190).frame(width: 160) }
                        }
                    }
                    .contentMargins(.horizontal, Metrics.margin, for: .scrollContent)
                }
                .padding(.top, Metrics.sectionGap)
            }
        }
        .task(id: item.title) { await find() }
        // Let go of a deleted item before its data disappears.
        .onChange(of: undoableDelete.pending?.id) { _, id in similar.removeAll { $0.id == id } }
    }

    private func find() async {
        guard let all = try? context.fetch(FetchDescriptor<Item>()) else { return }
        let target = item.document
        let documents = all.filter { $0.status != .pending }.map(\.descriptiveText)
        // Large libraries take a moment, so compare away from the main thread.
        let ids = await Task.detached(priority: .utility) {
            Similarity.closest(to: target, in: documents.map { Similarity.Document(id: $0.id, category: $0.category, text: $0.text) }).map(\.id)
        }.value
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        similar = ids.compactMap { byID[$0] }.filter { !$0.isDeleted && $0.id != undoableDelete.pending?.id }
    }
}

extension Item {
    var descriptiveText: (id: UUID, category: ItemCategory, text: String) {
        (id, category, [title, summary ?? "", details.place?.city ?? "", String(rawText.prefix(1500))].joined(separator: " "))
    }

    var document: Similarity.Document { Similarity.Document(id: id, category: category, text: descriptiveText.text) }
}
