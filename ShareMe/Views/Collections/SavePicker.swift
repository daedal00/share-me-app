import SwiftUI
import ShareMeKit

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
    /// A tap picks that save and closes, with nothing else to press.
    var picksOne = false
    let onAdd: ([Item]) -> Void
    @State private var text = ""
    /// Kept while they search for more.
    @State private var chosen: Set<UUID> = []

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var shown: [Item] {
        LibrarySearch.shared.results(for: query, in: library.filter { !inside.contains($0.id) })
    }

    var body: some View {
        let (offered, saves) = split(shown)
        NavigationStack {
            ScrollView {
                if !saves.isEmpty || !offered.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let footnote { Text(footnote).font(.subheadline).foregroundStyle(Color.inkSecondary).padding(.vertical, 8) }
                        if !offered.isEmpty {
                            SectionTitle("You also saved these").padding(.vertical, 8)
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
                        Button(next ?? (chosen.isEmpty ? "Add" : chosen.count == 1 ? "Add 1 Save" : "Add \(chosen.count) Saves"), action: add)
                            .buttonStyle(.main)
                            .disabled(chosen.isEmpty)
                            .accessibilityIdentifier("addChosenSaves")
                    }
                }
            }
            .navigationTitle("Your saves")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Names, places, notes, any word"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .task(id: library.map(\.id)) { await LibrarySearch.shared.refresh(library) }
    }

    /// What fits the collection's name, and the rest. All in the rest while they search.
    private func split(_ saves: [Item]) -> (offered: [Item], rest: [Item]) {
        guard query.isEmpty, let name else { return ([], saves) }
        let offered = LibrarySearch.shared.belonging(to: name, in: saves)
        let ids = Set(offered.map(\.id))
        return (offered, saves.filter { !ids.contains($0.id) })
    }

    private func row(_ item: Item) -> some View {
        let isChosen = chosen.contains(item.id)
        return Button {
            chosen.formSymmetricDifference([item.id])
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
        onAdd(library.filter { chosen.contains($0.id) })
        dismiss()
    }
}
