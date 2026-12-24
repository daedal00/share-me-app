import Foundation

/// An ingredient split into amount, unit and name, so it can be scaled and added up.
/// Lines without a leading number ("a handful of basil") keep their text and are never scaled.
/// So do lines that could mean two amounts: a wrong amount is worse than none.
public struct IngredientLine: Hashable, Sendable {
    public let original: String
    public let amount: Double?
    /// The top of a range such as "2-3 cloves".
    public let upperAmount: Double?
    public let unit: String?
    public let name: String

    // Digits and spaces are counted, not open-ended, so a wall of them can't make matching slow or a number too big.
    private static let symbols = "½¼¾⅓⅔⅛⅜⅝⅞"
    private static let number = #"(?:\d{1,3}(?:\s{1,3}(?:and|&)\s{1,3}|\s{1,3}|[-–])\d{1,2}\s?/\s?\d{1,2}|\d{1,2}\s?/\s?\d{1,2}|\d{1,3}(?:\s{1,3}(?:and|&)\s{1,3}|\s{0,3}|[-–])[\#(symbols)]|[\#(symbols)]|\d{1,3}(?:,\d{3}){1,2}(?:\.\d{1,3})?|\d{1,6}(?:[.,]\d{1,6})?)(?![\d/])"#
    private static let range = #"(\#(number))(?:\s{0,3}(?:-|–|—|to)\s{0,3}(\#(number)))?"#
    private static let measures = #"cups?|c\.? ?à ?(?:soupe|café|[sc])|c(?=\.?\s)|tablespoons?|tbsps?|(?-i:T)(?=\.?\s)|EL|teaspoons?|tsps?|(?-i:t)(?=\.?\s)|TL|kilograms?|kg|grams?|g|mg|milliliters?|millilitres?|ml|cl|dl|liters?|litres?|l|fluid ounces?|fl\.? ?oz|ounces?|oz|pounds?|lbs?|quarts?|qts?|pints?|pts?|gallons?"#
    private static let containers = "cans?|tins?|jars?|bottles?|packets?|packages?|pkgs?|packs?|bags?|box(?:es)?|cartons?|containers?|tubs?|tubes?|pouch(?:es)?|blocks?|bars?|logs?"
    private static let counts = "cloves?|sticks?|slices?|pinch(?:es)?|dash(?:es)?|handfuls?|bunch(?:es)?|sprigs?|pieces?|scoops?|heads?|stalks?|shots?"

