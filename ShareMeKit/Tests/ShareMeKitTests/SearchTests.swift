import XCTest
@testable import ShareMeKit

/// Searches in the words people might use, and the save they're after. See `SearchLibrary` for who made them up.
final class SearchTests: XCTestCase {
    struct Search {
        let kind, words: String
        /// Any of these will do.
        let wanted: Set<String>
        init(_ kind: String, _ words: String, _ wanted: String...) { (self.kind, self.words, self.wanted) = (kind, words, Set(wanted)) }
    }

    struct Score: Equatable, CustomStringConvertible {
        var first = 0, topThree = 0, anywhere = 0, count = 0
        var description: String { "\(first) first, \(topThree) in the first three, \(anywhere) anywhere, of \(count)" }
    }

    static func score(_ searches: [Search], _ find: (String) -> [String]) -> (score: Score, problems: [String]) {
        var score = Score(count: searches.count), problems: [String] = []
        for search in searches {
            let found = find(search.words)
            let place = found.firstIndex { search.wanted.contains($0) }
            if place == 0 { score.first += 1 }
            if let place, place < 3 { score.topThree += 1 } else {
                problems.append("[\(search.kind)] \(search.words): \(place.map { "number \($0 + 1)" } ?? "not found") of \(found.count), after \(found.prefix(3))")
            }
            if place != nil { score.anywhere += 1 }
        }
        return (score, problems)
    }

    /// How search worked before: everything typed had to be in the text, letter for letter. Newest first.
    static func old(_ query: String) -> [String] {
        SearchLibrary.saves.filter { $0.oldText.localizedCaseInsensitiveContains(query) }.sorted { $0.daysAgo < $1.daysAgo }.map(\.key)
    }

    /// Written before the new search was. Many are of kinds the old one was never made for.
    static let searches: [Search] = [
        // Half remembered
        Search("half", "orzo chicken", "r1"),
        Search("half", "noodles with gochujang", "r2"),
        Search("half", "that place in lisbon with a balcony", "d8"),
        Search("half", "how to store photocards", "k3"),
        Search("half", "books like normal people", "b4"),
        Search("half", "plank workout", "w1"),
        Search("half", "gallery wall tape", "d6"),
        Search("half", "salmon miso", "r8"),
        Search("half", "camper utah", "t1"),
        Search("half", "dress for wedding", "o2"),
        // Typos
        Search("typo", "balyage", "h1"),
        Search("typo", "monstrea", "p1"),
        Search("typo", "chocolate chip cokies", "r5"),
        Search("typo", "dumbell", "w5", "w8"),
        Search("typo", "tirmisu", "r6"),
        Search("typo", "capsul wardrobe", "o8"),
        Search("typo", "bouldring", "w7"),
        Search("typo", "떡복이", "r7"),
        // Other forms of a word
        Search("form", "braid", "h4"),
        Search("form", "stretching hips", "w6"),
        Search("form", "curling my hair without heat", "h6"),
        Search("form", "packing", "t4"),
        Search("form", "libro corto", "b2"),
        Search("form", "cooky", "r5"),
        Search("form", "sneaker cleaning", "x1"),
        Search("form", "uña navidad", "n4"),
        // Spanish and Korean, also for something in another language
        Search("language", "receta de tortilla", "r4"),
        Search("language", "tapas en barcelona", "c2"),
        Search("language", "mercadillo madrid", "s4"),
        Search("language", "libros de fantasía", "b1"),
        Search("language", "lámpara", "d2"),
        Search("language", "가을네일", "n3"),
        Search("language", "서울 카페", "c3"),
        Search("language", "포토카드 교환", "k2"),
        Search("language", "제주 여행", "t3"),
        Search("language", "다육이", "p3"),
        Search("language", "코트", "o3"),
        // Seen in the picture
        Search("picture", "green nails", "n1"),
        Search("picture", "purple nails", "n7"),
        Search("picture", "green sofa", "d5"),
        Search("picture", "yellow dress", "o7"),
        Search("picture", "pink hair", "h5"),
        Search("picture", "vestido amarillo", "o7"),
        Search("picture", "snowy mountain", "t7"),
        Search("picture", "secret history", "b6"),
        Search("picture", "coffee place blue door", "c6"),
        // Store, city, collection, note
        Search("where", "ikea lamp", "d2"),
        Search("where", "etsy rug", "d7"),
        Search("where", "decathlon", "s7", "s8", "w5"),
        Search("where", "brooklyn", "c1", "c4", "s2"),
        Search("where", "pizza in brooklyn", "c4"),
        Search("where", "japan", "s1", "c7"),
        Search("where", "christmas baking", "r5"),
        Search("where", "gift for dad", "b5"),
        // When
        Search("when", "that cafe from last month", "c1", "c3"),
        Search("when", "recipe from last week", "r1"),
        Search("when", "nails last week", "n4", "n7"),
        Search("when", "books from november", "b1", "b3", "b5", "b6"),
        // Who
        Search("who", "jamie", "r1"),
        Search("who", "pages and paws", "b1", "b4"),
    ]

    func testOldSearch() {
        XCTAssertEqual(Self.score(Self.searches, Self.old).score, Score(first: 8, topThree: 8, anywhere: 8, count: 60))
    }

    private static let ids = Dictionary(uniqueKeysWithValues: SearchLibrary.saves.map { ($0.key, UUID()) })
    private static let keys = Dictionary(uniqueKeysWithValues: ids.map { ($1, $0) })
    static let index = SearchIndex(SearchLibrary.saves.map { save in
        func list(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        let item = ParsedItem(category: save.category, title: save.title, author: save.author, platform: .instagram, rawText: save.caption, details: save.details)
        return SearchDocument(id: ids[save.key]!, item: item, note: save.note, collections: save.collection.isEmpty ? [] : [save.collection],
                              picture: PictureWords(things: list(save.labels), colors: list(save.colors), text: save.pictureText), dates: [save.date])
    })

    static func new(_ query: String) -> [String] {
        index.search(query, now: SearchLibrary.now, calendar: SearchLibrary.calendar).compactMap { keys[$0] }
    }

    func testNewSearch() {
        let (score, problems) = Self.score(Self.searches, Self.new)
        XCTAssertGreaterThanOrEqual(score.topThree, 59, "\(score)\n" + problems.joined(separator: "\n"))
    }

    func testLibraryIsWhatItSays() {
        XCTAssertEqual(SearchLibrary.saves.count, 300)
        XCTAssertEqual(Set(SearchLibrary.saves.map(\.key)).count, 300)
        XCTAssertEqual(Self.searches.count, 60)
        let keys = Set(SearchLibrary.saves.map(\.key))
        for search in Self.searches { XCTAssertTrue(search.wanted.isSubset(of: keys), search.words) }
    }
}
