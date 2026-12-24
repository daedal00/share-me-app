import SwiftUI
import SwiftData
import ShareMeKit

/// Things in the library about the same subject as the one being read.
struct MoreLikeThis: View {
    @Environment(UndoableDelete.self) private var undoableDelete
    let item: Item
    let library: [Item]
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
        let target = Description(item)
        guard let similar = await Self.similar(to: target, in: library) else { return }
        self.similar = similar.filter { $0.id != undoableDelete.pending?.id }
    }

    /// Nil if cancelled.
    @MainActor
    static func similar(to target: Description, in library: [Item]) async -> [Item]? {
        guard let descriptions = await library.copied({ item -> Description? in item.status == .pending ? nil : Description(item) }) else { return nil }
        // Large libraries take a moment, so read and compare away from the main thread.
        let ids = await Task.detached(priority: .utility) {
            Similarity.closest(to: target.document, in: descriptions.compactMap { $0?.document }).map(\.id)
        }.value
        guard !Task.isCancelled else { return nil }
        let wanted = Set(ids)
        var byID: [UUID: Item] = [:]
        for item in library where !item.isDeleted && item.modelContext != nil && wanted.contains(item.id) { byID[item.id] = item }
        return ids.compactMap { byID[$0] }
    }

    /// What an item is about, free of the library.
    struct Description: Sendable {
        private let id: UUID
        private let category: ItemCategory
        private let title, text: String
        private let summary: String?
        private let details: Data?

        init(_ item: Item) {
            (id, category, title, summary, details) = (item.id, item.category, item.title, item.summary, item.detailsData)
            text = String(item.rawText.prefix(1500))
        }

        var document: Similarity.Document {
            let city = ItemDetails.decode(details).place?.city
            return Similarity.Document(id: id, category: category, text: [title, summary ?? "", city ?? "", text].joined(separator: " "))
        }
    }
}

extension Item {
    var document: Similarity.Document { MoreLikeThis.Description(self).document }
}
