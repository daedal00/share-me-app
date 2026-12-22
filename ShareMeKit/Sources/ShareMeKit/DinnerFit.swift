import Foundation

/// Whether a recipe can answer "What's for dinner?".
public enum DinnerFit: Equatable, Sendable {
    case good
    /// Too few ingredients were read to cook from.
    case incomplete
    /// Clearly a dessert or a drink.
    case treat

    public init(title: String, ingredientCount: @autoclosure () -> Int) {
        if Self.isTreat(title) {
            self = .treat
        } else {
            self = ingredientCount() < 2 ? .incomplete : .good
        }
    }

    /// Goes by the title alone, and only when it's clear: a dinner left out is worse than a dessert let in.
    static func isTreat(_ title: String) -> Bool {
        let words = normalized(title)
        return treats.contains { treat in
            guard let rest = remove(treat, from: words) else { return false }
            // "Shrimp cocktail" and "chicken margarita" are dinner. So are crab cakes and rice cakes.
            return !rest.contains { mains.contains($0) || (treat == ["cake"] && savoryCakes.contains($0)) }
        }
    }

    /// What's left without the phrase, or nil if it isn't there.
    private static func remove(_ phrase: [String], from words: [String]) -> [String]? {
        guard words.count >= phrase.count,
              let start = (0...(words.count - phrase.count)).first(where: { words[$0] == phrase[0] && words[$0..<($0 + phrase.count)].elementsEqual(phrase) }) else { return nil }
        return Array(words[..<start] + words[(start + phrase.count)...])
    }

    /// Lowercase words without accents or a plural "s".
    private static func normalized(_ text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil).split(whereSeparator: { !$0.isLetter }).map {
            $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : String($0)
        }
    }

    private static let treats: [[String]] = """
    cookie, brownie, blondie, cake, cupcake, cheesecake, shortcake, ice cream, gelato, sorbet, popsicle, tiramisu, panna cotta, creme brulee,
    macaron, macaroon, donut, doughnut, cannoli, churro, baklava, meringue, pavlova, fudge, gingerbread, shortbread, biscotti, dessert,
    cinnamon roll, banana bread, chocolate mousse, chocolate truffle, chocolate bark, apple pie, pumpkin pie, pecan pie, cherry pie,
    blueberry pie, key lime pie, sweet potato pie, cream pie, lemon tart, fruit tart, egg tart, apple crumble, apple crisp, peach cobbler,
    berry cobbler, bread pudding, rice pudding, banana pudding, chocolate pudding, chia pudding, toffee pudding,
    cocktail, mocktail, margarita, mojito, martini, negroni, daiquiri, sangria, spritz, mimosa, eggnog, smoothie, milkshake, lemonade, latte,
    frappuccino, iced coffee, whipped coffee, cold brew, iced tea, bubble tea, hot chocolate, hot cocoa
    """.split(separator: ",").map { normalized(String($0)) }

    private static let mains = Set(normalized("""
    chicken turkey duck beef steak brisket pork bacon ham sausage chorizo lamb meatball meatloaf burger fish salmon tuna cod tilapia crab
    shrimp prawn lobster scallop tofu tempeh pasta spaghetti lasagna noodle ramen pizza taco burrito enchilada quesadilla curry stew chili
    soup savory savoury
    """))

    private static let savoryCakes = Set(normalized("""
    rice corn potato bean chickpea lentil quinoa polenta zucchini courgette spinach mushroom cauliflower broccoli scallion radish turnip
    """))
}
