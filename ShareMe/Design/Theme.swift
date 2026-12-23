import SwiftUI
import ShareMeKit

extension ItemCategory {
    /// For small icons and labels. Buttons use the accent color, so there's one thing to look for.
    var tint: Color {
        switch self {
        case .recipe: return Color(light: 0xB92D16, dark: 0xFF8A6B)
        case .place: return Color(light: 0x1B6E55, dark: 0x7FDDB4)
        case .product: return Color(light: 0x1F3FBF, dark: 0x9DB8FF)
        case .trip: return Color(light: 0x0B5563, dark: 0x7AD3E0)
        case .idea: return Color(light: 0x5A2E78, dark: 0xD3BDFF)
        }
    }

    /// The verb for the "done" toggle on an item.
    var doneLabel: String {
        switch self {
        case .recipe: return "Cooked"
        case .place: return "Been There"
        case .product: return "Bought"
        case .trip: return "Done"
        case .idea: return "Done"
        }
    }

    /// What's missing from a save that's only a link.
    var missingPart: String {
        switch self {
        case .recipe: return "Add the recipe"
        case .place: return "Add the place"
        case .trip: return "Add the stops"
        case .product, .idea: return "Add the details"
        }
    }
}

extension SourcePlatform {
    var symbolName: String {
        switch self {
        case .instagram: return "camera"
        case .tiktok: return "music.note"
        case .youtube: return "play.rectangle"
        case .pinterest: return "pin"
        case .x: return "bubble.left"
        case .web: return "safari"
        case .text: return "text.alignleft"
        }
    }

    var openLabel: String {
        switch self {
        case .text: return "Open Link"
        case .web: return "Open in Safari"
        default: return "Open in \(displayName)"
        }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    static let ink = UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? 0xF6F6F6 : 0x121212) }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }

    /// `strong` replaces it for people who turned on Increase Contrast.
    private init(light: UInt32, dark: UInt32, strong: (light: UInt32, dark: UInt32)) {
        self.init(uiColor: UIColor { traits in
            let isStrong = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark { return UIColor(hex: isStrong ? strong.dark : dark) }
            return UIColor(hex: isStrong ? strong.light : light)
        })
    }

    static let page = Color(light: 0xFFFFFF, dark: 0x000000)
    static let ink = Color(uiColor: .ink)
    static let inkSecondary = Color(light: 0x5F5F64, dark: 0xA3A3A9, strong: (0x121212, 0xF6F6F6))
    static let line = Color(light: 0xE3E3E6, dark: 0x2C2C2F, strong: (0x8B8B90, 0x8B8B90))
    /// Fields, and rows under a finger.
    static let panel = Color(light: 0xF3F3F4, dark: 0x1A1A1C)
    /// The one color for things to tap, as a fill with white on it.
    static let brand = Color(hex: 0xD9381E)
    /// The same color, for words on the page. Set as the tint at the root, in code, because the running app
    /// showed system blue when it was left to the asset catalog's accent color.
    static let accentText = Color(light: 0xC42F16, dark: 0xFF8266)
    static let done = Color(light: 0x1F7A43, dark: 0x62C987)
    static let controlRing = Color(hex: 0x8B8B90)

    // Controls.
    static let brandPressed = Color(hex: 0xBD2F18)
    /// Secondary buttons, which stand off the page instead of being gray.
    static let raised = Color(light: 0xFFFFFF, dark: 0x242427)
    static let raisedPressed = Color(light: 0xEAEAEA, dark: 0x373739)
    static let raisedEdge = Color(black: 0.1, white: 0.16)
    static let controlOff = Color(light: 0xE9E9EB, dark: 0x2A2A2D)
    /// What a choice slides along, and the choice.
    static let track = Color(light: 0xEBEBED, dark: 0x1F1F22)
    static let thumb = Color(light: 0xFFFFFF, dark: 0x48484C)
    static let pasteFill = Color(light: 0x121212, dark: 0x48484C)
    static let switchOn = Color(light: 0x1F7A43, dark: 0x2F8F55)
    /// Behind a symbol under a finger.
    static let touch = Color(black: 0.09, white: 0.12)

    /// Black on light, white on dark.
    private init(black: CGFloat, white: CGFloat) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: white) : UIColor(white: 0, alpha: black) })
    }
}

/// How controls move.
enum Feel {
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.9)
    static let release = Animation.spring(response: 0.35, dampingFraction: 0.6)
    static let select = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let bite = Animation.spring(response: 0.38, dampingFraction: 0.58)
    /// For Reduce Motion: colors still change, nothing moves.
    static let calm = Animation.easeOut(duration: 0.15)
}

extension Font {
    /// The app's voice: tight, heavy system type for names, headings and big numbers. Everything else is regular system text.
    static func display(_ style: Font.TextStyle) -> Font { .system(style, weight: .heavy).width(.condensed) }
    static func name(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }
    static func price(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.compressed) }
}

@MainActor
enum Appearance {
    /// Gives large titles the same type as the rest of the headings.
    static func apply() {
        let font = UIFont.systemFont(ofSize: 38, weight: .heavy, width: .condensed)
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: font)]
    }
}

enum Metrics {
    static let margin: CGFloat = 20
    static let coverRadius: CGFloat = 14
    static let cardRadius: CGFloat = 16
    static let heroRadius: CGFloat = 26
    static let innerRadius: CGFloat = 12
    static let columnGap: CGFloat = 12
    static let rowGap: CGFloat = 24
    static let sectionGap: CGFloat = 36
    /// Text over a full-width picture stops here on an iPad.
    static let textWidth: CGFloat = 560
}
