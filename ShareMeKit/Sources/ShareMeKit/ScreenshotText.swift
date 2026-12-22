import Foundation

/// Turns the raw lines recognized in a screenshot back into something like the original caption.
public enum ScreenshotText {
    private static let chrome = Pattern(#"^(?:\d{1,2}:\d{2}(?:\s*[AP]M)?|\d{1,3}\s?%|[\d.,]+\s?[KM]?|5G|LTE|like|likes|reply|share|send|save|saved|follow|following|comments?|reels?|posts?|explore|for you|(?:see|view|\.\.\.\s*|…\s*)?\s*(?:translation|more|less)|view all .*comments?|add (?:a )?comment.*|liked by .*|[\d.,]+[KM]? (?:likes|views|comments|shares)|\d+\s?(?:s|m|h|d|w)(?: ago)?|(?:\d+ )?(?:minutes?|hours?|days?|weeks?) ago)$"#)
    // Only a whole line of app chrome is dropped, so "2 eggs" and "Save the pasta water" are safe.

    public static func caption(from lines: [String]) -> String {
        var result: [String] = []
        for raw in lines {
            let line = TextTools.trimmed(raw)
            if line.count < 2 || chrome.matches(line) { continue }
            if let previous = result.last, continues(previous, with: line) {
                result[result.count - 1] = previous + " " + line
            } else {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    /// Puts screenshots of one long post together. People scroll less than a full screen between them,
    /// so lines that end one picture and start the next are kept once.
    public static func joined(_ pages: [String]) -> String {
        var result: [String] = []
        for page in pages {
            let lines = page.components(separatedBy: "\n")
            let overlap = (0...min(result.count, lines.count)).last { result.suffix($0).elementsEqual(lines.prefix($0)) } ?? 0
            result += lines.dropFirst(overlap)
        }
        return result.joined(separator: "\n")
    }

    /// A wrapped sentence: the line above didn't end, and this one starts in lowercase.
    private static func continues(_ previous: String, with line: String) -> Bool {
        guard let first = line.first, first.isLowercase, let last = previous.last, !".!?:".contains(last) else { return false }
        return previous.count >= 18 && !RecipeParser.looksLikeIngredient(line)
    }
}
