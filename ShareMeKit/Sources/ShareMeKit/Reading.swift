import Foundation

/// One attempt at reading a share.
public struct Reading: Sendable {
    public var item: ParsedItem
    /// What the page said, kept so the item can be sorted again without another request.
    public var metadata: LinkMetadata?
    /// False when the link couldn't be read, so the item was made from the shared text alone.
    public var reachedLink: Bool
    /// The site answered, but wouldn't show the post.
    public var isRefused: Bool
    /// Trying the link again later wouldn't help.
    public var isFinal: Bool { reachedLink || isRefused }

    public init(item: ParsedItem, metadata: LinkMetadata? = nil, reachedLink: Bool = true, isRefused: Bool = false) {
        self.item = item
        self.metadata = metadata
        self.reachedLink = reachedLink
        self.isRefused = isRefused
    }
}

/// When to try a link again after it couldn't be read.
public enum ReadRetry {
    /// Waits after each failure while online. After the last one, only the person can ask again.
    static let waits: [TimeInterval] = [60, 15 * 60, 3 * 3600, 86_400, 4 * 86_400]
    /// How many to read at once, so coming back online after a flight doesn't start dozens of requests.
    public static let batch = 6

    /// `failures` counts only attempts made while online. Being offline says nothing about the link.
    public static func isDue(failures: Int, lastTried: Date?, now: Date) -> Bool {
        guard failures > 0, let lastTried else { return true }
        guard !hasGivenUp(failures: failures) else { return false }
        let passed = now.timeIntervalSince(lastTried)
        return passed >= waits[failures - 1] || passed < 0 // the clock was set back
    }

    public static func hasGivenUp(failures: Int) -> Bool { failures > waits.count }
}

extension ParsedItem {
    /// This item after its post was read again. A page that's out of reach, was taken down or now wants a login
    /// must not replace good details with nothing.
    public func updated(with new: ParsedItem, reachedLink: Bool) -> ParsedItem {
        let isWorse = new.details.isWorse(than: details, for: new.category)
        // Without the page there can still be more than before, when the person added the caption themselves.
        let keepsOld = isWorse || (!reachedLink && !new.details.hasMore(than: details, for: new.category))
        var result = new
        result.details = details.updated(with: new.details, for: new.category, keepsOld: keepsOld)
        if keepsOld {
            (result.title, result.summary, result.rawText) = (title, summary, rawText)
            result.author = author ?? new.author
            result.imageURL = imageURL ?? new.imageURL
        } else {
            result.author = new.author ?? author
            result.imageURL = new.imageURL ?? imageURL
        }
        // Some of the old words or details may still be there, so what was the person's own stays that.
        if origin != .page { result.origin = origin }
        result.pageTitle = keepsOld ? pageTitle ?? new.pageTitle : new.pageTitle ?? pageTitle
        // A caption sent from Instagram has no link, so reading it again can't tell where it came from.
        if new.platform == .text { result.platform = platform }
        return result
    }
}

extension ItemDetails {
    public var hasContent: Bool {
        recipe?.isEmpty == false || place?.name != nil || product?.price != nil || trip?.stops.isEmpty == false
    }

    func hasMore(than old: ItemDetails, for category: ItemCategory) -> Bool {
        func grew(_ counts: [(new: Int?, old: Int?)]) -> Bool {
            counts.allSatisfy { ($0.new ?? 0) >= ($0.old ?? 0) } && counts.contains { ($0.new ?? 0) > ($0.old ?? 0) } && counts.contains { ($0.old ?? 0) > 0 }
        }
        switch category {
        case .recipe: return grew([(recipe?.ingredients.count, old.recipe?.ingredients.count), (recipe?.steps.count, old.recipe?.steps.count)])
        case .trip: return grew([(trip?.stops.count, old.trip?.stops.count)])
        case .place, .product, .idea: return false
        }
    }

    /// Whether most of what makes this kind of item useful would be lost. Losing a line or two is normal
    /// when a post is corrected, or read better than before.
    func isWorse(than old: ItemDetails, for category: ItemCategory) -> Bool {
        func lostMost(_ new: Int?, of old: Int?) -> Bool { (new ?? 0) * 2 < (old ?? 0) }
        switch category {
        case .recipe:
            return lostMost(recipe?.ingredients.count, of: old.recipe?.ingredients.count)
                || lostMost(recipe?.steps.count, of: old.recipe?.steps.count)
        case .place: return place?.name == nil && old.place?.name != nil
        case .product: return product?.price == nil && old.product?.price != nil
        case .trip: return lostMost(trip?.stops.count, of: old.trip?.stops.count)
        case .idea: return false
        }
    }

    /// Details for other categories stay, for when the item is moved back.
    func updated(with new: ItemDetails, for category: ItemCategory, keepsOld: Bool) -> ItemDetails {
        var result = ItemDetails(recipe: new.recipe ?? recipe, place: new.place ?? place,
                                 product: new.product ?? product, trip: new.trip ?? trip)
        func pick<T>(_ new: [T], _ old: [T]) -> [T] { new.isEmpty || (keepsOld && !old.isEmpty) ? old : new }
        result.places = pick(new.places, places)
        result.facts = pick(new.facts, facts)
        result.list = pick(new.list, list)
        result.steps = pick(new.steps, steps)
        if keepsOld {
            if let recipe, !recipe.isEmpty { result.recipe = recipe }
            if let place, place.name != nil { result.place = place }
            if let product, product.price != nil { result.product = product }
            if let trip, !trip.stops.isEmpty { result.trip = trip }
        } else if category == .place, let place, var found = result.place, found.name == place.name {
            // The pin took a search to find.
            if found.address == nil || found.address == place.address, found.latitude == nil {
                (found.latitude, found.longitude) = (place.latitude, place.longitude)
            }
            found.address = found.address ?? place.address
            found.city = found.city ?? place.city
            result.place = found
        }
        return result
    }
}
