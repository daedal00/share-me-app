import Foundation

/// The color a picture melts into. White text goes on it, so it's always one of six dark ones.
public enum DeepColor: String, CaseIterable, Sendable {
    case oxblood, chestnut, forest, petrol, aubergine, graphite

    public var color: UInt32 {
        switch self {
        case .oxblood: return 0x5A1712
        case .chestnut: return 0x5C2A12
        case .forest: return 0x1E4229
        case .petrol: return 0x0F3D4F
        case .aubergine: return 0x45193B
        case .graphite: return 0x26262A
        }
    }

    /// Pixels are red, green, blue and one unused byte each. A 32 by 32 thumbnail is plenty.
    public static func choose(rgba: [UInt8]) -> DeepColor {
        let pixels = rgba.count / 4
        guard pixels > 0 else { return .graphite }
        var families: [DeepColor: Double] = [:]
        var chromaSum = 0.0
        for index in 0..<pixels {
            let red = Double(rgba[index * 4]) / 255, green = Double(rgba[index * 4 + 1]) / 255, blue = Double(rgba[index * 4 + 2]) / 255
            let high = max(red, green, blue), chroma = high - min(red, green, blue)
            guard chroma >= 0.02 else { continue }
            var hue: Double
            if high == red { hue = (green - blue) / chroma } else if high == green { hue = (blue - red) / chroma + 2 } else { hue = (red - green) / chroma + 4 }
            hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
            families[family(of: hue), default: 0] += chroma * chroma
            chromaSum += chroma
        }
        guard chromaSum / Double(pixels) >= 0.05 else { return .graphite }
        // Nearly all food is orange-brown, so the herb or the plate gets to choose if there's enough of it.
        let total = families.values.reduce(0, +)
        let others = allCases.filter { $0 != .chestnut }.map { ($0, families[$0] ?? 0) }
        guard let best = others.max(by: { $0.1 < $1.1 }), best.1 >= total * 0.06 else { return .chestnut }
        return best.0
    }

    private static func family(of hue: Double) -> DeepColor {
        switch hue {
        case 10..<50: return .chestnut
        case 50..<165: return .forest
        case 165..<265: return .petrol
        case 265..<340: return .aubergine
        default: return .oxblood
        }
    }
}

/// How dark a picture is made behind text. Kept with the colors so the contrast of the two together can be tested.
public enum HeroShade {
    public typealias Stop = (opacity: Double, location: Double)

    /// The deep color, from where the melt starts to the bottom of the picture.
    public static let melt: [Stop] = [(0, 0), (0.8, 0.38), (0.97, 0.7), (1, 1)]
    /// Behind text, whatever the melt has reached by there. A long name can start higher than the design drew it.
    public static let behindText = 0.8
    /// Black, under the clock and the buttons at the top.
    public static let scrim: [Stop] = [(0.62, 0), (0.56, 0.5), (0.26, 0.74), (0, 1)]
    public static let scrimBehindText = 0.56
}
