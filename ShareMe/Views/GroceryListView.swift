import SwiftUI
import SwiftData
import ShareMeKit

/// One shopping list for every recipe added to it, totaled and grouped by aisle.
struct GroceryListView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GroceryEntry.createdAt) private var entries: [GroceryEntry]
    @State private var newItem = ""
    @State private var exportMessage: String?

    private func rows(checked: Bool) -> [GroceryList.Row] {
        GroceryList.rows(from: entries.filter { $0.isChecked == checked }.map { GroceryList.Entry(id: $0.id, text: $0.text) })
    }

    private var recipes: String {
        var seen: [String] = []
        for title in entries.compactMap(\.recipeTitle) where !seen.contains(title) { seen.append(title) }
        return seen.formatted(.list(type: .and))
    }

    var body: some View {
        NavigationStack {
            let open = rows(checked: false)
            let done = rows(checked: true)
            List {
                Section {
                    HStack {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                        TextField("Add an item", text: $newItem)
                            .submitLabel(.done)
                            .onSubmit(add)
                            .accessibilityIdentifier("groceryField")
                    }
                } footer: {
                    if !recipes.isEmpty { Text("For \(recipes)") }
                }

                ForEach(Aisle.allCases) { aisle in
                    let inAisle = open.filter { $0.aisle == aisle }
                    if !inAisle.isEmpty {
                        Section(aisle.rawValue) {
                            ForEach(inAisle) { row($0, checked: false) }
                        }
                    }
                }
                if !done.isEmpty {
                    Section("In the Cart") {
                        ForEach(done) { row($0, checked: true) }
                    }
                }
            }
            .animation(.snappy, value: entries.map(\.isChecked))
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("No Groceries Yet", systemImage: "cart",
                                           description: Text("Open a recipe and tap Add to Groceries."))
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Groceries")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ShareLink(item: plainText(open)) { Label("Share List", systemImage: "square.and.arrow.up") }
                            .disabled(open.isEmpty)
                        Button { export(open) } label: { Label("Send to Reminders", systemImage: "checklist") }
                            .disabled(open.isEmpty)
                        Divider()
                        Button { remove { $0.isChecked } } label: { Label("Clear Checked", systemImage: "checkmark.circle") }
                            .disabled(done.isEmpty)
                        Button(role: .destructive) { remove { _ in true } } label: { Label("Clear All", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("List Options")
                    .disabled(entries.isEmpty)
                }
            }
            .alert("Reminders", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportMessage ?? "")
            }
        }
    }

    private func row(_ row: GroceryList.Row, checked: Bool) -> some View {
        Button {
            for entry in entries where row.entryIDs.contains(entry.id) { entry.isChecked = !checked }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                Text(row.title)
                    .strikethrough(checked, color: .secondary)
                    .foregroundStyle(checked ? .secondary : .primary)
                Spacer()
                if let amount = row.amount {
                    Text(amount).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: checked)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? .isSelected : [])
        .swipeActions {
            Button(role: .destructive) { remove { row.entryIDs.contains($0.id) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func add() {
        let text = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        context.insert(GroceryEntry(text: text))
        newItem = ""
    }

    private func remove(where condition: (GroceryEntry) -> Bool) {
        withAnimation(.snappy) { entries.filter(condition).forEach(context.delete) }
    }

    private func plainText(_ rows: [GroceryList.Row]) -> String {
        rows.map { row in "• " + (row.amount.map { "\(row.title), \($0)" } ?? row.title) }.joined(separator: "\n")
    }

    private func export(_ rows: [GroceryList.Row]) {
        Task {
            do {
                try await RemindersExporter.export(rows)
                exportMessage = "Added \(rows.count) \(rows.count == 1 ? "item" : "items") to “\(RemindersExporter.listName)”."
            } catch {
                exportMessage = error.localizedDescription
            }
        }
    }
}
