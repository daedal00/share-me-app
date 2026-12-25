import SwiftUI
import ShareMeKit

// Every control that isn't a capsule for doing something. Screens use these and don't draw their own, so a change here
// changes them all. The share extension compiles this file too.

// MARK: - Checks

/// The circle that says whether something is chosen or done.
struct CheckCircle: View {
    let isOn: Bool
    var size: CGFloat = 26
    var color = Color.ink
    /// Off for the moment before the check lands.
    var showsCheck = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.controlRing, lineWidth: 1.75).opacity(isOn ? 0 : 1)
            Circle().fill(color).scaleEffect(isOn || reduceMotion ? 1 : 0.6).opacity(isOn ? 1 : 0)
            Image(systemName: "checkmark").font(.system(size: size / 2, weight: .bold)).foregroundStyle(Color.page).opacity(isOn && showsCheck ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? Feel.calm : Feel.release, value: isOn)
        .accessibilityHidden(true) // the control around it says it's selected
    }
}

// MARK: - Rows

/// A row that's tapped as a whole, with a line below it. Under a finger it's marked across the whole page.
struct RowButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 50

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background {
                Color.panel
                    .padding(.horizontal, -Metrics.margin)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .animation(configuration.isPressed ? nil : .easeOut(duration: 0.25), value: configuration.isPressed)
            }
            .contentShape(.rect)
            .overlay(alignment: .bottom) { Hairline() }
    }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var option: RowButtonStyle { RowButtonStyle(minHeight: 56) }
}

/// What's in an option row: a symbol, words, and an arrow when it leads somewhere.
struct OptionLabel: View {
    let text: String
    let symbol: String
    var color = Color.ink
    var symbolColor: Color?
    var isBold = false
    var leadsOn = true
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 19
    /// The same for every symbol, so the words under one another line up.
    @ScaledMetric(relativeTo: .body) private var room: CGFloat = 28

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: isBold ? .semibold : .regular))
                .foregroundStyle(symbolColor ?? color)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: room, alignment: .leading)
                .accessibilityHidden(true)
            Text(text).font(isBold ? .headline : .body).foregroundStyle(color).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if leadsOn { Chevron() }
        }
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
    }
}

/// One of several answers, one under the other.
struct ChoiceRow: View {
    let title: String
    var detail: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.medium)).foregroundStyle(Color.ink)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CheckCircle(isOn: isSelected)
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 60))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A tool on the page itself, not in a bar.
struct ToolCircle: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.ink)
            .frame(width: 44, height: 44)
            .background(Color.panel, in: .circle)
            .contentShape(.circle)
    }
}

// MARK: - Choosing one

/// The kinds of save, all in sight, with the chosen one on a tile that slides.
struct CategoryPicker: View {
    let selection: ItemCategory?
    let onSelect: (ItemCategory) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tile

