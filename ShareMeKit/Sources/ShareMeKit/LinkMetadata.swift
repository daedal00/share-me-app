import Foundation

/// Everything we could learn about a link without logging in anywhere.
public struct LinkMetadata: Codable, Hashable, Sendable {
    public var url: URL?
    public var title: String?
    public var description: String?
    public var imageURL: URL?
    public var siteName: String?
    public var author: String?
    /// Values from `product:price:amount` / `og:price:amount` style tags.
    public var priceAmount: String?
    public var priceCurrency: String?
    public var brand: String?
    /// The page itself is for something with a price, by its own tags. An article that mentions one isn't.
    public var isForSale: Bool?
    /// Structured data found in JSON-LD (`schema.org`) blocks on the page.
    public var structured: StructuredData?

    public init(url: URL? = nil, title: String? = nil, description: String? = nil, imageURL: URL? = nil,
                siteName: String? = nil, author: String? = nil, priceAmount: String? = nil,
                priceCurrency: String? = nil, brand: String? = nil, isForSale: Bool? = nil, structured: StructuredData? = nil) {
        self.url = url
        self.title = title
        self.description = description
        self.imageURL = imageURL
        self.siteName = siteName
        self.author = author
        self.priceAmount = priceAmount
        self.priceCurrency = priceCurrency
        self.brand = brand
        self.isForSale = isForSale
        self.structured = structured
    }
}

/// The subset of schema.org JSON-LD we use.
public struct StructuredData: Codable, Hashable, Sendable {
    public var recipe: RecipeDetails?
    public var recipeName: String?
    public var place: PlaceDetails?
    public var productName: String?
    public var productPrice: String?
    public var productBrand: String?

    public init(recipe: RecipeDetails? = nil, recipeName: String? = nil, place: PlaceDetails? = nil,
                productName: String? = nil, productPrice: String? = nil, productBrand: String? = nil) {
        self.recipe = recipe
        self.recipeName = recipeName
        self.place = place
        self.productName = productName
        self.productPrice = productPrice
        self.productBrand = productBrand
    }

    var isEmpty: Bool { recipe == nil && place == nil && productName == nil && productPrice == nil }
}

/// Parses `<meta>` tags, `<title>` and JSON-LD from an HTML document.
///
/// The page is written by a stranger, so this is one forward pass that never looks at a byte more than a
/// few times. The regular expressions it replaced took minutes on a page made of unclosed tags.
public enum HTMLMetadataParser {
    private static let wanted: Set<String> = [
        "og:title", "twitter:title", "og:description", "twitter:description", "description",
        "og:image:secure_url", "og:image", "twitter:image", "twitter:image:src", "og:site_name", "application-name",
        "author", "article:author", "twitter:creator", "product:price:amount", "og:price:amount", "price",
        "product:price:currency", "og:price:currency", "pricecurrency", "product:brand", "og:brand", "brand",
        "og:type", "article:published_time",
    ]
    private static let maximumBlocks = 20
    private static let maximumBlockBytes = 500_000

