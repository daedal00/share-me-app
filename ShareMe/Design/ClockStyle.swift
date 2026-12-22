import SwiftUI

extension View {
    /// Makes the clock and battery suit what's behind them, when that isn't what the rest of the screen is like.
    func clock(over scheme: ColorScheme?) -> some View {
        modifier(ClockOver(scheme: scheme))
    }
}

private struct ClockOver: ViewModifier {
    let scheme: ColorScheme?
    @Environment(\.colorScheme) private var current

    private var style: UIStatusBarStyle? {
        guard let scheme, scheme != current else { return nil }
        return scheme == .dark ? .lightContent : .darkContent
    }

    func body(content: Content) -> some View {
        content.background { ClockMarker(style: style).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// SwiftUI only offers `toolbarColorScheme`, which can turn the clock white in light mode but not black in dark mode.
/// The front window decides, so this puts an empty one there, which lets every touch through.
private struct ClockMarker: UIViewRepresentable {
    let style: UIStatusBarStyle?

    func makeUIView(context: Context) -> ClockMarkerView { ClockMarkerView() }
    func updateUIView(_ view: ClockMarkerView, context: Context) { view.style = style }
}

private final class ClockMarkerView: UIView {
    var style: UIStatusBarStyle? {
        didSet { if style != oldValue { update() } }
    }

    private var front: UIWindow?

    /// Also called with no window, once another page covers this one.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    /// UIKit dims the tint of a page while a sheet is over it.
    override func tintColorDidChange() {
        super.tintColorDidChange()
        update()
    }

    /// Before iOS 26 a sheet pushes the page back, and leaves black behind the clock.
    private var isPushedBack: Bool {
        if #available(iOS 26.0, *) { return false }
        return tintAdjustmentMode == .dimmed
    }

    private func update() {
        guard let style, let scene = window?.windowScene, !isPushedBack else {
            front?.isHidden = true
            front = nil
            return
        }
        if let clock = front?.rootViewController as? ClockController {
            clock.style = style
            return
        }
        let front = UIWindow(windowScene: scene)
        front.rootViewController = ClockController(style: style)
        front.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        front.backgroundColor = .clear
        front.isUserInteractionEnabled = false
        front.accessibilityElementsHidden = true
        front.isHidden = false
        self.front = front
    }
}

private final class ClockController: UIViewController {
    var style: UIStatusBarStyle {
        didSet { setNeedsStatusBarAppearanceUpdate() }
    }

    init(style: UIStatusBarStyle) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { style }
}
