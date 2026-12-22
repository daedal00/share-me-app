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

    /// Paper and ink for posts without a picture. Every pair has a contrast of at least 5 to 1.
    private var posters: [Poster] {
        switch self {
        case .recipe: return [Poster(0xB92D16, 0xFFE9A8), Poster(0xFFD45C, 0x6B1410), Poster(0x4A5A1F, 0xF3F0C4)]
        case .place: return [Poster(0x0F4A3A, 0xA9F0CF), Poster(0xFFB3C7, 0x5E1030)]
        case .product: return [Poster(0x1F3FBF, 0xCFE3FF), Poster(0xBFDDFF, 0x12265E)]
        case .trip: return [Poster(0x0B5563, 0xE9F58A), Poster(0xE9F58A, 0x0B5563)]
        case .idea: return [Poster(0x47215E, 0xE6C8FF), Poster(0xD3BDFF, 0x36164F)]
        }
    }

    /// The same item always gets the same poster.
    func poster(for id: UUID) -> Poster { posters[Int(id.uuid.0 ^ id.uuid.15) % posters.count] }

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

struct Poster {
    let paper: Color
    let ink: Color

    init(_ paper: UInt32, _ ink: UInt32) {
        self.paper = Color(light: paper, dark: paper)
        self.ink = Color(light: ink, dark: ink)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }

    /// The one color for things to tap. In code, and set as the tint at the root, because the running app
    /// showed system blue when it was left to the asset catalog's accent color.
    static let brand = Color(light: 0xD9381E, dark: 0xE8492C)
    /// Plain, so the pictures and posters are the color on screen.
    static let page = Color(.systemBackground)
    static let panel = Color(.secondarySystemBackground)
}

extension Font {
    /// The app's voice: tight, heavy system type for names and headings. Everything else is regular system text.
    static func display(_ style: Font.TextStyle) -> Font { .system(style, weight: .heavy).width(.condensed) }
}

@MainActor
enum Appearance {
    /// Gives the library's large title the same type as the rest of the headings.
    static func apply() {
        let font = UIFont.systemFont(ofSize: 38, weight: .heavy, width: .condensed)
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: font)]
    }
}

enum Metrics {
    static let cardRadius: CGFloat = 16
    static let heroRadius: CGFloat = 24
    static let innerRadius: CGFloat = 12
    static let gridSpacing: CGFloat = 12
}

/// A quiet surface for the details under a cover.
struct SectionCard<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.display(.title2))
                    Spacer()
                    if let trailing {
                        Text(trailing).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// A small capsule label, e.g. "4 servings".
struct MetaChip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(.tertiarySystemFill), in: .capsule)
    }
}
