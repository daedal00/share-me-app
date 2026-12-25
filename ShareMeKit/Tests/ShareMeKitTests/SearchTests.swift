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
        XCTAssertGreaterThanOrEqual(score.topThree, 60, "\(score)\n" + problems.joined(separator: "\n"))
    }

    func testLibraryIsWhatItSays() {
        XCTAssertEqual(SearchLibrary.saves.count, 300)
        XCTAssertEqual(Set(SearchLibrary.saves.map(\.key)).count, 300)
        XCTAssertEqual(Self.searches.count, 60)
        let keys = Set(SearchLibrary.saves.map(\.key))
        for search in Self.searches { XCTAssertTrue(search.wanted.isSubset(of: keys), search.words) }
    }

    /// A second set, written after the search and its lists of words were finished and committed, and run once before
    /// anything was changed for it. Then 31 of 40 were in the first three (78%), and 28 of those were first. The search
    /// before this one found 1. Same author, so real searches will do worse. Some failures were fixed afterwards.
    static let unseen: [Search] = [
        Search("half", "chicken pasta lemon one pan", "r1"),
        Search("half", "that nail place where I should ask for someone", "n6"),
        Search("half", "how do I store my cards", "k3"),
        Search("half", "why are the leaves going yellow", "p1"),
        Search("half", "restaurant that only takes cash", "c4"),
        Search("half", "irish sad novel", "b4"),
        Search("half", "lift for beginners at home", "w8"),
        Search("half", "getting rid of stains on trainers", "x1"),
        Search("typo", "curtian bangs", "h7"),
        Search("typo", "pottato tortila", "r4"),
        Search("typo", "gocujang", "r2"),
        Search("typo", "piranesy", "b1"),
        Search("typo", "suculent soil", "p7"),
        Search("typo", "멘스테라", "p1"),
        Search("typo", "headfones", "s5"),
        Search("form", "propagating pothos", "p2"),
        Search("form", "folding tshirts", "x2"),
        Search("form", "runner", "w4"),
        Search("form", "braiding", "h4"),
        Search("form", "velvety dress", "o2"),
        Search("language", "plancha para rizar sin calor", "h6"),
        Search("language", "zapatillas blancas", "x1"),
        Search("language", "consejos para mudanza y casero", "x3"),
        Search("language", "빨간 네일", "n3", "n4", "n8"),
        Search("language", "바르셀로나 맛집", "c2", "c8"),
        Search("language", "라면집 도쿄", "c7"),
        Search("language", "김치 요리", "r3"),
        Search("picture", "turquoise", "t3", "t7", "o6"),
        Search("picture", "flowers in a garden", "p6"),
        Search("picture", "red rug", "d7"),
        Search("picture", "donna tart", "b6"),
        Search("picture", "waterfall or lake photo", "t7"),
        Search("where", "thing from best buy", "s5"),
        Search("where", "catalonia dinner", "c2", "c8"),
        Search("where", "cabin with a river", "t6"),
        Search("where", "under $15 on amazon", "h6"),
        Search("when", "coffee shop I saved two days ago", "c6"),
        Search("when", "plants from last spring", "p5"),
        Search("when", "hace dos semanas uñas", "n1", "n4"),
        Search("who", "madridcome market", "s4"),
    ]

    /// A third set, written after the first review of search was known in outline, and run once before anything was
    /// changed for it. Then 36 of 40 were in the first three (90%), and 34 of those were first. Same author and library
    /// again, so it says less than the reviewer's own searches in `SearchReviewTests`.
    static let fresh: [Search] = [
        Search("half", "gloss after balayage", "h1"),
        Search("half", "boulder gym beginner night", "w7"),
        Search("half", "that lamp that looks like a mushroom", "d2"),
        Search("half", "pizza cash only", "c4"),
        Search("half", "what to bring to a concert", "k6"),
        Search("half", "oats for breakfast", "r9"),
        Search("half", "salmon with broccoli tray bake", "r8"),
        Search("half", "tram old town lisbon", "t5"),
        Search("half", "handmade coffee dripper", "s3"),
        Search("half", "tips for hanging frames", "d6"),
        Search("typo", "photocrad binder", "k3"),
        Search("typo", "limewsh bedroom", "d1"),
        Search("typo", "bracelona squid", "c2"),
        Search("typo", "cardigen", "o9"),
        Search("typo", "kyto temples", "t8"),
        Search("typo", "bluetooh headphone", "s5"),
        Search("typo", "김치복음밥", "r3"),
        Search("form", "sleeving photocards", "k3"),
        Search("form", "stretch for desk workers", "w6"),
        Search("form", "thrifting brooklyn", "s2"),
        Search("form", "roasted tomatoes balcony", "p5"),
        Search("form", "cooking noodles with butter", "r2"),
        Search("language", "blazer negro oficina", "o5"),
        Search("language", "lightstick battery", "k4"),
        Search("language", "winter coat short people", "o3"),
        Search("language", "뉴욕 피자", "c4"),
        Search("language", "크리스마스 네일", "n4"),
        Search("language", "libro para papá", "b5"),
        Search("language", "sofá verde", "d5"),
        Search("language", "aespa winter", "k2"),
        Search("picture", "picture of a pink flower", "p6"),
        Search("picture", "yellow building", "d8"),
        Search("picture", "purple concert", "k6"),
        Search("picture", "orange lamp", "d2"),
        Search("where", "uniqlo pants", "o1"),
        Search("where", "things to do in madrid", "c5", "s4"),
        Search("where", "san francisco bakery", "c9"),
        Search("when", "recipes from october", "r3", "r6"),
        Search("when", "skirt in august", "o6"),
        Search("who", "bakerbea oats", "r9"),
    ]

    func testFreshSearches() {
        let (score, problems) = Self.score(Self.fresh, Self.new)
        XCTAssertEqual(Self.fresh.count, 40)
        XCTAssertEqual(Self.score(Self.fresh, Self.old).score, Score(first: 1, topThree: 1, anywhere: 1, count: 40))
        XCTAssertGreaterThanOrEqual(score.topThree, 36, "\(score)\n" + problems.joined(separator: "\n"))
    }

    func testUnseenSearches() {
        let (score, problems) = Self.score(Self.unseen, Self.new)
        XCTAssertEqual(Self.unseen.count, 40)
        XCTAssertEqual(Self.score(Self.unseen, Self.old).score, Score(first: 1, topThree: 1, anywhere: 1, count: 40))
        XCTAssertGreaterThanOrEqual(score.topThree, 33, "\(score)\n" + problems.joined(separator: "\n"))
    }

    // MARK: Parts of it

    private func ids(_ query: String, in documents: [SearchDocument]) -> [String] {
        let titles = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.title) })
        return SearchIndex(documents).search(query).compactMap { titles[$0] }
    }

    private func save(_ title: String, _ caption: String = "", author: String = "", picture: PictureWords = PictureWords(), at date: Date = .distantPast) -> SearchDocument {
        SearchDocument(id: UUID(), category: .idea, title: title, caption: caption, author: author, picture: picture, dates: [date])
    }

    func testStems() {
        for group in [["bake", "baking", "baked", "bakes"], ["berry", "berries"], ["cookie", "cookies", "cooky"], ["roja", "rojo", "rojas", "rojos"], ["knit", "knitted", "knitting"],
                      ["run", "running"], ["flor", "flores"], ["네일", "네일을", "네일은"]] {
            XCTAssertEqual(Set(group.map(SearchWords.stem)).count, 1, "\(group.map(SearchWords.stem))")
        }
        XCTAssertNotEqual(SearchWords.stem("dress"), SearchWords.stem("dresser"))
    }

    func testTypos() {
        func typos(_ a: String, _ b: String) -> Int? { SearchWords.typos(SearchWords.letters(a), SearchWords.letters(b), atMost: 2) }
        XCTAssertEqual(typos("lemon", "lemon"), 0)
        XCTAssertEqual(typos("lemno", "lemon"), 1, "swapped")
        XCTAssertEqual(typos("떡복이", "떡볶이"), 1)
        XCTAssertNil(typos("lemon", "melted"))
        XCTAssertNil(typos("", "a"))
    }

    func testANailIsNotTheWordForA() {
        let saves = [save("Una mesa para dos"), save("Uñas rojas")]
        for query in ["uñas", "uña", "unas", "네일", "nails"] { XCTAssertEqual(ids(query, in: saves), ["Uñas rojas"], query) }
    }

    func testRareWordsAndTitlesCountForMore() {
        XCTAssertEqual(ids("lemon cake", in: [save("Carrot cake"), save("Chocolate cake"), save("Lemon cake"), save("Plum cake", "with lemon")]).first, "Lemon cake")
        XCTAssertEqual(ids("lemon", in: [save("Dinner", "orzo with lemon"), save("Lemon bars")]), ["Lemon bars", "Dinner"])
    }

    /// Nobody writes "food" under a recipe, but people look for it that way.
    func testEverydayWordsFindAKindOfThing() {
        func item(_ category: ItemCategory, _ title: String, _ caption: String = "", details: [String] = []) -> SearchDocument {
            SearchDocument(id: UUID(), category: category, title: title, caption: caption, details: details, dates: [.distantPast])
        }
        let saves = [item(.recipe, "Lemon orzo"), item(.recipe, "Brown butter cookies"), item(.place, "Lilia", details: ["Italian restaurant", "Brooklyn"]), item(.place, "Joe’s"),
                     item(.place, "The Frick", details: ["Museum"]), item(.product, "Linen shirt"), item(.trip, "Kyoto in 5 days"), item(.idea, "Knit scarf"),
                     item(.idea, "Desk", "the best food for thought")]
        for word in ["food", "comida", "eat"] {
            XCTAssertEqual(Set(ids(word, in: saves)).subtracting(["Desk"]), ["Lemon orzo", "Brown butter cookies", "Lilia", "Joe’s"], word)
        }
        XCTAssertEqual(ids("food", in: saves).first, "Desk", "it says so itself")
        for word in ["dinner", "cena"] { XCTAssertEqual(ids(word, in: saves), ["Lemon orzo"], word) }
        XCTAssertEqual(ids("restaurants", in: saves), ["Lilia", "Joe’s"], "the one that says so first")
        for word in ["buy", "shop"] { XCTAssertEqual(ids(word, in: saves), ["Linen shirt"], word) }
        XCTAssertEqual(ids("vacation", in: saves), ["Kyoto in 5 days"])
        // Words that merely look alike don't bring up a whole kind.
        for word in ["seafood", "foot", "oatmeal", "heat"] { XCTAssertEqual(ids(word, in: saves).filter { $0 != "Desk" }, [], word) }
    }

    /// Most places people save are for eating, but one that says nothing of its kind comes after those that do, even by name.
    func testAPlaceOfUnknownKindIsNotPutWithRestaurants() {
        func place(_ title: String, daysAgo: Double) -> SearchDocument {
            SearchDocument(id: UUID(), category: .place, title: title, dates: [Date().addingTimeInterval(-daysAgo * 86_400)])
        }
        let saves = [place("City Dental", daysAgo: 1), place("Joe’s Pizza", daysAgo: 300)]
        for word in ["food", "restaurant", "eat"] { XCTAssertEqual(ids(word, in: saves), ["Joe’s Pizza", "City Dental"], word) }
    }

    /// "Ana" is a person, not the middle of "banana". Three letters count where a word begins; longer ones anywhere in it.
    func testAShortWordIsNotFoundInTheMiddleOfOthers() {
        let saves = [save("Pasta for Ana"), save("Banana bread"), save("IANA time zones"), save("Anatomy sketches")]
        XCTAssertEqual(Set(ids("ana", in: saves)), ["Pasta for Ana", "Anatomy sketches"])
        XCTAssertEqual(ids("ana", in: saves).first, "Pasta for Ana")
        XCTAssertEqual(ids("anana", in: saves), ["Banana bread"])
    }

    func testNewestFirstWhenNothingElseTellsThemApart() {
        let now = Date()
        let saves = (0..<5).map { save("Lemon bars", "\($0)", at: now.addingTimeInterval(Double(-$0) * 20 * 86_400)) }
        let index = SearchIndex(saves.shuffled())
        XCTAssertEqual(index.search("lemon", now: now), saves.map(\.id))
        XCTAssertEqual(index.search("  ", now: now), saves.map(\.id), "everything for nothing")
    }

    func testWhileTyping() {
        let saves = [save("Restaurant week"), save("Green sofa"), save("가을 네일")]
        for query in ["r", "res", "restaur"] { XCTAssertEqual(ids(query, in: saves).first, "Restaurant week", query) }
        XCTAssertEqual(ids("네이", in: saves).first, "가을 네일", "the last letter isn't finished")
    }

    func testWordsWrittenTogetherOrApart() {
        let saves = [save("Sunscreen for daily use"), save("Green sofa"), save("초록 소파")]
        XCTAssertEqual(ids("sun screen", in: saves).first, "Sunscreen for daily use")
        XCTAssertEqual(ids("greensofa", in: saves).first, "Green sofa")
        XCTAssertEqual(ids("초록소파", in: saves).first, "초록 소파")
    }

    func testWhoPostedIt() {
        let saves = [save("One", author: "@cookwithjamie"), save("Two", author: "@pages.and_paws")]
        for query in ["@cookwithjamie", "jamie"] { XCTAssertEqual(ids(query, in: saves), ["One"], query) }
        for query in ["pagesandpaws", "pages.and.paws", "pages and paws"] { XCTAssertEqual(ids(query, in: saves), ["Two"], query) }
    }

    /// Whatever the old search found by a whole word is still found.
    func testNothingThatUsedToBeFoundIsLost() {
        var lost: [String] = []
        for save in SearchLibrary.saves {
            for word in [save.title, save.author, save.parts.last ?? "", save.note, save.caption, save.collection].flatMap(SearchWords.split) where word.count > 2 && !SearchWords.empty.contains(word) {
                if !Self.new(word).contains(save.key) { lost.append("\(save.key) \(word)") }
            }
        }
        XCTAssertEqual(lost, [])
    }

    func testNonsenseFindsNothing() {
        for query in ["zxqwvk", "🦖", "?!", "ㅋㅋㅋㅋ"] { XCTAssertEqual(Self.new(query), [], query) }
        XCTAssertEqual(Self.new("🍒"), ["n8"])
        XCTAssertEqual(ids("lemon", in: []), [])
    }

    func testChangesAreTakenIn() {
        var first = save("Lemon bars"), second = save("Orzo")
        var index = SearchIndex([first, second])
        first.title = "Plum tart"
        index.update([first, second])
        XCTAssertEqual(index.search("lemon"), [])
        XCTAssertEqual(index.search("plum"), [first.id])
        index.update([first])
        XCTAssertEqual(index.search("orzo"), [])
        XCTAssertEqual(index.count, 1)
        for number in 0..<300 {
            second.title = "Orzo \(number)"
            index.update([first, second])
        }
        XCTAssertEqual(index.search("orzo"), [second.id])
        XCTAssertEqual(index.search("").count, 2)
    }

    func testDates() throws {
        let calendar = SearchLibrary.calendar, dates = SearchDates(now: SearchLibrary.now, calendar: calendar)
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day))! }
        func find(_ text: String) -> SearchDates.Found? { dates.find(in: SearchWords.folded(text)) }
        for (texts, start, end) in [
            (["yesterday", "ayer", "어제"], day(2026, 12, 14), day(2026, 12, 15)),
            (["last week", "la semana pasada", "지난주에"], day(2026, 12, 6), day(2026, 12, 13)),
            (["last weekend", "지난 주말", "fin de semana pasado"], day(2026, 12, 12), day(2026, 12, 14)),
            (["last month", "el mes pasado", "지난달", "저번 달에", "from november", "noviembre", "11월"], day(2026, 11, 1), day(2026, 12, 1)),
            (["last year", "el año pasado", "작년"], day(2025, 1, 1), day(2026, 1, 1)),
            (["last summer", "verano pasado", "지난 여름"], day(2026, 6, 1), day(2026, 9, 1)),
            // Typed in December, so this winter has only just begun.
            (["last winter"], day(2025, 12, 1), day(2026, 3, 1)),
            (["in may", "last may", "5월"], day(2026, 5, 1), day(2026, 6, 1)),
            (["march 2024", "marzo de 2024", "2024년 3월"], day(2024, 3, 1), day(2024, 4, 1)),
        ] {
            for text in texts { XCTAssertEqual(find(text)?.interval, DateInterval(start: start, end: end), text) }
        }
        XCTAssertTrue(try XCTUnwrap(find("two weeks ago")).interval.contains(day(2026, 12, 1)))
        XCTAssertTrue(try XCTUnwrap(find("hace 3 meses")).interval.contains(day(2026, 9, 15)))
        XCTAssertTrue(try XCTUnwrap(find("2주 전")).interval.contains(day(2026, 12, 1)))
        XCTAssertEqual(find("that cafe from last month")?.rest.split(separator: " "), ["that", "cafe", "from"])
        for text in ["may be good", "march playlist", "mayo", "summer dress", "winter coat", "week night dinner", "10 minute core", "2025", "today", "오늘의집"].filter({ $0 != "today" }) { XCTAssertNil(find(text), text) }
    }

    /// "Last" is the one that's over, also while another of its kind is going on.
    func testLastSeasonIsTheOneThatEnded() {
        let calendar = SearchLibrary.calendar
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day))! }
        for (now, text, start, end) in [
            (day(2026, 12, 15), "last winter", day(2025, 12, 1), day(2026, 3, 1)),
            (day(2027, 1, 10), "지난 겨울", day(2025, 12, 1), day(2026, 3, 1)),
            (day(2026, 7, 10), "last summer", day(2025, 6, 1), day(2025, 9, 1)),
            (day(2026, 7, 10), "verano pasado", day(2025, 6, 1), day(2025, 9, 1)),
            (day(2026, 7, 10), "last spring", day(2026, 3, 1), day(2026, 6, 1)),
            // Last year's, even once this year's is over.
            (day(2026, 12, 15), "작년 여름", day(2025, 6, 1), day(2025, 9, 1)),
        ] {
            let found = SearchDates(now: now, calendar: calendar).find(in: SearchWords.folded(text))
            XCTAssertEqual(found?.interval, DateInterval(start: start, end: end), text)
        }
    }

    func testSeasonsWithTheirYearAndHolidays() {
        let calendar = SearchLibrary.calendar
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day))! }
        func find(_ text: String, on now: Date) -> SearchDates.Found? { SearchDates(now: now, calendar: calendar).find(in: SearchWords.folded(text)) }
        let now = day(2026, 12, 15)
        for (texts, start, end) in [
            (["summer 2025", "in summer 2025", "summer of 2025", "verano de 2025", "2025년 여름"], day(2025, 6, 1), day(2025, 9, 1)),
            (["before christmas last year", "last year before christmas", "antes de navidad del año pasado", "작년 크리스마스 전"], day(2025, 11, 1), day(2025, 12, 25)),
            // Easter was 5 April 2026 and 20 April 2025: two weeks either side.
            (["around easter", "por semana santa", "부활절 무렵"], day(2026, 3, 22), day(2026, 4, 20)),
            (["around easter last year", "around easter 2025"], day(2025, 4, 6), day(2025, 5, 5)),
        ] {
            for text in texts { XCTAssertEqual(find(text, on: now)?.interval, DateInterval(start: start, end: end), text) }
        }
        XCTAssertEqual(find("that sofa from summer 2025", on: now)?.rest.split(separator: " "), ["that", "sofa"])
        // Before this year's Easter has come, it was last year's.
        XCTAssertEqual(find("around easter", on: day(2026, 2, 1))?.interval.start, day(2025, 4, 6))
        for text in ["easter eggs", "christmas cookies", "gifts before christmas", "summer 2025x"] { XCTAssertNil(find(text, on: now)?.interval, text) }
    }

    func testOnlyADateListsWhatWasSavedThen() {
        let found = Self.new("last week")
        XCTAssertEqual(Set(found), Set(SearchLibrary.saves.filter { (3...9).contains($0.daysAgo) }.map(\.key)))
    }

    func testPicturesAreReadWhenThePhoneCanSpareIt() {
        func rest(charging: Bool = false, battery: Double = 0.8, saving: Bool = false, hot: Bool = false) -> Double? {
            PictureReadingPace.rest(isCharging: charging, battery: battery, isSavingPower: saving, isHot: hot)
        }
        XCTAssertEqual(rest(), 1)
        XCTAssertEqual(rest(battery: -1), 1, "unknown, as in the simulator")
        XCTAssertNil(rest(battery: 0.2))
        XCTAssertEqual(rest(charging: true, battery: 0.2), 0.1)
        XCTAssertNil(rest(charging: true, hot: true))
        XCTAssertNil(rest(saving: true))
    }

    func testColorNames() {
        func picture(_ inside: (UInt8, UInt8, UInt8), on outside: (UInt8, UInt8, UInt8), size: Int) -> [String] {
            var pixels: [UInt8] = []
            for y in 0..<32 { for x in 0..<32 {
                let isInside = abs(x - 16) < size && abs(y - 16) < size
                let color = isInside ? inside : outside
                pixels += [color.0, color.1, color.2, 255]
            } }
            return PictureWords.colors(of: pixels, width: 32, height: 32)
        }
        let skin: (UInt8, UInt8, UInt8) = (224, 180, 150)
        XCTAssertTrue(picture((40, 160, 70), on: skin, size: 5).contains("green"), "small, but it stands out")
        XCTAssertFalse(picture((40, 160, 70), on: skin, size: 1).contains("green"))
        for (color, name) in [((200, 30, 40), "red"), ((250, 140, 20), "orange"), ((245, 215, 60), "yellow"), ((30, 90, 200), "blue"), ((130, 60, 190), "purple"),
                              ((245, 120, 180), "pink"), ((110, 70, 40), "brown"), ((15, 15, 18), "black"), ((250, 250, 248), "white"), ((130, 130, 132), "gray"), ((225, 210, 185), "beige")] as [((UInt8, UInt8, UInt8), String)] {
            XCTAssertEqual(picture(color, on: color, size: 1), [name])
        }
        XCTAssertEqual(PictureWords.colors(of: [], width: 32, height: 32), [])
    }

    // MARK: Speed

    /// Debug builds are many times slower than what people get, so these only catch something going badly wrong.
    func testFiveThousandSavesAreQuick() {
        let syllables = ["ka", "lo", "mi", "ten", "sur", "bel", "nor", "qui", "ras", "vem", "do", "phi"]
        func word(_ n: Int) -> String { syllables[n % 12] + syllables[n / 12 % 12] + syllables[n / 144 % 12] }
        let documents = (0..<5000).map { number -> SearchDocument in
            let save = SearchLibrary.saves[number % 300]
            let more = (0..<30).map { word((number * 31 + $0 * 977) % 20_000) }.joined(separator: " ")
            return SearchDocument(id: UUID(), category: save.category, title: save.title, caption: save.caption + " " + more, author: save.author, details: save.parts,
                                  dates: [save.date])
        }
        var start = Date()
        let index = SearchIndex(documents)
        let building = Date().timeIntervalSince(start)
        var slowest = 0.0, total = 0.0
        for search in Self.searches + Self.unseen {
            start = Date()
            _ = index.search(search.words)
            let time = Date().timeIntervalSince(start)
            slowest = max(slowest, time)
            total += time
        }
        print("SPEED building \(building) s, a search \(total / 100 * 1000) ms, the slowest \(slowest * 1000) ms")
        XCTAssertLessThan(building, 60)
        XCTAssertLessThan(slowest, 2)
    }

    func testEnormousTextIsQuick() {
        let start = Date()
        let index = SearchIndex([save(String(repeating: "네일", count: 50_000), String(repeating: "nail ", count: 200_000))])
        _ = index.search(String(repeating: "네일 nail ", count: 50_000))
        // Seconds on a fast Mac, half a minute on GitHub's. Getting stuck would take far longer.
        XCTAssertLessThan(Date().timeIntervalSince(start), 60)
    }
}
