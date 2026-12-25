import SwiftUI
import ShareMeKit

/// What's behind the words of a hero, and so what color they are.
enum HeroLook: Equatable {
    case picture(DeepColor)
    case paper(Paper)
    /// The app speaking for itself.
    case brand

    var color: UInt32 {
        switch self {
        case .brand: return 0xD9381E
        case .picture(let deep): return deep.color
        case .paper(let paper): return paper.color
        }
    }

    var inkHex: UInt32 {
        switch self {
        case .picture, .brand: return 0xFFFFFF
        case .paper(let paper): return paper.ink
        }
    }

    var ink: Color { Color(hex: inkHex) }

    var isPicture: Bool {
        if case .picture = self { return true }
        return false
    }

    /// For the clock and the battery.
    var scheme: ColorScheme {
        switch self {
        case .picture, .brand: return .dark
        case .paper(let paper): return paper.isDark ? .dark : .light
        }
    }
}

/// Heights in points, with the status bar included.
struct HeroSize {
    let height: CGFloat
    let picture: CGFloat
    /// Where the picture starts turning into its color.
    let melt: CGFloat
    /// Without a picture there may be less to show.
    let paper: CGFloat

    /// Large text gets a shorter picture, so there's room for the buttons above the floating bar.
    static func home(_ screen: CGFloat, largeText: Bool = false) -> HeroSize {
        scaled(min(screen * 0.47, 430), 437, picture: largeText ? 320 : 372, melt: largeText ? 120 : 160, paper: 437)
    }
    static func page(_ screen: CGFloat) -> HeroSize { scaled(min(screen * 0.55, 520), 470, picture: 380, melt: 150, paper: 416) }
    /// The share sheet, which starts below the top of the screen.
    static let share = HeroSize(height: 392, picture: 330, melt: 60, paper: 392)
    /// Shorter while it asks for a name, so the question is in view.
    static let shareAsking = HeroSize(height: 240, picture: 200, melt: 70, paper: 240)
    static func card(_ height: CGFloat) -> HeroSize { scaled(height, 560, picture: 430, melt: 230, paper: 560) }

    private static func scaled(_ height: CGFloat, _ drawn: CGFloat, picture: CGFloat, melt: CGFloat, paper: CGFloat) -> HeroSize {
        let scale = height / drawn
        return HeroSize(height: height, picture: picture * scale, melt: melt * scale, paper: paper * scale)
    }

    /// Words start here at the earliest, where the picture has darkened enough to read them. A longer name makes
    /// the hero taller instead of climbing up the picture.
    var wordsStart: CGFloat {
        let dark = HeroShade.melt.first { $0.opacity >= HeroShade.behindText }?.location ?? 1
        return melt + (picture - melt) * CGFloat(dark)
    }

    func contentStart(_ look: HeroLook, topInset: CGFloat) -> CGFloat { look.isPicture ? wordsStart : topInset + 16 }
}

/// A picture that melts into one deep color with the words on it, or a sheet of paper in the color of the dish.
struct HeroView<Content: View>: View {
    let look: HeroLook
    let picture: UIImage?
    let size: HeroSize
    /// The height of the status and navigation bars, which it goes behind. Zero on a card.
    var topInset: CGFloat = 0
    /// For a picture with words of its own: ours go under it, not on it.
    var wordsBelow = false
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .foregroundStyle(look.ink)
            .frame(maxWidth: Metrics.textWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 24)
            .padding(.top, look.isPicture && wordsBelow ? pictureHeight + 16 : size.contentStart(look, topInset: topInset))
            .frame(minHeight: look.isPicture ? size.height : size.paper, maxHeight: .infinity, alignment: .bottom)
            .background { backdrop }
    }

    /// Under words of ours it can be shorter, so what follows them stays in view.
    private var pictureHeight: CGFloat { max(wordsBelow ? min(size.picture, 240) : size.picture, 0) }

    private var backdrop: some View {
        let deep = Color(hex: look.color)
        let stretches = topInset > 0 && !reduceMotion
        return deep
            .overlay(alignment: .top) {
                if let picture { pictureLayer(picture, deep).transition(.opacity) }
            }
            .clipped()
            // Pulled down, it stretches to fill the gap. The words stay where they are.
            .visualEffect { content, proxy in
                let pull = stretches ? max(proxy.frame(in: .scrollView(axis: .vertical)).minY, 0) : 0
                return content.scaleEffect(1 + pull / max(proxy.size.height, 1), anchor: .bottom)
            }
            .accessibilityHidden(true)
    }

    private func pictureLayer(_ image: UIImage, _ deep: Color) -> some View {
        Color.clear
            .frame(height: pictureHeight)
            .overlay(alignment: .top) { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
            .overlay(alignment: .bottom) {
                if !wordsBelow {
                    shade(HeroShade.melt, deep)
                        .frame(height: max(size.picture - size.melt, 0))
                }
            }
            .overlay(alignment: .top) {
                if topInset > 0 {
                    shade(HeroShade.scrim, .black)
                        // Under words of ours there's no clock, only a button, and more would lie over the picture's first line.
                        .frame(height: wordsBelow ? topInset + 16 : max(200, topInset * 2))
                }
            }
    }

    private func shade(_ stops: [HeroShade.Stop], _ color: Color) -> LinearGradient {
        let stops = stops.map { Gradient.Stop(color: color.opacity($0.opacity), location: CGFloat($0.location)) }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Bars over a hero

/// How much room there is, and how much of the top the bars take.
struct Viewport: Equatable {
    var height: CGFloat = 852
    var topInset: CGFloat = 0
    /// The home indicator, without anything of ours.
    var bottomInset: CGFloat = 0

    init() {}

    init(_ proxy: GeometryProxy) {
        topInset = proxy.safeAreaInsets.top
        bottomInset = proxy.safeAreaInsets.bottom
        // While a page comes or goes, there may be no size yet.
        height = max(proxy.size.height + topInset + bottomInset, 0)
    }
}

extension View {
    /// Lets a hero run behind the navigation bar, which turns solid with a title once the hero has scrolled past it.
    /// `look` is nil when there's no hero, or it's gone by.
    func barOverHero(title: String, look: HeroLook?, showsLine: Bool = true) -> some View {
        modifier(BarOverHero(title: title, look: look, showsLine: showsLine))
    }
}

private struct BarOverHero: ViewModifier {
    let title: String
    let look: HeroLook?
    let showsLine: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                // A strip of page instead of the bar's own background, which would fade in over the picture.
                Color.page
                    .ignoresSafeArea(edges: .top)
                    .frame(height: 0)
                    .overlay(alignment: .bottom) { if showsLine { Hairline() } }
                    .opacity(look == nil ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.headline).foregroundStyle(Color.ink).lineLimit(1).opacity(look == nil ? 1 : 0)
                }
            }
            .modifier(ClearBar(scheme: look?.scheme))
            .clock(over: look?.scheme)
            .animation(.easeOut(duration: 0.15), value: look == nil)
    }
}

