import Foundation

/// What a phone saw in a picture, so it can be searched for. Made on the phone and kept beside the picture.
public struct PictureWords: Codable, Hashable, Sendable {
    /// "sofa", "living_room".
    public var things: [String]
    /// "green".
    public var colors: [String]
    public var text: String

    public init(things: [String] = [], colors: [String] = [], text: String = "") {
        self.things = things
        self.colors = colors
        self.text = text
    }

    /// Names for the colors that stand out. `pixels` are red, green, blue and one unused byte each, from a copy of the
    /// picture that's only a few dozen pixels wide.
    ///
    /// Strong colors need little room, since nails are a small part of a photo of a hand. Skin, walls and floors are
    /// everywhere, so plain colors have to fill much of the picture.
    public static func colors(of pixels: [UInt8], width: Int, height: Int) -> [String] {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return [] }
        var room: [String: Double] = [:], total = 0.0
        for y in 0..<height {
            for x in 0..<width {
                // What a picture is of is mostly in the middle.
                let dx = (Double(x) + 0.5) / Double(width) - 0.5, dy = (Double(y) + 0.5) / Double(height) - 0.5
                let weight = 1.5 - 2 * max(abs(dx), abs(dy))
                let start = (y * width + x) * 4
                total += weight
                room[name(Double(pixels[start]) / 255, Double(pixels[start + 1]) / 255, Double(pixels[start + 2]) / 255), default: 0] += weight
            }
        }
        let plain: Set<String> = ["white", "black", "gray", "beige", "brown"]
        return room.filter { $0.value / total >= (plain.contains($0.key) ? 0.3 : 0.05) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(4).map(\.key)
    }

    static func name(_ red: Double, _ green: Double, _ blue: Double) -> String {
        let high = max(red, green, blue), low = min(red, green, blue), range = high - low
        let saturation = high == 0 ? 0 : range / high
        if high < 0.2 { return "black" }
        if saturation < 0.12 { return high > 0.85 ? "white" : high < 0.3 ? "black" : "gray" }
        var hue = high == red ? (green - blue) / range : high == green ? 2 + (blue - red) / range : 4 + (red - green) / range
        hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        switch hue {
        // Skin, wood and paper are weak or dark oranges.
        case 15..<45 where high < 0.6: return "brown"
        case 10..<50 where saturation < 0.55: return high > 0.75 ? "beige" : "brown"
        case 345..., ..<15: return saturation < 0.5 && high > 0.7 ? "pink" : "red"
        case ..<42: return "orange"
        case ..<68: return saturation < 0.3 ? "beige" : "yellow"
        case ..<170: return "green"
        case ..<255: return "blue"
        case ..<300: return "purple"
        default: return "pink"
        }
    }
}

/// How fast pictures saved before search could look into them are read while the app is open. All of them take the same
/// energy however it's spread, so what matters is not to heat the phone or use up the last of the battery.
public enum PictureReadingPace {
    /// Seconds to rest between two pictures. Nil to wait for a better moment. `battery` is from 0 to 1, or less than 0 if unknown.
    public static func rest(isCharging: Bool, battery: Double, isSavingPower: Bool, isHot: Bool) -> Double? {
        if isHot || isSavingPower { return nil }
        if isCharging { return 0.1 }
        return battery >= 0 && battery < 0.3 ? nil : 1
    }
}
