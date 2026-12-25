import SwiftData
import SwiftUI
import ShareMeKit

/// A save filling whatever space it's given: its picture, or what's inside it.
struct FilledCover: View {
    let item: Item

    var body: some View {
        if item.imageURLString != nil {
            SmallCover(item: item, showsKind: true)
        } else {
            WordCover(glance: item.digest.glance, scale: 0.8, id: item.id, category: item.category, platform: item.platform, savedAt: item.createdAt)
        }
    }
}

/// What can be done with one save in a collection. Taking it out leaves it in the library.
struct CollectionItemMenu: View {
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    let item: Item
    let collection: ItemCollection
    let onRename: () -> Void

    var body: some View {
        NavigationLink(value: Route.item(item)) { Label("Open", systemImage: "arrow.up.forward.square") }
        let isDone = item.isDone(in: collection)
        Button { withAnimation(.snappy) { item.markDone(!isDone, in: collection) } } label: {
            Label(collection.style.doneWord.action, systemImage: isDone ? "checkmark.circle.fill" : "circle")
        }
        Button(action: onRename) { Label("Rename", systemImage: "pencil") }
        Button { withAnimation(.snappy) { item.choose(collection, isIn: false) } } label: { Label("Not in This Collection", systemImage: "rectangle.stack.badge.minus") }
        Divider()
        Button(role: .destructive) { undoableDelete.delete(item, in: context) } label: { Label("Delete", systemImage: "trash") }
    }
}

extension View {
    /// Asks for a save's name while there's one to ask about.
    func naming(_ item: Binding<Item?>) -> some View { modifier(NameAlert(item: item)) }
}

private struct NameAlert: ViewModifier {
    @Binding var item: Item?
    @State private var draft = ""
    /// With the largest text the box is squeezed, so a save without a name is asked about on a page.
    @State private var onPage: Item?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var asksOnPage: Bool { typeSize.isAccessibilitySize && item?.needsName == true }

    func body(content: Content) -> some View {
        content
            .onChange(of: item?.id) { _, _ in
                if asksOnPage { (onPage, item) = (item, nil) }
                draft = item.map { $0.isUnnamed || $0.needsName ? "" : $0.nameToEdit() } ?? ""
            }
            .sheet(item: $onPage) { NameAFewView(only: [$0.id]) }
            .onChange(of: onPage?.needsName) { _, needsName in
                if needsName == false { onPage = nil }
            }
            .alert(item.map { $0.needsName || $0.isUnnamed } ?? true ? "Name It" : "Rename", isPresented: Binding { item != nil && !asksOnPage } set: { if !$0 { item = nil } }, presenting: item) { item in
                TextField("Name", text: $draft, prompt: Text(item.isUnnamed ? "Name" : item.title))
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { item.rename(to: name) }
                }
            } message: { item in
                // Two without a name look the same, so say which this is.
                Text(item.note?.nonEmpty ?? "\(item.platform.displayName), saved \(SavedDate.phrase(item.createdAt, now: AppConfig.now))")
            }
    }
}

// MARK: - Pictures

/// Two columns of pictures at different heights, like a mood board.
struct LookGrid: View {
    @Environment(\.horizontalSizeClass) private var width
    let collection: ItemCollection
    let saves: [Item]
    let onShow: (Item) -> Void
    @State private var naming: Item?

    /// Width over height, by turns, so neighbors never line up.
    private static let shapes: [CGFloat] = [0.8, 1, 0.92, 0.78, 1, 0.84, 0.8, 0.95]

    var body: some View {
        let columns = width == .regular ? 4 : 2
        HStack(alignment: .top, spacing: Metrics.columnGap) {
            ForEach(0..<columns, id: \.self) { column in
                LazyVStack(spacing: Metrics.columnGap) {
                    ForEach(Array(stride(from: column, to: saves.count, by: columns)), id: \.self) { index in
                        look(saves[index], shape: Self.shapes[index % Self.shapes.count])
                    }
                }
            }
        }
        .padding(.top, 16)
        .naming($naming)
    }

    private func look(_ item: Item, shape: CGFloat) -> some View {
        let isDone = item.isDone(in: collection)
        return Button { onShow(item) } label: {
            Color.panel
                .aspectRatio(shape, contentMode: .fit)
                .overlay { FilledCover(item: item) }
                .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
                .overlay(alignment: .bottomLeading) { if isDone { DoneTag(word: collection.style.doneWord) } }
                .contentShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .contextMenu { CollectionItemMenu(item: item, collection: collection) { naming = item } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(isDone ? collection.style.doneWord.label : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows it full screen")
    }
}

/// On a picture, where a bite would take away what it shows.
private struct DoneTag: View {
    let word: DoneWord

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x1F7A43))
            Text(word.label).font(.footnote.weight(.semibold)).foregroundStyle(Color(hex: 0x121212))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.white, in: .capsule)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(8)
    }
}

