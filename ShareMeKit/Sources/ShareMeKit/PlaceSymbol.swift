import Foundation

extension PlaceDetails {
    /// SF Symbol for its pin on a map: a cup for a café, a bed for a hotel, and a plain pin when the kind says nothing.
    public var symbolName: String {
        guard let kind else { return Self.plain }
        let words = Set(TextTools.normalizedForMatching(kind).folding(options: .diacriticInsensitive, locale: nil).split { !$0.isLetter }.map(String.init))
        return Self.symbols.first { !words.isDisjoint(with: $0.words) }?.symbol ?? Self.plain
    }

    private static let plain = "mappin"

    /// What it sells or offers comes before what the building is: a hotel bar is a bar.
    private static let symbols: [(words: Set<String>, symbol: String)] = [
        (["cafe", "coffee", "tea", "teahouse"], "cup.and.saucer.fill"),
        (["bakery", "dessert", "desserts", "patisserie", "gelato"], "birthday.cake.fill"),
        (["brewery", "pub", "taproom"], "mug.fill"),
        (["bar", "wine", "cocktail", "speakeasy"], "wineglass.fill"),
        (["restaurant", "pizza", "pizzeria", "ramen", "sushi", "tacos", "taqueria", "burgers", "brunch", "diner", "bistro", "food"], "fork.knife"),
        (["nail", "hair", "beauty", "salon", "barber", "barbershop", "spa"], "scissors"),
        (["bookshop", "bookstore", "library"], "book.fill"),
        (["boutique", "shop", "store", "clothing", "vintage", "mall", "market"], "bag.fill"),
        (["hotel", "hostel", "motel", "inn", "resort"], "bed.double.fill"),
        (["apartment", "house", "home", "loft", "studio", "condo"], "house.fill"),
        (["museum", "gallery", "landmark"], "building.columns.fill"),
        (["theater", "theatre", "cinema"], "theatermasks.fill"),
        (["beach"], "beach.umbrella.fill"),
        (["park", "garden", "gardens", "trail", "hike", "forest"], "tree.fill"),
        (["gym", "fitness"], "dumbbell.fill"),
    ]
}
