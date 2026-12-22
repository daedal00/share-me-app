import XCTest
@testable import ShareMeKit

/// Pages and captions are written by strangers. Nothing in them may crash or freeze the app: a save is
/// read again at the next launch, so one bad page would do it every time.
final class HostilePageTests: XCTestCase {
    private let site = URL(string: "https://e.com/x")!

    private func read(_ html: String) -> ParsedItem {
        ExtractionPipeline.parse(input: ShareInput(url: site), metadata: HTMLMetadataParser.parse(html: html, baseURL: site))
    }

    private func page(_ json: String) -> String { "<script type=\"application/ld+json\">\(json)</script>" }

    private func assertQuick(_ name: String, within limit: TimeInterval = 1.5, line: UInt = #line, _ work: () -> Void) {
        let start = Date()
        work()
        XCTAssertLessThan(Date().timeIntervalSince(start), limit, name, line: line)
    }

    // MARK: Numbers

    func testAbsurdPricesAreLeftOut() {
        for amount in ["1e30", "inf", "-inf", "nan", "-1e30", "-5", "1e400", String(repeating: "9", count: 400)] {
            XCTAssertNil(read(page(#"{"@type":"Product","name":"Mug","offers":{"price":"\#(amount)","priceCurrency":"USD"}}"#)).details.product?.price, amount)
            XCTAssertNil(PriceFormatter.format(amount: amount, currency: "USD"), amount)
            let item = read(#"<meta property="product:price:amount" content="\#(amount)"><meta property="og:title" content="Buy this mug, on sale">"#)
            XCTAssertNil(item.details.product?.price, amount)
        }
        XCTAssertNil(read(page(#"{"@type":"Product","name":"Mug","offers":{"price":1e300}}"#)).details.product?.price)
        XCTAssertEqual(PriceFormatter.format(amount: "12.5", currency: "USD"), "$12.50")
        XCTAssertEqual(PriceFormatter.format(amount: "25000000", currency: "VND"), "25000000 VND")
        XCTAssertEqual(PriceFormatter.format(amount: "from 20", currency: nil), "from 20")
    }

    func testAbsurdDurationsAreLeftOut() {
        for total in ["P9223372036854775807D", "PT9223372036854775807H", "PT9223372036854775807M", "P384307168202282326DT99H", "PT" + String(repeating: "9", count: 400) + "M"] {
            let item = read(page(#"{"@type":"Recipe","name":"x","recipeIngredient":["1 egg"],"totalTime":"\#(total)"}"#))
            XCTAssertEqual(item.details.recipe?.ingredients, ["1 egg"])
            XCTAssertNil(item.details.recipe?.totalTime, total)
        }
        XCTAssertEqual(DurationFormatter.humanize(iso8601: "P1DT2H"), "26 hr")
    }

    func testImpossibleCoordinatesAreLeftOut() {
        for (lat, lon) in [("999", "0"), ("0", "\"nan\""), ("\"inf\"", "0"), ("-90.1", "0"), ("0", "180.5"), ("12", "null")] {
            let item = read(page(#"{"@type":"Restaurant","name":"x","geo":{"latitude":\#(lat),"longitude":\#(lon)}}"#))
            XCTAssertEqual(item.details.place?.name, "x")
            XCTAssertNil(item.details.place?.latitude, lat)
            XCTAssertNil(item.details.place?.longitude, lon)
        }
        XCTAssertNil(PlaceParser.parseMapLink(URL(string: "https://maps.apple.com/?q=x&ll=999,nan"))?.latitude)
        XCTAssertEqual(PlaceParser.parseMapLink(URL(string: "https://maps.apple.com/?q=x&ll=40.7,-73.9"))?.longitude, -73.9)
        // From a server or an older version: the rest of the details must still be stored.
        let stored = ItemDetails.decode(ItemDetails(place: PlaceDetails(name: "x", latitude: .nan, longitude: 999)).encoded())
        XCTAssertEqual(stored.place, PlaceDetails(name: "x"))
        XCTAssertEqual(ItemDetails.decode(Data(#"{"place":{"name":"x","latitude":999,"longitude":0}}"#.utf8)).place, PlaceDetails(name: "x"))
    }

    // MARK: Time

    func testHostileMarkupIsReadQuickly() {
        func fill(_ text: String) -> String { String(repeating: text, count: MetadataFetcher.maximumBytes / text.utf8.count) }
        for (name, html) in [
            ("title", fill("<title>")), ("open title", "<title>" + fill("<")), ("meta", fill("<meta ")), ("script", fill("<script ")),
            ("open JSON-LD", fill("<script type='application/ld+json'>")), ("long name", "<meta " + fill("a") + ">"),
            ("open quotes", "<meta " + fill("a=\"b\" c='") + ">"), ("spaces in a tag", "<meta a" + fill(" ") + ">"),
            ("spaced names", "<meta " + fill("a ") + ">"), ("empty JSON-LD", fill("<script type='application/ld+json'></script>")),
            ("ampersands", "<title>" + fill("&") + "</title>"), ("metas", fill("<meta name='description' content='&amp;'>")),
            ("spaces in a caption", "<meta property='og:description' content='a" + fill(" ") + "b'>"),
            ("ingredients header", "<meta property='og:description' content='recipe ingredients" + fill(" ") + "x\u{2028}y'>"),
            ("line separators", "<meta property='og:title' content='recipe ingredients" + fill("\u{2028}") + "x'>"),
        ] {
            // Unoptimized here; a phone's release build is several times faster.
            assertQuick(name, within: 5) { _ = read(html) }
        }
    }

    func testDeeplyNestedDataIsReadQuickly() {
        let deep = String(repeating: "[", count: 400) + "\"x\"" + String(repeating: "]", count: 400)
        assertQuick("name") { _ = read(page(#"{"@type":"Recipe","name":\#(deep),"recipeIngredient":\#(deep),"recipeInstructions":\#(deep)}"#)) }
        assertQuick("graph") { _ = read(page(deep)) }
    }

    func testHostileCaptionsAreReadQuickly() throws {
        let gap = String(repeating: " ", count: 19_000)
        for text in ["a\(gap)b", "recipe\ningredients\(gap)x\u{2028}y", "a" + String(repeating: "\n", count: 19_000) + "b", "1\(gap)x → y",
                     "a" + String(repeating: "\u{2028} ", count: 9_000) + "→"] {
            for category in ItemCategory.allCases {
                assertQuick("\(category) \(text.prefix(12))") { _ = ExtractionPipeline.parse(input: ShareInput(text: text), metadata: nil, categoryOverride: category) }
            }
        }
    }

    func testTitleAndDescriptionThatAlmostMatchAreReadQuickly() {
        for letter in ["/", "a", "aab"] {
            let title = String(repeating: letter, count: 19_500 / letter.count) + "Z"
            let description = String(repeating: letter, count: 39_000 / letter.count) + "Y"
            let html = "<meta property='og:title' content='\(title)'><meta property='og:description' content='\(description)'>"
            assertQuick(letter) { _ = read(html) }
        }
    }

    func testContains() {
        for (text, part, expected) in [("aabaabaaf", "aabaaf", true), ("aabaabaab", "aabaaf", false), ("abc", "", true), ("", "a", false),
                                       ("ab", "abc", false), ("crème brûlée 🍮", "brûlée 🍮", true), ("ababac", "abac", true)] {
            XCTAssertEqual(TextTools.contains(text, part), expected, "\(part) in \(text)")
        }
    }

    // MARK: Size

    func testEverythingKeptFromAPageIsBounded() throws {
        let long = String(repeating: "word ", count: 100_000)
        let list = Array(repeating: "\"\(long.prefix(5000))\"", count: 400).joined(separator: ",")
        let html = ["og:title", "og:description", "og:site_name", "author", "og:brand", "product:price:amount", "product:price:currency"]
            .map { "<meta property='\($0)' content='\(long)'>" }.joined()
            + "<meta property='og:image' content='https://e.com/\(long.replacingOccurrences(of: " ", with: ""))'>"
            + page(#"{"@type":"Recipe","name":"\#(long.prefix(9000))","recipeYield":"\#(long.prefix(9000))","totalTime":"\#(long.prefix(9000))","recipeInstructions":"\#(long.prefix(90_000))"}"#)
            + page("{\"@type\":\"Recipe\",\"recipeIngredient\":[\(list.prefix(5000 * 80))\"]}")
        let metadata = HTMLMetadataParser.parse(html: html, baseURL: site)
        XCTAssertNil(metadata.imageURL)
        XCTAssertLessThan(try JSONEncoder().encode(metadata).count, 150_000)
        XCTAssertLessThan(try JSONEncoder().encode(read(html)).count, 150_000)
        // One visible character can be any number of bytes.
        let stacked = "a" + String(repeating: "\u{301}", count: 1_000_000)
        XCTAssertLessThan(ShareInput(text: stacked).normalized().text?.utf8.count ?? 0, 100_000)
        XCTAssertLessThan(try MetadataFetcher.parseOEmbed(JSONEncoder().encode(["title": long, "author_name": long])).author?.count ?? 0, 301)
    }

    func testOnlyWebPicturesAreKept() {
        for image in ["file:///etc/passwd", "data:image/png;base64,AAAA", "javascript:1"] {
            XCTAssertNil(HTMLMetadataParser.parse(html: "<meta property='og:image' content='\(image)'>", baseURL: site).imageURL, image)
        }
        XCTAssertEqual(HTMLMetadataParser.parse(html: "<meta property='og:image' content='/a.jpg'>", baseURL: site).imageURL?.absoluteString, "https://e.com/a.jpg")
    }

    /// What the forward scan must still understand, as the patterns it replaced did.
    func testOrdinaryMarkupStillReads() {
        let metadata = HTMLMetadataParser.parse(html: """
        <HTML><head><TITLE lang=en>Fallback &amp; title</TITLE>
        <meta charset="utf-8"><metadata name="author" content="nobody">
        <META content = 'It&#39;s a "mug"'
              property = "OG:Title" />
        <meta name=viewport content="x"><meta itemprop="price" content="28">
        <meta name="description" content=""><meta name="twitter:description" content="Second"><meta name="twitter:description" content="Third">
        <script>var a = "</title>";</script>
        <script id="a" TYPE = 'application/ld+json' async>{"@graph":[{"@type":["Thing","Product"],"name":"Mug","brand":{"name":"Clay"}}]}</SCRIPT>
        """, baseURL: site)
        XCTAssertEqual(metadata.title, "It's a \"mug\"")
        XCTAssertEqual(metadata.description, "Second")
        XCTAssertEqual(metadata.priceAmount, "28")
        XCTAssertNil(metadata.author)
        XCTAssertEqual(metadata.structured?.productName, "Mug")
        XCTAssertEqual(metadata.structured?.productBrand, "Clay")
        XCTAssertEqual(HTMLMetadataParser.parse(html: "<title lang='en'>Tea &amp; cake</title>", baseURL: nil).title, "Tea & cake")
    }

    func testSpacingPeopleTypeIsKept() {
        let text = "Pancakes\n\n1 cup  flour\r\n2 eggs"
        XCTAssertEqual(ShareInput(text: text).normalized().text, text)
    }
}
