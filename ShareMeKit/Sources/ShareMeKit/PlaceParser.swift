import Foundation

/// Finds a place name, address and kind in captions and map links.
public enum PlaceParser {
    private static let pinLine = Pattern(#"📍\s*([^\n]+)"#, [])
    private static let streetAddress = Pattern(#"\b\d{1,5}\s{1,3}(?:[NSEW]\.?\s{1,3})?(?:[\p{L}0-9'’.-]{1,30}\s){0,4}(?:St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Dr|Drive|Ln|Lane|Way|Pl|Place|Pkwy|Hwy|Highway|Ct|Court|Sq|Square|Ter|Terrace)\b\.?(?:,?\s{0,3}(?:[\p{L} .'-]{1,60}))?(?:,\s{0,3}[A-Z]{2})?(?:\s{1,3}\d{5})?"#, [])
    /// "Calle Mayor 14", "12 rue des Archives", "Oranienstraße 12", "연무장길 20"
    private static let foreignStreet = Pattern(#"^(?:(?:calle|carrer|c/|avda\.?|avenida|plaza|paseo|rue|quai|via|viale|piazza|corso|largo|rua|pra[cç]a|travessa)\s[\p{L}\d'’. -]{2,50}\s\d{1,4}\p{L}?$|\d{1,4}(?:\s?(?:bis|ter))?,?\s(?:rue|avenue|boulevard|bd|quai|place|all[ée]e|impasse|cours)\s|[\p{L} .-]{2,40}(?:straße|strasse|str\.|platz|allee|gasse|weg)\s\d{1,4}\s?\p{L}?$|.{0,30}\p{L}(?:로|길)\s?\d{1,4})"#)
    private static let postalCode = Pattern(#"^\d{4,5}(?:-\d{3})?\s"#)
    /// A visit without a pin: the name and city in "we finally tried Osteria Vento in Portland".
    static let visit = Pattern(#"\b(?i:tried|trying|visited|went to|(?:ate|dined|eating|dinner|lunch|brunch) at|(?:took|taking|take) [\p{L} ]{1,30} to) (\p{Lu}[\p{L}'’&.-]{0,30}(?: (?:\p{Lu}[\p{L}'’&.-]{0,30}|de|del|la|di|da|&)){0,4}) in (?!(?:January|February|March|April|May|June|July|August|September|October|November|December)\b)(\p{Lu}[\p{L}.'-]{1,30}(?: \p{Lu}[\p{L}.'-]{1,30}){0,2})"#, [])
    private static let atName = Pattern(#"\b(?:at|@)\s+([A-Z][\p{L}'’&.\- ]{2,40}?)(?=\s+(?:in|on|is|was|has|for|—|-)\b|[,.!\n]|$)"#, [])
    private static let inCity = Pattern(#"\bin\s+((?:[A-Z][\p{L}.'-]+)(?:\s+[A-Z][\p{L}.'-]+){0,2})"#, [])

    static let kindKeywords: [(String, String)] = [
        ("coffee", "Café"), ("café", "Café"), ("cafe", "Café"), ("bakery", "Bakery"), ("pizza", "Pizza"),
        ("ramen", "Ramen"), ("sushi", "Sushi"), ("taco", "Tacos"), ("burger", "Burgers"), ("brunch", "Brunch"),
        ("cocktail", "Bar"), ("wine bar", "Wine Bar"), ("speakeasy", "Bar"), ("rooftop", "Rooftop"), ("bar", "Bar"),
        ("brewery", "Brewery"), ("dessert", "Dessert"), ("ice cream", "Dessert"), ("gelato", "Dessert"),
        ("hotel", "Hotel"), ("museum", "Museum"), ("park", "Park"), ("beach", "Beach"), ("restaurant", "Restaurant"),
        ("nail salon", "Nail Salon"), ("hair salon", "Hair Salon"), ("bookstore", "Bookshop"), ("bookshop", "Bookshop"),
        ("boutique", "Boutique"), ("art gallery", "Gallery"),
    ]

    static func kindName(forSchemaTypes types: Set<String>) -> String? {
        if types.contains("cafeorcoffeeshop") { return "Café" }
        if types.contains("barorpub") { return "Bar" }
        if types.contains("bakery") { return "Bakery" }
        if types.contains("hotel") || types.contains("lodgingbusiness") { return "Hotel" }
        if types.contains("nailsalon") { return "Nail Salon" }
        if types.contains("hairsalon") { return "Hair Salon" }
        if types.contains("beautysalon") { return "Beauty Salon" }
        if types.contains("bookstore") { return "Bookshop" }
        if types.contains("clothingstore") { return "Clothing Store" }
        if types.contains("museum") { return "Museum" }
        if types.contains("artgallery") { return "Gallery" }
        if types.contains("park") { return "Park" }
        if types.contains("touristattraction") { return "Attraction" }
        if types.contains("restaurant") || types.contains("fastfoodrestaurant") || types.contains("foodestablishment") { return "Restaurant" }
        return nil
    }

    public static func parse(text: String, url: URL?, title: String?) -> PlaceDetails {
        var place = parseMapLink(url) ?? PlaceDetails()
        let text = TextTools.calmed(text)
        let lines = TextTools.lines(text)
        // "My favorite coffee shops in Austin" and three pins: none of them is the place.
        if place.name == nil, isList(text) {
            place.city = inCity.firstMatch(in: text)?[1]
            place.kind = kind(in: lines)
            return place
        }

        // "📍 Joe's Pizza, 7 Carmine St, New York" is the most common format.
        if place.name == nil, var pinned = pinLine.firstMatch(in: text)?[1] {
            // The pin line ends at the first sentence break: "📍 Lucali, 575 Henry St. Get the calzone".
            if let end = pinned.range(of: #"[.!?](?:\s|$)|\s[|•]\s"#, options: .regularExpression) {
                let candidate = String(pinned[..<end.lowerBound])
                if candidate.count >= 3 { pinned = candidate }
            }
            let parts = TextTools.removingEmoji(TextTools.removingHashtags(pinned))
                .components(separatedBy: CharacterSet(charactersIn: ",|•–—"))
                .map(TextTools.trimmed).filter { !$0.isEmpty }
            if let first = parts.first {
                if isStreet(first) {
                    place.address = parts.joined(separator: ", ")
                } else {
                    place.name = first
                    let rest = parts.dropFirst()
                    if !rest.isEmpty {
                        if rest.contains(where: isStreet) {
                            place.address = rest.joined(separator: ", ")
                        } else {
                            place.city = rest.joined(separator: ", ")
                        }
                    }
                }
            }
        }

        if place.address == nil, let address = streetAddress.firstMatch(in: text)?[0] {
            place.address = TextTools.trimmed(address).trimmingCharacters(in: CharacterSet(charactersIn: ",."))
        }
        if place.name == nil, let groups = visit.firstMatch(in: text) {
            place.name = groups[1]
            place.city = place.city ?? groups[2]
        }
        if place.name == nil, let name = atName.firstMatch(in: text)?[1] {
            place.name = TextTools.trimmed(name)
        }
        if place.name == nil, let title, !title.isEmpty, title.count <= 50, !CaptionCleaner.isGenericTitle(title) {
            place.name = TextTools.removingEmoji(title)
        }
        if place.city == nil, place.address == nil, let city = inCity.firstMatch(in: text)?[1] {
            place.city = city
        }
        if place.city == nil, let address = place.address {
            let parts = address.components(separatedBy: ",").map(TextTools.trimmed)
            let street = parts.firstIndex(where: isStreet) ?? 0
            // "12 rue des Archives, 75004 Paris"
            place.city = parts.dropFirst(street + 1).map { postalCode.replacing(in: $0, with: "") }.first { !$0.contains(where: \.isNumber) }
        }
        if place.kind == nil { place.kind = kind(in: lines) }
        return place
    }

    private static func kind(in lines: [String]) -> String? {
        let lower = TextTools.normalizedForMatching(lines.prefix(12).joined(separator: " "))
        return kindKeywords.first { lower.contains($0.0) }?.1
    }

    private static func isStreet(_ text: String) -> Bool { streetAddress.matches(text) || foreignStreet.matches(text) }

    /// Several pins, unless the second one is only the address of the first.
    static func isList(_ text: String) -> Bool {
        let pins = pinLine.allMatches(in: text).compactMap { $0[1].map(TextTools.trimmed) }
        return pins.count >= 2 && !isStreet(pins[1].components(separatedBy: ",")[0])
    }

    /// Understands Apple Maps, Google Maps and Yelp links.
    static func parseMapLink(_ url: URL?) -> PlaceDetails? {
        guard let url, let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let query = Dictionary((components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
                               uniquingKeysWith: { first, _ in first })
        var place = PlaceDetails()

        if host.hasSuffix("maps.apple.com") {
            place.name = query["q"] ?? query["name"]
            place.address = query["address"]
            if let ll = query["ll"] ?? query["coordinate"] { applyCoordinates(ll, to: &place) }
        } else if host.contains("google.") && (url.path.hasPrefix("/maps") || host.hasPrefix("maps.")) {
            let segments = url.pathComponents
            if let index = segments.firstIndex(of: "place"), index + 1 < segments.count {
                place.name = segments[index + 1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding
            } else {
                place.name = (query["q"] ?? query["query"])?.replacingOccurrences(of: "+", with: " ")
            }
            if let at = segments.first(where: { $0.hasPrefix("@") }) { applyCoordinates(String(at.dropFirst()), to: &place) }
        } else if host.hasSuffix("yelp.com"), url.pathComponents.count >= 3, url.pathComponents[1] == "biz" {
            let slug = url.pathComponents[2]
            place.name = slug.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        } else {
            return nil
        }
        return place.name == nil && place.latitude == nil && place.address == nil ? nil : place
    }

    private static func applyCoordinates(_ value: String, to place: inout PlaceDetails) {
        let parts = value.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count >= 2, let lat = parts[0], let lon = parts[1] {
            place.setCoordinate(latitude: lat, longitude: lon)
        }
    }
}
