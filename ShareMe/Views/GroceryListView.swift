import SwiftUI
import SwiftData
import ShareMeKit

/// One shopping list for every recipe added to it, totaled and grouped by aisle.
struct GroceryListView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GroceryEntry.createdAt) private var entries: [GroceryEntry]
    @FocusState private var isTyping: Bool
    @State private var newItem = ""
    @State private var exportMessage: String?
    @State private var barBottom: CGFloat = 0
    @State private var titleIsPast = false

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
            let barBottom = barBottom
            List {
                // In line with everything below it, which the system's large title isn't.
                Text("Groceries")
                    .font(.display(.largeTitle))
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { titleIsPast = $0 }
                    .modifier(PlainRow())
                VStack(alignment: .leading, spacing: 14) {
                    if !recipes.isEmpty { Text("For \(recipes)").foregroundStyle(Color.inkSecondary) }
                    TextField("Add an item", text: $newItem, prompt: .hint("Add an item"))
                        .submitLabel(.done)
                        .onSubmit(add)
                        .focused($isTyping)
                        .accessibilityIdentifier("groceryField")
                        .fieldStyle(isFocused: isTyping)
                }
                .modifier(PlainRow())

                ForEach(Aisle.allCases) { aisle in
                    let inAisle = open.filter { $0.aisle == aisle }
                    if !inAisle.isEmpty {
                        heading(aisle.rawValue)
                        ForEach(inAisle) { row($0, checked: false) }
                    }
                }
                if !done.isEmpty {
                    heading("In the Cart")
                    ForEach(done) { row($0, checked: true) }
                }
            }
            .listStyle(.plain)
            .background(Color.page)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { self.barBottom = $0 }
            .overlay(alignment: .top) {
                // Solid behind the bar, so rows don't show through it.
                Color.page.ignoresSafeArea(edges: .top).frame(height: 0)
                    .overlay(alignment: .bottom) { if titleIsPast { Hairline() } }
                    .allowsHitTesting(false)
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
            .navigationBarTitleDisplayMode(.inline)
            .modifier(ClearBar(scheme: nil))
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Groceries").font(.headline).foregroundStyle(Color.ink).opacity(titleIsPast ? 1 : 0).accessibilityHidden(!titleIsPast)
                }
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
                        BarIcon(symbol: "ellipsis", look: nil, isInSheet: true)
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

    private func heading(_ text: String) -> some View {
        SectionTitle(text).padding(.top, 28).padding(.bottom, 2).modifier(PlainRow())
    }

    private func row(_ row: GroceryList.Row, checked: Bool) -> some View {
        Button {
            GroceryEntry.check(entries.filter { row.entryIDs.contains($0.id) }, !checked)
        } label: {
            HStack(spacing: 12) {
                GroceryColumns(amount: row.amount, name: row.title)
                    .strikethrough(checked)
                    .foregroundStyle(checked ? Color.inkSecondary : Color.ink)
                CheckCircle(isOn: checked)
            }
        }
        .buttonStyle(RowButtonStyle())
        .modifier(PlainRow())
        .sensoryFeedback(.selection, trigger: checked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.title, row.amount].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .swipeActions {
            Button(role: .destructive) { remove { row.entryIDs.contains($0.id) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func add() {
        let text = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        GroceryEntry.add([text], for: nil, in: context)
        newItem = ""
    }

    private func remove(where condition: (GroceryEntry) -> Bool) {
        withAnimation(.snappy) { GroceryEntry.remove(entries.filter(condition), in: context) }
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

/// A list row that lines up with the rest of the page. The list is only there for swiping rows away.
private struct PlainRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowInsets(EdgeInsets(top: 0, leading: Metrics.margin, bottom: 0, trailing: Metrics.margin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.page)
    }
}

private struct GroceryColumns: View {
    let amount: String?
    let name: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isTall = typeSize.isAccessibilitySize
        let layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            if amount != nil || !isTall {
                Text(amount ?? "").fontWeight(.semibold).monospacedDigit().frame(width: isTall ? nil : 90, alignment: .leading)
            }
            Text(name)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
