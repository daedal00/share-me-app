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

    public init(recipe: RecipeDetails? = nil, place: PlaceDetails? = nil,
                product: ProductDetails? = nil, trip: TripDetails? = nil) {
        self.recipe = recipe
        self.place = place
        self.product = product
        self.trip = trip
    }

    public static let empty = ItemDetails()

    public func encoded() -> Data? {
        var clean = self
        // One number JSON can't hold would lose everything else here.
        clean.place?.setCoordinate(latitude: place?.latitude, longitude: place?.longitude)
        return try? JSONEncoder().encode(clean)
    }

    public static func decode(_ data: Data?) -> ItemDetails {
        guard let data, var details = try? JSONDecoder().decode(ItemDetails.self, from: data) else { return .empty }
        if let place = details.place { details.place?.setCoordinate(latitude: place.latitude, longitude: place.longitude) } // stored by an older version
        return details
    }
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

    public init(category: ItemCategory, title: String, summary: String? = nil, imageURL: URL? = nil,
                author: String? = nil, platform: SourcePlatform, sourceURL: URL? = nil,
                rawText: String = "", details: ItemDetails = .empty) {
        self.category = category
        self.title = title
        self.summary = summary
        self.imageURL = imageURL
        self.author = author
        self.platform = platform
        self.sourceURL = sourceURL
        self.rawText = rawText
        self.details = details
    }
}
