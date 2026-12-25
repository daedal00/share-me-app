import SwiftUI
import ShareMeKit

/// How a save looks in a list: its picture, or what's inside it set as large as the space allows.
/// Never words over a picture, because reels often have their own.
struct CoverView: View {
    let item: Item
    let height: CGFloat
    /// All of the picture, on its own color, where someone has to see what it's of.
    let isWhole: Bool

    @State private var picture: Picture?
    @State private var hasNoPicture = false

    init(item: Item, height: CGFloat, isWhole: Bool = false) {
        self.item = item
        self.height = height
        self.isWhole = isWhole
        _picture = State(initialValue: ImageStore.cached(item.id))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            // A white or black screenshot would melt into the page. The clip leaves half of the line.
            .overlay { if picture != nil { BittenShape(amount: item.isDone ? 1 : 0).stroke(Color.line, lineWidth: 2) } }
            .clipShape(BittenShape(amount: item.isDone ? 1 : 0))
            .contentShape(.contextMenuPreview, .rect(cornerRadius: Metrics.coverRadius, style: .continuous))
            .accessibilityHidden(true)
            .task(id: item.imageURLString) {
                let loaded = await ImageStore.shared.picture(for: item.id, from: item.imageURL)
                if Task.isCancelled { return }
                if picture !== loaded { withAnimation(.easeOut(duration: 0.25)) { picture = loaded } }
                hasNoPicture = loaded == nil
            }
    }

    /// A screenshot's title is at its very top. In a photo the subject is near the middle, a little above it, so of
    /// what's cut off, less comes from the top than from the bottom.
    private static func crop(of picture: CGSize) -> Alignment {
        picture.height >= picture.width * 1.6 ? .top : Alignment(horizontal: .center, vertical: VerticalAlignment(UpperCrop.self))
    }

    private enum UpperCrop: AlignmentID {
        /// The share of what's cut off that comes from the top. Less, and the mouth of a face in a 4 by 5 picture is gone
        /// from the large cover.
        static func defaultValue(in view: ViewDimensions) -> CGFloat { view.height * 0.3 }
    }

    @ViewBuilder
    private var content: some View {
        if let picture {
            // An overlay, so the picture's size never affects the layout.
            Color(hex: picture.deep.color)
                .overlay(alignment: isWhole ? .center : Self.crop(of: picture.image.size)) {
                    Image(uiImage: picture.image).resizable().aspectRatio(contentMode: isWhole ? .fit : .fill)
                }
                .transition(.opacity)
        } else if item.imageURLString != nil, !hasNoPicture, item.status != .pending {
            Color(hex: DeepColor.graphite.color)
        } else if item.status == .pending {
            PendingCover(title: item.title)
        } else {
            WordCover(glance: item.digest.glance, scale: min(height / 214, 1.1), id: item.id, category: item.category,
                      platform: item.platform, savedAt: item.createdAt)
        }
    }
}

/// Too small for words: a save's picture, or just its color.
struct SmallCover: View {
    let item: Item
    /// Says what kind of save it is when there's no picture. Off where covers overlap.
    var showsKind = false
    @State private var picture: Picture?
    @State private var hasLooked = false

    var body: some View {
        let paper = item.digest.glance.paper
        Color(hex: paper.color)
            .overlay {
                if let picture = picture ?? ImageStore.cached(item.id) {
                    Image(uiImage: picture.image).resizable().scaledToFill()
                } else if showsKind, hasLooked || item.imageURLString == nil {
                    Image(systemName: item.category.symbolName).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color(hex: paper.ink))
                }
            }
            .task(id: item.imageURLString) {
                picture = await ImageStore.shared.picture(for: item.id, from: item.imageURL)
                hasLooked = true
            }
    }
}

private struct PendingCover: View {
    let title: String

    var body: some View {
        Color.panel.overlay(alignment: .topLeading) {
            VStack(alignment: .leading) {
                Text(title).font(.name(25)).foregroundStyle(Color.inkSecondary).lineLimit(4)
                Spacer(minLength: 0)
                ProgressView().controlSize(.small)
            }
            .padding(14)
        }
        .dynamicTypeSize(.large)
    }
}

/// A cover without a picture.
struct WordCover: View {
    let glance: Glance
    /// 1 on a cover 214 high.
    let scale: CGFloat
    /// A map is kept under this.
    let id: UUID
    let category: ItemCategory
    var platform = SourcePlatform.web
    var savedAt = Date.now

    private var ink: Color { Color(hex: glance.paper.ink) }

