import Foundation

/// The most we keep of anything a stranger wrote, in bytes. Generous for real posts (an Instagram caption is
/// at most 2,200 characters), and small enough to parse at once, store and send.
enum FieldLimit {
    static let caption = 40_000
    /// What someone shares or pastes themselves; three bytes each for `ShareInput.maximumText` characters.
    static let sharedText = 60_000
    static let line = 1_000
    static let name = 300
    static let price = 40
    static let address = 4_000
    static let listItems = 200
    static let places = 50
    static let facts = 12
}

extension LinkMetadata {
    /// Titles may be as long as captions: Instagram puts the caption in the title too.
    func limited() -> LinkMetadata {
        var result = self
        func cut(_ text: String?, _ limit: Int) -> String? { text.map { TextTools.trimmed(TextTools.tidied($0, maximumBytes: limit)) } }
        result.title = cut(title, FieldLimit.caption)
        result.description = cut(description, FieldLimit.caption)
        result.siteName = cut(siteName, FieldLimit.name)
        result.author = cut(author, FieldLimit.name)
        result.brand = cut(brand, FieldLimit.name)
        result.priceAmount = cut(priceAmount, FieldLimit.price)
        result.priceCurrency = cut(priceCurrency, FieldLimit.price)
        if let image = imageURL, !ShareInput.isWebLink(image) || image.absoluteString.utf8.count > FieldLimit.address { result.imageURL = nil }
        return result
    }
}

extension TextTools {
    private static let longestGap = 8

    /// Cuts text to a size in bytes and shrinks long runs of white space, which is what makes patterns
    /// with `\s*` slow. Unusual line separators become ordinary ones. Normal text comes back unchanged.
    ///
    /// Bytes, because one visible character can hold any number of combining marks.
    static func tidied(_ text: String, maximumBytes: Int) -> String {
        var result = String.UnicodeScalarView()
        var gap = String.UnicodeScalarView()
        var gapLength = 0, gapHasLine = false, bytes = 0
        func closeGap() {
            if gapLength > longestGap { gap = String.UnicodeScalarView(gapHasLine ? "\n\n".unicodeScalars : " ".unicodeScalars) }
            result.append(contentsOf: gap)
            bytes += gap.reduce(0) { $0 + UTF8.width($1) }
            gap = String.UnicodeScalarView()
            gapLength = 0
            gapHasLine = false
        }
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                let isSeparator = [0x0B, 0x0C, 0x85, 0x2028, 0x2029].contains(scalar.value)
                if isSeparator || scalar == "\n" || scalar == "\r" { gapHasLine = true }
                gapLength += 1
                if gapLength <= longestGap { gap.append(isSeparator ? "\n" : scalar) }
            } else {
                closeGap()
                bytes += UTF8.width(scalar)
                if bytes > maximumBytes { return String(result) }
                result.append(scalar)
            }
        }
        closeGap()
        return String(result)
    }
}

extension PlaceDetails {
    /// Keeps a coordinate only if it's a point on Earth. Pages have sent 999 and NaN: maps may refuse the
    /// first with an exception, and the second can't be stored, which would lose the other details too.
    mutating func setCoordinate(latitude: Double?, longitude: Double?) {
        let valid = latitude.map { abs($0) <= 90 } == true && longitude.map { abs($0) <= 180 } == true // false for NaN
        self.latitude = valid ? latitude : nil
        self.longitude = valid ? longitude : nil
    }
}