    private static let pattern = Pattern(#"^\#(range)(?:\s{0,3}(\#(measures)|\#(containers)|\#(counts))(?![\p{L}-])\.?)?\s*(.*)$"#)
    private static let isMeasure = Pattern("^(?:\(measures.replacingOccurrences(of: #"(?=\.?\s)"#, with: "")))$")
    private static let isContainer = Pattern("^(?:\(containers))$")
    private static let measured = #"\#(range)[\s-]{0,3}(\#(measures)|\#(counts))(?![\p{L}-])\.?"#
    private static let isPerItem = #"\s{0,3}(?:each|apiece|per)\b"#
    /// Another amount later in the line: "(7 oz)", "plus 2 tbsp".
    private static let furtherAmount = Pattern(#"(?<![\p{L}\d.,\#(symbols)-]|\d/)\#(measured)(?!\#(isPerItem))"#)
    private static let sizeOfEach = Pattern(#"(?<![\p{L}\d.,\#(symbols)-]|\d/)\#(measured)\#(isPerItem)"#)
    /// "(14 oz) can", "14-oz can", "x 400g tins": how big each one is.
    private static let sizeInBrackets = Pattern(#"^\(([^()]{1,40})\)\s*(.*)$"#)
    private static let bareSize = Pattern(#"^([x×]\s?)?(\#(measured)(?:\s?/\s?\#(measured))?)\s*(.*)$"#)
    private static let startsWithContainer = Pattern(#"^(\#(containers))\b\s*(?:of\s+)?(.*)$"#)
    /// "1 and a half cups", "1 or 2 chiles": the first number isn't the whole amount.
    private static let goesOn = Pattern(#"^(?:and|or|to|&)\b"#)
    /// Numbers that say what something is, not how much of it to use.
    private static let descriptive = Pattern(#"\d{1,3}(?:[.,]\d{1,2})?\s?%|(?:\d{1,3}[\s-]{1,3})?(?:\d{1,2}/\d{1,2}|\d{1,3}(?:\.\d{1,2})?|[\#(symbols)])[\s-]{0,3}(?:(?:inch(?:es)?|cm|mm|min(?:ute)?s?|hours?|hrs?|spice)(?![\p{L}])|["”″])|\b\d{2}/\d{1,2}(?=\s(?:lean|ground|beef))|\b00\b"#)
    private static let anyNumber = Pattern("[\\d\(symbols)]")

    public init(_ text: String) {
        let text = TextTools.trimmed(text)
        original = text
        guard let line = Self.read(text.replacingOccurrences(of: "⁄", with: "/")) else {
            // Not an amount: "2% milk" and "1-inch piece ginger" start with a number too.
            amount = nil
            upperAmount = nil
            unit = nil
            name = text
            return
        }
        (amount, upperAmount, unit, name) = line
    }

    private static func read(_ text: String) -> (Double, Double?, String?, String)? {
        guard text.utf16.count <= 300, let groups = pattern.firstMatch(in: text), let rest = groups[4], let start = rest.first else { return nil }
        let unit = groups[3]
        guard let low = groups[1].flatMap({ value($0, unit: unit) }) else { return nil }
        let high = groups[2].flatMap { value($0, unit: unit) }
        if groups[2] != nil {
            guard let high, high > low else { return nil }
        }

        var unexplained = sizeOfEach.replacing(in: rest, with: "")
        if let unit, isMeasure.matches(unit) {
            // "8 oz block cheddar" is the size of one block, and nobody sells a 16 oz one.
            guard start.isLetter || start.isNumber || "(,/+&".contains(start), !startsWithContainer.matches(rest) else { return nil }
            // Every amount here is a total, so they all scale: "200 g (7 oz) pasta".
            unexplained = furtherAmount.replacing(in: unexplained, with: "")
        } else {
            guard start.isLetter || start.isNumber || start == "(" || (unit != nil && start == ","), !goesOn.matches(rest) else { return nil }
            // "1 (14 oz) can" is a size, but "1 onion (200 g)" could be one onion's weight or all of it.
            if let size = size(in: rest, unit: unit) { unexplained = sizeOfEach.replacing(in: size.rest, with: "") }
        }
        return hasAmount(unexplained) ? nil : (low, high, unit, rest)
    }

    private static func size(in rest: String, unit: String?) -> (size: String, rest: String)? {
        guard unit.map(isContainer.matches) ?? true else { return nil }
        if let groups = sizeInBrackets.firstMatch(in: rest), let size = groups[1], let after = groups[2], anyNumber.matches(size) {
            return hasAmount(furtherAmount.replacing(in: size, with: "")) ? nil : (TextTools.trimmed(size), after)
        }
        guard unit == nil, let groups = bareSize.firstMatch(in: rest), let size = groups[2], let after = groups[groups.count - 1] else { return nil }
        // "1 500 g flour" may be 1500 g written with a space.
        let mayBeThousands = groups[1] == nil && size.prefix { $0.isNumber }.count == 3
        return mayBeThousands && !startsWithContainer.matches(after) ? nil : (size, after)
    }

    /// Whether a number is left that isn't just a description, like "2%" or "1-inch".
    static func hasAmount(_ text: String) -> Bool { anyNumber.matches(descriptive.replacing(in: text, with: "")) }

    /// It has an amount that `scaled` leaves alone, because it could mean two things. The person has to be told.
    public var needsScalingByHand: Bool { amount == nil && Self.hasAmount(original) }

    /// What to say beside a line that keeps the amount as written while the rest of the recipe changes.
    public func scalingNote(for factor: Double) -> String? { factor != 1 && needsScalingByHand ? "Amount for 1×" : nil }

    /// `scaled`, with the note at the end, for lists that leave the recipe behind.
    public func scaledWithNote(by factor: Double) -> String {
        scaled(by: factor) + (scalingNote(for: factor) == nil ? "" : Self.writtenNote)
    }

    static let writtenNote = " (amount for 1×)"

    public func scaled(by factor: Double) -> String {
        guard factor != 1, factor.isFinite, factor > 0, amount != nil else { return original }
        let (start, rest) = columns(scaledBy: factor)
        return (start ?? "") + (rest.hasPrefix(",") ? "" : " ") + rest
    }

    /// The two columns of an ingredient list: "½ cup" and "parmesan". Without an amount it's all name.
    public func columns(scaledBy factor: Double) -> (amount: String?, name: String) {
        guard let amount else { return (nil, original) }
        guard factor.isFinite, factor > 0 else { return columns(scaledBy: 1) }
        let start = Self.scaled(amount, upperAmount, unit, by: factor)
        guard factor != 1, let unit, Self.isMeasure.matches(unit) else { return (start, name) }
        let rest = Self.furtherAmount.replacing(in: name) { groups in
            guard let low = groups[1].flatMap({ Self.value($0, unit: groups[3]) }) else { return nil }
            return Self.scaled(low, groups[2].flatMap { Self.value($0, unit: groups[3]) }, groups[3], by: factor)
        }
        return (start, rest)
    }

    private static func scaled(_ low: Double, _ high: Double?, _ unit: String?, by factor: Double) -> String {
        var text = format(low * factor, unit: unit)
        if let high { text += "–" + format(high * factor, unit: unit) }
        if let unit { text += " " + inflect(unit, for: (high ?? low) * factor) }
        return text
    }

    // MARK: Adding up

    private static let sameAgain = Pattern(#"^(?:/|or\b)\s*\#(measured)\s*(.*)$"#)
    private static let added = Pattern(#"^(?:plus|\+|and|&)\s*\#(measured)\s*(.*)$"#)
    private static let addedAtEnd = Pattern(#"^(.*?),?\s(?:plus|\+)\s*\#(measured)(?:\s+(?:for|more|extra|to)\b.*)?$"#)
    private static let percentage = Pattern(#"\d{1,3}\s?%"#)

    /// What to buy, with every amount it takes: "1 cup plus 2 tbsp sugar" is 1 cup and 2 tbsp of sugar.
    /// Nil when the line has numbers that can't be added up, so it has to stay as written.
    var purchase: (amounts: [(total: Double, unit: String?)], name: String)? {
        guard let amount else {
            if Self.anyNumber.matches(Self.percentage.replacing(in: original, with: "")) { return nil }
            return ([], original)
        }
        // "1 tsp each: cumin, salt" is several things to buy.
        if name.lowercased().hasPrefix("each") { return nil }
        var amounts = [(total: upperAmount ?? amount, unit: unit)]
        var name = name
        if let unit, Self.isMeasure.matches(unit) {
            func add(_ low: String?, _ high: String?, _ unit: String?) {
                if let total = (high ?? low).flatMap({ Self.value($0, unit: unit) }) { amounts.append((total, unit)) }
            }
            if let groups = Self.sameAgain.firstMatch(in: name), let rest = groups[4] { name = rest }
            if let groups = Self.added.firstMatch(in: name), let rest = groups[4] {
                add(groups[1], groups[2], groups[3])
                name = rest
            }
            if let groups = Self.addedAtEnd.firstMatch(in: name), let rest = groups[1] {
                add(groups[2], groups[3], groups[4])
                name = rest
            }
        } else if let size = Self.size(in: name, unit: unit) {
            // A 14 oz can and a 28 oz can aren't two of the same thing.
            name = size.rest
            var label = "(\(size.size.lowercased()))"
            if let unit {
                label += " " + unit
            } else if let groups = Self.startsWithContainer.firstMatch(in: name), let container = groups[1], let rest = groups[2] {
                label += " " + container
                name = rest
            }
            amounts[0].unit = label
        }
        return (amounts, name)
    }

    // MARK: Numbers

    private static let fractions: [(Double, String)] = [
        (1.0 / 8, "⅛"), (1.0 / 4, "¼"), (1.0 / 3, "⅓"), (3.0 / 8, "⅜"), (1.0 / 2, "½"),
        (5.0 / 8, "⅝"), (2.0 / 3, "⅔"), (3.0 / 4, "¾"), (7.0 / 8, "⅞"),
    ]
    private static let joiner = Pattern(#"\s{0,3}(?:and|&|[-–])\s{0,3}"#)
    /// Units small enough for a thousand of them to be an ordinary amount.
    private static let small: Set<String> = ["g", "gram", "grams", "ml", "milliliter", "milliliters", "millilitre", "millilitres"]

    /// Nil when it isn't a number, or could be two: "1,500 kg" is a thousand and a half in one country and one and a half in another.
    private static func value(_ text: String, unit: String?) -> Double? {
        let text = joiner.replacing(in: text, with: " ")
        if let (value, symbol) = fractions.first(where: { text.contains($0.1) }) {
            let whole = TextTools.trimmed(text.replacingOccurrences(of: symbol, with: ""))
            return whole.isEmpty ? value : Double(whole).map { $0 + value }
        }
        if text.contains("/") {
            let numbers = text.split { $0 == "/" || $0.isWhitespace }.compactMap { Double($0) }
            guard numbers.count >= 2, let bottom = numbers.last, bottom > 0, bottom <= 16 else { return nil }
            let top = numbers[numbers.count - 2]
            // "11/2" is more likely a badly read 1 1/2.
            guard top < bottom || (top < 10 && numbers.count == 2) else { return nil }
            return (numbers.count == 3 ? numbers[0] : 0) + top / bottom
        }
        guard let mark = text.lastIndex(where: { ".,".contains($0) }) else { return Double(text) }
        let decimals = text.distance(from: mark, to: text.endIndex) - 1
        let commas = text.filter { $0 == "," }.count
        let mayBeThousands = decimals == 3 && text.first != "0"
        if commas > 1 || (commas == 1 && (mayBeThousands || text[mark] == ".")) {
            guard unit.map({ small.contains($0.lowercased()) }) ?? true else { return nil }
            return Double(text.replacingOccurrences(of: ",", with: ""))
        }
        return mayBeThousands || decimals > 3 ? nil : Double(text.replacingOccurrences(of: ",", with: "."))
    }

    private static let metric: Set<String> = small.union(["kg", "kilogram", "kilograms", "mg", "cl", "dl", "l", "liter", "liters", "litre", "litres"])

    static func format(_ value: Double, unit: String?) -> String {
        // Turning a number this size into an Int would crash.
        guard value.isFinite, abs(value) < 1_000_000_000_000 else { return "\(value)" }
        if value < 0.1 { return String(format: "%.3g", value) }
        let whole = value.rounded(.down)
        let part = value - whole
        if part < 0.02 { return String(Int(whole)) }
        if part > 0.98 { return String(Int(whole) + 1) }
        if unit.map({ metric.contains($0.lowercased()) }) != true,
           let nearest = fractions.min(by: { abs($0.0 - part) < abs($1.0 - part) }), abs(nearest.0 - part) < 0.03 {
            return whole == 0 ? nearest.1 : "\(Int(whole))\(nearest.1)"
        }
        if value >= 20 { return String(Int(value.rounded())) }
        let text = String(format: "%.2f", value)
        return text.hasSuffix("0") ? String(text.dropLast()) : text
    }

    private static let countable: Set<String> = ["cup", "tablespoon", "teaspoon", "clove", "can", "stick", "slice", "handful",
                                                 "sprig", "piece", "packet", "scoop", "ounce", "pound", "gram", "liter", "litre",
                                                 "quart", "pint", "gallon", "tin", "jar", "bottle", "bag", "package", "pack", "block",
                                                 "head", "stalk", "shot", "carton", "tub", "tube", "bar"]
    private static let takesES: Set<String> = ["pinch", "bunch", "dash", "box", "pouch"]

    /// "cup" ↔ "cups". Abbreviations stay as written.
    static func inflect(_ unit: String, for amount: Double) -> String {
        if let (size, container) = sizeAndContainer(unit) { return size + " " + inflect(container, for: amount) }
        let singular = singularUnit(unit)
        if takesES.contains(singular) { return amount > 1 ? singular + "es" : singular }
        guard countable.contains(singular) else { return unit }
        return amount > 1 ? singular + "s" : singular
    }

    /// "(14 oz) can" → "(14 oz)" and "can".
    private static func sizeAndContainer(_ unit: String) -> (String, String)? {
        guard unit.hasPrefix("("), let end = unit.range(of: ") ") else { return nil }
        return (unit[..<end.lowerBound] + ")", String(unit[end.upperBound...]))
    }

    private static func singularUnit(_ unit: String) -> String {
        let lower = unit.lowercased()
        if lower.hasSuffix("es"), takesES.contains(String(lower.dropLast(2))) { return String(lower.dropLast(2)) }
        return lower.hasSuffix("s") ? String(lower.dropLast()) : lower
    }

    /// One spelling per unit, so "2 tablespoons" and "1 Tbsp" add up.
    static func key(for unit: String) -> String {
        if unit == "T" { return "tbsp" }
        if unit == "t" { return "tsp" }
        if let (size, container) = sizeAndContainer(unit) { return size.filter { !$0.isWhitespace && $0 != "-" } + key(for: container) }
        let singular = singularUnit(unit)
        let aliases = ["tablespoon": "tbsp", "teaspoon": "tsp", "gram": "g", "kilogram": "kg", "milliliter": "ml", "millilitre": "ml",
                       "liter": "l", "litre": "l", "ounce": "oz", "pound": "lb", "c": "cup", "quart": "qt", "pint": "pt", "pkg": "package"]
        return aliases[singular] ?? singular
    }
}
