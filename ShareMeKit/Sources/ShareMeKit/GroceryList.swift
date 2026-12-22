import Foundation

public enum Aisle: String, CaseIterable, Sendable, Identifiable {
    case produce = "Produce"
    case protein = "Meat & Fish"
    case dairy = "Dairy & Eggs"
    case bakery = "Bakery"
    case pantry = "Pantry"
    case spices = "Spices & Oils"
    case frozen = "Frozen"
    case other = "Other"

    public var id: String { rawValue }

    // Checked in order: specific phrases ("chicken broth", "garlic powder") before the plain words in them.
    private static let words: [(aisle: Aisle, pattern: String)] = [
        (.frozen, #"frozen|ice cream"#),
        (.pantry, #"broth|stock|bouillon|tomato (?:paste|sauce)|canned|coconut milk|peanut butter|almond butter|bread ?crumbs|panko|chocolate|cocoa|baking (?:soda|powder)|soy sauce|fish sauce|hot sauce|sriracha|vinegar|mustard|ketchup|mayo(?:nnaise)?|honey|syrup|jam"#),
        (.spices, #"powder|(?:chil[il]i?|red pepper|pepper) flakes|black pepper|white pepper|ground (?:cumin|cinnamon|ginger|coriander|cloves|nutmeg|turmeric)|salt|cumin|paprika|cinnamon|oregano|turmeric|nutmeg|cayenne|seasoning|vanilla|dried \w+|bay lea(?:f|ves)|oil|spray"#),
        (.protein, #"chicken|beef|steak|pork|bacon|sausage|ham|turkey|lamb|prosciutto|pancetta|salmon|tuna|cod|fish|shrimp|prawns?|scallops?|crab|tofu|tempeh"#),
        (.dairy, #"milk|butter|cream|cheese|parmesan|parm|mozzarella|cheddar|feta|ricotta|gouda|halloumi|yogh?urt|eggs?|yolks?|ghee|half[- ]and[- ]half"#),
        (.bakery, #"bread|buns?|bagels?|tortillas?|pita|naan|baguette|brioche|sourdough|croissants?|rolls?"#),
        (.produce, #"onions?|shallots?|scallions?|garlic|ginger|lemons?|limes?|oranges?|apples?|bananas?|berries|strawberries|blueberries|raspberries|avocados?|tomato(?:es)?|potato(?:es)?|carrots?|celery|cucumbers?|zucchini|squash|pumpkin|eggplant|peppers?|jalape[nñ]os?|chil[il]i?(?:es|s)?|spinach|kale|lettuce|arugula|cabbage|broccoli|cauliflower|asparagus|mushrooms?|corn|peas|green beans|basil|cilantro|parsley|mint|dill|thyme|rosemary|sage|chives|leeks?|mangoe?s?|pineapple|peach(?:es)?|grapes|herbs?|sprouts"#),
        (.pantry, #"flour|sugar|rice|pasta|spaghetti|penne|orzo|noodles?|oats?|quinoa|couscous|lentils?|beans?|chickpeas?|nuts?|almonds?|walnuts?|pecans?|cashews?|peanuts?|seeds?|tahini|yeast|cornstarch|gelatin|raisins|dates|water|wine|salsa|pesto|olives|capers|tuna|crackers|tortilla chips"#),
    ]
    private static let keywords: [(aisle: Aisle, pattern: Pattern)] = words.map { entry in
        (entry.aisle, Pattern("\\b(?:" + entry.pattern + ")\\b"))
    }

    public static func guess(for ingredient: String) -> Aisle {
        keywords.first { $0.pattern.matches(ingredient) }?.aisle ?? .other
    }
}

/// Adds up ingredients from several recipes: "2 cloves garlic" and "3 garlic cloves, minced" become one line.
public enum GroceryList {
    public struct Entry: Hashable, Sendable {
        public let id: UUID
        public let text: String
        public init(id: UUID, text: String) {
            self.id = id
            self.text = text
        }
    }

    public struct Row: Identifiable, Hashable, Sendable {
        /// Stable while entries come and go, so rows don't jump.
        public let id: String
        public let title: String
        /// "3 cups", or "1 cup + 2 tbsp" when units differ. Nil when no amount was given.
        public let amount: String?
        public let aisle: Aisle
        public let entryIDs: [UUID]
    }

    private static let preparation = Pattern(#"\b(?:freshly|finely|roughly|coarsely|thinly|lightly|fresh|large|medium|small|chopped|minced|diced|sliced|grated|shredded|crushed|peeled|melted|softened|toasted|cooked|uncooked|packed|heaping|ripe|boneless|skinless|unsalted|salted|extra[- ]virgin|of|optional|cloves?)\b"#)
    private static let aside = Pattern(#"\([^)]{0,200}\)|,.*$|\b(?:for (?:serving|garnish|topping)|to taste|plus more|or more|divided)\b.*$"#)
    /// "a handful of basil": an amount in words, which can't be added up but shouldn't end up in the name.
    private static let loose = Pattern(#"^((?:an?|some)\s+(?:(?:small|large|good|big)\s+)?(?:handful|pinch|dash|splash|drizzle|bunch|knob|sprig|squeeze))\s+of\s+(.+)$"#)
    private static let spaces = Pattern(#"\s+"#)

    /// The bare thing to buy: "3 garlic cloves, minced" → "garlic".
    static func displayName(_ name: String) -> String {
        let core = TextTools.trimmed(aside.replacing(in: name, with: ""))
        let bare = TextTools.trimmed(spaces.replacing(in: preparation.replacing(in: core, with: " "), with: " "))
        // "Cloves" on its own is the spice.
        return bare.isEmpty ? (core.isEmpty ? name : core) : bare
    }

    static func matchKey(_ name: String) -> String {
        TextTools.normalizedForMatching(name).split(separator: " ").map { word -> String in
            let word = String(word)
            if word.count > 4, word.hasSuffix("oes") { return String(word.dropLast(2)) }
            if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
            if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") { return String(word.dropLast()) }
            return word
        }.joined(separator: " ")
    }

    public static func rows(from entries: [Entry]) -> [Row] {
        struct Group {
            var title: String
            var amounts: [(key: String, unit: String?, total: Double)] = []
            var loose: [String] = []
            var ids: [UUID] = []
        }
        var groups: [String: Group] = [:]
        var order: [String] = []
        for entry in entries {
            let inWords = loose.firstMatch(in: TextTools.trimmed(entry.text))
            let line = IngredientLine(inWords?[2] ?? entry.text)
            let purchase = line.purchase
            let name = displayName(purchase?.name ?? "")
            guard let purchase, !IngredientLine.hasAmount(name), !entry.text.hasSuffix(IngredientLine.writtenNote) else {
                // Adding this to another line could give a wrong amount, so it gets a row of its own.
                let key = entry.id.uuidString
                if groups[key] == nil { order.append(key) }
                groups[key] = Group(title: TextTools.trimmed(entry.text), ids: [entry.id])
                continue
            }
            let key = matchKey(name)
            if groups[key] == nil {
                order.append(key)
                groups[key] = Group(title: name.prefix(1).uppercased() + name.dropFirst())
            }
            groups[key]!.ids.append(entry.id)
            if let words = inWords?[1]?.lowercased(), !groups[key]!.loose.contains(words) { groups[key]!.loose.append(words) }
            for (total, written) in purchase.amounts {
                // "3 garlic cloves" and "2 cloves garlic" both count cloves.
                let unit = written ?? (purchase.name.lowercased().contains("clove") && key != "clove" ? "cloves" : nil)
                let unitKey = unit.map(IngredientLine.key) ?? ""
                if let index = groups[key]!.amounts.firstIndex(where: { $0.key == unitKey }) {
                    groups[key]!.amounts[index].total += total
                } else {
                    groups[key]!.amounts.append((unitKey, unit, total))
                }
            }
        }
        return order.map { key in
            let group = groups[key]!
            let amounts = combineVolumes(group.amounts).map { amount in
                [IngredientLine.format(amount.total, unit: amount.unit), amount.unit.map { IngredientLine.inflect($0, for: amount.total) }]
                    .compactMap { $0 }.joined(separator: " ")
            } + group.loose
            return Row(id: key, title: group.title, amount: amounts.isEmpty ? nil : amounts.joined(separator: " + "),
                       aisle: Aisle.guess(for: group.title), entryIDs: group.ids)
        }
    }

    /// "4 tbsp + 1 cup" → "1¼ cups", but only when the sum is a measure people have: "1 cup + 3 tbsp" stays as it is.
    private static func combineVolumes(_ amounts: [(key: String, unit: String?, total: Double)]) -> [(key: String, unit: String?, total: Double)] {
        let perCup: [String: Double] = ["cup": 1, "tbsp": 16, "tsp": 48]
        let volumes = amounts.filter { perCup[$0.key] != nil }
        guard volumes.count > 1 else { return amounts }
        let cups = volumes.reduce(0) { $0 + $1.total / perCup[$1.key]! }
        let isMeasurable = [3.0, 4.0].contains { abs((cups * $0).rounded() - cups * $0) < 0.01 }
        guard cups >= 0.24, isMeasurable else { return amounts }
        return [("cup", "cup", cups)] + amounts.filter { perCup[$0.key] == nil }
    }
}
