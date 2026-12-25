import SwiftUI
import ShareMeKit

/// What someone has ticked, and what fits the collection's name. That is worked out once for each opening: it goes over
/// the whole library, which a tick mustn't.
@MainActor
@Observable
final class SavePicks {
    var chosen: Set<UUID> = []
    /// Nil until it's worked out.
    private var fitting: [UUID]?

    func workOut(for name: String, in saves: [Item]) async {
        guard fitting == nil else { return }
        let found = await LibrarySearch.shared.belonging(to: name, in: saves)
        guard !Task.isCancelled else { return }
        fitting = found.map(\.id)
    }

    /// What fits, and the rest. `offering` is what fits where that's known already.
    func split(_ saves: [Item], offering: [UUID]?) -> (offered: [Item], rest: [Item]) {
        let ids = offering ?? fitting ?? []
        let byID = Dictionary(saves.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fits = Set(ids)
        return (ids.compactMap { byID[$0] }, saves.filter { !fits.contains($0.id) })
    }
}

/// Everything saved that isn't in a collection yet, to put some of it there.
struct SavePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// What's there already.
    let inside: Set<UUID>
    /// Everything saved.
    let library: [Item]
    var footnote: String?
    /// What the button says when something else comes before they're added.
    var next: String?
    /// The collection's name. What fits it comes first.
    var name: String?
    /// What fits it, where the page that opens this has worked that out already.
    var offering: [UUID]?
    /// Set where the app brought up what fits: closing without adding is then "Not Now".
    var onRefuse: (() -> Void)?
    /// A tap picks that save and closes, with nothing else to press.
    var picksOne = false
    let onAdd: ([Item]) -> Void
    @State private var text = ""
    /// Kept while they search for more.
    @State private var picks = SavePicks()

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var shown: [Item] {
        LibrarySearch.shared.results(for: query, in: library.filter { !inside.contains($0.id) })
    }

    var body: some View {
        // All in the rest while they search.
        let (offered, saves) = query.isEmpty ? picks.split(shown, offering: offering) : ([], shown)
        NavigationStack {
            ScrollView {
                if !saves.isEmpty || !offered.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let footnote { Text(footnote).font(.subheadline).foregroundStyle(Color.inkSecondary).padding(.vertical, 8) }
                        if !offered.isEmpty {
                            SectionTitle(offered.count == 1 ? "You also saved this" : "You also saved these").padding(.vertical, 8)
                            ForEach(offered) { row($0) }
                            if !saves.isEmpty { SectionTitle("Everything else").padding(.top, 28).padding(.bottom, 8) }
                        }
                        ForEach(saves) { row($0) }
                    }
                    .padding(.horizontal, Metrics.margin)
                } else if query.isEmpty {
                    ContentUnavailableView("Nothing Left to Add", systemImage: "checkmark").padding(.top, 60)
                } else {
                    ContentUnavailableView.search(text: query).padding(.top, 60)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Color.page)
            .floatingAtBottom {
                if !picksOne {
                    ActionBar {
                        Button(next ?? (picks.chosen.isEmpty ? "Add" : picks.chosen.count == 1 ? "Add 1 Save" : "Add \(picks.chosen.count) Saves"), action: add)
                            .buttonStyle(.main)
                            .disabled(picks.chosen.isEmpty)
                            .accessibilityIdentifier("addChosenSaves")
                    }
                }
            }
            .navigationTitle("Your saves")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Names, places, notes, any word"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(onRefuse == nil ? "Cancel" : "Not Now") {
                        onRefuse?()
                        dismiss()
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: picks.chosen)
        // Ticks aren't thrown away by a swipe, or by a link that closes what's open.
        .interactiveDismissDisabled(!picks.chosen.isEmpty)
        .task(id: library.map(\.id)) {
            await LibrarySearch.shared.refresh(library)
            if offering == nil, let name { await picks.workOut(for: name, in: library.filter { !inside.contains($0.id) }) }
        }
    }

    private func row(_ item: Item) -> some View {
        let isChosen = picks.chosen.contains(item.id)
        return Button {
            picks.chosen.formSymmetricDifference([item.id])
            if picksOne { add() }
        } label: {
            HStack(spacing: 14) {
                FilledCoverThumb(item: item)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.headline).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    Text(item.note?.nonEmpty ?? item.digest.subtitle).font(.subheadline).foregroundStyle(Color.inkSecondary).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !picksOne { CheckCircle(isOn: isChosen) }
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
            .overlay(alignment: .bottom) { Hairline() }
        }
        .buttonStyle(FadeStyle())
        // On the button itself: an element made around it left a second button inside, called the same.
        .accessibilityLabel(item.title)
        .accessibilityValue(item.note?.nonEmpty ?? item.digest.subtitle)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func add() {
        onAdd(library.filter { picks.chosen.contains($0.id) })
        dismiss()
    }
}
