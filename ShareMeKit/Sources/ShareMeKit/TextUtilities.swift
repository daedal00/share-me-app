import Foundation

/// Small, portable regex helper (works the same on Darwin and Linux).
struct Pattern {
    let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
        // Patterns are compile-time constants; failing here is a programmer error caught by tests.
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func matches(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Capture groups of the first match (index 0 is the whole match). Missing groups are nil.
    func firstMatch(in text: String) -> [String?]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }

    func allMatches(in text: String) -> [[String?]] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
                return String(text[swiftRange])
            }
        }
    }

    func count(in text: String) -> Int {
        regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    func replacing(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Replaces each match with what `replacement` makes of its groups. Nil leaves that match alone.
    func replacing(in text: String, using replacement: ([String?]) -> String?) -> String {
        var result = "", end = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let groups = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            result += text[end..<range.lowerBound] + (replacement(groups) ?? String(text[range]))
            end = range.upperBound
        }
        return result + text[end...]
    }
}

public enum TextTools {
    /// Like `text.contains(part)`, in time that grows with the length alone. The ordinary search multiplies the
    /// two lengths when a page is made to almost match at every letter.
    public static func contains(_ text: String, _ part: String) -> Bool {
        let part = Array(part.utf8)
        guard !part.isEmpty else { return true }
        // How much of the start of `part` still matches after a mismatch at each place (Knuth, Morris and Pratt).
        var fallback = [Int](repeating: 0, count: part.count)
        var matched = 0
        for i in part.indices.dropFirst() {
            while matched > 0, part[i] != part[matched] { matched = fallback[matched - 1] }
            if part[i] == part[matched] { matched += 1 }
            fallback[i] = matched
        }
        matched = 0
        for byte in text.utf8 {
            while matched > 0, byte != part[matched] { matched = fallback[matched - 1] }
            if byte == part[matched] { matched += 1 }
            if matched == part.count { return true }
        }
        return false
    }

    static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Decodes the HTML entities that show up in meta tags and captions.
    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var result = ""
        result.reserveCapacity(input.count)
        var index = input.startIndex
        while index < input.endIndex {
            let char = input[index]
            if char == "&", let semicolon = input[index...].prefix(12).firstIndex(of: ";") {
                let entity = String(input[input.index(after: index)..<semicolon])
                if let decoded = decodeEntity(entity) {
                    result.append(decoded)
                    index = input.index(after: semicolon)
                    continue
                }
            }
            result.append(char)
            index = input.index(after: index)
        }
        return result
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘",
        "rdquo": "”", "ldquo": "“", "deg": "°", "frac12": "½", "frac14": "¼", "frac34": "¾",
        "eacute": "é", "egrave": "è", "copy": "©", "reg": "®", "trade": "™", "middot": "·", "bull": "•",
    ]

    private static func decodeEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            guard let code = UInt32(entity.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) else { return nil }
            return String(Character(scalar))
        }
        if entity.hasPrefix("#") {
            guard let code = UInt32(entity.dropFirst()), let scalar = Unicode.Scalar(code) else { return nil }
            return String(Character(scalar))
        }
        return namedEntities[entity.lowercased()]
    }

    /// Runs of spaces and blank lines cut short. People never mean anything by hundreds of them,
    /// and patterns that skip over spaces get very slow on them.
    static func calmed(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var spaces = 0, breaks = 0
        for scalar in text.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) { breaks += 1 } else if CharacterSet.whitespaces.contains(scalar) { spaces += 1 } else { spaces = 0; breaks = 0 }
            if spaces <= 2, breaks <= 3 { result.append(scalar) }
        }
        return String(result)
    }

    /// Splits text into trimmed, non-empty lines without their bullets.
    static func lines(_ text: String) -> [String] {
        rawLines(text).map(stripBullet).filter { !$0.isEmpty }
    }

    /// The same, bullets included. "1️⃣ Boil" becomes "1. Boil".
    static func rawLines(_ text: String) -> [String] {
        // Not `text.contains`: on Apple systems the keycap mark is part of the character before it, and isn't found.
        let numbered = text.unicodeScalars.contains("\u{20E3}") ? keycapEnd.replacing(in: keycap.replacing(in: text, with: "$1"), with: "$1. ") : text
        return calmed(numbered).components(separatedBy: .newlines).map(trimmed).filter { !$0.isEmpty }
    }

    private static let keycap = Pattern(#"(\d)\x{FE0F}?\x{20E3}(?=\d\x{FE0F}?\x{20E3})"#, [])
    private static let keycapEnd = Pattern(#"(\d)\x{FE0F}?\x{20E3}\s?"#, [])
    private static let bulletPattern = Pattern(#"^\s*(?:[-–—•‣⁃∙*·▪▫◦●○►▶✓✔☑✅☐□▢◻🔸🔹➡👉]\x{FE0F}?\x{2060}?)+\s*"#, [])

    static func stripBullet(_ line: String) -> String {
        trimmed(bulletPattern.replacing(in: line, with: ""))
    }

    private static let hashtagPattern = Pattern(#"(?:^|\s)#[\p{L}\p{N}_]+"#, [])
    private static let mentionPattern = Pattern(#"(?:^|\s)@[\w.]+"#, [])

    static func hashtags(in text: String) -> [String] {
        hashtagPattern.allMatches(in: text).compactMap { $0[0].map { trimmed($0).lowercased() } }
    }

    /// True when a line is only hashtags/mentions (the noise at the end of captions).
    static func isTagLine(_ line: String) -> Bool {
        let withoutTags = mentionPattern.replacing(in: hashtagPattern.replacing(in: line, with: ""), with: "")
        return trimmed(withoutTags).isEmpty && (line.contains("#") || line.contains("@"))
    }

    static func removingHashtags(_ text: String) -> String {
        trimmed(hashtagPattern.replacing(in: text, with: ""))
    }

    /// Removes emoji and pictographs so titles read cleanly. Keeps letters, digits and punctuation.
    static func removingEmoji(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { scalar in
            if scalar.properties.isEmojiPresentation { return false }
            if scalar.properties.isEmoji && scalar.value > 0x238C { return false }
            if scalar.value == 0xFE0F || scalar.value == 0x200D { return false }
            return true
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "  ", with: " ")
        return trimmed(collapsed)
    }

    /// Shortens to at most `limit` characters on a word boundary, with an ellipsis.
    static func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let prefix = text.prefix(limit)
        if let space = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: space) > limit / 2 {
            return String(prefix[..<space]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
        }
        return String(prefix) + "…"
    }

    /// Lowercased text with diacritics folded, for keyword matching.
    static func normalizedForMatching(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
