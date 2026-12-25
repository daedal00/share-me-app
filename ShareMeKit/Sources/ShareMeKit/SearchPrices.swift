import Foundation

/// An amount of money, as a number that can be compared and the sign of what it's in.
struct Price: Equatable, Sendable {
    let amount: Double
    let currency: String?

    private static let digits = Pattern(#"(\d[\d.,]*)\s?(k(?!\p{L})|만)?"#)
    // Compiled once: a library has thousands of prices to read.
    private static let currencies = [("€", "€|eur"), ("£", "£|gbp"), ("₩", "₩|원|won|krw"), ("¥", "¥|円|엔|yen"), ("₹", "₹|rs|inr"), ("$", #"\$|dollars|usd|달러|불"#)]
        .map { (sign: $0.0, names: Pattern($0.1)) }

    /// "$1,850", "1.200,50 €" and "3만원" as numbers.
    init?(_ text: String) {
        let lower = text.lowercased()
        guard let found = Self.digits.firstMatch(in: lower), var number = found[1] else { return nil }
        // Before three digits it sets apart thousands, and before one or two it's the decimal point.
        number = number.replacingOccurrences(of: #"[.,](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let value = Double(number) else { return nil }
        amount = value * (found[2] == "k" ? 1_000 : found[2] == "만" ? 10_000 : 1)
        currency = Self.currencies.first { $0.names.matches(lower) }?.sign
    }

    private static let money = Pattern(#"[$€£¥₩₹원円엔]|zł|\d\s?(?:usd|eur|gbp|cad|aud|chf|dollars|euros?|won|yen)\b|(?:rs\.?|chf|inr)\s?\d"#)

    /// A quick look first: reading a text for its price is slow, and most name no money.
    static func isMentioned(in text: String) -> Bool { money.matches(text) }

    /// What "$1,850" reads as to someone who types it without the comma, given as `text`. Nil unless it has a sign and a comma.
    func unbroken(in text: String) -> String? {
        guard currency != nil, amount >= 1_000, amount == amount.rounded(), Self.grouped.matches(text) else { return nil }
        return String(Int(amount))
    }

    private static let grouped = Pattern(#"\d[.,]\d{3}"#)
}

/// "Under 2,000" in what someone typed. It's about what things cost, so it isn't searched for as words.
struct PriceLimit: Equatable {
    let price: Price
    let isAtMost: Bool
    /// What was typed, without the limit.
    let rest: String

    private static let amount = #"([$€£¥₩₹] ?)?(\d[\d,]*(?:\.\d{1,2})?(?: ?(?:k(?!\p{L})|만))?(?: ?(?:원|달러|불|dollars?|bucks|won|euros?|yen|usd)(?!\p{L}))?)"#
    /// "30 minutes", "500 calories" and "70% off" aren't prices.
    private static let notMoney = #"(?![\d\p{L}]|[ -]*(?:%|°|(?:percent|off|min(?:ute)?s?|sec(?:ond)?s?|h|hrs?|hours?|days?|nights?|weeks?|months?|years?|yrs?|cal(?:orie)?s?|kcal|g|grams?|mg|kg|lbs?|oz|ml|l|cm|mm|m|km|mi|miles?|ft|feet|inch(?:es)?|sq ?ft|sq ?m|people|ingredients?|steps?|pages?)(?!\p{L})))"#
    private static let before = Pattern(#"(?<![\p{L}\p{N}])(under|below|less than|up to|max|over|more than) ?"# + amount + notMoney)
    private static let after = Pattern(#"(?<![\p{L}\p{N}.,])"# + amount + #" ?(이하|이상)(?:로|의|인)?(?![\p{L}\p{N}])"#)

    /// `text` is folded.
    static func find(in text: String) -> PriceLimit? {
        for (pattern, isKorean) in [(before, false), (after, true)] {
            guard let match = pattern.firstMatch(in: text), let whole = match[0], let number = match[isKorean ? 2 : 3],
                  let word = match[isKorean ? 3 : 1], let price = Price((match[isKorean ? 1 : 2] ?? "") + number), let range = text.range(of: whole) else { continue }
            let isAtMost = !["over", "more than", "이상"].contains(word)
            // A small number alone is more likely an age or a count: "toys under 5", "skincare over 40", "Air Max 270".
            let least: Double = word == "max" ? 1_000 : isAtMost ? 10 : 100
            guard price.currency != nil || price.amount >= least || (word == "max" && number.contains(",")) else { continue }
            return PriceLimit(price: price, isAtMost: isAtMost, rest: text.replacingCharacters(in: range, with: " "))
        }
        return nil
    }

    /// "over $2,000", to say what nothing is.
    var words: String {
        (isAtMost ? "under " : "over ") + (price.currency ?? "") + price.amount.formatted(.number.locale(Locale(identifier: "en_US")))
    }

    /// Whether something that costs this is within the limit. Nil if that can't be said.
    func fits(_ other: Price?) -> Bool? {
        guard let other, price.currency == nil || other.currency == nil || price.currency == other.currency else { return nil }
        return isAtMost ? other.amount <= price.amount : other.amount >= price.amount
    }
}
