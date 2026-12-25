import SwiftUI
import ShareMeKit

/// A cover with its name and facts underneath.
struct ItemCard: View {
    let item: Item
    var height: CGFloat = 214
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(PictureImport.self) private var imports

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            CoverView(item: item, height: height).padding(.bottom, 8)
            Text(item.status == .pending ? item.title : item.digest.glance.name)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            if !asksName {
                facts
                    .font(.subheadline)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// "Name It" goes where the facts would.
    private var asksName: Bool { item.needsName && !item.isDone && !item.isFavorite && !imports.isWaiting(item.id) }

    @ViewBuilder
    private var facts: some View {
        if item.status == .pending {
            Text("Reading…").foregroundStyle(Color.inkSecondary)
        } else if item.isDone {
            Label { Text(item.category.doneLabel) } icon: { Image(systemName: "checkmark").foregroundStyle(Color.done) }
                .labelStyle(TightLabelStyle())
                .foregroundStyle(Color.inkSecondary)
        } else if item.needsName, imports.isWaiting(item.id) {
            Text(Self.notRead).foregroundStyle(Color.inkSecondary)
        } else if item.isFavorite {
            Label { factsText } icon: { Image(systemName: "star.fill").imageScale(.small).foregroundStyle(Color.ink) }
                .labelStyle(TightLabelStyle())
        } else {
            factsText
        }
    }

    private var factsText: some View {
        Text(item.isLinkOnly ? item.missingPart : item.digest.subtitle)
            .foregroundStyle(item.isLinkOnly ? Color.accentText : Color.inkSecondary)
    }

    static let notRead = "Not read yet"

    static func label(for item: Item) -> String {
        ["\(item.category.displayName): \(item.title)", item.digest.subtitle, item.isDone ? item.category.doneLabel : ""].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// A card that opens its item. One without a name can be given one right here.
struct SavedLink: View {
    let item: Item
    var height: CGFloat = 214
    var label: String?
    @State private var naming: Item?
    @Environment(PictureImport.self) private var imports

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            card
            if item.needsName, !imports.isWaiting(item.id) { nameButton }
        }
        .naming($naming)
    }

    private var nameButton: some View {
        Button { naming = item } label: {
            Text("Name It")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentText)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                // Enough to tap, at least 44 high. The library's rows take it back from the gap below.
                .padding(.bottom, Metrics.rowGap)
                .contentShape(.rect)
        }
        .buttonStyle(FadeStyle())
        .accessibilityLabel("Name It: \(item.digest.glance.name)")
        .accessibilityIdentifier("nameIt")
    }

    private var card: some View {
        NavigationLink(value: Route.item(item)) { ItemCard(item: item, height: height) }
            .buttonStyle(PressScaleStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label ?? ItemCard.label(for: item))
            .accessibilityValue(item.needsName && imports.isWaiting(item.id) ? ItemCard.notRead : "")
            .accessibilityAddTraits(.isButton)
    }
}

/// Saves in rows: a large one first, then two across, and never a hole.
struct LibraryRows: View {
    let sections: [LibraryLayout.Section<Item>]
    let columns: Int
    /// Off where the results speak for themselves.
    var showsCount = true
    /// For what's kept apart. Nil hides the button.
    var onNameAFew: (() -> Void)?
    let onOrganize: (Item) -> Void

    static func columns(for typeSize: DynamicTypeSize, _ width: UserInterfaceSizeClass?) -> Int {
        if typeSize.isAccessibilitySize { return width == .regular ? 2 : 1 }
        return width == .regular ? 4 : 2
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: Metrics.rowGap) {
            SectionRows(sections: sections, columns: columns, showsCount: showsCount, onNameAFew: onNameAFew, onOrganize: onOrganize)
        }
    }
}

