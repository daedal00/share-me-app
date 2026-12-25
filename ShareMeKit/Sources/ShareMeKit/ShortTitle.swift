import Foundation

/// The name of the thing, for a poster: "One-pan lemon orzo dinner in 25 minutes!" becomes "One-pan lemon orzo".
/// Only for display. The full title is always what's stored, searched and read aloud.
public enum ShortTitle {
    /// Not before "thing" or "way", which say nothing without it: "the easiest way to fold a sheet".
    private static let opening = Pattern(#"^(?:(?:the|my|this|our)\s+)?(?>(?:(?:best|easiest|easy|perfect|ultimate|viral|famous|favou?rite|most|amazing|delicious)\s+)+(?:ever\s+)?)(?!(?:thing|way|part|one)\b)"#)
    /// The rest of the praise: "banana bread you will ever make".
    private static let youEver = Pattern(#"\s+you(?:(?:['’]ll| will)? ever (?:make|eat|try|taste|have)|(?:['’]ve| have) ever (?:made|eaten|tried|tasted|had))\W*$"#)
    private static let timing = Pattern(#"\s+(?:in|under|ready in|in under|in just|in only)\s+(?:about\s+|just\s+|only\s+)?\d+\s*[-–]?\s*(?:minutes?|mins?|hours?|hrs?)\b.*$"#)
    private static let ending = Pattern(#"\s+(?:recipe|for dinner|at home|you need to try|you have to try|you need|ever)$"#)

    /// "Lemon orzo dinner" is lemon orzo, but a "lazy girl dinner" isn't a lazy girl.
    private static let dinner = Pattern(#"^(\S{1,40}(?: \S{1,40}){2,8}) dinner$"#)
    /// Openers that mean nothing without what follows them.
    private static let label = Pattern(#"^(?:(?:friendly|daily|gentle|quick) )?(?:reminder|note to self|psa|pov|hot take|unpopular opinion|fun fact|update|part \d{1,3}|day \d{1,3})$"#)
    private static let praise: Set<Substring> = ["the", "my", "our", "this", "best", "easiest", "easy", "perfect", "ultimate", "viral", "famous", "favorite", "favourite", "most", "amazing", "delicious", "ever"]

    /// "Marry me chicken: 1 pan, no fuss" is about the first part, "Best ever: mac and cheese" the second, "Reminder: rest" both.
    private static func withoutColon(_ title: String) -> String {
        guard let colon = title.range(of: ": ") else { return title }
        let head = title[..<colon.lowerBound]
        if head.lowercased().split(separator: " ").allSatisfy(praise.contains) { return String(title[colon.upperBound...]) }
        return head.count < 8 || !head.contains(" ") || label.matches(String(head)) ? title : String(head)
    }

    public static func make(_ title: String) -> String {
        let full = TextTools.trimmed(TextTools.removingEmoji(TextTools.removingHashtags(TextTools.calmed(title))))
        var short = full
        // "Miso butter salmon (so good)", "Tokyo in 5 days | a guide"
        for separator in [" | ", " (", " – ", " — "] {
            if let head = short.components(separatedBy: separator).first, head.count >= 8 { short = head }
        }
        short = withoutColon(short)
        let untimed = timing.replacing(in: short, with: "")
        if untimed.contains(" ") { short = untimed }
        let unpraised = opening.replacing(in: short, with: "")
        if unpraised != short { short = youEver.replacing(in: unpraised, with: "") }
        for _ in 0..<2 {
            short = short.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,;:-–—…"))
            let next = dinner.replacing(in: ending.replacing(in: short, with: ""), with: "$1")
            if next.contains(" ") { short = next }
        }
        short = short.trimmingCharacters(in: CharacterSet(charactersIn: " .!,;:-–—"))
        guard short.count >= 3 else { return full.isEmpty ? title : full }
        return short.prefix(1).uppercased() + short.dropFirst()
    }
}
