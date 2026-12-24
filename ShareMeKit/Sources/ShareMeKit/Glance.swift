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
    /// `name` says where it's from, because nothing says what it is.
    public let isUnnamed: Bool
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
        isUnnamed = SaveName.isMissing(in: item)
        ingredientCount = ingredients.count
        ingredientLine = names.count < 2 ? nil : names.prefix(8).joined(separator: ", ").capitalizingFirst
        time = item.category == .recipe ? details.recipe?.totalTime : nil
        let line = [details.place?.kind, details.place?.city].compactMap { $0.map(TextTools.trimmed) }.filter { !$0.isEmpty }.joined(separator: " · ")
        placeLine = item.category == .place && !line.isEmpty ? line : nil
        pin = (details.place ?? PlaceDetails()).symbolName
        servings = item.category == .recipe ? details.recipe?.servings : nil

        if isLinkOnly {
            name = SaveName.saysOnlyWho(item) ? shortTitle : item.platform == .web || item.platform == .text ? "Web link"
                : "\(item.platform.displayName) \(Self.kind(of: item))"
            paper = note.isEmpty ? .stone : .wheat
            cover = note.isEmpty ? .link : .note(note)
            return
        }
        name = shortTitle
        paper = Paper.match(category: item.category, title: item.title, ingredients: ingredients)
        switch item.category {
        case .recipe:
            cover = CoverWords.lines(of: names).map(Cover.words) ?? .title(shortTitle)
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

    /// Whether it's only a link as far as can be told without its details. For nearly all saves that settles it.
    public static func looksLinkOnly(_ item: ParsedItem) -> Bool {
        (item.sourceURL != nil || item.platform != .text) && TextTools.trimmed(item.rawText).isEmpty && (SaveName.isMadeUp(item) || SaveName.saysOnlyWho(item))
    }

    private static func isLinkOnly(_ item: ParsedItem) -> Bool {
        guard looksLinkOnly(item) else { return false }
        switch item.category {
        case .recipe: return item.details.recipe?.isEmpty != false
        case .place: return item.details.place?.searchQuery == nil && item.details.place?.latitude == nil
        case .product: return item.details.product?.price == nil
        case .trip: return item.details.trip?.stops.isEmpty != false
        case .idea: return true
        }
    }
}

public enum TripStop {
    private static let day = Pattern(#"^day \d+:?\s*"#)

    /// "Day 2: Big Sur" is a stop at Big Sur.
    public static func name(_ stop: String) -> String { TextTools.trimmed(day.replacing(in: stop, with: "")) }
}

extension String {
    var capitalizingFirst: String { prefix(1).uppercased() + dropFirst() }
}