/// The rows of `LibraryRows` without a stack of their own, so that Home can have other things between them in one lazy
/// stack. Two lazy stacks one after the other hung the app.
struct SectionRows: View {
    let sections: [LibraryLayout.Section<Item>]
    let columns: Int
    var showsCount = true
    /// The rest of a list that began further up, where its count is.
    var continues = false
    /// More room before the first of them than between rows.
    var gap: CGFloat = 0
    var onNameAFew: (() -> Void)?
    let onOrganize: (Item) -> Void
    @Environment(PictureImport.self) private var imports

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
            if let title = section.title {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle(title)
                    Spacer()
                    if (index == 0 && !continues) || section.isAside, showsCount {
                        Text("\(section.count) saves").font(.subheadline).foregroundStyle(Color.inkSecondary)
                    }
                }
                .padding(.top, index == 0 ? gap : 12)
                .padding(.bottom, 12 - Metrics.rowGap)
                .padding(.horizontal, Metrics.margin)
            }
            if section.isAside, let onNameAFew {
                Button(action: onNameAFew) { OptionLabel(text: "Name a Few", symbol: "pencil") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("homeNameAFew")
                    .padding(.horizontal, Metrics.margin)
            }
            ForEach(section.rows, id: \.items[0].id) { row in
                HStack(alignment: .top, spacing: Metrics.columnGap) {
                    ForEach(row.items) { item in
                        SavedLink(item: item, height: height(of: row))
                            // All of "Name It" can be tapped, without pushing the next row further off.
                            .padding(.bottom, item.needsName && !imports.isWaiting(item.id) ? -Metrics.rowGap : 0)
                            .contextMenu { ItemMenu(item: item) { onOrganize(item) } }
                    }
                }
                .padding(.top, index == 0 && section.title == nil && row.items[0].id == section.rows[0].items[0].id ? gap : 0)
                .padding(.horizontal, Metrics.margin)
            }
        }
    }

    private func height(of row: LibraryLayout.Row<Item>) -> CGFloat {
        // Without a picture, the only save in a section has too little to say for a large cover.
        if row.isLead, row.items[0].imageURLString != nil { return columns > 2 ? 360 : 232 }
        return row.items.count < columns ? 150 : 214
    }
}

