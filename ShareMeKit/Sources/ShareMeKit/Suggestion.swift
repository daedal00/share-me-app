import Foundation

/// A paid placement, chosen on the phone from a list that's the same for everyone.
public struct Suggestion: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let category: ItemCategory
    public let keywords: [String]
    public let title: String
    public let detail: String?
    public let advertiser: String
    public let url: URL
    public let starts: Date?
    public let ends: Date?

    public init(id: String, category: ItemCategory, keywords: [String], title: String, detail: String? = nil,
                advertiser: String, url: URL, starts: Date? = nil, ends: Date? = nil) {
        self.id = id
        self.category = category
        self.keywords = keywords
        self.title = title
        self.detail = detail
        self.advertiser = advertiser
        self.url = url
        self.starts = starts
        self.ends = ends
    }

    private struct List: Decodable {
        /// One entry this version can't read, such as a new category, must not lose the others.
        struct Lenient: Decodable {
            let value: Suggestion?
            init(from decoder: Decoder) throws { value = try? Suggestion(from: decoder) }
        }
        let suggestions: [Lenient]
    }

    public static func decodeList(_ data: Data) throws -> [Suggestion] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(List.self, from: data).suggestions.compactMap(\.value)
            .filter { $0.url.scheme == "https" && !$0.advertiser.isEmpty }
    }

    public struct Match: Equatable, Sendable {
        public let suggestion: Suggestion
        /// The advertiser's keywords found in the item: the whole reason it was chosen.
        public let because: [String]
    }

    /// The suggestion with the most in common with an item, or nothing. Never a loose match: an
    /// irrelevant ad costs more trust than it earns.
    public static func best(for item: Similarity.Document, from list: [Suggestion], hidden: Set<String> = [], now: Date = Date()) -> Match? {
        var best: Match?
        for suggestion in list where suggestion.category == item.category && !hidden.contains(suggestion.id) {
            if let starts = suggestion.starts, starts > now { continue }
            if let ends = suggestion.ends, ends <= now { continue }
            let because = suggestion.keywords.filter { keyword in
                let words = Similarity.words(in: keyword)
                return !words.isEmpty && words.isSubset(of: item.words)
            }
            if !because.isEmpty, because.count > (best?.because.count ?? 0) { best = Match(suggestion: suggestion, because: because) }
        }
        return best
    }
}
