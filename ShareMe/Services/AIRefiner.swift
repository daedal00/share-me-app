#if canImport(FoundationModels)
import Foundation
import FoundationModels
import ShareMeKit

/// Structured output for Apple's on-device model (iOS 26+, Apple Intelligence devices).
@available(iOS 26.0, *)
@Generable
struct AIExtraction {
    @Guide(description: "Exactly one of: recipe, place, product, trip, idea")
    var category: String

    @Guide(description: "A short, clean title of at most 60 characters, without emoji or hashtags")
    var title: String

    @Guide(description: "Recipe ingredients with quantities, one per item. Empty unless category is recipe.")
    var ingredients: [String]

    @Guide(description: "Recipe steps in order, one sentence each. Empty unless category is recipe.")
    var steps: [String]

    @Guide(description: "Name of the restaurant, cafe, bar or venue. Empty unless category is place.")
    var placeName: String

    @Guide(description: "Street address or neighborhood and city if mentioned. Otherwise empty.")
    var address: String

    @Guide(description: "Price with currency symbol, like $39.99. Empty unless category is product.")
    var price: String

    @Guide(description: "Ordered stops or destinations of the trip. Empty unless category is trip.")
    var stops: [String]
}

@available(iOS 26.0, *)
enum AIRefiner {
    static func refine(_ item: ParsedItem, lockedCategory: ItemCategory?) async -> ParsedItem {
        guard case .available = SystemLanguageModel.default.availability else { return item }

        let instructions = """
        You organize things people saved from social media into a personal library.
        Read the post caption and extract structured details. Only use facts present in the caption.
        Categories: recipe (food to cook), place (restaurant, cafe, bar, venue or attraction to visit),
        product (something to buy), trip (travel itinerary or road trip), idea (anything else).
        """
        var prompt = "Caption:\n\(item.rawText.prefix(3000))"
        if let lockedCategory { prompt += "\n\nThe category is \(lockedCategory.rawValue)." }

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, generating: AIExtraction.self)
            return merge(response.content, into: item, lockedCategory: lockedCategory)
        } catch {
            return item
        }
    }

    static func merge(_ ai: AIExtraction, into item: ParsedItem, lockedCategory: ItemCategory?) -> ParsedItem {
        var result = item
        let category = lockedCategory ?? ItemCategory(rawValue: ai.category.lowercased()) ?? item.category
        result.category = category
        let title = ai.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, title.count <= 80 { result.title = title }

        switch category {
        case .recipe:
            var recipe = result.details.recipe ?? RecipeDetails()
            if recipe.ingredients.count < ai.ingredients.count { recipe.ingredients = ai.ingredients }
            if recipe.steps.count < ai.steps.count { recipe.steps = ai.steps }
            result.details.recipe = recipe
        case .place:
            var place = result.details.place ?? PlaceDetails()
            if place.name == nil, !ai.placeName.isEmpty { place.name = ai.placeName }
            if place.address == nil, !ai.address.isEmpty { place.address = ai.address }
            result.details.place = place
            if let name = place.name { result.title = name }
        case .product:
            var product = result.details.product ?? ProductDetails()
            if product.price == nil, !ai.price.isEmpty { product.price = ai.price }
            result.details.product = product
        case .trip:
            var trip = result.details.trip ?? TripDetails()
            if trip.stops.count < ai.stops.count { trip.stops = ai.stops }
            result.details.trip = trip
        case .idea:
            break
        }
        return result
    }
}
#endif