struct ClearBar: ViewModifier {
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbarBackground(.hidden, for: .navigationBar)
        } else {
            older(content)
        }
        #else
        older(content)
        #endif
    }

    /// The clock only follows the color scheme of a bar whose background is showing, so it shows a clear one.
    private func older(_ content: Content) -> some View {
        content
            .toolbarBackground(Color.clear, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(scheme, for: .navigationBar)
    }
}

/// A toolbar symbol that can be made out on any picture, on a backing of its own.
struct BarIcon: View {
    let symbol: String
    let look: HeroLook?
    /// In a sheet, where there's never a hero. iOS 26 puts its glass behind it there.
    var isInSheet = false
    /// Off when it shares a capsule with others.
    var hasBacking = true
    /// Red on the page. On a picture it stays readable.
    var isOn = false

    private var color: Color { look?.ink ?? (isOn ? .accentText : .ink) }

    /// For the system's own Back button. The glass of iOS 26 turns light or dark by itself, whatever the picture,
    /// and its `ink` turns with it. White drawn on it would wash out. It's always light over a light hero.
    static func ink(_ look: HeroLook) -> Color {
        if #available(iOS 26.0, *), look.scheme == .dark { return .ink }
        return look.ink
    }

    var body: some View {
        if #available(iOS 26.0, *), isInSheet {
            image.foregroundStyle(color)
        } else {
            image
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background {
                    if isInSheet { Circle().fill(Color.panel) } else if hasBacking { BarBacking(shape: Circle(), look: look) }
                }
                .contentShape(.circle)
        }
    }

    private var image: some View {
        Image(systemName: symbol).contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: isOn)
    }

    static func backing(_ look: HeroLook) -> Color {
        look.isPicture ? .black.opacity(0.45) : .black.opacity(look.scheme == .dark ? 0.25 : 0.1)
    }
}

/// Behind buttons in a bar: dark over a hero, and like any other raised control over the page.
struct BarBacking<S: InsettableShape>: View {
    let shape: S
    let look: HeroLook?

    var body: some View {
        if let look { shape.fill(BarIcon.backing(look)) } else { RaisedShape(shape: shape) }
    }
}

extension ToolbarContent {
    /// Takes away the glass of iOS 26, which turns salmon or yellow over a hero. For what has a `BarBacking`.
    @ToolbarContentBuilder
    func withoutGlass() -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(.hidden) } else { self }
        #else
        self
        #endif
    }
}

/// A word in the toolbar, on a capsule for the same reason.
struct BarWord: View {
    let word: String
    let look: HeroLook?

    var body: some View {
        if #available(iOS 26.0, *) {
            Text(word).foregroundStyle(look.map(BarIcon.ink) ?? .ink)
        } else {
            Text(word)
                .font(.body.weight(.semibold))
                .foregroundStyle(look?.ink ?? .ink)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(look.map(BarIcon.backing) ?? .panel, in: .capsule)
                .contentShape(.capsule)
        }
    }
}

extension DeepColor {
    /// Slow enough to keep off the main thread.
    static func of(_ picture: CGImage) -> DeepColor {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? DeepColor.choose(rgba: pixels) : .graphite
    }
}

struct Hairline: View {
    var body: some View { Color.line.frame(height: 1).accessibilityHidden(true) }
}
