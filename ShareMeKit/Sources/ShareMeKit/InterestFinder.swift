import Foundation

/// Works out what a save is about, on the phone and without a model. A wrong answer is worse than none.
public enum InterestFinder {
    static let telling = 2.0, hinting = 1.0
    /// How much has to point at an interest, and how far ahead of the next one it has to be.
    private static let minimum = 2.0, lead = 1.0

    /// The interest in the built-in list that `text` is about, if it's clear.
    public static func interest(in text: String, category: ItemCategory) -> Interest? { interest(in: Words(text), category: category) }

    static func interest(in words: Words, category: ItemCategory) -> Interest? {
        let points = points(in: words) { $0.fits.contains(category) }
        let ranked = points.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        guard let best = ranked.first, best.value >= minimum, best.value - (ranked.dropFirst().first?.value ?? 0) >= lead else { return nil }
        return Interest.all[best.key]
    }

    static func points(in words: Words, where isWanted: (Interest) -> Bool = { _ in true }) -> [Int: Double] {
        var points: [Int: Double] = [:]
        for clue in index.clues(in: words) where isWanted(Interest.all[clue.interest]) { points[clue.interest, default: 0] += clue.points }
        for number in points.keys where !Interest.all[number].emoji.isDisjoint(with: words.emoji) { points[number, default: 0] += hinting }
        return points
    }

    private static let index = InterestIndex(Interest.all)
}

/// A caption taken apart for matching.
struct Words {
    /// In order, without hashtags, links and mentions.
    let words: [String]
    /// Without the "#", each once.
    let tags: [String]
    let emoji: Set<Character>

    /// More than any caption has, so a whole web page can't slow things down.
    private static let maximumText = 6_000

    init(_ text: String) {
        let text = String(text.prefix(Self.maximumText)).precomposedStringWithCanonicalMapping
        var found: [String] = []
        for run in Self.tagRun.allMatches(in: text) {
            for tag in (run[0] ?? "").split(whereSeparator: { $0 == "#" || $0 == "＃" }) {
                let tag = Self.folded(String(tag)).replacingOccurrences(of: "_", with: "")
                if !tag.isEmpty, !found.contains(tag) { found.append(tag) }
            }
        }
        tags = found
        // Without skin tones and the mark that asks for color, so "🏃🏽‍♀️" and "🏃" are the same.
        emoji = Set(text.compactMap { $0.unicodeScalars.first }.filter { $0.properties.isEmoji && $0.value > 0x238C }.map(Character.init))
        words = Self.split(Self.noise.replacing(in: Self.tagRun.replacing(in: text, with: " "), with: " "))
    }

