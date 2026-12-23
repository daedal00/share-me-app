import Foundation

/// Finds things that are about the same subject by the words they share. Rare words count for more,
/// so two posts about cardamom are closer than two that both say "best". Runs on the phone.
public enum Similarity {
    public struct Document: Sendable {
        public var id: UUID
        public var category: ItemCategory
        public var words: Set<String>

        /// `text` is anything descriptive: a title, a caption, a city.
        public init(id: UUID, category: ItemCategory, text: String) {
            self.id = id
            self.category = category
            words = Similarity.words(in: text)
        }
    }

    /// The closest documents to `target`, best first. Things with too little in common are left out.
    public static func closest(to target: Document, in others: [Document], limit: Int = 6, minimum: Double = 0.12) -> [(id: UUID, score: Double)] {
        guard !target.words.isEmpty else { return [] }
        let all = others.filter { $0.id != target.id }
        var frequency: [String: Int] = [:]
        for document in all { for word in document.words { frequency[word, default: 0] += 1 } }
        let total = Double(all.count + 1)
        func weight(_ word: String) -> Double { log(1 + total / Double(frequency[word, default: 0] + 1)) }
        func length(_ words: Set<String>) -> Double { words.reduce(0) { $0 + weight($1) * weight($1) }.squareRoot() }

        let targetLength = length(target.words)
        return all.compactMap { document -> (id: UUID, score: Double)? in
            let shared = target.words.intersection(document.words)
            guard shared.count >= 2 else { return nil }
            let dot = shared.reduce(0) { $0 + weight($1) * weight($1) }
            let score = dot / (targetLength * length(document.words)) * (document.category == target.category ? 1.4 : 1)
            return score >= minimum ? (document.id, score) : nil
        }
        .sorted { ($0.score, $0.id.uuidString) > ($1.score, $1.id.uuidString) }
        .prefix(limit).map { $0 }
    }

    /// Caps the work for very long captions.
    private static let maximumWords = 150

    static func words(in text: String) -> Set<String> {
        var result = Set<String>()
        for part in text.lowercased().folding(options: .diacriticInsensitive, locale: nil).split(whereSeparator: { !$0.isLetter }) {
            // Korean says in two letters what takes others five: 네일 is a nail, 포카 a photo card.
            guard part.count >= (part.unicodeScalars.allSatisfy(\.isASCII) ? 3 : 2), !common.contains(String(part)) else { continue }
            let word = part.count > 4 && part.hasSuffix("s") && !part.hasSuffix("ss") ? String(part.dropLast()) : String(part)
            result.insert(word)
            if result.count >= maximumWords { break }
        }
        return result
    }

    private static let common: Set<String> = Set("""
    the and for with you your this that from are was were have has had but not all can will just into out our their they them then than
    get got make made making how what when where who why which its it's one two three four five more most very best love like good great easy
    new now here there some any every only also too about over after before until off via per day days time min mins minute minutes hour hours
    cup cups tbsp tsp tablespoon tablespoons teaspoon teaspoons gram grams add stir mix bake cook heat serve serves ingredients ingredient
    method steps step recipe recipes likes comments comment instagram tiktok youtube pinterest reel reels video post link bio follow save
    share www com http https foryou fyp viral
    추천 정보 방법 오늘 진짜 정말 너무 저장 공유 좋아요 하는 있는 이거 그리고
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