    public static func parse(html: String, baseURL: URL?) -> LinkMetadata {
        // Only the head matters for meta tags; JSON-LD can live in the body.
        var tags: [String: String] = [:]
        var htmlTitle: String?
        var structured = StructuredData()
        var blocks = 0, hasArticle = false
        var scanner = HTMLScanner(html)
        while let tag = scanner.nextTag() {
            switch tag {
            case .meta(let attributes):
                guard let key = (attributes["property"] ?? attributes["name"] ?? attributes["itemprop"]).map(scanner.text)?.lowercased(),
                      wanted.contains(key), tags[key] == nil, let content = attributes["content"] else { continue }
                let value = decoded(scanner.text(content))
                if !value.isEmpty { tags[key] = value }
            case .title(let content):
                if htmlTitle == nil { htmlTitle = decoded(scanner.text(content)) }
            case .jsonLD(let body):
                guard blocks < maximumBlocks, body.count <= maximumBlockBytes else { continue }
                blocks += 1
                if JSONLDParser.merge(json: scanner.text(body), into: &structured) { hasArticle = true }
            }
        }

        var metadata = LinkMetadata(url: baseURL)
        metadata.title = tags["og:title"] ?? tags["twitter:title"] ?? htmlTitle.flatMap { $0.isEmpty ? nil : $0 }
        metadata.description = tags["og:description"] ?? tags["twitter:description"] ?? tags["description"]
        if let image = tags["og:image:secure_url"] ?? tags["og:image"] ?? tags["twitter:image"] ?? tags["twitter:image:src"] {
            metadata.imageURL = URL(string: image, relativeTo: baseURL)?.absoluteURL
        }
        metadata.siteName = tags["og:site_name"] ?? tags["application-name"]
        metadata.author = tags["author"] ?? tags["article:author"] ?? tags["twitter:creator"]
        metadata.priceAmount = tags["product:price:amount"] ?? tags["og:price:amount"] ?? tags["price"]
        metadata.priceCurrency = tags["product:price:currency"] ?? tags["og:price:currency"] ?? tags["pricecurrency"]
        metadata.brand = tags["product:brand"] ?? tags["og:brand"] ?? tags["brand"]
        if isForSale(tags, hasArticle: hasArticle) { metadata.isForSale = true }
        if !structured.isEmpty { metadata.structured = structured }
        return metadata.limited()
    }

    /// Shops often say what something costs only in these tags. Reviews and gift guides sometimes have them too, for what
    /// they link to, so a page that calls itself an article, a video or anything else but a product has to be left out.
    private static func isForSale(_ tags: [String: String], hasArticle: Bool) -> Bool {
        func isPrice(_ amount: String?) -> Bool { amount?.contains { ("1"..."9").contains($0) } == true }
        let type = tags["og:type"]?.lowercased() ?? ""
        // A bare "price" can belong to anything on the page.
        if type.hasPrefix("product") || type.hasPrefix("og:product") {
            return isPrice(tags["product:price:amount"]) || isPrice(tags["og:price:amount"]) || isPrice(tags["price"])
        }
        guard type.isEmpty || type == "website", !hasArticle, tags["article:published_time"] == nil else { return false }
        return isPrice(tags["product:price:amount"]) || isPrice(tags["og:price:amount"])
    }

    private static func decoded(_ text: String) -> String {
        TextTools.trimmed(TextTools.decodeHTMLEntities(TextTools.tidied(text, maximumBytes: FieldLimit.caption)))
    }
}

/// Finds the few tags we read. Every search either moves `position` past what it looked at or, having found
/// nothing in the rest of the page, is never repeated.
private struct HTMLScanner {
    enum Tag {
        case meta([String: Range<Int>])
        case title(Range<Int>)
        case jsonLD(Range<Int>)
    }

    private let bytes: [UInt8]
    private var position = 0
    private var titleIsDone = false
    private var scriptsAreDone = false

    init(_ html: String) { bytes = Array(html.utf8) }

    func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    mutating func nextTag() -> Tag? {
        while let open = find(UInt8(ascii: "<"), from: position) {
            position = open + 1
            if starts(with: "meta", at: position), !isNameByte(position + 4) {
                guard let end = find(UInt8(ascii: ">"), from: position) else { return nil }
                defer { position = end + 1 }
                return .meta(attributes(in: position + 4..<end))
            }
            if !titleIsDone, starts(with: "title", at: position) {
                titleIsDone = true
                guard let end = find(UInt8(ascii: ">"), from: position) else { return nil }
                position = end + 1
                if let close = find("</title>", from: position) { return .title(position..<close) }
            } else if !scriptsAreDone, starts(with: "script", at: position) {
                guard let end = find(UInt8(ascii: ">"), from: position) else { return nil }
                let type = attributes(in: position + 6..<end)["type"].map(text)
                position = end + 1
                guard type?.lowercased() == "application/ld+json" else { continue }
                guard let close = find("</script>", from: position) else { scriptsAreDone = true; continue }
                defer { position = close + 9 }
                return .jsonLD(position..<close)
            }
        }
        return nil
    }

