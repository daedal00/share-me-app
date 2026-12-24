import XCTest
@testable import ShareMeKit

/// Saves, searches and problems from an independent review of search. The reviewer, another AI assistant, wrote them
/// without having seen the lists of words search knows, or its tests.
final class SearchReviewTests: XCTestCase {
    private typealias Search = SearchTests.Search
    private let now = ISO8601DateFormatter().date(from: "2026-12-24T17:00:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    /// key | category | title | caption | note | author | details; | collections; | things, ; colors | days ago
    private static let library = """
    chromenails|idea|Chrome French tips|Chrome French tips on almond nails ✨ #nails #nailinspo||@glossbyrae||Nails|hand,finger;pink|5
    catnail|idea|Reel from Instagram||for march appt with Dani|@pawpolish||Nails|hand;black,yellow|20
    redset|idea|Cherry red gel set|short squoval, OPI Big Apple Red||@nailbar.jo||Nails|hand;red|40
    auranail|idea|Aura nails|airbrushed lilac aura #auranails|||||hand;purple|60
    bridalnail|idea|Bridal set|soft white with tiny pearls for the big day|for Priya's wedding|@tipsy.nails||||90
    salon|place|Rosé Nail Studio|gel x from $65, walk ins ok||@rosenailstudio|Los Angeles;Nail salon;621 S Western Ave|||12
    polish|product|Olive & June Quick Dry|dries in a minute|||Target;$9|||70
    pc1|idea|Hanni PC Get Up ver.|WTS photocard newjeans hanni|have|@kpoptrades||Photocards|person|3
    pc2|idea|Wonyoung selfie card|ive love dive album pull|want, max $20|||Photocards|person|8
    pc3|idea|Stray Kids Felix polaroid|ISO felix polaroid 5-star|||| Photocards|person;blue|15
    binder|product|A5 photocard binder|holds 200 cards, clear sleeves|||Daiso;$12|||30
    lightstick|product|Carat bong v3|seventeen official light stick|||Weverse Shop;$58|||45
    ticket|idea|SEVENTEEN tour dates|Oakland Coliseum Oct 12 presale code inside|set alarm|||||110
    hanbok|idea|지수 한복 화보|블랙핑크 지수 한복 스타일||||| dress|33
    dance|idea|Magnetic dance tutorial|ILLIT magnetic mirrored slow||@dancewithmia|||person|22
    bigsur|place|McWay Falls|waterfall on the beach, 5 min walk||@calicoast|Big Sur;Viewpoint|Coast with Sam|waterfall,beach;blue|10
    motel|place|Madonna Inn|pink rooms and the famous steak house|stay night 2|| San Luis Obispo;Hotel|Coast with Sam|building;pink|11
    taco|place|Lilly's Taqueria|get the asada||@eaterla|Santa Barbara;Mexican restaurant|Coast with Sam|food|11
    redwood|place|Pfeiffer Big Sur|redwood hike easy loop|||Big Sur;State park|Coast with Sam|tree,forest;green|9
    hwy1|trip|3 days on Highway 1|Monterey, Big Sur, Cambria||@roadtripjen|Monterey;Big Sur;Cambria|||50
    gas|idea|Cheap gas trick on road trips|use costco on the way out|||||car|52
    playlist|idea|Windows down playlist|songs for driving at sunset||| ||sunset;orange|51
    apt1|place|2BR in Echo Park|$2,850, in-unit laundry, cats ok, open house Sunday||@la.rentals|Echo Park;Apartment|Apartments|living_room|2
    apt2|place|Sunny studio near the lake|hardwood floors, no parking, $1,900|landlord Mike 555-0142||Oakland;Studio|Apartments|room,window|4
    apt3|idea|Loft with exposed brick|dogs allowed, rooftop, downtown|| @loftfinder||Apartments|interior;brown|6
    lease|idea|10 things to check before you sign a lease|water pressure, outlets, mold|||||document|7
    sofa|product|Green velvet couch|mid century, 84 inches|measure the door first||Article;$1,299|||18
    rug|product|Washable rug 5x7||||Ruggable;$189||rug;beige|19
    lamp|product|Mushroom lamp|| ||IKEA;$25||lamp;white|21
    desk|idea|Tiny desk corner|small space home office setup||| ||desk,computer|25
    coat|product|Long camel coat|wool blend, runs large|size S||Aritzia;$298|Clothes|coat;brown|14
    boots|product|Black knee high boots||||Zara;$119|Clothes|footwear;black|16
    dress|product|Linen midi dress|wedding guest fit||@styledbyno|Reformation;$248|Clothes|dress;green|80
    jeans|product|Baggy jeans that fit petites|5'2 approved|||Abercrombie;$90|Clothes|pants;blue|85
    puffer|idea|How to wash a puffer jacket|tennis balls in the dryer|||||jacket|88
    thrift|place|Wasteland|best vintage on Melrose|||Los Angeles;Thrift store|||95
    orzo|recipe|One-pan lemon orzo|orzo, chicken broth, parmesan, spinach||@thefeedfeed|||food|13
    ramen|recipe|10 minute spicy ramen|instant noodles, gochujang, egg||@seoulful.eats|||food|17
    cookies|recipe|Brown butter cookies|flour, brown sugar, chocolate chips|gluten free swap?||||food|200
    cafe|place|Stereoscope Coffee|quiet, good wifi, plenty of outlets|||Los Angeles;Cafe|||24
    gift|product|Birthstone necklace||mom's birthday||Mejuri;$150||jewelry;yellow|130
    book|idea|Tomorrow, and Tomorrow, and Tomorrow|booktok made me read it, cried||@pages.and.paws|||book|140
    workout|idea|Glute day, no equipment|3 rounds of 15||@liftwithlo|||person|150
    dogtrick|idea|Teach your puppy to stay|start with 3 seconds||@goodboyacademy|||dog|160
    haircut|idea|Butterfly layers|ask for long curtain bangs||@hairbyoli|||hair;brown|27
    tattoo|idea|Fine line wrist tattoo|tiny wildflowers||@inkbysol|||arm|170
    plant|idea|Why your monstera has yellow leaves|overwatering mostly|||||plant;green|180
    money|idea|How I saved $10k in a year|envelopes and a HYSA|||||document|190
    passport|idea|Renew your passport online|takes 4 weeks|||||document|210
    """

    private static let searches: [Search] = [
        Search("review", "french tips", "chromenails"),
        Search("review", "cat nails", "catnail"),
        Search("review", "dani appointment", "catnail"),
        Search("review", "red manicure", "redset"),
        Search("review", "purple nails", "auranail"),
        Search("review", "wedding nails", "bridalnail"),
        Search("review", "nail place in koreatown", "salon"),
        Search("review", "nail salon", "salon"),
        Search("review", "hanni card", "pc1"),
        Search("review", "photocards i want", "pc2"),
        Search("review", "skz", "pc3"),
        Search("review", "something to keep my cards in", "binder"),
        Search("review", "svt lightstick", "lightstick"),
        Search("review", "concert presale", "ticket"),
        Search("review", "jisoo hanbok", "hanbok"),
        Search("review", "choreography", "dance"),
        Search("review", "waterfall", "bigsur"),
        Search("review", "hotel for the coast trip", "motel"),
        Search("review", "where to eat in santa barbara", "taco"),
        Search("review", "tacos", "taco"),
        Search("review", "easy hike", "redwood"),
        Search("review", "songs for the drive", "playlist"),
        Search("review", "pet friendly apartment", "apt1", "apt3"),
        Search("review", "apartment under 2000", "apt2"),
        Search("review", "landlord phone number", "apt2"),
        Search("review", "washer dryer", "apt1"),
        Search("review", "green sofa", "sofa"),
        Search("review", "carpet", "rug"),
        Search("review", "winter jacket", "coat", "puffer"),
        Search("review", "black shoes", "boots"),
        Search("review", "what to wear to a wedding", "dress"),
        Search("review", "secondhand clothes", "thrift"),
        Search("review", "place to work with wifi", "cafe"),
        Search("review", "present for mom", "gift"),
        Search("review", "zara", "boots"),
        Search("review", "noodels", "ramen"),
        Search("review", "bangs", "haircut"),
        Search("review", "fideos", "ramen"),
        Search("review", "아파트", "apt1", "apt2", "apt3"),
        Search("review", "dog training", "dogtrick"),
    ]

    private static let freshLibrary = """
    gelx|idea|Milky white gel x|coffin shape, tiny gold stars|ask for Jenny|@nailsbyjen||Prom nails|hand;white|6
    toes|idea|Beach vacation pedi|coral with a daisy|||||foot;orange|45
    karina|idea|Karina Armageddon pob|aespa pob, WTT for winter|have two|||aespa|person|4
    album|product|Golden (Jungkook) album|sealed, shine ver.|||Target;$22|Kpop|cd|28
    yongbok|idea|용복 포토카드|스트레이키즈 필릭스|구해요|||Kpop|person|9
    gwell|place|Grand Wailea|kids pool and lazy river||@mauiwithkids|Wailea;Hotel;Maui|Hawaii in April||12
    snorkel|idea|Best snorkeling on Maui|Molokini early, bring reef safe sunscreen||||Hawaii in April|ocean;blue|13
    poke|place|Tamura's|ahi poke by the pound, cash only|||Kihei;Fish market|Hawaii in April|food|13
    condo|place|1 bed 1 bath with balcony|$2,300 plus utilities, gym, near the L train|call Tues|@brooklynrents|Bushwick;Apartment|||3
    room|idea|Roommate wanted Astoria|$1,150, female only, no smokers||||||8
    bench|product|Entryway bench with shoe storage||||Wayfair;$140|||22
    tile|idea|Zellige backsplash|renter friendly peel and stick version||||Kitchen reno|kitchen;green|31
    blazer|product|Oversized grey blazer|interview fit|||Uniqlo;$60||jacket;gray|19
    loafers|product|Chunky loafers|true to size, comfy all day|||Dr. Martens;$150||footwear;black|18
    bday|idea|Dinosaur cake|4th birthday, buttercream||@cakesbytae|||cake;green|55
    kimchi|recipe|Kimchi fried rice|day old rice, spam, egg|dad's favorite||||food|65
    salad|recipe|Crunchy cucumber salad|sesame oil, chili crisp|||||food;green|66
    curl|idea|Heatless curls overnight|use a robe belt||||||72
    stretch|idea|Fix your lower back pain|5 minutes every morning||@physiomax||||77
    vinyl|place|Amoeba Music|used records, huge jazz section|||Hollywood;Record store|||100
    camp|idea|Tent setup for two|Joshua Tree in October, gets cold at night|||||tent|90
    resume|idea|Resume mistakes|recruiter explains, one page only|||||document|120
    """

    private static let freshSearches: [Search] = [
        Search("fresh", "prom", "gelx"), Search("fresh", "pedicure", "toes"), Search("fresh", "star nails", "gelx"), Search("fresh", "karina photocard", "karina"),
        Search("fresh", "felix", "yongbok"), Search("fresh", "bts album", "album"), Search("fresh", "hawaii hotel", "gwell"),
        Search("fresh", "april trip", "gwell", "snorkel", "poke"), Search("fresh", "where to eat in maui", "poke"), Search("fresh", "brooklyn apartment", "condo"),
        Search("fresh", "rent under 1500", "room"), Search("fresh", "shoe rack", "bench"), Search("fresh", "kitchen tiles", "tile"),
        Search("fresh", "job interview outfit", "blazer"), Search("fresh", "kids birthday cake", "bday"), Search("fresh", "arroz", "kimchi"),
        Search("fresh", "curly hair without heat", "curl"), Search("fresh", "back stretches", "stretch"), Search("fresh", "record shop", "vinyl"), Search("fresh", "camping", "camp"),
    ]

    private func document(_ title: String, _ caption: String = "", note: String = "", details: [String] = [], in collections: [String] = [], things: [String] = [],
                          daysAgo: Double = 10) -> SearchDocument {
        SearchDocument(id: UUID(), category: .idea, platform: .instagram, title: title, caption: caption, note: note, details: details, collections: collections,
                       picture: PictureWords(things: things), dates: [now.addingTimeInterval(-daysAgo * 86_400)])
    }

    private func find(_ query: String, in documents: [SearchDocument], among: [SearchDocument]? = nil) -> [String] {
        let titles = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.title) })
        return SearchIndex(documents).search(query, among: among.map { Set($0.map(\.id)) }, now: now, calendar: calendar).map { titles[$0]! }
    }

    /// "Food" and "December" fit every one of them, so those that say what they are come first, however new the others are.
    func testSavesWithoutANameComeAfterThoseWithOne() {
        func only(_ link: String, as category: ItemCategory, note: String? = nil, in collections: [String] = [], daysAgo: Double) -> SearchDocument {
            let item = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/\(link)/")), metadata: nil, categoryOverride: category)
            return SearchDocument(id: UUID(), item: item, note: note, collections: collections, picture: PictureWords(things: ["food"]), dates: [now.addingTimeInterval(-daysAgo * 86_400)])
        }
        func first(_ query: String, _ documents: [SearchDocument]) -> [UUID] { SearchIndex(documents).search(query, now: now, calendar: calendar) }
        let soup = ParsedItem(category: .recipe, title: "Lentil soup", platform: .instagram, rawText: "Lentils, carrots and cumin")
        let named = SearchDocument(id: UUID(), item: soup, note: nil, collections: ["Weeknights"],
                                   picture: PictureWords(things: ["food"]), dates: [now.addingTimeInterval(-6 * 86_400)])
        let blank = only("C5one", as: .recipe, in: ["Weeknights"], daysAgo: 0), other = only("C5two", as: .recipe, in: ["Weeknights"], daysAgo: 1)
        XCTAssertTrue(blank.isUnnamed)
        XCTAssertFalse(named.isUnnamed)
        for query in ["food", "recipe", "instagram", "weeknights", "this month", "recipe this month"] {
            XCTAssertEqual(first(query, [blank, other, named]), [named.id, blank.id, other.id], query)
        }
        // Its own words count like anyone's.
        let noted = only("C5three", as: .recipe, note: "Pasta for Ana", daysAgo: 0)
        let pasta = SearchDocument(id: UUID(), item: ParsedItem(category: .recipe, title: "Weeknight dinner", platform: .instagram, rawText: "Pasta and peas"), note: nil, collections: [],
                                   dates: [now.addingTimeInterval(-6 * 86_400)])
        XCTAssertEqual(first("pasta", [pasta, noted]), [noted.id, pasta.id])
        XCTAssertEqual(first("ana", [named, blank, noted]).first, noted.id)
    }

    /// Before anything was changed for them, 32 of these 40 were in the first three (80%), and 28 of those were first.
    /// That's still the best guess at how search does with words it wasn't made for.
    func testReviewersSearches() {
        var keys: [UUID: String] = [:]
        let documents = Self.library.split(separator: "\n").map { line -> SearchDocument in
            let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            func list(_ text: String, _ separator: Character = ";") -> [String] { text.split(separator: separator).map(String.init) }
            let picture = fields[8].split(separator: ";", omittingEmptySubsequences: false).map { list(String($0), ",") }
            let document = SearchDocument(id: UUID(), category: ItemCategory(rawValue: fields[1])!, platform: fields[1] == "product" ? .web : .instagram, title: fields[2],
                                          caption: fields[3], note: fields[4], author: fields[5], details: list(fields[6]), collections: list(fields[7]),
                                          picture: PictureWords(things: picture.first ?? [], colors: picture.count > 1 ? picture[1] : []),
                                          dates: [now.addingTimeInterval(-Double(fields[9])! * 86_400)])
            keys[document.id] = fields[0]
            return document
        }
        let index = SearchIndex(documents)
        let (score, problems) = SearchTests.score(Self.searches) { index.search($0, now: now, calendar: calendar).map { keys[$0]! } }
        XCTAssertEqual(documents.count, 49)
        XCTAssertGreaterThanOrEqual(score.topThree, 38, "\(score)\n" + problems.joined(separator: "\n"))
    }

    // MARK: Nothing that fits is left out

    func testOneGoodMatchDoesNotHideOthers() {
        let clothes = [document("Reel A", "linen midi dress"), document("Reel B", "baggy jeans"), document("Reel C", "wool coat, camel"), document("Reel D", things: ["dress"])]
        XCTAssertEqual(find("clothes", in: clothes).count, 4)
        let more = find("clothes", in: clothes + [document("How to fold clothes")])
        XCTAssertEqual(more.count, 5)
        XCTAssertEqual(more.first, "How to fold clothes")

        let cards = [document("Reel A", "my #photocard wall"), document("Reel B", "photocards pull"), document("Reel C", "tour dates")]
        XCTAssertEqual(Set(find("card", in: cards + [document("Gift card tricks")])), ["Gift card tricks", "Reel A", "Reel B"])
        let nails = [document("Reel A", "manicure ideas"), document("Reel B", things: ["nail_polish"]), document("Nails inspo")]
        XCTAssertEqual(find("nails", in: nails).count, 3)
        XCTAssertEqual(find("nails inspo", in: nails), ["Nails inspo"], "the others only have one of the words")
    }

    func testCollectionIsSearchedOnItsOwn() {
        let inside = [document("Reel A", "wild flowers"), document("Reel B", "a long drive")]
        let all = inside + (0..<30).map { document("Beach flowers \($0)", "beach flowers") }
        // It has only half of what was typed, which isn't enough next to the others.
        XCTAssertFalse(find("beach flowers", in: all).contains("Reel A"))
        XCTAssertEqual(find("beach flowers", in: all, among: inside), ["Reel A"])
        XCTAssertEqual(find("", in: all, among: inside).count, 2)
        XCTAssertEqual(find("flowers", in: all, among: []), [])
    }

    // MARK: A month can be when it was saved, or what it's about

    func testMonthsAreWordsToo() {
        let saves = [document("Bridesmaids", "", in: ["Nails for June"], daysAgo: 5), document("Red gel", "", in: ["Nails for June"], daysAgo: 5), document("Old nails", "nails", daysAgo: 190),
                     document("Tour", "Oakland October 12", daysAgo: 110), document("Presale", "Oct 14", daysAgo: 200), document("Cookies", "for december 24", daysAgo: 380),
                     document("Novel", "Beautiful World, set in April", daysAgo: 400), document("Lamp", daysAgo: 60)]
        for query in ["nails for june", "june nails", "네일 6월", "uñas junio"] {
            let found = find(query, in: saves)
            XCTAssertEqual(Set(found.prefix(2)), ["Bridesmaids", "Red gel"], query)
            XCTAssertEqual(Set(found), ["Bridesmaids", "Red gel", "Old nails"], query)
        }
        for query in ["october", "octubre", "10월"] { XCTAssertEqual(Set(find(query, in: saves)), ["Tour", "Presale", "Lamp"], query) }
        XCTAssertEqual(find("april", in: saves), ["Novel"])
        XCTAssertEqual(find("december 24", in: saves).first, "Cookies")
        XCTAssertEqual(find("last month", in: saves), [])
    }

    /// Naming the month counts as having one of the words.
    func testMonthsCountOnTheirOwn() {
        let hawaii = [document("Grand Wailea", in: ["Hawaii in April"]), document("Molokini", in: ["Hawaii in April"]), document("Lamp")]
        XCTAssertEqual(Set(find("april trip", in: hawaii)), ["Grand Wailea", "Molokini"])
        XCTAssertEqual(find("october trip", in: [document("Oakland", "October 12", in: ["Tour"]), document("Lamp", daysAgo: 70)]), ["Oakland"])
        XCTAssertEqual(find("viaje de octubre", in: [document("Oakland", "October 12", in: ["Tour"]), document("Lamp")]), ["Oakland"])

        let lisbon = [document("Pastel shop", in: ["Lisbon in May"]), document("Lisbon tram", daysAgo: 220), document("Desk lamp", "you may like this")]
        XCTAssertEqual(find("lisbon in may", in: lisbon), ["Pastel shop", "Lisbon tram"])
        XCTAssertEqual(find("zzyzx in may", in: lisbon), ["Pastel shop"], "not the one that only says it may be liked")
        // Saved in March isn't the same as being about March, but it's still found.
        XCTAssertEqual(find("nails from march", in: [document("Red gel", in: ["Nails for March"]), document("Gel set", "nails", daysAgo: 285)]), ["Red gel", "Gel set"])
    }

    /// Written by the same reviewer, before looking at the search code: 22 more saves, and 20 searches for them.
    func testFreshSearches() {
        let library = Self.freshLibrary.split(separator: "\n").map { line -> (key: String, document: SearchDocument) in
            let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            func list(_ text: String, _ separator: Character = ";") -> [String] { text.split(separator: separator).map(String.init) }
            let picture = fields[8].split(separator: ";", omittingEmptySubsequences: false).map { list(String($0), ",") }
            return (fields[0], SearchDocument(id: UUID(), category: ItemCategory(rawValue: fields[1])!, platform: fields[1] == "product" ? .web : .instagram, title: fields[2],
                                              caption: fields[3], note: fields[4], author: fields[5], details: list(fields[6]), collections: list(fields[7]),
                                              picture: PictureWords(things: picture.first ?? [], colors: picture.count > 1 ? picture[1] : []),
                                              dates: [now.addingTimeInterval(-Double(fields[9])! * 86_400)]))
        }
        let keys = Dictionary(uniqueKeysWithValues: library.map { ($0.document.id, $0.key) })
        let index = SearchIndex(library.map(\.document))
        let (score, problems) = SearchTests.score(Self.freshSearches) { index.search($0, now: now, calendar: calendar).map { keys[$0]! } }
        XCTAssertEqual(library.count, 22)
        XCTAssertGreaterThanOrEqual(score.topThree, 18, "\(score)\n" + problems.joined(separator: "\n"))
        XCTAssertTrue(Set(index.search("april trip", now: now, calendar: calendar).map { keys[$0]! }).isSuperset(of: ["gwell", "snorkel", "poke"]))
    }

    func testASongCalledYesterday() {
        let saves = [document("Yesterday, on guitar", daysAgo: 50), document("Lamp", daysAgo: 1), document("Rug", daysAgo: 9)]
        XCTAssertEqual(find("yesterday", in: saves), ["Lamp", "Yesterday, on guitar"])
        XCTAssertEqual(find("yesterday guitar", in: saves), ["Yesterday, on guitar"])
    }

    // MARK: K-pop

    func testNamesInBothScriptsAndShort() {
        let saves = [document("Stray Kids Felix"), document("SEVENTEEN Carat bong"), document("TOMORROW X TOGETHER Yeonjun"), document("(여자)아이들 미연 포카"), document("블랙핑크 지수"),
                     document("뉴진스 하니 포카"), document("LE SSERAFIM Kazuha"), document("BTS Jungkook"), document("aespa Karina"), document("김민규 포카"), document("윈터 직캠"),
                     document("How to wash a coat", "커피가 좋으니까 하니까 a pinch of sugar")]
        for (queries, title) in [(["skz", "스키즈", "스트레이키즈"], "Stray Kids Felix"), (["svt", "세븐틴"], "SEVENTEEN Carat bong"), (["txt", "투바투", "연준"], "TOMORROW X TOGETHER Yeonjun"),
                                 (["gidle", "g-idle", "(g)i-dle", "miyeon"], "(여자)아이들 미연 포카"), (["blackpink", "jisoo", "블핑"], "블랙핑크 지수"), (["newjeans", "hanni", "하니"], "뉴진스 하니 포카"),
                                 (["lsf", "르세라핌", "카즈하"], "LE SSERAFIM Kazuha"), (["정국", "방탄", "방탄소년단"], "BTS Jungkook"), (["에스파", "카리나"], "aespa Karina"),
                                 (["mingyu"], "김민규 포카"), (["aespa winter"], "윈터 직캠")] {
            for query in queries { XCTAssertEqual(find(query, in: saves).first, title, query) }
        }
        XCTAssertFalse(find("hanni", in: saves).contains("How to wash a coat"), "하니까 only means because")
    }

    // MARK: Anything someone might type

    func testOddSearches() {
        let saves = [document("Rosé Nail Studio", "gel x from $65"), document("Landlord", note: "Mike 555-0142"), document("A5 binder")]
        for query in ["", "   ", "💅", "?", "the", "\u{0}", "a", "S", "$", String(repeating: "nails ", count: 400)] { _ = find(query, in: saves) }
        XCTAssertEqual(find("555-0142", in: saves), ["Landlord"])
        XCTAssertEqual(find("$65", in: saves), ["Rosé Nail Studio"])
        XCTAssertEqual(find("a5", in: saves).first, "A5 binder")
        XCTAssertEqual(find("xqzv", in: saves), [])
    }
}