    var body: some View {
        switch glance.cover {
        case .map(let latitude, let longitude):
            MapCover(id: id, pin: glance.pin, latitude: latitude, longitude: longitude) { paper { place } }
        case .words(let lines): paper { words(lines) }
        case .place: paper { place }
        case .title(let title): paper { self.title(title) }
        case .note(let note): paper { sentence("“\(note)”", size: 34, line: 33) }
        case .price(let price, let store): paper { self.price(price, store: store) }
        case .route(let stops): paper { route(stops) }
        case .link: paper { link }
        }
    }

    private func paper(@ViewBuilder _ content: () -> some View) -> some View {
        Color(hex: glance.paper.color)
            .overlay(alignment: .topLeading) {
                content()
                    .foregroundStyle(ink)
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .dynamicTypeSize(.large)
    }

    private func words(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: -7 * scale) {
            ForEach(lines, id: \.self) { line in
                Text(line).font(.name(31 * scale)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }

    private func sentence(_ text: String, size: CGFloat, line: CGFloat) -> some View {
        NameText(text: text, size: size * scale, line: line * scale, tracking: -0.4, maxLines: 6, minimumScale: 0.6,
                 ink: UIColor(hex: glance.paper.ink), growsWithText: false)
    }

    /// As large on a low cover as on a high one, because there's nothing else on it.
    private var place: some View {
        let scale = max(scale, 0.9)
        return VStack(alignment: .leading, spacing: 0) {
            NameText(text: glance.name, size: 31 * scale, line: 30 * scale, tracking: -0.4, maxLines: 3, minimumScale: 0.6,
                     ink: UIColor(hex: glance.paper.ink), growsWithText: false)
            Spacer(minLength: 6)
            if let line = glance.placeLine { Text(line).font(.system(size: 14, weight: .semibold)).lineLimit(2) }
        }
    }

    private func title(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NameText(text: title, size: 25 * scale, line: 25 * scale, tracking: -0.4, maxLines: 5, minimumScale: 0.6,
                     ink: UIColor(hex: glance.paper.ink), growsWithText: false)
            Spacer(minLength: 6)
            Image(systemName: category.symbolName).font(.system(size: 20, weight: .semibold))
        }
    }

    private func price(_ price: String, store: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let store { Text(store).font(.subheadline.weight(.semibold)).lineLimit(1) }
            Spacer(minLength: 0)
            Text(price).font(.price(84 * scale)).tracking(-3).lineLimit(1).minimumScaleFactor(0.4).padding(.bottom, -14 * scale)
        }
    }

    private func route(_ stops: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                HStack(spacing: 10) {
                    RouteDot(isEnd: index == 0 || index == stops.count - 1, ink: ink)
                        .background {
                            // From the middle of one dot to the middle of the next.
                            if index < stops.count - 1 {
                                ink.opacity(0.5).frame(width: 2).frame(height: 40 * scale).offset(y: 20 * scale)
                            }
                        }
                    Text(stop).font(.name(20 * scale)).lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(height: 40 * scale)
            }
        }
    }

    private var link: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: platform == .web || platform == .text ? "link" : "play.fill").imageScale(.small)
                Text(platform == .web || platform == .text ? "Web" : platform.displayName).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            Spacer(minLength: 0)
            NameText(text: SavedDate.short(savedAt, now: AppConfig.now), size: 64 * scale, line: 58 * scale, tracking: -1.5, maxLines: 2, minimumScale: 0.5,
                     ink: UIColor(hex: glance.paper.ink), growsWithText: false)
        }
    }
}

/// Filled at the start and the end, open on the way.
struct RouteDot: View {
    let isEnd: Bool
    let ink: Color
    var hole = Color(hex: Paper.sea.color)

    var body: some View {
        Circle().fill(isEnd ? ink : hole).overlay(Circle().strokeBorder(ink, lineWidth: 2)).frame(width: 12, height: 12)
    }
}

struct MapCover<Fallback: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    let id: UUID
    let pin: String
    let latitude: Double
    let longitude: Double
    @ViewBuilder let fallback: Fallback

    @State private var size = CGSize.zero
    @State private var map: UIImage?
    @State private var failed = false

    private var request: MapRequest? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        return MapRequest(latitude: latitude, longitude: longitude, width: Int(size.width), height: Int(size.height), isDark: scheme == .dark, scale: displayScale)
    }

    var body: some View {
        Color.panel
            .overlay {
                if failed {
                    fallback
                } else if let map = map ?? request.flatMap(ImageStore.cachedMap) {
                    // At its own size, so Apple's name in the corner is never cut off.
                    Image(uiImage: map)
                }
            }
            .overlay { if !failed { MapPin(symbol: pin) } }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .task(id: request) {
                guard let request else { return }
                let drawn = await ImageStore.shared.map(request, for: id)
                if Task.isCancelled { return }
                map = drawn
                failed = drawn == nil
            }
    }
}

struct MapPin: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Color.brand, in: .circle)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}
