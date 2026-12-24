import Foundation

/// Ingredient names set large on a cover: "1 lemon, zested and juiced" becomes "Lemon".
/// A cover makes a messy name look worse than a missing one, so anything doubtful is left out.
public enum CoverWords {
    public static let linesOnCover = 5

    /// The lines for a cover, or nil when too few names are clean and the title says more.
    public static func lines(for ingredients: [String]) -> [String]? {
        lines(of: names(for: ingredients))
    }

    static func lines(of names: [String]) -> [String]? {
        let names = names.prefix(linesOnCover).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return names.count < 2 ? nil : names
    }

    /// Every clean name in order, without the salt, water and oil that say nothing about the dish.
    public static func names(for ingredients: [String]) -> [String] {
        var seen = Set<String>()
        let all = ingredients.prefix(60).compactMap(name).filter { seen.insert(GroceryList.matchKey($0)).inserted }
        let telling = all.filter { !staple.matches($0) }
        return telling.count < 3 ? all : telling
    }

    private static let units = "cups?|c|tablespoons?|tbsps?|tbs|teaspoons?|tsps?|grams?|gr|g|kilograms?|kg|milliliters?|millilitres?|ml|cl|dl|liters?|litres?|l|ounces?|oz|fl|pounds?|lbs?|inch(?:es)?|cm|cloves?|cans?|tins?|jars?|sticks?|slices?|pinch(?:es)?|dash(?:es)?|splash(?:es)?|drizzles?|squeezes?|knobs?|glugs?|handfuls?|bunch(?:es)?|sprigs?|stalks?|heads?|pieces?|packets?|packages?|pkgs?|bags?|box(?:es)?|scoops?|sheets?"
    private static let number = #"[\d½¼¾⅓⅔⅛⅜⅝⅞]+(?:[.,/][\d]+)*"#
    /// "2-3", "400g / 14 oz", "1 (14 oz) can of", "a small handful of", "juice of half a", over and over from the left.
    private static let amount = Pattern(#"^(?:\([^)]*\)|\#(number)|[-–—/×+~.]|(?:\#(units)|to|x|of|a|an|the|some|about|approx|half|one|two|three|four|five|six|few|good|big|small|large|heaping|heaped|scant|generous|level|juice|zest)(?![\p{L}'’-]))\s*\.?\s*"#)
    /// Where the name ends and the instructions begin.
    private static let rest = Pattern(#"\s*(?:[,;:(\[*]|\s[-–—]\s|/|\b(?:or|for|to taste|to serve|to garnish|plus|if|as needed|at room|from|cut|with|without|such as|like|about|divided|optional)\b).*$"#)
    private static let preparation = Pattern(#"(?<![\p{L}-])(?:freshly (?:ground|grated|squeezed|cracked)|(?:finely|roughly|coarsely|thinly|lightly|freshly|very)|fresh|large|medium|small|big|whole|chopped|minced|diced|sliced|grated|shredded|crushed|peeled|melted|softened|toasted|cooked|uncooked|packed|ripe|raw|organic|boneless|bone-in|skinless|skin-on|skinned|unsalted|salted|low[- ]sodium|reduced[- ]fat|full[- ]fat|extra[- ]virgin|all[- ]purpose|plain|good[- ]quality|store[- ]bought|homemade|cloves?|cubed|halved|quartered|beaten|drained|rinsed|trimmed|torn|room[- ]temperature|cold|warm|hot(?= water)|leftover)(?![\p{L}-])"#)
    private static let spaces = Pattern(#"\s+"#)
    private static let staple = Pattern(#"^(?:(?:kosher|sea|table|flaky|fine)\s+)?(?:salt|water|(?:[\p{L}-]+\s+)?oil|(?:salt )?(?:and|&) pepper|salt (?:and|&) (?:black )?pepper|seasoning|cooking spray|baking (?:soda|powder))$"#)
    private static let onlyUnit = Pattern("^(?:\(units))$")
    private static let shape = Pattern(#"^\p{L}[\p{L}'’&-]*(?: [\p{L}'’&-]+){0,2}$"#)
    /// Words that only turn up when a line isn't a plain ingredient.
    private static let sentence = Pattern(#"(?<!-)\b(?:and|the|your|my|you|i|we|it|is|are|this|that|see|recipe|below|above|add|mix|stir|cook|bake|serve|make|use|extra|more|favou?rite|choice|topping|toppings|sauce ingredients|ingredients?|note|notes|link|bio|follow)\b"#)

    /// The bare thing, as written: "a handful of basil" gives "basil". Nil when that isn't clearly a name.
    static func name(_ line: String) -> String? {
        // A wall of text isn't an ingredient, and could take seconds to look through.
        guard line.utf16.count <= 300 else { return nil }
        var text = TextTools.trimmed(TextTools.removingEmoji(TextTools.removingHashtags(TextTools.stripBullet(line))))
        // "For the sauce:" is a heading.
        guard !text.isEmpty, !text.hasSuffix(":"), !text.contains("://") else { return nil }
        while true {
            let next = amount.replacing(in: text, with: "")
            if next == text || next.isEmpty { break }
            text = next
        }
        text = rest.replacing(in: text, with: "")
        text = TextTools.trimmed(spaces.replacing(in: preparation.replacing(in: text, with: " "), with: " "))
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-–—!?’'&"))
        if text == text.uppercased() { text = text.lowercased() }
        let isPair = staple.matches(text)
        guard (2...22).contains(text.count), shape.matches(text), isPair || !sentence.matches(text), !onlyUnit.matches(text) else { return nil }
        return text
    }
}