    private var isStrong: Bool { contrast == .increased }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    ForEach(ItemCategory.allCases) { category in
                        ChoiceRow(title: category.displayName, isSelected: selection == category) { onSelect(category) }
                    }
                }
            } else {
                HStack(spacing: 0) { ForEach(ItemCategory.allCases) { part($0) } }
                    .padding(4)
                    .frame(minHeight: 68)
                    .background(Color.track, in: .rect(cornerRadius: 20, style: .continuous))
                    .overlay { if isStrong { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.controlRing, lineWidth: 1) } }
            }
        }
        .animation(reduceMotion ? Feel.calm : Feel.select, value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func part(_ category: ItemCategory) -> some View {
        let isSelected = selection == category
        return Button { onSelect(category) } label: {
            VStack(spacing: 4) {
                Image(systemName: category.symbolName)
                    .symbolVariant(isSelected ? .fill : .none)
                    .font(.system(size: 20, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentText : .inkSecondary)
                    .frame(height: 24)
                    .accessibilityHidden(true)
                Text(category.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.ink : .inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background { if isSelected { thumb } }
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(category.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let drawn = shape.fill(Color.thumb)
            .shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
            .overlay { if isStrong { shape.strokeBorder(Color.ink, lineWidth: 2) } }
        if reduceMotion { drawn } else { drawn.matchedGeometryEffect(id: "tile", in: tile) }
    }
}

/// Gives a little under a finger. For things that already look like something, such as covers and tiles.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(configuration.isPressed ? Feel.press : Feel.release, value: configuration.isPressed)
    }
}

/// Plays the post, from its picture.
struct PlayButtonStyle: ButtonStyle {
    let look: HeroLook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        configuration.label
            .font(.system(size: 20))
            .foregroundStyle(look.isPicture ? Color(hex: 0x111111) : Color(hex: look.color))
            .offset(x: 1) // a triangle looks off to the left in a circle
            .frame(width: 52, height: 52)
            .background {
                Circle().fill(look.isPicture ? Color(hex: isPressed ? 0xDEDEDE : 0xFFFFFF) : look.ink.opacity(isPressed ? 0.85 : 1))
                    .lifted(isPressed ? nil : .onPicture)
            }
            .contentShape(.circle)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .animation(isPressed ? Feel.press : Feel.release, value: isPressed)
    }
}

/// Words or a symbol without a shape of their own.
struct FadeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// One of two or three plans, side by side.
struct TileStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        configuration.label
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { RaisedShape(shape: shape, isPressed: configuration.isPressed) }
            .overlay { shape.strokeBorder(Color.ink, lineWidth: 2.5).opacity(isSelected ? 1 : 0) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(configuration.isPressed ? Feel.press : Feel.release, value: configuration.isPressed)
            .animation(Feel.calm, value: isSelected)
    }
}

// MARK: - More and less

/// Two buttons with the amount between them. They stay two buttons for VoiceOver, so each can be found by name.
struct AmountStepper: View {
    let text: String
    let value: Double
    let canDecrease: Bool
    let canIncrease: Bool
    let onStep: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isTall = typeSize.isAccessibilitySize
        HStack(spacing: 0) {
            button("minus", "Fewer servings", isEnabled: canDecrease, step: -1).accessibilityIdentifier("servingsLess")
            Text(text)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.ink)
                .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 66, maxWidth: isTall ? .infinity : nil)
                .accessibilityIdentifier("servings")
            button("plus", "More servings", isEnabled: canIncrease, step: 1).accessibilityIdentifier("servingsMore")
        }
        .frame(minHeight: isTall ? 56 : 44)
        .background { RaisedShape(shape: Capsule()) }
        .animation(reduceMotion ? Feel.calm : Feel.select, value: value)
        .sensoryFeedback(trigger: value) { old, new in new > old ? .increase : .decrease }
    }

    private func button(_ symbol: String, _ label: String, isEnabled: Bool, step: Int) -> some View {
        Button { onStep(step) } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isEnabled ? Color.ink : .inkSecondary.opacity(0.45))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(TouchCircleStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

private struct TouchCircleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { Circle().fill(Color.touch).opacity(configuration.isPressed ? 1 : 0) }
            .contentShape(.rect)
    }
}

// MARK: - Typing and switching

/// What went wrong, right below where it did.
struct ProblemLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(Color.accentText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FieldStyle: ViewModifier {
    let isFocused: Bool
    let problem: String?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            content
                .tint(Color.brand)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(isFocused ? Color.page : .panel, in: shape)
                .overlay {
                    shape.strokeBorder(problem == nil ? Color.ink : .accentText, lineWidth: 2)
                        .opacity(isFocused || problem != nil ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .animation(Feel.calm, value: isFocused)
            if let problem { ProblemLabel(problem) }
        }
        .animation(Feel.calm, value: problem)
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
    }
}

extension View {
    /// A place to type. What's wrong with what was typed goes below it.
    func fieldStyle(isFocused: Bool, problem: String? = nil) -> some View { modifier(FieldStyle(isFocused: isFocused, problem: problem)) }

    /// Green, because red reads as a warning.
    func switchStyle() -> some View { tint(Color.switchOn) }

    /// The system draws its Paste button and allows only these to be changed. Its label is white, so the fill is dark in dark mode too.
    func pasteStyle() -> some View { buttonBorderShape(.capsule).tint(Color.pasteFill) }
}

extension Text {
    /// What goes in a field. The system's own hints are too pale to read.
    static func hint(_ key: LocalizedStringKey) -> Text { Text(key).foregroundStyle(Color.inkSecondary) }
}

// MARK: - Floating

/// Floats above the page. Solid, because glass took on the colors of the covers behind it until its words couldn't be read.
struct FloatingCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content.background { RaisedShape(shape: Capsule()).shadow(color: .black.opacity(0.16), radius: 24, y: 6) }
    }
}
