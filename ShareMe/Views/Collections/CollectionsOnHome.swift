import SwiftUI
import ShareMeKit

@MainActor
extension ItemCollection {
    /// The one to put first on Home: the next with a date that's near and something in it.
    static func leading(_ collections: [ItemCollection], without deleted: UUID?) -> ItemCollection? {
        collections
            .filter { collection in
                guard let date = collection.date,
                      CollectionDay.isNear(date, view: collection.style.view, restingUntil: collection.restingUntil, now: AppConfig.now) else { return false }
                return (collection.items ?? []).contains { !$0.isDeleted && $0.id != deleted }
            }
            .min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    /// "Not Now": back on the morning of the day.
    func rest() {
        guard let date else { return }
        withAnimation(.snappy) { restingUntil = CollectionDay.rest(until: date, now: AppConfig.now) }
    }
}

/// The top of Home when a collection's day is near.
struct CollectionHero: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let collection: ItemCollection
    let saves: [Item]
    let screen: Viewport
    @Binding var look: HeroLook?
    let onOpen: (CollectionOpening) -> Void

    var body: some View {
        let size = HeroSize.home(screen.height, largeText: typeSize.isAccessibilitySize)
        Group {
            if let cover = saves.first(where: { $0.imageURLString != nil }) {
                SavedHero(item: cover, size: size, topInset: screen.topInset, onLook: { look = $0 }) { words($0, size) }
                    .id(cover.id)
            } else {
                let paper = HeroLook.paper(collection.style.view.paper)
                HeroView(look: paper, picture: nil, size: size, topInset: screen.topInset) { words(paper, size) }
                    .onAppear { look = paper }
            }
        }
        .overlay(alignment: .topLeading) { headline }
        .contentShape(.rect)
        // The words are the button for VoiceOver. This is for a tap anywhere else on the picture.
        .onTapGesture { onOpen(.page) }
    }

    /// Where Home says what the picks are for.
    private var headline: some View {
        Text(collection.dateText ?? "")
            .font(.display(.title))
            .foregroundStyle(look?.ink ?? .white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityIdentifier("collectionDay")
            .accessibilityAddTraits(.isHeader)
            .accessibilitySortPriority(1)
            .frame(height: 44)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, Metrics.margin)
            .padding(.trailing, 76)
            .padding(.top, max(screen.topInset - 44, 0))
            .allowsHitTesting(false)
    }

    private func words(_ look: HeroLook, _ size: HeroSize) -> some View {
        ClearOfBar(top: size.contentStart(look, topInset: screen.topInset), screen: screen) {
            Button { onOpen(.page) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    NameText(text: collection.title, size: 46, line: 42, tracking: -1.5, maxLines: 2, minimumScale: 0.6, ink: UIColor(hex: look.inkHex))
                    Text(collection.summary(of: saves)).font(.callout.weight(.medium))
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(FadeStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(collection.title)
            .accessibilityValue(collection.summary(of: saves))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen(.page) }
            .frame(maxHeight: .infinity, alignment: .bottom)
            ActionRow {
                Button(action) { onOpen(collection.style.view == .looks ? .looks : .page) }
                    .buttonStyle(ActionButtonStyle(kind: .onHero(look), height: 56))
                    .accessibilityIdentifier("openLeadingCollection")
                Button("Not Now") { collection.rest() }
                    .buttonStyle(ActionButtonStyle(kind: .onHeroQuiet(look), fills: false, height: 56))
                    .accessibilityHint("Hides this until the day")
            }
        }
    }

    private var action: String {
        switch collection.style.view {
        case .looks: return "Pick a Look"
        case .haveWant: return "See What’s Left"
        case .map: return "Open the Map"
        case .list: return "Open the List"
        }
    }
}

/// Everything someone is into, in place of tabs, which run out of room after two or three. One row, so the saves
/// below it stay near the top however many there are.
struct CollectionShelf: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let collections: [ItemCollection]
    let deleted: UUID?
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !collections.isEmpty {
                // With large text "New" goes under the heading, so it doesn't break its words.
                let isStacked = typeSize.isAccessibilitySize
                let heading = isStacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                heading {
                    SectionTitle("Your collections").frame(maxWidth: .infinity, alignment: .leading)
                    // In the heading, so the row for it doesn't push the tabs under the floating bar. The negative
                    // space keeps it easy to tap without making the heading taller.
                    Button(action: onStart) {
                        Text("New").font(.headline).foregroundStyle(Color.accentText)
                            .frame(minWidth: 44, minHeight: 44, alignment: isStacked ? .leading : .trailing)
                            .contentShape(.rect)
                    }
                    .buttonStyle(FadeStyle())
                    .padding(.vertical, isStacked ? 0 : -10)
                    .accessibilityLabel("Start a Collection")
                    .accessibilityIdentifier("startCollection")
                }
                .padding(.horizontal, Metrics.margin)
                ScrollView(.horizontal, showsIndicators: false) {
                    // Not lazy, which can cut off a taller name.
                    HStack(alignment: .top, spacing: Metrics.columnGap) {
                        ForEach(collections) { CollectionCard(collection: $0, saves: $0.saves(without: deleted)).frame(width: typeSize.isAccessibilitySize ? 240 : 150) }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, Metrics.margin, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            } else {
                Button(action: onStart) { OptionLabel(text: "Start a Collection", symbol: "plus", leadsOn: false) }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("startCollection")
                    .padding(.horizontal, Metrics.margin)
            }
        }
    }
}

