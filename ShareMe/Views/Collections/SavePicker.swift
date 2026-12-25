import SwiftUI
import ShareMeKit

/// Everything saved that isn't in a collection yet, to put some of it there.
struct SavePicker: View {
    @Environment(\.dismiss) private var dismiss
    /// What's there already.
    let inside: Set<UUID>
    /// Everything saved.
    let library: [Item]
    var footnote: String?
    /// What the button says when something else comes before they're added.
    var next: String?
    let onAdd: ([Item]) -> Void
    @State private var text = ""
    /// Kept while they search for more.
    @State private var chosen: Set<UUID> = []

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    private var shown: [Item] {
        LibrarySearch.shared.results(for: query, in: library.filter { !inside.contains($0.id) })
    }

    var body: some View {
        let saves = shown
        NavigationStack {
            ScrollView {
                if !saves.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let footnote { Text(footnote).font(.subheadline).foregroundStyle(Color.inkSecondary).padding(.vertical, 8) }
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
                ActionBar {
                    Button(next ?? (chosen.isEmpty ? "Add" : chosen.count == 1 ? "Add 1 Save" : "Add \(chosen.count) Saves"), action: add)
                        .buttonStyle(.main)
                        .disabled(chosen.isEmpty)
                        .accessibilityIdentifier("addChosenSaves")
                }
            }
            .navigationTitle("Your Saves")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Names, places, notes, any word"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .task(id: library.map(\.id)) { await LibrarySearch.shared.refresh(library) }
    }

    private func row(_ item: Item) -> some View {
        let isChosen = chosen.contains(item.id)
        return Button { chosen.formSymmetricDifference([item.id]) } label: {
            HStack(spacing: 14) {
                FilledCoverThumb(item: item)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.headline).foregroundStyle(Color.ink).lineLimit(2)
                    Text(item.note?.nonEmpty ?? item.digest.subtitle).font(.subheadline).foregroundStyle(Color.inkSecondary).lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CheckCircle(isOn: isChosen)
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
