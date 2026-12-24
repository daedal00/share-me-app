import Foundation

/// What a save shows without being opened. Worked out once from the saved details and then kept,
/// because reading them for every card on every frame would make scrolling stutter.
public struct Glance: Equatable, Sendable {
    /// What stands in for a picture.
    public enum Cover: Equatable, Sendable {
        case words([String])
        case map(latitude: Double, longitude: Double)
        /// Its name, with `placeLine` below. A city alone would make two places in it look the same.
        case place
        case price(String, store: String?)
        case route([String])
        case title(String)
        /// All that came was a link.
        case link
        case note(String)
    }

    public let cover: Cover
    public let paper: Paper
    /// Short enough to set large.
    public let name: String
    /// "Café · Brooklyn".
    public let placeLine: String?
    /// What marks it on a map.
    public let pin: String
    /// Only a link was saved, or not even that, and the post's own words never came with it.
    public let isLinkOnly: Bool
    public let ingredientCount: Int
    /// Ingredient names as one line: "Orzo, chicken broth, lemon".
    public let ingredientLine: String?
    public let time: String?
    public let servings: String?

    public init(_ item: ParsedItem, note: String? = nil) {
        let details = item.details
        let ingredients = item.category == .recipe ? details.recipe?.ingredients ?? [] : []
        let names = CoverWords.names(for: ingredients)
        let isLinkOnly = Self.isLinkOnly(item)
        let note = note.map(TextTools.trimmed) ?? ""
        let shortTitle = ShortTitle.make(item.title)

        self.isLinkOnly = isLinkOnly
        ingredientCount = ingredients.count
        ingredientLine = names.count < 2 ? nil : names.prefix(8).joined(separator: ", ").capitalizingFirst
        time = item.category == .recipe ? details.recipe?.totalTime : nil
        let line = [details.place?.kind, details.place?.city].compactMap { $0.map(TextTools.trimmed) }.filter { !$0.isEmpty }.joined(separator: " · ")
        placeLine = item.category == .place && !line.isEmpty ? line : nil
        pin = (details.place ?? PlaceDetails()).symbolName
        servings = item.category == .recipe ? details.recipe?.servings : nil

        if isLinkOnly {
            name = item.platform == .web || item.platform == .text ? "Web link"
                : "\(item.platform.displayName) \(Self.kind(of: item))"
            paper = note.isEmpty ? .stone : .wheat
            cover = note.isEmpty ? .link : .note(note)
            return
        }
        name = shortTitle
        paper = Paper.match(category: item.category, title: item.title, ingredients: ingredients)
        switch item.category {
        case .recipe:
            cover = CoverWords.lines(for: ingredients).map(Cover.words) ?? .title(shortTitle)
        case .place:
            if let latitude = details.place?.latitude, let longitude = details.place?.longitude {
                cover = .map(latitude: latitude, longitude: longitude)
            } else {
                cover = .place
            }
        case .product:
            cover = details.product?.price.map { .price($0, store: details.product?.store) } ?? .title(shortTitle)
        case .trip:
            let stops = (details.trip?.stops ?? []).map(TripStop.name).filter { !$0.isEmpty }
            // The first, up to two on the way, and the last.
            cover = stops.count < 2 ? .title(shortTitle) : .route(stops.count <= 4 ? stops : Array(stops.prefix(3)) + [stops[stops.count - 1]])
        case .idea:
            cover = .title(shortTitle)
        }
    }

    /// "reel". Without a link, the placeholder title is what still says so.
    private static func kind(of item: ParsedItem) -> String {
        let isReel = item.sourceURL == nil && item.title.hasPrefix("Reel")
        return isReel ? "reel" : ExtractionPipeline.kind(of: item.sourceURL, on: item.platform).lowercased()
    }

    private static func isLinkOnly(_ item: ParsedItem) -> Bool {
        guard item.sourceURL != nil || item.platform != .text, TextTools.trimmed(item.rawText).isEmpty, hasPlaceholderTitle(item) else { return false }
        switch item.category {
        case .recipe: return item.details.recipe?.isEmpty != false
        case .place: return item.details.place?.searchQuery == nil && item.details.place?.latitude == nil
        case .product: return item.details.product?.price == nil
        case .trip: return item.details.trip?.stops.isEmpty != false
        case .idea: return true
        }
    }

    /// "Recipe from Instagram" or "example.com": made up because there was nothing to go on.
    static func hasPlaceholderTitle(_ item: ParsedItem) -> Bool {
        let host = item.sourceURL?.host?.replacingOccurrences(of: "www.", with: "")
        return item.title == host || placeholder.matches(item.title) && item.title.hasSuffix(" from \(item.platform.displayName)")
    }

    private static let placeholder = Pattern(#"^(?:recipe|place|shopping|trip|idea|reel|story|video|pin|post) from \S+$"#)
}

public enum TripStop {
    private static let day = Pattern(#"^day \d+:?\s*"#)

    /// "Day 2: Big Sur" is a stop at Big Sur.
    public static func name(_ stop: String) -> String { TextTools.trimmed(day.replacing(in: stop, with: "")) }
}

extension String {
    var capitalizingFirst: String { prefix(1).uppercased() + dropFirst() }
}