// MARK: - Have and want

/// What's still to find comes first, without its colors.
struct HaveWantGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let collection: ItemCollection
    let saves: [Item]
    @State private var naming: Item?

    var body: some View {
        let numbered = Array(saves.enumerated())
        let wanted = numbered.filter { !$0.element.isDone(in: collection) }, had = numbered.filter { $0.element.isDone(in: collection) }
        let word = collection.style.doneWord
        VStack(alignment: .leading, spacing: 0) {
            FactsRow(facts: [Fact(value: "\(had.count)", label: word.counted), Fact(value: "\(wanted.count)", label: "want"), Fact(value: "\(saves.count)", label: "in all")])
            if !wanted.isEmpty { section(word.headings.open, detail: word == .bought ? "Tick when you buy it" : "Tick when you find it", wanted) }
            if !had.isEmpty { section(word.headings.done, detail: nil, had) }
        }
        .sensoryFeedback(.selection, trigger: had.count)
        .naming($naming)
    }

    private func section(_ title: String, detail: String?, _ saves: [(offset: Int, element: Item)]) -> some View {
        let columns = typeSize.isAccessibilitySize ? 2 : width == .regular ? 6 : 3
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(title)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns), alignment: .leading, spacing: 18) {
                ForEach(saves, id: \.element.id) { card($0.element, number: $0.offset + 1) }
            }
        }
        .padding(.top, 24)
    }

    private func card(_ item: Item, number: Int) -> some View {
        let isDone = item.isDone(in: collection), name = item.isUnnamed ? "Photo \(number)" : item.title
        return VStack(alignment: .leading, spacing: 4) {
            NavigationLink(value: Route.item(item)) {
                Color.panel
                    .aspectRatio(0.72, contentMode: .fit)
                    .overlay { FilledCover(item: item).saturation(isDone ? 1 : 0).opacity(isDone ? 1 : 0.75) }
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .contentShape(.rect(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
            .contextMenu { CollectionItemMenu(item: item, collection: collection) { naming = item } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(isDone ? collection.style.doneWord.label : "want it")")
            .accessibilityValue(item.note ?? "")
            .accessibilityAddTraits(.isButton)
            HStack(alignment: .top, spacing: 0) {
                words(for: item, number: number)
                Button { withAnimation(reduceMotion ? Feel.calm : .snappy) { item.markDone(!isDone, in: collection) } } label: {
                    CheckCircle(isOn: isDone, size: 28, color: .done).frame(width: 44, height: 44, alignment: .topTrailing).contentShape(.rect)
                }
                .buttonStyle(FadeStyle())
                .accessibilityLabel("\(collection.style.doneWord.action): \(name)")
                .accessibilityAddTraits(isDone ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func words(for item: Item, number: Int) -> some View {
        if item.isUnnamed {
            Button { naming = item } label: { words("Name It", "Photo \(number)", color: .accentText) }
                .buttonStyle(FadeStyle())
        } else {
            NavigationLink(value: Route.item(item)) { words(item.title, item.note, color: .ink) }
                .buttonStyle(FadeStyle())
                .accessibilityHidden(true) // the picture above does the same
        }
    }

    private func words(_ name: String, _ detail: String?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            if let detail, !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.inkSecondary) }
        }
        .lineLimit(1)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        .contentShape(.rect)
    }
}

// MARK: - List

struct CheckRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let collection: ItemCollection
    let saves: [Item]
    @State private var naming: Item?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(saves) { item in
                let isDone = item.isDone(in: collection)
                HStack(spacing: 4) {
                    NavigationLink(value: Route.item(item)) {
                        HStack(spacing: 14) {
                            FilledCoverThumb(item: item)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.headline).foregroundStyle(isDone ? Color.inkSecondary : .ink).lineLimit(2)
                                Text(isDone ? collection.style.doneWord.label : item.note?.nonEmpty ?? item.digest.subtitle)
                                    .font(.subheadline).foregroundStyle(Color.inkSecondary).lineLimit(1)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(FadeStyle())
                    .contextMenu { CollectionItemMenu(item: item, collection: collection) { naming = item } }
                    Button { withAnimation(reduceMotion ? Feel.calm : .snappy) { item.markDone(!isDone, in: collection) } } label: {
                        CheckCircle(isOn: isDone, color: .done).frame(width: 44, height: 56, alignment: .trailing).contentShape(.rect)
                    }
                    .buttonStyle(FadeStyle())
                    .accessibilityLabel("\(collection.style.doneWord.action): \(item.title)")
                    .accessibilityAddTraits(isDone ? .isSelected : [])
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
        .padding(.top, 8)
        .naming($naming)
    }
}

/// Too small for words.
struct FilledCoverThumb: View {
    let item: Item

    var body: some View {
        SmallCover(item: item, showsKind: true)
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}