struct FilterBar: View {
    @Binding var selection: LibraryFilter
    let tabs: [HomeContents.Tab]
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lines

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(tabs) { tab($0) }
                }
                .padding(.horizontal, Metrics.margin)
                .animation(reduceMotion ? Feel.calm : Feel.select, value: selection)
            }
            // Bring a tab that was cut off fully into view.
            .onChange(of: selection) { _, new in withAnimation(.snappy) { proxy.scrollTo(new, anchor: .center) } }
        }
        .background(alignment: .bottom) { Hairline() }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func tab(_ tab: HomeContents.Tab) -> some View {
        let isSelected = selection == tab.filter
        return Button {
            selection = tab.filter
        } label: {
            HStack(alignment: .top, spacing: 3) {
                HStack(spacing: 5) {
                    if let symbol = tab.symbol { Image(systemName: symbol).imageScale(.small) }
                    Text(tab.title)
                }
                .font(.display(.title2))
                if isSelected { Text("\(tab.count)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Color.inkSecondary).transition(.opacity) }
            }
            .foregroundStyle(isSelected ? Color.ink : Color.inkSecondary)
            .frame(minHeight: 48)
            .overlay(alignment: .bottom) { if isSelected { underline } }
            .contentShape(.rect)
        }
        .buttonStyle(FadeStyle())
        .id(tab.filter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tab.title), \(tab.count)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var underline: some View {
        let isStrong = contrast == .increased
        let line = (isStrong ? Color.ink : .brand).frame(height: isStrong ? 4 : 3)
        if reduceMotion { line } else { line.matchedGeometryEffect(id: "line", in: lines) }
    }
}

/// Groceries, search and adding, within reach of a thumb.
struct HomeBar: View {
    nonisolated static let height: CGFloat = 60

    /// Nil hides groceries.
    let groceries: Int?
    let onGroceries: () -> Void
    let onSearch: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let groceries {
                Button(action: onGroceries) {
                    Image(systemName: "cart")
                        .font(.system(size: 20, weight: .medium))
                        .frame(width: 56, height: 56)
                        .overlay(alignment: .topTrailing) {
                            if groceries > 0 { badge(groceries) }
                        }
                        .contentShape(.capsule)
                }
                .modifier(FloatingCapsule())
                .accessibilityLabel("Groceries")
                .accessibilityValue(groceries > 0 ? "\(groceries) to buy" : "")
                .accessibilityIdentifier("groceriesButton")
                .accessibilityShowsLargeContentViewer { Label("Groceries", systemImage: "cart") }
            }
            Button(action: onSearch) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").fontWeight(.medium)
                    Text("Search your saves").lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(.capsule)
            }
            .modifier(FloatingCapsule())
            .accessibilityLabel("Search your saves")
            .accessibilityIdentifier("searchButton")
            .accessibilityShowsLargeContentViewer { Label("Search", systemImage: "magnifyingglass") }
            Button(action: onAdd) {
                Image(systemName: "plus").font(.system(size: 21, weight: .medium)).frame(width: 56, height: 56).contentShape(.capsule)
            }
            .modifier(FloatingCapsule())
            .accessibilityLabel("Add Link")
            .accessibilityIdentifier("addButton")
            .accessibilityShowsLargeContentViewer { Label("Add Link", systemImage: "plus") }
        }
        .buttonStyle(FadeStyle())
        .foregroundStyle(Color.ink)
        // Bars don't grow with text. Touching and holding shows the label large instead.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
        .frame(height: Self.height, alignment: .top)
    }

    private func badge(_ count: Int) -> some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.brand, in: .capsule)
            .offset(x: -7, y: 8)
    }
}

/// First-run screen: teaches the one gesture that matters.
struct EmptyLibraryView: View {
    @Environment(InstagramInbox.self) private var instagram
    @Environment(Sharing.self) private var sharing
    let topInset: CGFloat
    @Binding var heroIsPast: Bool
    let onAdd: () -> Void
    /// Nil hides it.
    var onStartCollection: (() -> Void)?
    let onScreenshots: ([() async -> Data?]) -> Void
    let onSample: () -> Void
    let onConnectInstagram: () -> Void
    let onBringSaves: () -> Void

