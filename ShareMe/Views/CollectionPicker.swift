import SwiftUI
import SwiftData

/// Puts one item in any number of collections.
struct CollectionPicker: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ItemCollection.createdAt, order: .reverse) private var collections: [ItemCollection]
    let item: Item
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                        TextField("New Collection", text: $newName, prompt: .hint("New Collection"))
                            .submitLabel(.done)
                            .onSubmit(create)
                            .accessibilityIdentifier("newCollectionField")
                    }
                } footer: {
                    if collections.isEmpty { Text("Group things for a trip, a party or a project. An item can be in more than one.") }
                }
                if !collections.isEmpty {
                    Section {
                        ForEach(collections) { row($0) }
                    }
                }
            }
            .navigationTitle("Collections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        create()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // At half height iOS 26 would let the library show through the list.
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
    }

    private func row(_ collection: ItemCollection) -> some View {
        let isIn = item.collections?.contains { $0.id == collection.id } == true
        return Button {
            if isIn { item.collections?.removeAll { $0.id == collection.id } } else { add(to: collection) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(collection.name).foregroundStyle(Color.primary)
                    Text("\(collection.items?.count ?? 0) saved").font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                if isIn { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .contentShape(.rect)
        }
        .sensoryFeedback(.selection, trigger: isIn)
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !name.isEmpty else { return }
        if let existing = collections.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            add(to: existing)
            return
        }
        let collection = ItemCollection(name: name)
        context.insert(collection)
        add(to: collection)
    }

    private func add(to collection: ItemCollection) {
        guard item.collections?.contains(where: { $0.id == collection.id }) != true else { return }
        item.collections = (item.collections ?? []) + [collection]
    }
}

/// The name of the collection being shown, with the things you can do to it.
struct CollectionHeader: View {
    @Environment(\.modelContext) private var context
    let collection: ItemCollection
    var onDelete: () -> Void
    @State private var renaming = false
    @State private var draft = ""
    @State private var confirmingDelete = false

    var body: some View {
        HStack {
            SectionTitle(collection.name)
            Spacer()
            Menu {
                Button {
                    draft = collection.name
                    renaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete Collection", systemImage: "trash") }
            } label: {
                ToolCircle(symbol: "ellipsis")
            }
            .accessibilityLabel("Collection Options")
        }
        .alert("Rename Collection", isPresented: $renaming) {
            TextField("Name", text: $draft)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { collection.name = name }
            }
        }
        .confirmationDialog("Delete “\(collection.name)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Collection", role: .destructive) {
                onDelete()
                context.delete(collection)
            }
        } message: {
            Text("Everything in it stays in your library.")
        }
    }
}
