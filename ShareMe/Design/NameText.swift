import SwiftUI

/// A name in large condensed type with its lines close together. SwiftUI ignores negative line spacing,
/// so this draws the text itself. It wraps between words, and shrinks before it would break one.
struct NameText: View {
    let text: String
    let size: CGFloat
    let line: CGFloat
    var tracking: CGFloat = -1
    var maxLines = 4
    var minimumScale: CGFloat = 0.6
    var ink = UIColor.ink
    var isCentered = false
    /// Off for covers, which are pictures of a kind and stay the size they are.
    var growsWithText = true
    /// The full name, when `text` is a shorter one.
    var spoken: String?
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let scale = growsWithText ? min(scale, 1.3) : 1
        TightText(style: .init(text: text, size: size * scale, line: line * scale, tracking: tracking * scale,
                               maxLines: maxLines, minimumScale: minimumScale, ink: resolvedInk, isCentered: isCentered))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken ?? text)
            .accessibilityAddTraits([.isHeader, .isStaticText])
    }

    /// The view that draws it doesn't notice when the screen turns dark.
    private var resolvedInk: UIColor {
        ink.resolvedColor(with: UITraitCollection {
            $0.userInterfaceStyle = scheme == .dark ? .dark : .light
            $0.accessibilityContrast = contrast == .increased ? .high : .normal
        })
    }
}

private struct TightText: UIViewRepresentable {
    let style: TightTextView.Style

    func makeUIView(context: Context) -> TightTextView {
        let view = TightTextView()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.contentMode = .redraw
        view.isUserInteractionEnabled = false
        view.style = style
        return view
    }

    func updateUIView(_ view: TightTextView, context: Context) {
        if view.style != style { view.style = style }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TightTextView, context: Context) -> CGSize? {
        let proposed = proposal.width ?? 10_000
        let width = proposed.isFinite ? max(proposed, 1) : 10_000
        let fit = uiView.fit(width)
        return CGSize(width: width < 10_000 ? width : fit.size.width, height: fit.size.height)
    }
}

final class TightTextView: UIView {
    struct Style: Equatable {
        var text: String
        var size: CGFloat
        var line: CGFloat
        var tracking: CGFloat
        var maxLines: Int
        var minimumScale: CGFloat
        var ink: UIColor
        var isCentered: Bool
    }

    struct Fit {
        let string: NSAttributedString
        /// Room above the first line, or the accent in "Ñoquis" would be cut off.
        let headroom: CGFloat
        let size: CGSize
    }

    var style: Style? {
        didSet {
            last = nil
            setNeedsDisplay()
        }
    }

    private var last: (width: CGFloat, fit: Fit)?

    func fit(_ width: CGFloat) -> Fit {
        if let last, last.width == width { return last.fit }
        let fit = measure(width)
        last = (width, fit)
        return fit
    }

    private func measure(_ width: CGFloat) -> Fit {
        guard let style else { return Fit(string: NSAttributedString(), headroom: 0, size: .zero) }
        var scale: CGFloat = 1
        while true {
            let isSmallest = scale <= style.minimumScale
            let font = UIFont.systemFont(ofSize: style.size * scale, weight: .heavy, width: .condensed)
            let line = style.line * scale
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = line
            paragraph.maximumLineHeight = line
            paragraph.lineBreakMode = .byWordWrapping
            if style.isCentered { paragraph.alignment = .center }
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .kern: style.tracking * scale, .foregroundColor: style.ink, .paragraphStyle: paragraph]
            let string = NSAttributedString(string: style.text, attributes: attributes)
            let bounds = string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil)
            let lines = max(Int((bounds.height / line).rounded()), 1)
            let widestWord = style.text.split(separator: " ").map { (String($0) as NSString).size(withAttributes: attributes).width }.max() ?? 0
            if isSmallest || (lines <= style.maxLines && widestWord <= width) {
                let headroom = max(font.lineHeight - line, 0).rounded(.up)
                let height = CGFloat(min(lines, style.maxLines)) * line + headroom
                return Fit(string: string, headroom: headroom, size: CGSize(width: min(bounds.width.rounded(.up), width), height: height.rounded(.up)))
            }
            scale = max(scale - 0.05, style.minimumScale)
        }
    }

    override func draw(_ rect: CGRect) {
        guard bounds.width > 0 else { return }
        let fit = fit(bounds.width)
        let area = CGRect(x: 0, y: fit.headroom, width: bounds.width, height: max(bounds.height - fit.headroom, 0))
        fit.string.draw(with: area, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }
}