    /// How far the picture of the share sheet reaches into the hero.
    private static let overlap: CGFloat = 76
    private static let sealWidth: CGFloat = 124

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                ShareRowPicture()
                    .background(alignment: .topTrailing) {
                        // Comes up from behind the share sheet.
                        OlmiSeal(pose: .peeking, width: Self.sealWidth, popsUp: true)
                            .alignmentGuide(.top) { $0[.bottom] - 1 }
                            .padding(.trailing, 36)
                    }
                    .padding(.top, -Self.overlap)
                VStack(alignment: .leading, spacing: 20) {
                    Text("Don’t see it? Swipe to the end of the row and tap More.\n\nOften only the link comes across. Add the text with a screenshot or a paste, and you can search for what it says.")
                        .font(.subheadline)
                        .foregroundStyle(Color.inkSecondary)
                    buttons
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.top, 22)
                .padding(.bottom, 24)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .barOverHero(title: AppInfo.name, look: heroIsPast ? nil : .brand)
    }

    private var hero: some View {
        let barBottom = topInset
        return VStack(alignment: .leading, spacing: 16) {
            Text(AppInfo.name).font(.name(29)).frame(height: 44)
            NameText(text: "Share it here. Find it later.", size: 64, line: 58, tracking: -1.5, ink: .white)
            Text("On a post, a picture or a web page, tap Share, then \(AppInfo.name).").fontWeight(.medium)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
        // In line with the button in the bar.
        .padding(.top, max(topInset - 44, 0))
        // Room for the seal, which is wider than it's high.
        .padding(.bottom, Self.overlap + Self.sealWidth * 0.8)
        .background {
            // Tall enough to stay behind the clock when pulled down.
            Color.brand.padding(.top, -600)
        }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Button(action: onAdd) { ActionLabel("Paste a Link", symbol: "link") }
                .buttonStyle(.main)
                .accessibilityIdentifier("emptyAddButton")
                .padding(.bottom, 8)
            Button(action: onSample) { OptionLabel(text: "Try a Sample", symbol: PracticeSave.category(for: AppConfig.interests).symbolName, leadsOn: false) }
                .buttonStyle(.option)
                .accessibilityIdentifier("sampleButton")
            ManyScreenshotsButton(onPick: onScreenshots)
                .buttonStyle(.option)
                .accessibilityIdentifier("emptyAddScreenshots")
            if let onStartCollection {
                Button(action: onStartCollection) { OptionLabel(text: "Start a Collection", symbol: "square.grid.2x2") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("startCollection")
            }
            if sharing.canStart { JoinButton() }
            if instagram.isAvailable, !instagram.isConnected {
                Button(action: onConnectInstagram) { OptionLabel(text: "Save by Sending on Instagram", symbol: "paperplane") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("emptyInstagramButton")
            }
            if Features.isOn(.instagramImport) {
                Button(action: onBringSaves) { OptionLabel(text: "Bring Your Instagram Saves", symbol: "tray.and.arrow.down") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("emptyBringSaves")
            }
        }
    }
}

/// The app row of the share sheet, with only our own icon drawn in.
private struct ShareRowPicture: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            app("Messages") { Self.tile }
            app("Mail") { Self.tile }
            app(AppInfo.name, isOurs: true) { OlmiIcon() }
            app("Notes") { Self.tile }
            app("More") { Self.tile.overlay { Image(systemName: "ellipsis").foregroundStyle(Color.ink) } }
        }
        .padding(.leading, 15)
        .padding(.vertical, 16)
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(light: 0xFFFFFF, dark: 0x1A1A1C))
        .clipShape(.rect(topLeadingRadius: 22, bottomLeadingRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
        .padding(.leading, Metrics.margin)
        // A picture: the words around it say the same.
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
    }

    private static let tile = Color(light: 0xD3D3D8, dark: 0x3A3A3D)

    private func app(_ name: String, isOurs: Bool = false, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 6) {
            icon().frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 14, style: .continuous))
            Text(name).font(.system(size: 12, weight: isOurs ? .bold : .regular)).foregroundStyle(Color.ink).lineLimit(1).frame(maxWidth: 66)
        }
        .frame(width: 60)
    }
}

/// What was done, with a way back, in place of a confirmation for something that's easy to undo.
struct UndoBanner: View {
    let text: String
    var button = "Undo"
    var identifier = "undoDelete"
    let undo: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    // Read here, so that the pages with a banner don't each have to.
    @Environment(UndoableDelete.self) private var undoableDelete: UndoableDelete?
    @Environment(\.modelContext) private var context

    private var canClose: Bool { identifier == "undoDelete" && undoableDelete?.isWaiting == true }

    var body: some View {
        // With large text the words get the whole width, or the name is cut off.
        let isTall = typeSize.isAccessibilitySize
        let layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(text).font(.subheadline).lineLimit(isTall ? 4 : 2)
            if !isTall { Spacer(minLength: 0) }
            HStack(spacing: 24) {
                Button(button, action: undo)
                    .accessibilityIdentifier(identifier)
                if canClose {
                    if isTall { Spacer(minLength: 0) }
                    Button("Close") { undoableDelete?.commit(in: context) }
                        .foregroundStyle(Color.ink)
                        .accessibilityIdentifier("closeUndo")
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thickMaterial, in: .rect(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .frame(maxWidth: 520)
    }
}
