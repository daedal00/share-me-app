import Foundation

/// Colors as 0xRRGGBB, and how readable one is on another.
public enum Contrast {
    public static func luminance(_ hex: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double(hex >> shift & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    /// 1 to 21. Text needs at least 4.5.
    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// `top` laid over `bottom`, as the screen blends it.
    public static func blend(_ top: UInt32, _ opacity: Double, over bottom: UInt32) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { result, shift in
            let (a, b) = (Double(top >> UInt32(shift) & 0xFF), Double(bottom >> UInt32(shift) & 0xFF))
            return result | UInt32((a * opacity + b * (1 - opacity)).rounded()) << UInt32(shift)
        }
    }
}

/// The two colors of a cover without a picture, chosen by what's in it.
public enum Paper: String, CaseIterable, Sendable {
    case lemon, tomato, herb, cocoa, wheat, sea, stone, aubergine

    public var color: UInt32 {
        switch self {
        case .lemon: return 0xF6CF45
        case .tomato: return 0xC5321A
        case .herb: return 0x244B30
        case .cocoa: return 0x4B271A
        case .wheat: return 0xE2A73B
        case .sea: return 0x0F4A5A
        case .stone: return 0xDFE2E4
        case .aubergine: return 0x4A2340
        }
    }

    public var ink: UInt32 {
        switch self {
        case .lemon: return 0x3A2A00
        case .tomato: return 0xFFE6DA
        case .herb: return 0xDDF1BC
        case .cocoa: return 0xF9DCBE
        case .wheat: return 0x331C00
        case .sea: return 0xD8F2F2
        case .stone: return 0x17191B
        case .aubergine: return 0xF8D9EA
        }
    }

    public var isDark: Bool { Contrast.luminance(color) < Contrast.luminance(ink) }

    /// The title says what the dish is about, so it goes first, then ingredients in order.
    public static func match(category: ItemCategory, title: String, ingredients: [String] = []) -> Paper {
        switch category {
        case .recipe:
            for text in [title] + ingredients { if let paper = matching(text) { return paper } }
            return .wheat
        case .place, .trip: return .sea
        case .product: return .stone
        case .idea: return .aubergine
        }
    }

    private static let words: [(paper: Paper, pattern: Pattern)] = [
        (.lemon, whole("lemons?|corn|mango(?:e?s)?|pineapples?|bananas?|turmeric")),
        (.tomato, whole("tomato(?:es)?|chil(?:i|li)(?:es|s)?|chiles?|gochujang|strawberr(?:y|ies)|paprika|red peppers?")),
        (.herb, whole("basil|spinach|peas?|avocados?|broccoli|pesto|limes?|kale|matcha")),
        (.cocoa, whole("chocolate|cocoa|coffee|brown sugar|dates?")),
    ]

    private static func whole(_ words: String) -> Pattern { Pattern("\\b(?:" + words + ")\\b") }

    private static func matching(_ text: String) -> Paper? { words.first { $0.pattern.matches(text) }?.paper }
}