    /// Quoted attributes only, which is how these tags are written in practice.
    private func attributes(in tag: Range<Int>) -> [String: Range<Int>] {
        var found: [String: Range<Int>] = [:]
        var i = tag.lowerBound
        while i < tag.upperBound {
            guard isLetter(i) else { i += 1; continue }
            let name = i
            while i < tag.upperBound, isNameByte(i) || bytes[i] == UInt8(ascii: "-") || bytes[i] == UInt8(ascii: ".") { i += 1 }
            let nameEnd = i
            while i < tag.upperBound, isSpace(i) { i += 1 }
            guard i < tag.upperBound, bytes[i] == UInt8(ascii: "=") else { continue }
            i += 1
            while i < tag.upperBound, isSpace(i) { i += 1 }
            guard i < tag.upperBound, bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") else { continue }
            let quote = bytes[i]
            i += 1
            // Missing at most once for each kind of quote, so this doesn't add up.
            guard let close = bytes[i..<tag.upperBound].firstIndex(of: quote) else { continue }
            if nameEnd - name <= 40 { found[text(name..<nameEnd).lowercased()] = i..<close }
            i = close + 1
        }
        return found
    }

    private func find(_ byte: UInt8, from start: Int) -> Int? { bytes[start...].firstIndex(of: byte) }

    private func find(_ closing: String, from start: Int) -> Int? {
        var i = start
        while let open = find(UInt8(ascii: "<"), from: i) {
            if starts(with: closing, at: open) { return open }
            i = open + 1
        }
        return nil
    }

    /// `word` is lowercase ASCII; the page may use either case.
    private func starts(with word: String, at start: Int) -> Bool {
        var i = start
        for byte in word.utf8 {
            guard i < bytes.count, lowercased(bytes[i]) == byte else { return false }
            i += 1
        }
        return true
    }

    private func lowercased(_ byte: UInt8) -> UInt8 { byte >= 65 && byte <= 90 ? byte + 32 : byte }

    private func isLetter(_ i: Int) -> Bool {
        let byte = lowercased(bytes[i])
        return byte >= 97 && byte <= 122 || byte == UInt8(ascii: "_") || byte == UInt8(ascii: ":")
    }

    private func isNameByte(_ i: Int) -> Bool { i < bytes.count && (isLetter(i) || bytes[i] >= 48 && bytes[i] <= 57) }

    private func isSpace(_ i: Int) -> Bool { bytes[i] == 32 || bytes[i] >= 9 && bytes[i] <= 13 }
}

