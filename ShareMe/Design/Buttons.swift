import SwiftUI
import ShareMeKit

/// Capsules for doing something. The fill says how much a button matters, and each screen has one that matters most.
/// Gray means it can't be used.
struct ActionButtonStyle: ButtonStyle {
    enum Kind {
        case main
        case quiet
        /// One picked among several: ink, like `CheckCircle`. Red is for what the screen is for.
        case chosen
        case onHero(HeroLook)
        /// Only words, beside the main button.
        case onHeroQuiet(HeroLook)
    }

    let kind: Kind
    var fills = true
    var height: CGFloat = 52
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFloating) private var isFloating
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        // Large words need room above and below them.
        let isTall = isFloating && typeSize.isAccessibilitySize
        let height = isTall ? 64 : isFloating ? 56 : height
        let label = configuration.label
            .font(.headline)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? text(isPressed) : .inkSecondary)
            .padding(.horizontal, 20)
            .padding(.vertical, isTall ? 12 : 6)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: height)
        return surface(label, RoundedRectangle(cornerRadius: height / 2, style: .continuous), isPressed)
    }

    private var isQuiet: Bool {
        if case .quiet = kind { return true }
        return false
    }

    @ViewBuilder
    private func surface(_ label: some View, _ shape: RoundedRectangle, _ isPressed: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), isFloating, isQuiet, isEnabled, !reduceTransparency {
            // Glass presses by itself.
            label.contentShape(shape).glassEffect(.regular.interactive(), in: shape)
        } else {
            solid(label, shape, isPressed)
        }
        #else
        solid(label, shape, isPressed)
        #endif
    }

    private func solid(_ label: some View, _ shape: RoundedRectangle, _ isPressed: Bool) -> some View {
        label
            .background { backdrop(shape, isPressed) }
            .contentShape(shape)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? Feel.calm : isPressed ? Feel.press : Feel.release, value: isPressed)
    }

    @ViewBuilder
    private func backdrop(_ shape: RoundedRectangle, _ isPressed: Bool) -> some View {
        if case .onHeroQuiet = kind {
            EmptyView()
        } else if !isEnabled {
            shape.fill(Color.controlOff).overlay { if contrast == .increased { shape.strokeBorder(Color.controlRing, lineWidth: 1) } }
        } else {
            switch kind {
            case .main:
                shape.fill(isPressed ? Color.brandPressed : .brand)
                    .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1) }
                    .lifted(isPressed ? nil : .main)
            case .quiet:
                RaisedShape(shape: shape, isPressed: isPressed)
            case .chosen:
                shape.fill(Color.ink).opacity(isPressed ? 0.85 : 1)
            case .onHero(let look):
                shape.fill(look.isPicture ? Color(hex: isPressed ? 0xDEDEDE : 0xFFFFFF) : look.ink.opacity(isPressed ? 0.85 : 1))
                    .lifted(isPressed ? nil : .onPicture)
            case .onHeroQuiet:
                EmptyView()
            }
        }
    }

    private func text(_ isPressed: Bool) -> Color {
        switch kind {
        case .main: return .white
        case .quiet: return .ink
        case .chosen: return .page
        case .onHero(let look): return look.isPicture ? Color(hex: 0x111111) : Color(hex: look.color)
        case .onHeroQuiet(let look): return look.ink.opacity(isPressed ? 0.6 : 1)
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var main: ActionButtonStyle { ActionButtonStyle(kind: .main) }
    static var quiet: ActionButtonStyle { ActionButtonStyle(kind: .quiet) }
}

/// A button's words, with a symbol when it adds something. While busy, a spinner takes the symbol's place.
struct ActionLabel: View {
    let text: String
    var symbol: String?
    var isBusy = false
    var spinner = Color.ink
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 17

    init(_ text: String, symbol: String? = nil, isBusy: Bool = false, spinner: Color = .ink) {
        self.text = text
        self.symbol = symbol
        self.isBusy = isBusy
        self.spinner = spinner
    }

    var body: some View {
        HStack(spacing: 7) {
            if isBusy {
                ProgressView().controlSize(.small).tint(spinner)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: size, weight: .semibold)).contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
            }
            Text(text).contentTransition(.opacity)
        }
    }
}

/// Just words, for what matters least on a screen.
struct WordButtonStyle: ButtonStyle {
    var color = Color.accentText
    var fills = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 44)
            .contentShape(.rect)
    }
}

extension View {
    /// Ignores taps while something is under way, without looking as if it can't be used.
    func busy(_ isBusy: Bool) -> some View { allowsHitTesting(!isBusy) }
}

// MARK: - Shadows and edges

