import Foundation

public enum ProductParser {
    private static let amount = #"(?:\d{1,3}(?:[.,]\d{3}){1,3}(?:[.,]\d{2})?|\d{1,9}(?:[.,]\d{1,2})?)(?!\d)"#
    private static let price = Pattern(#"(?<![\p{L}$])(?:(?:CA|C|AU|A|US|NZ|HK|S|R)?\$|[€£¥₩₹]|(?:Rs\.?|CHF|INR)(?=\s?\d))\s?\#(amount)(?:k(?!\p{L}))?|(?<![\d.,])\#(amount)\s?(?:€|£|만?\s?원|円|엔|zł|(?:USD|EUR|GBP|CAD|AUD|CHF|dollars|euros?|won|yen)\b)"#)
    /// "free shipping over $50", "was $80", "$10 off": near a price, but not what it costs.
    private static let notThePrice = Pattern(#"\b(?:over|under|above|below|less than|more than|at least|minimum|spend|save|saved|was|were|originally|usually|retail|instead of|reg\.?|regular|worth|win)\s?[:(]?\s?$"#)
    private static let discount = Pattern(#"^\s?(?:off|gift ?card|minimum)\b"#)

    /// The first amount that is what the thing costs.
    static func price(in text: String) -> String? {
        var start = text.startIndex
        for match in price.regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let before = String(text[start..<range.lowerBound].suffix(20))
            start = range.upperBound
            if !notThePrice.matches(before), !discount.matches(String(text[range.upperBound...].prefix(12))) { return TextTools.trimmed(String(text[range])) }
        }
        return nil
    }

    private static let storeNames: [String: String] = [
        "amazon": "Amazon", "amzn": "Amazon", "etsy": "Etsy", "target": "Target", "walmart": "Walmart",
        "bestbuy": "Best Buy", "ebay": "eBay", "ikea": "IKEA", "apple": "Apple", "nike": "Nike", "zara": "Zara",
        "uniqlo": "Uniqlo", "sephora": "Sephora", "ulta": "Ulta", "costco": "Costco", "traderjoes": "Trader Joe's",
        "shopltk": "LTK", "liketk": "LTK", "wayfair": "Wayfair", "anthropologie": "Anthropologie",
    ]

    public static func parse(text: String, url: URL?, metadata: LinkMetadata?) -> ProductDetails {
        var details = ProductDetails()
        if let amount = metadata?.structured?.productPrice {
            details.price = amount
        } else if let amount = metadata?.priceAmount, let formatted = PriceFormatter.format(amount: amount, currency: metadata?.priceCurrency) {
            details.price = formatted
        } else {
            details.price = price(in: text)
        }
        details.brand = metadata?.structured?.productBrand ?? metadata?.brand
        details.store = store(for: url) ?? storeFromText(text) ?? siteName(metadata)
        return details
    }

    static func store(for url: URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        let platform = SourcePlatform.detect(from: url)
        guard platform == .web else { return nil }
        if host == "a.co" { return "Amazon" }
        let parts = host.split(separator: ".")
        // Whole parts: zara.com has "a.co" in it, and pineapple.com "apple".
        for part in parts { if let name = storeNames[String(part)] { return name } }
        guard parts.count >= 2 else { return nil }
        // In "fernandfold.co.uk", the shop's name is one further from the end.
        let isShared = parts.count > 2 && parts[parts.count - 1].count == 2 && ["co", "com", "org", "net", "or", "ne", "gob", "gov"].contains(parts[parts.count - 2])
        return String(parts[parts.count - (isShared ? 3 : 2)]).capitalized
    }

    private static func storeFromText(_ text: String) -> String? {
        let lower = text.lowercased()
        for (key, name) in storeNames where key.count > 4 && lower.contains(key) { return name }
        return nil
    }

    private static func siteName(_ metadata: LinkMetadata?) -> String? {
        guard let site = metadata?.siteName, SourcePlatform.detect(from: metadata?.url) == .web else { return nil }
        return site
    }
}

public enum TripParser {
    private static let dayLine = Pattern(#"^(?:days?|d[ií]as?|jours?|tage?|giorn[oi])\s?(\d{1,3})(?:(?:[-–—]|\s?(?:&|\+|to|and)\s?)(\d{1,3})|\s[-–—]\s(\d{1,3})(?=\s?:))?\s?[:\-–—.)]?\s?(.*)$"#)
    private static let numbered = Pattern(#"^(\d{1,2})\s*[.)]\s*(.+)$"#)
    private static let arrows = Pattern(#"\s{0,3}(?:→|->|➡️|➡|⟶|>)\s{0,3}"#, [])
    private static let dashes = Pattern(#"\s[-–—]\s"#, [])
    private static let pinLine = Pattern(#"^📍\s*(.+)$"#, [])
    private static let duration = Pattern(#"\b(\d{1,2})[- ]?(?:days?|nights?|d[ií]as?|jours?|tagen?|giorni)\b"#)
    private static let weeks = Pattern(#"\b(\d|a|one|two|three|four)[- ]?weeks?\b"#)
    private static let separators = Pattern(#"(?:[.!?](?:\s|$)|:\s|\s[|•]\s|\p{Extended_Pictographic}\x{FE0F}?)"#, [])
    private static let weekend = Pattern(#"\bweekend\b"#)

    public static func parse(_ text: String) -> TripDetails {
        let text = TextTools.calmed(text)
        let lines = TextTools.lines(text).filter { !TextTools.isTagLine($0) }
        var stops: [String] = []
        var lastDay: Int?

        // "Seattle → Portland → Crater Lake"
        if let routeLine = lines.first(where: { arrows.count(in: $0) >= 1 && !$0.lowercased().hasPrefix("http") }) {
            let route = routeSegment(of: routeLine)
            let parts = arrows.replacing(in: route, with: "\u{1F}")
                .components(separatedBy: "\u{1F}")
                .map { clean($0) }
                .filter { !$0.isEmpty && $0.count <= 60 }
            if parts.count >= 2 { stops = parts }
        }

        if stops.isEmpty {
            for line in lines {
                if let groups = dayLine.firstMatch(in: line) {
                    let body = clean(groups[4] ?? ""), first = groups[1] ?? "", last = groups[2] ?? groups[3]
                    let day = "Day " + first + (last.map { "-" + $0 } ?? "")
                    stops.append(body.isEmpty ? day : "\(day): \(body)")
                    lastDay = max(lastDay ?? 0, Int(last ?? first) ?? 0)
                } else if let groups = pinLine.firstMatch(in: line), let body = groups[1] {
                    stops.append(clean(body))
                } else if let groups = numbered.firstMatch(in: line), let body = groups[2], body.count <= 80 {
                    stops.append(clean(body))
                }
            }
        }

        // "Edinburgh - Glencoe - Isle of Skye": less certain than an arrow, so only names, and at least three.
        if stops.isEmpty {
            for line in lines {
                for part in separators.replacing(in: line, with: "\u{1E}").components(separatedBy: "\u{1E}") {
                    let names = dashes.replacing(in: part, with: "\u{1F}").components(separatedBy: "\u{1F}").map(clean)
                    if stops.isEmpty, names.count >= 3, names.allSatisfy({ $0.first?.isUppercase == true && $0.split(separator: " ").count <= 4 }) { stops = names }
                }
            }
        }

        var details = TripDetails(stops: stops.filter { !$0.isEmpty })
        if let days = duration.firstMatch(in: text)?[1].flatMap(Int.init) {
            details.durationDays = days
        } else if let count = weeks.firstMatch(in: text)?[1]?.lowercased() {
            details.durationDays = 7 * (Int(count) ?? ["two": 2, "three": 3, "four": 4][count] ?? 1)
        } else if weekend.matches(text) {
            details.durationDays = 2
        } else {
            details.durationDays = lastDay
        }
        return details
    }

    /// "PCH road trip 🚗 SF → Big Sur → LA. 5 days" → "SF → Big Sur → LA": the arrowed part of a caption line.
    static func routeSegment(of line: String) -> String {
        let marked = separators.replacing(in: line, with: "\u{1E}")
        let chunks = marked.components(separatedBy: "\u{1E}")
        return chunks.first { arrows.count(in: $0) >= 1 } ?? line
    }

    private static func clean(_ text: String) -> String {
        TextTools.trimmed(TextTools.removingEmoji(TextTools.removingHashtags(text)))
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:-–— "))
    }
}
