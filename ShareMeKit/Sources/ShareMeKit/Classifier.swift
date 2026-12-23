import Foundation

/// Decides what a share is about from its text, link and structure. Deterministic and fast enough
/// to run inside the share extension; Apple Intelligence can refine it later in the app.
public enum Classifier {
    public struct Scores: Equatable, Sendable {
        public var values: [ItemCategory: Double]
        public var best: ItemCategory {
            let ranked = values.filter { $0.key != .idea }.sorted {
                $0.value == $1.value ? order($0.key) < order($1.key) : $0.value > $1.value
            }
            guard let top = ranked.first, top.value >= Classifier.threshold else { return .idea }
            return top.key
        }

        private func order(_ category: ItemCategory) -> Int { ItemCategory.allCases.firstIndex(of: category) ?? 0 }
    }

    static let threshold = 2.5

    private struct Signal {
        let pattern: Pattern
        let weight: Double
        init(_ pattern: String, _ weight: Double) {
            self.pattern = Pattern(pattern)
            self.weight = weight
        }
    }

    private static let signals: [ItemCategory: [Signal]] = [
        .recipe: [
            Signal(#"\brecipes?\b"#, 2.5),
            Signal(#"\bingredients?\b"#, 3),
            Signal(#"\b(?:instructions|method|directions)\s*:"#, 2),
            Signal(#"\b\d+(?:[./]\d+)?\s*(?:cups?|tbsps?|tablespoons?|tsps?|teaspoons?|grams?|g|kg|ml|oz|ounces?|lbs?|pounds?|cloves?)\b"#, 1.5),
            Signal(#"(?<!\p{L})(?:ingredientes|ingr[eé]dients|zutaten|ingredienti|재료)(?![a-z])"#, 3),
            Signal(#"(?<!\p{L})(?:recetas?|recettes?|rezepte?|ricett[ae]|receitas?|레시피)(?![a-z])"#, 2.5),
            Signal(#"[½¼¾⅓⅔]\s*(?:cups?|tbsp|tsp)"#, 1.5),
            Signal(#"\b(?:preheat|bake|simmer|saut[eé]|whisk|marinate|air ?fryer|oven|stir in|knead)\b"#, 1.5),
            Signal(#"#(?:recipe|recipes|easyrecipe|easyrecipes|cooking|homecooking|baking|mealprep|dinnerideas|foodtok|whatieatinaday|healthyrecipes)\b"#, 2),
            Signal(#"\b(?:servings?|serves \d|prep time|cook time)\b"#, 2),
        ],
        .place: [
            Signal(#"📍"#, 2.5),
            Signal(#"\b(?:restaurant|caf[eé]|coffee shop|bistro|brunch spot|bakery|rooftop bar|speakeasy|wine bar|cocktail bar|izakaya|trattoria|eatery|diner|food truck)\b"#, 2),
            Signal(#"\b(?:osteria|taqueria|brasserie|pizzeria|gelateria|ristorante|restaurante|boulangerie|b[aä]ckerei|steakhouse)\b|맛집|카페|식당"#, 1.5),
            // Several places at once: "my top 4 pizza spots in Brooklyn".
            Signal(#"\b(?:cheap eats|(?:where|places|what) to eat|(?:pizza|taco|coffee|ramen|sushi|burger|brunch|breakfast|lunch|dinner|dessert|food|matcha|date night) (?:spots?|places|joints?|shops)|(?:restaurants|caf[eé]s|bakeries|bars|(?:favou?rite|best) (?:spots|places)) (?:in|near|around))\b"#, 3.5),
            Signal(#"\b(?:must[- ]try|hidden gem|best (?:pizza|tacos|burger|ramen|sushi|coffee|brunch|bagels?|croissants?) in|reservations?|walk[- ]ins?|the menu|their menu|open (?:daily|until))\b"#, 2),
            Signal(#"\b\d{1,5}\s+(?:[A-Z][a-z]+\s){1,3}(?:St|Street|Ave|Avenue|Rd|Road|Blvd|Boulevard|Dr|Drive|Ln|Lane|Way|Pl|Place)\b\.?"#, 3),
            Signal(#"#(?:foodie|nycfood|lafood|eater|brunch|coffeeshop|restaurant|foodspot|hiddengem|wheretoeat)\w*"#, 1.5),
        ],
        .product: [
            Signal(#"[$€£¥₩₹]\s?\d|\d\s?(?:€|£|원|円)"#, 2),
            Signal(#"\bunder \$\d"#, 1),
            Signal(#"\b(?:lien (?:en|dans la) bio|enlace en (?:la |mi )?bio|link (?:in der|na) bio|soldes|rebajas|im angebot|in offerta|promoção)\b|세일|할인|추천템|공동구매"#, 2.5),
            Signal(#"\b(?:link in (?:my )?bio|shop (?:it|now|the look)|add to cart|on sale|discount code|promo code|use code|amazon finds?|haul|must[- ]haves?|affiliate|ltk|restock)\b"#, 2.5),
            Signal(#"\b(?:buy|bought|purchase|price|deal|gift ideas?|gift guide|worth it|dupe)\b"#, 1),
            Signal(#"#(?:amazonfinds|founditonamazon|tiktokmademebuyit|amazonmusthaves|giftideas|haul|ootd|skincare)\w*"#, 2),
        ],
        .trip: [
            Signal(#"\b(?:road ?trip|itinerary|day trip|weekend getaway|travel guide|bucket list)\b"#, 3),
            Signal(#"\b(?:days?|d[ií]as?|jours?|tage?|giorn[oi])\s?\d{1,3}\s?(?:[-–&]\s?\d{1,3}\s?)?[:\-–]"#, 2),
            Signal(#"\b(?:national park|hike|trail ?head|scenic route|drive|miles|km|stops?|route|campground|airbnb|hotel|flight)\b"#, 1),
            Signal(#"\b(?:hik(?:e|es|ing)|trails?|trail ?heads?|waterfalls?|summit|elevation|lookout|round trip)\b"#, 1.5),
            Signal(#"\b\d{1,2} (?:nights|(?:days|weeks) (?:in|by|through|around|across))\b"#, 1),
            Signal(#"\b(?:viaje|voyage|reiseroute|roadtrip|itinerario|itin[eé]raire|viaggio|viagem|roteiro)\b|여행"#, 2.5),
            Signal(#"(?:→|->|➡️)"#, 1),
            Signal(#"#(?:travel|roadtrip|traveltok|wanderlust|itinerary|vanlife|nationalpark|travelguide)\w*"#, 2),
        ],
    ]

    private static let hostHints: [(suffix: String, category: ItemCategory, weight: Double)] = [
        ("maps.apple.com", .place, 6), ("maps.google.com", .place, 6), ("goo.gl", .place, 1),
        ("maps.app.goo.gl", .place, 6), ("yelp.com", .place, 6), ("opentable.com", .place, 6),
        ("resy.com", .place, 6), ("tripadvisor.com", .place, 3), ("beliapp.com", .place, 6),
        ("amazon.com", .product, 6), ("amzn.to", .product, 6), ("a.co", .product, 6), ("etsy.com", .product, 6),
        ("target.com", .product, 5), ("walmart.com", .product, 5), ("bestbuy.com", .product, 5),
        ("shopltk.com", .product, 6), ("liketk.it", .product, 6), ("ebay.com", .product, 5),
        ("allrecipes.com", .recipe, 6), ("cooking.nytimes.com", .recipe, 6), ("seriouseats.com", .recipe, 5),
        ("bonappetit.com", .recipe, 4), ("food52.com", .recipe, 4), ("budgetbytes.com", .recipe, 6),
        ("airbnb.com", .trip, 3), ("booking.com", .trip, 3), ("roadtrippers.com", .trip, 6), ("alltrails.com", .trip, 4),
    ]

    public static func scores(text: String, url: URL?, structured: StructuredData? = nil, isForSale: Bool = false) -> Scores {
        var values: [ItemCategory: Double] = [:]
        let haystack = TextTools.calmed(text)
        for (category, list) in signals {
            var score = 0.0
            for signal in list {
                // Repeated evidence counts, with diminishing returns.
                let hits = signal.pattern.count(in: haystack)
                if hits > 0 { score += signal.weight * min(Double(hits), 3).squareRoot() }
            }
            values[category] = score
        }

        if let host = url?.host?.lowercased() {
            for hint in hostHints where host == hint.suffix || host.hasSuffix("." + hint.suffix) {
                values[hint.category, default: 0] += hint.weight
            }
            if url?.path.lowercased().contains("/recipe") == true { values[.recipe, default: 0] += 3 }
        }

        // "We finally tried Osteria Vento in Portland."
        if PlaceParser.visit.matches(haystack) { values[.place, default: 0] += 2 }
        // Several pins on a getaway are its stops.
        if values[.trip, default: 0] >= 3, PlaceParser.isList(haystack) { values[.trip, default: 0] += 3 }

        // Structure is stronger evidence than vocabulary.
        let ingredientLike = RecipeParser.ingredientEvidence(in: text)
        if ingredientLike >= 3 { values[.recipe, default: 0] += 2 + Double(min(ingredientLike, 8)) * 0.5 }

        if let structured {
            if structured.recipe != nil { values[.recipe, default: 0] += 10 }
            if structured.place != nil { values[.place, default: 0] += 8 }
            if structured.productPrice != nil || structured.productName != nil { values[.product, default: 0] += 8 }
        }
        // Less than a recipe or place the page describes, which may have a price as well.
        if isForSale, structured?.productPrice == nil, structured?.productName == nil { values[.product, default: 0] += 7 }
        values[.idea] = 0
        return Scores(values: values)
    }

    public static func classify(text: String, url: URL?, structured: StructuredData? = nil, isForSale: Bool = false) -> ItemCategory {
        scores(text: text, url: url, structured: structured, isForSale: isForSale).best
    }
}
