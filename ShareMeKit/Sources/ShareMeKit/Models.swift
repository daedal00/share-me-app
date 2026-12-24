import Foundation

/// The kinds of things people share to ShareMe.
public enum ItemCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case recipe
    case place
    case product
    case trip
    case idea

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .recipe: return "Recipe"
        case .place: return "Place"
        case .product: return "Shopping"
        case .trip: return "Trip"
        case .idea: return "Idea"
        }
    }

    public var pluralName: String {
        switch self {
        case .recipe: return "Recipes"
        case .place: return "Places"
        case .product: return "Shopping"
        case .trip: return "Trips"
        case .idea: return "Ideas"
        }
    }

    /// SF Symbol name.
    public var symbolName: String {
        switch self {
        case .recipe: return "fork.knife"
        case .place: return "mappin.and.ellipse"
        case .product: return "bag"
        case .trip: return "car"
        case .idea: return "lightbulb"
        }
    }
}

/// Where a shared item came from.
public enum SourcePlatform: String, Codable, CaseIterable, Sendable {
    case instagram
    case tiktok
    case youtube
    case pinterest
    case x
    case web
    case text

    public var displayName: String {
        switch self {
        case .instagram: return "Instagram"
        case .tiktok: return "TikTok"
        case .youtube: return "YouTube"
        case .pinterest: return "Pinterest"
        case .x: return "X"
        case .web: return "Web"
        case .text: return "Note"
        }
    }

    public static func detect(from url: URL?) -> SourcePlatform {
        guard let host = url?.host?.lowercased() else { return .text }
        func matches(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if matches("instagram.com") || matches("instagr.am") { return .instagram }
        if matches("tiktok.com") { return .tiktok }
        if matches("youtube.com") || matches("youtu.be") { return .youtube }
        if matches("pinterest.com") || matches("pin.it") { return .pinterest }
        if matches("twitter.com") || matches("x.com") { return .x }
        return .web
    }
}

public struct RecipeDetails: Codable, Hashable, Sendable {
    public var servings: String?
    public var totalTime: String?
    public var ingredients: [String]
    public var steps: [String]

    public init(servings: String? = nil, totalTime: String? = nil, ingredients: [String] = [], steps: [String] = []) {
        self.servings = servings
        self.totalTime = totalTime
        self.ingredients = ingredients
        self.steps = steps
    }

    public var isEmpty: Bool { ingredients.isEmpty && steps.isEmpty }
}

public struct PlaceDetails: Codable, Hashable, Sendable {
    public var name: String?
    public var address: String?
    public var city: String?
    public var kind: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(name: String? = nil, address: String? = nil, city: String? = nil, kind: String? = nil,
                latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name
        self.address = address
        self.city = city
        self.kind = kind
        self.latitude = latitude
        self.longitude = longitude
    }

    /// The best single-line query to look this place up in Maps.
    public var searchQuery: String? {
        let parts = [name, address ?? city].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

public struct ProductDetails: Codable, Hashable, Sendable {
    public var price: String?
    public var store: String?
    public var brand: String?

    public init(price: String? = nil, store: String? = nil, brand: String? = nil) {
        self.price = price
        self.store = store
        self.brand = brand
    }
}

public struct TripDetails: Codable, Hashable, Sendable {
    public var stops: [String]
    public var durationDays: Int?

    public init(stops: [String] = [], durationDays: Int? = nil) {
        self.stops = stops
        self.durationDays = durationDays
    }
}

/// Category-specific structured data. Only the payload matching the item's category is normally set.
public struct ItemDetails: Codable, Hashable, Sendable {
    public var recipe: RecipeDetails?
    public var place: PlaceDetails?
    public var product: ProductDetails?
    public var trip: TripDetails?
    // For any interest
    public var places: [PlaceDetails]
    /// Short ones, like "Shape: almond".
    public var facts: [String]
    /// Yarn, books, exercises.
    public var list: [String]
    public var steps: [String]

    public init(recipe: RecipeDetails? = nil, place: PlaceDetails? = nil,
                product: ProductDetails? = nil, trip: TripDetails? = nil,
                places: [PlaceDetails] = [], facts: [String] = [], list: [String] = [], steps: [String] = []) {
        self.recipe = recipe
        self.place = place
        self.product = product
        self.trip = trip
        self.places = places
        self.facts = facts
        self.list = list
        self.steps = steps
    }

    public static let empty = ItemDetails()

    private enum CodingKeys: String, CodingKey { case recipe, place, product, trip, places, facts, list, steps }

    /// Part by part, so one that another version wrote differently doesn't lose the others.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? container.decode(T.self, forKey: key) }
        self.init(recipe: value(.recipe), place: value(.place), product: value(.product), trip: value(.trip),
                  places: value(.places) ?? [], facts: value(.facts) ?? [], list: value(.list) ?? [], steps: value(.steps) ?? [])
    }

    /// Without the lists that are empty.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(recipe, forKey: .recipe)
        try container.encodeIfPresent(place, forKey: .place)
        try container.encodeIfPresent(product, forKey: .product)
        try container.encodeIfPresent(trip, forKey: .trip)
        if !places.isEmpty { try container.encode(places, forKey: .places) }
        for (key, lines) in [(CodingKeys.facts, facts), (.list, list), (.steps, steps)] where !lines.isEmpty { try container.encode(lines, forKey: key) }
    }

    /// One number JSON can't hold would lose everything else, and older versions stored some.
    private mutating func checkCoordinates() {
        if let place { self.place?.setCoordinate(latitude: place.latitude, longitude: place.longitude) }
        for (index, place) in places.enumerated() { places[index].setCoordinate(latitude: place.latitude, longitude: place.longitude) }
    }

    public func encoded() -> Data? {
        var clean = self
        clean.checkCoordinates()
        return try? JSONEncoder().encode(clean)
    }

    public static func decode(_ data: Data?) -> ItemDetails {
        guard let data, var details = try? JSONDecoder().decode(ItemDetails.self, from: data) else { return .empty }
        details.checkCoordinates()
        return details
    }
}

/// Where the words of a save come from, when that's known. Without it they count as the person's own: typed, pasted or
/// shared next to a link, also by an app that adds some itself.
public enum WordsOrigin: String, Codable, Sendable {
    /// Every one is on the page the link leads to.
    case page
    /// They were read in a picture of the person's, and so was the link.
    case picture
}

/// The result of running the extraction pipeline on a share.
public struct ParsedItem: Codable, Hashable, Sendable {
    public var category: ItemCategory
    public var title: String
    public var summary: String?
    public var imageURL: URL?
    public var author: String?
    public var platform: SourcePlatform
    public var sourceURL: URL?
    public var rawText: String
    public var details: ItemDetails
    public var origin: WordsOrigin?
    /// What it would be called going by the page alone.
    public var pageTitle: String?

    public init(category: ItemCategory, title: String, summary: String? = nil, imageURL: URL? = nil,
                author: String? = nil, platform: SourcePlatform, sourceURL: URL? = nil,
                rawText: String = "", details: ItemDetails = .empty, origin: WordsOrigin? = nil, pageTitle: String? = nil) {
        self.category = category
        self.title = title
        self.summary = summary
        self.imageURL = imageURL
        self.author = author
        self.platform = platform
        self.sourceURL = sourceURL
        self.rawText = rawText
        self.details = details
        self.origin = origin
        self.pageTitle = pageTitle
    }
}