/// Black only, and none in dark, where they can't be seen, except over a picture.
struct Lift {
    let near: (opacity: Double, radius: CGFloat, y: CGFloat)
    let far: (opacity: Double, radius: CGFloat, y: CGFloat)
    var showsInDark = false

    static let raised = Lift(near: (0.1, 1, 1), far: (0.09, 7, 4))
    static let main = Lift(near: (0.22, 1, 1), far: (0.13, 7, 5))
    static let onPicture = Lift(near: (0.25, 1, 1), far: (0.18, 8, 6), showsInDark: true)
}

private struct Lifted: ViewModifier {
    let lift: Lift?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let lift = lift ?? .raised
        let isOn = self.lift != nil && (scheme == .light || lift.showsInDark)
        content
            .shadow(color: .black.opacity(isOn ? lift.near.opacity : 0), radius: lift.near.radius, y: lift.near.y)
            .shadow(color: .black.opacity(isOn ? lift.far.opacity : 0), radius: lift.far.radius, y: lift.far.y)
    }
}

extension View {
    func lifted(_ lift: Lift?) -> some View { modifier(Lifted(lift: lift)) }
}

/// What secondary controls are made of.
struct RaisedShape<S: InsettableShape>: View {
    let shape: S
    var isPressed = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let isStrong = contrast == .increased
        shape.fill(isPressed ? Color.raisedPressed : .raised)
            .lifted(isPressed ? nil : .raised)
            .overlay { shape.strokeBorder(isStrong ? Color.controlRing : .raisedEdge, lineWidth: isStrong ? 1 : 0.5) }
    }
}

// MARK: - Rows of buttons

private struct IsFloating: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Above the page, in a bar.
    var isFloating: Bool {
        get { self[IsFloating.self] }
        set { self[IsFloating.self] = newValue }
    }
}

/// Side by side, or on top of each other when the text is too large for that.
struct ActionRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content }
    }
}

/// A page's main action, always in reach. It floats, and the page fades out under it.
struct ActionBar<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pageScheme) private var pageScheme
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    var body: some View {
        ActionRow { content }
            .environment(\.isFloating, true)
            .frame(maxWidth: Metrics.textWidth)
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background { backdrop.ignoresSafeArea(edges: .bottom).allowsHitTesting(false) }
    }

    @ViewBuilder
    private var backdrop: some View {
        if typeSize.isAccessibilitySize {
            Color.page.environment(\.colorScheme, pageScheme ?? scheme)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) { Color.clear } else { fade }
            #else
            fade
            #endif
        }
    }

    /// Keeps the button readable over a list.
    private var fade: some View {
        LinearGradient(stops: [.init(color: .page.opacity(0), location: 0), .init(color: .page, location: 0.34)], startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// Puts an `ActionBar` at the bottom. iOS 26 softens what scrolls under it.
    func floatingAtBottom(@ViewBuilder _ content: () -> some View) -> some View { modifier(FloatingAtBottom(bar: content())) }
}

private struct FloatingAtBottom<Bar: View>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let bar: Bar

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .bottom, spacing: 0) { marked }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) { marked }
        }
        #else
        content.safeAreaInset(edge: .bottom, spacing: 0) { marked }
        #endif
    }

    private var marked: some View { bar.environment(\.pageScheme, scheme) }
}

private struct PageSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

private extension EnvironmentValues {
    /// Light or dark as the page is. iOS 26 turns a floating bar dark over dark pictures, and a solid backing must not follow.
    var pageScheme: ColorScheme? {
        get { self[PageSchemeKey.self] }
        set { self[PageSchemeKey.self] = newValue }
    }
}

// MARK: - Parts of a page

/// Up to three numbers on one line, each with what it counts beside it.
struct FactsRow: View {
    let facts: [Fact]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        if !facts.isEmpty {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 18))
            layout { ForEach(facts) { fact($0) } }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .overlay(alignment: .bottom) { Hairline() }
        }
    }

    private func fact(_ fact: Fact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(fact.value).font(.name(38 * min(scale, 1.3))).minimumScaleFactor(0.5)
            Text(fact.label).font(.subheadline).foregroundStyle(Color.inkSecondary).minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fact.spoken)
    }
}

/// A heading and what belongs to it, straight on the page.
struct PageSection<Trailing: View, Content: View>: View {
    var title: String?
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String?, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    SectionTitle(title).frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Metrics.sectionGap)
    }
}

extension PageSection where Trailing == EmptyView {
    init(_ title: String?, @ViewBuilder content: () -> Content) {
        self.init(title, trailing: { EmptyView() }, content: content)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.display(.title)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
    }
}