/// Extracts schema.org Recipe / Product / LocalBusiness data.
enum JSONLDParser {
    /// True if the page says it's an article.
    static func merge(json: String, into structured: inout StructuredData) -> Bool {
        guard let data = TextTools.decodeHTMLEntitiesIfNeeded(json).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return false }
        var hasArticle = false
        for node in flatten(object) {
            let types = typeNames(of: node)
            if !types.isDisjoint(with: articleTypes) { hasArticle = true }
            if types.contains("recipe"), structured.recipe == nil {
                structured.recipe = recipe(from: node)
                structured.recipeName = string(node["name"])
            } else if types.contains("product"), structured.productName == nil {
                structured.productName = string(node["name"])
                structured.productBrand = brand(node["brand"])
                structured.productPrice = price(from: node["offers"])
            } else if !types.isDisjoint(with: placeTypes), structured.place == nil {
                structured.place = place(from: node, types: types)
            }
        }
        return hasArticle
    }

    private static let articleTypes: Set<String> = ["article", "newsarticle", "blogposting", "reportagenewsarticle", "analysisnewsarticle", "techarticle", "liveblogposting"]

    private static let placeTypes: Set<String> = [
        "restaurant", "cafeorcoffeeshop", "barorpub", "bakery", "foodestablishment", "localbusiness",
        "touristattraction", "hotel", "lodgingbusiness", "store", "winery", "brewery", "fastfoodrestaurant",
    ]

    private static let maximumDepth = 6

    private static func flatten(_ object: Any, depth: Int = 0) -> [[String: Any]] {
        guard depth <= maximumDepth else { return [] }
        if let array = object as? [Any] { return array.flatMap { flatten($0, depth: depth + 1) } }
        guard let dict = object as? [String: Any] else { return [] }
        var result = [dict]
        if let graph = dict["@graph"] { result += flatten(graph, depth: depth + 1) }
        if let main = dict["mainEntity"] { result += flatten(main, depth: depth + 1) }
        return result
    }

    private static func typeNames(of node: [String: Any]) -> Set<String> {
        if let type = node["@type"] as? String { return [type.lowercased()] }
        if let types = node["@type"] as? [String] { return Set(types.map { $0.lowercased() }) }
        return []
    }

    private static func string(_ value: Any?, maximumBytes: Int = FieldLimit.name, depth: Int = 0) -> String? {
        guard depth <= maximumDepth else { return nil }
        if let s = value as? String {
            let clean = TextTools.trimmed(TextTools.tidied(TextTools.decodeHTMLEntities(TextTools.tidied(s, maximumBytes: FieldLimit.caption)), maximumBytes: maximumBytes))
            return clean.isEmpty ? nil : clean
        }
        if let n = value as? NSNumber { return n.stringValue }
        if let array = value as? [Any] {
            // Not `lazy`: its `first` reads each element twice, which doubles the work at every level of nesting.
            for element in array { if let found = string(element, maximumBytes: maximumBytes, depth: depth + 1) { return found } }
            return nil
        }
        if let dict = value as? [String: Any] { return string(dict["name"] ?? dict["text"], maximumBytes: maximumBytes, depth: depth + 1) }
        return nil
    }

    private static func strings(_ value: Any?) -> [String] {
        if let array = value as? [Any] { return array.prefix(FieldLimit.listItems).compactMap { string($0, maximumBytes: FieldLimit.line) } }
        if let s = string(value, maximumBytes: FieldLimit.line) { return [s] }
        return []
    }

    private static func brand(_ value: Any?) -> String? { string(value) }

    private static func recipe(from node: [String: Any]) -> RecipeDetails {
        var details = RecipeDetails()
        details.ingredients = strings(node["recipeIngredient"] ?? node["ingredients"])
        details.steps = instructions(node["recipeInstructions"])
        if let yield = string(node["recipeYield"]) {
            details.servings = yield.allSatisfy(\.isNumber) ? "\(yield) servings" : yield
        }
        if let total = string(node["totalTime"]) ?? string(node["cookTime"]) {
            details.totalTime = DurationFormatter.humanize(iso8601: total) ?? (DurationFormatter.isISO8601(total) ? nil : total)
        }
        return details
    }

    private static func instructions(_ value: Any?, depth: Int = 0) -> [String] {
        guard depth <= maximumDepth else { return [] }
        if let text = value as? String {
            let whole = TextTools.tidied(text, maximumBytes: FieldLimit.caption).replacingOccurrences(of: "<br>", with: "\n")
            return TextTools.lines(TextTools.decodeHTMLEntities(whole)).prefix(FieldLimit.listItems).map { TextTools.tidied($0, maximumBytes: FieldLimit.line) }
        }
        guard let array = value as? [Any] else {
            if let dict = value as? [String: Any] { return instructions([dict], depth: depth + 1) }
            return []
        }
        let steps = array.prefix(FieldLimit.listItems).flatMap { item -> [String] in
            if item is String { return string(item, maximumBytes: FieldLimit.line).map { [$0] } ?? [] }
            guard let dict = item as? [String: Any] else { return [] }
            if let elements = dict["itemListElement"] { return instructions(elements, depth: depth + 1) }
            return string(dict["text"] ?? dict["name"], maximumBytes: FieldLimit.line).map { [$0] } ?? []
        }
        return Array(steps.prefix(FieldLimit.listItems))
    }

    private static func price(from offers: Any?) -> String? {
        let offer: [String: Any]?
        if let array = offers as? [Any] { offer = array.first as? [String: Any] } else { offer = offers as? [String: Any] }
        guard let offer else { return nil }
        guard let amount = string(offer["price"] ?? offer["lowPrice"]) else { return nil }
        return PriceFormatter.format(amount: amount, currency: string(offer["priceCurrency"]))
    }

    private static func place(from node: [String: Any], types: Set<String>) -> PlaceDetails {
        var place = PlaceDetails()
        place.name = string(node["name"])
        if let address = node["address"] as? [String: Any] {
            let street = string(address["streetAddress"])
            let city = string(address["addressLocality"])
            let region = string(address["addressRegion"])
            place.address = [street, city, region].compactMap { $0 }.joined(separator: ", ")
            place.city = city
        } else {
            place.address = string(node["address"])
        }
        if let geo = node["geo"] as? [String: Any] {
            place.setCoordinate(latitude: (geo["latitude"] as? NSNumber)?.doubleValue ?? string(geo["latitude"]).flatMap { Double($0) },
                                longitude: (geo["longitude"] as? NSNumber)?.doubleValue ?? string(geo["longitude"]).flatMap { Double($0) })
        }
        place.kind = PlaceParser.kindName(forSchemaTypes: types)
        return place
    }
}