struct CollectionCard: View {
    let collection: ItemCollection
    let saves: [Item]
    /// Set once the card is on the screen or next to it. A cover takes up to four pictures, or a map, and the row
    /// holds every collection.
    @State private var isNear = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationLink(value: Route.collection(collection, .page)) {
            VStack(alignment: .leading, spacing: 1) {
                Color.panel
                    .frame(height: 132)
                    .overlay { if isNear { CollectionCover(collection: collection, saves: saves) } }
                    .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
                    .onGeometryChange(for: Bool.self) { card in
                        guard let shown = card.bounds(of: .scrollView(axis: .horizontal)) else { return true }
                        return shown.maxX > -card.size.width && shown.minX < 2 * card.size.width
                    } action: { if $0 { isNear = true } }
                    .padding(.bottom, 8)
                Text(collection.name).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
                Text(facts).font(.subheadline).foregroundStyle(Color.inkSecondary).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Collection: \(collection.name)")
        .accessibilityValue(facts)
        .accessibilityAddTraits(.isButton)
    }

    private var facts: String { [collection.summary(of: saves), collection.date.flatMap(coming)].compactMap { $0 }.joined(separator: ", ") }

    private func coming(_ date: Date) -> String? {
        date >= Calendar.current.startOfDay(for: AppConfig.now) ? CollectionDay.phrase(date, hasTime: false, now: AppConfig.now) : nil
    }
}

/// Four of its pictures, one, its first place on a map, or its color.
private struct CollectionCover: View {
    let collection: ItemCollection
    let saves: [Item]

    var body: some View {
        let pictures = saves.filter { $0.imageURLString != nil }
        if collection.style.view == .map, let place = saves.first(where: { !$0.isHeld && $0.digest.details.place?.latitude != nil }), let latitude = place.digest.details.place?.latitude,
           let longitude = place.digest.details.place?.longitude {
            MapCover(id: place.id, pin: place.digest.glance.pin, latitude: latitude, longitude: longitude) { FilledCover(item: place) }
        } else if pictures.count >= 4 {
            VStack(spacing: 2) {
                HStack(spacing: 2) { tile(pictures[0]); tile(pictures[1]) }
                HStack(spacing: 2) { tile(pictures[2]); tile(pictures[3]) }
            }
        } else if let first = pictures.first ?? saves.first {
            FilledCover(item: first)
        } else {
            let paper = collection.style.view.paper
            Color(hex: paper.color).overlay {
                Image(systemName: collection.style.view.symbolName).font(.system(size: 30, weight: .semibold)).foregroundStyle(Color(hex: paper.ink))
            }
        }
    }

    private func tile(_ item: Item) -> some View { Color.panel.overlay { SmallCover(item: item) }.clipped() }
}