    /// Tags are also written with nothing between them: "#네일#젤네일". The "#" in a link isn't one.
    private static let tagRun = Pattern(#"(?<![\p{L}\p{N}/&?=.])(?:[#＃][\p{L}\p{N}_]+)+"#, [])
    private static let noise = Pattern(#"https?://\S+|(?<![\p{L}\p{N}])@[\w.]+"#)

    static func folded(_ text: String) -> String { TextTools.normalizedForMatching(text).precomposedStringWithCanonicalMapping }

    static func split(_ text: String) -> [String] {
        folded(text).split { !$0.isLetter && !$0.isNumber }.map { singular(String($0)) }
    }

    /// Enough for English and Spanish, as long as it's done to both sides.
    static func singular(_ word: String) -> String {
        word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }

    static func isKorean(_ word: String) -> Bool { word.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
}

/// The words of every interest, arranged so that a caption takes one look per word.
struct InterestIndex {
    struct Clue: Equatable {
        let interest: Int
        let points: Double
        let term: String
    }

    private struct Phrase { let words: [String]; let clue: Clue }
    private var phrases: [String: [Phrase]] = [:]
    private var tags: [String: [Clue]] = [:]
    private var korean: [String: [Clue]] = [:]
    /// Shorter ones turn up by chance at the ends of other tags.
    private static let shortestPartOfTag = 6

    init(_ interests: [Interest]) {
        for (number, interest) in interests.enumerated() {
            for (terms, points, isOnlyTag) in [(interest.telling, InterestFinder.telling, false), (interest.hinting, InterestFinder.hinting, false), (interest.tags, InterestFinder.telling, true)] {
                for term in terms {
                    let words = Words.split(term), joined = Words.singular(Words.folded(term).filter { $0.isLetter || $0.isNumber })
                    let clue = Clue(interest: number, points: points, term: joined)
                    tags[joined, default: []].append(clue)
                    guard !isOnlyTag, let first = words.first else { continue }
                    if words.count == 1, Words.isKorean(first) {
                        korean[first, default: []].append(clue)
                    } else {
                        phrases[first, default: []].append(Phrase(words: words, clue: clue))
                    }
                }
            }
        }
    }

    /// Each word counts once for an interest, however often it's said.
    func clues(in text: Words) -> [Clue] {
        var best: [String: Clue] = [:]
        func add(_ clue: Clue) {
            let key = "\(clue.interest) \(clue.term)"
            if best[key].map({ $0.points < clue.points }) ?? true { best[key] = clue }
        }
        for clue in phraseClues(in: text.words) { add(clue) }
        for word in text.words where Words.isKorean(word) { koreanClues(in: word).forEach(add) }
        for tag in text.tags { tagClues(in: tag).forEach(add) }
        return Array(best.values)
    }

    private func phraseClues(in words: [String]) -> [Clue] {
        var found: [(range: Range<Int>, clue: Clue)] = []
        for start in words.indices {
            for phrase in phrases[words[start]] ?? [] {
                let end = start + phrase.words.count
                if end <= words.count, words[start..<end].elementsEqual(phrase.words) { found.append((start..<end, phrase.clue)) }
            }
        }
        // "Zapatillas de correr" is about running, not sneakers.
        return found.filter { one in !found.contains { $0.range.count > one.range.count && $0.range.lowerBound <= one.range.lowerBound && $0.range.upperBound >= one.range.upperBound } }.map(\.clue)
    }

    private func tagClues(in tag: String) -> [Clue] {
        let whole = Words.singular(tag)
        if let clues = tags[whole] { return clues }
        if Words.isKorean(tag) { return koreanClues(in: tag) }
        // "#nailsofinstagram" and "#hairinspo" say what "#nails" and "#hair" do.
        for ending in Self.tagEndings where tag.hasSuffix(ending) {
            if let clues = tags[Words.singular(String(tag.dropLast(ending.count)))] { return clues }
        }
        guard whole.count > Self.shortestPartOfTag else { return [] }
        // "#nailartideas". The longest one wins.
        for length in stride(from: whole.count - 1, through: Self.shortestPartOfTag, by: -1) {
            let found = [String(whole.prefix(length)), String(whole.suffix(length))].flatMap { tags[$0] ?? [] }.filter { $0.points >= InterestFinder.telling }
            if !found.isEmpty { return found }
        }
        return []
    }

    private static let tagEndings = ["ofinstagram", "oftiktok", "stagram", "gram", "tok", "inspo", "inspiration", "ideas", "tutorial", "tips", "lover", "addict"]

    /// Korean joins endings and other words on, so a term may be at the start or the end of a longer word. Not in the
    /// middle: 투자수익 (a return on money) isn't about 자수 (embroidery).
    private func koreanClues(in word: String) -> [Clue] {
        let stem = Self.withoutParticle(word)
        if let clues = korean[word] ?? korean[stem] { return clues }
        guard word.count > 2 else { return [] }
        for length in stride(from: word.count - 1, through: 2, by: -1) {
            let found = [String(word.prefix(length)), String(stem.suffix(length))].flatMap { korean[$0] ?? [] }
            if !found.isEmpty { return found }
        }
        return []
    }

    private static let particles = ["으로", "에서", "까지", "부터", "이랑", "을", "를", "이", "가", "은", "는", "에", "의", "도", "로", "와", "과", "랑", "만"]

    private static func withoutParticle(_ word: String) -> String {
        guard let particle = particles.first(where: { word.hasSuffix($0) }), word.count > particle.count else { return word }
        return String(word.dropLast(particle.count))
    }
}