extension TextTools {
    /// JSON-LD occasionally arrives HTML-escaped inside CMS templates.
    static func decodeHTMLEntitiesIfNeeded(_ json: String) -> String {
        let trimmed = TextTools.trimmed(json)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return trimmed }
        return TextTools.decodeHTMLEntities(trimmed)
    }
}

enum DurationFormatter {
    private static let iso = Pattern(#"^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?"#)
    private static let wholeISO = Pattern(#"^P[\dDTHMSWY.,]+$"#)

    static func isISO8601(_ text: String) -> Bool { wholeISO.matches(text) }

    /// "PT1H30M" → "1 hr 30 min". Nil for anything longer than a year, which is a mistake or an attack.
    static func humanize(iso8601: String) -> String? {
        guard let groups = iso.firstMatch(in: iso8601) else { return nil }
        // Checked one by one: a number near `Int.max` would overflow when multiplied, and that's a crash.
        let parts = groups.dropFirst().map { $0.map { Int($0) ?? .max } ?? 0 }
        guard parts.allSatisfy({ $0 <= 600_000 }) else { return nil }
        let hours = parts[0] * 24 + parts[1], minutes = parts[2]
        guard hours > 0 || minutes > 0, hours <= 24 * 366 else { return nil }
        switch (hours, minutes) {
        case (0, let m): return "\(m) min"
        case (let h, 0): return "\(h) hr"
        default: return "\(hours) hr \(minutes) min"
        }
    }
}

enum PriceFormatter {
    private static let symbols: [String: String] = ["USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥", "CAD": "CA$", "AUD": "A$", "KRW": "₩", "INR": "₹"]

    /// Nil when the number can't be a price. Converting one too big for `Int` is a crash, not an error.
    static func format(amount: String, currency: String?) -> String? {
        var amount = TextTools.trimmed(TextTools.tidied(amount, maximumBytes: FieldLimit.price))
        if let value = Double(amount) {
            guard value >= 0, value <= 1_000_000_000 else { return nil } // also false for NaN
            amount = value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value)
        } else if amount.isEmpty || amount.count > 30 && amount.allSatisfy(\.isNumber) {
            return nil
        }
        guard let currency = currency?.uppercased() else { return amount }
        if let symbol = symbols[currency] { return symbol + amount }
        return "\(amount) \(currency)"
    }
}
