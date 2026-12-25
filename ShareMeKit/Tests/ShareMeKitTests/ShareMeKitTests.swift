import XCTest
@testable import ShareMeKit

final class CaptionAndMetadataTests: XCTestCase {
    func testInstagramDescriptionIsUnwrapped() {
        let raw = #"12.4K likes, 231 comments - chef.anna on March 3, 2024: "Creamy garlic pasta 🍝 Ingredients: 200g spaghetti, 3 cloves garlic". "#
        let result = CaptionCleaner.clean(raw)
        XCTAssertEqual(result.author, "chef.anna")
        XCTAssertTrue(result.caption.hasPrefix("Creamy garlic pasta"))
    }

    func testInstagramTitleIsUnwrapped() {
        let result = CaptionCleaner.clean(#"Anna Cooks on Instagram: "Best tacos in LA 🌮""#)
        XCTAssertEqual(result.author, "Anna Cooks")
        XCTAssertEqual(result.caption, "Best tacos in LA 🌮")
    }

    func testHTMLMetaParsing() {
        let html = """
        <html><head><title>Fallback</title>
        <meta property="og:title" content="Joe&#39;s Pizza &amp; Co" />
        <meta content="https://cdn.example.com/a.jpg" property="og:image">
        <meta name="description" content="Classic NY slice">
        <meta property="product:price:amount" content="19.5"><meta property="product:price:currency" content="USD">
        </head></html>
        """
        let meta = HTMLMetadataParser.parse(html: html, baseURL: URL(string: "https://example.com"))
        XCTAssertEqual(meta.title, "Joe's Pizza & Co")
        XCTAssertEqual(meta.description, "Classic NY slice")
        XCTAssertEqual(meta.imageURL?.absoluteString, "https://cdn.example.com/a.jpg")
        XCTAssertEqual(meta.priceAmount, "19.5")
    }

    func testJSONLDRecipe() {
        let html = """
        <script type="application/ld+json">
        {"@context":"https://schema.org","@graph":[{"@type":"WebPage"},{"@type":"Recipe","name":"Lemon Bars",
        "recipeYield":"12","totalTime":"PT1H15M","recipeIngredient":["1 cup flour","2 lemons"],
        "recipeInstructions":[{"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"Make the crust."},{"@type":"HowToStep","text":"Bake 20 minutes."}]}]}]}
        </script>
        """
        let meta = HTMLMetadataParser.parse(html: html, baseURL: nil)
        XCTAssertEqual(meta.structured?.recipeName, "Lemon Bars")
        XCTAssertEqual(meta.structured?.recipe?.ingredients, ["1 cup flour", "2 lemons"])
        XCTAssertEqual(meta.structured?.recipe?.steps, ["Make the crust.", "Bake 20 minutes."])
        XCTAssertEqual(meta.structured?.recipe?.servings, "12 servings")
        XCTAssertEqual(meta.structured?.recipe?.totalTime, "1 hr 15 min")
    }

    func testJSONLDProductAndRestaurant() {
        let html = """
        <script type='application/ld+json'>{"@type":"Product","name":"Linen Throw","brand":{"@type":"Brand","name":"Parachute"},
        "offers":{"@type":"Offer","price":"129.00","priceCurrency":"USD"}}</script>
        <script type="application/ld+json">{"@type":"Restaurant","name":"Lilia","address":{"streetAddress":"567 Union Ave",
        "addressLocality":"Brooklyn","addressRegion":"NY"},"geo":{"latitude":40.7175,"longitude":-73.9522}}</script>
        """
        let meta = HTMLMetadataParser.parse(html: html, baseURL: nil)
        XCTAssertEqual(meta.structured?.productName, "Linen Throw")
        XCTAssertEqual(meta.structured?.productBrand, "Parachute")
        XCTAssertEqual(meta.structured?.productPrice, "$129")
        XCTAssertEqual(meta.structured?.place?.name, "Lilia")
        XCTAssertEqual(meta.structured?.place?.address, "567 Union Ave, Brooklyn, NY")
        XCTAssertEqual(meta.structured?.place?.kind, "Restaurant")
        XCTAssertEqual(meta.structured?.place?.latitude ?? 0, 40.7175, accuracy: 0.0001)
    }

    func testOEmbedParsing() throws {
        let json = #"{"title":"3-ingredient banana pancakes 🥞 #recipe","author_name":"Healthy Bites","provider_name":"TikTok","thumbnail_url":"https://p16.tiktokcdn.com/x.jpg"}"#
        let meta = try MetadataFetcher.parseOEmbed(Data(json.utf8))
        XCTAssertEqual(meta.description, "3-ingredient banana pancakes 🥞 #recipe")
        XCTAssertEqual(meta.author, "Healthy Bites")
        XCTAssertNotNil(meta.imageURL)
    }

    func testEntityDecoding() {
        XCTAssertEqual(TextTools.decodeHTMLEntities("Tom &amp; Jerry&#x27;s &quot;caf&eacute;&quot; &#8212; 1&frac12; cups"),
                       "Tom & Jerry's \"café\" — 1½ cups")
        XCTAssertEqual(TextTools.decodeHTMLEntities("AT&T & co"), "AT&T & co")
    }
}

final class ShareInputTests: XCTestCase {
    func testURLIsFoundInSharedText() {
        let input = ShareInput(text: "Check this out! https://www.tiktok.com/@cook/video/123?is_from_webapp=1&sender_device=pc").normalized()
        XCTAssertEqual(input.url?.absoluteString, "https://www.tiktok.com/@cook/video/123")
        XCTAssertEqual(input.text, "Check this out!")
    }

    func testTrackingParamsStripped() {
        let url = ShareInput.stripTracking(URL(string: "https://www.instagram.com/reel/C4abc/?igsh=MWx0&utm_source=ig")!)
        XCTAssertEqual(url.absoluteString, "https://www.instagram.com/reel/C4abc/")
    }

    func testPlatformDetection() {
        XCTAssertEqual(SourcePlatform.detect(from: URL(string: "https://www.instagram.com/reel/x")), .instagram)
        XCTAssertEqual(SourcePlatform.detect(from: URL(string: "https://vm.tiktok.com/x")), .tiktok)
        XCTAssertEqual(SourcePlatform.detect(from: URL(string: "https://youtu.be/x")), .youtube)
        XCTAssertEqual(SourcePlatform.detect(from: URL(string: "https://notinstagram.com/x")), .web)
        XCTAssertEqual(SourcePlatform.detect(from: nil), .text)
    }
}

final class ParserTests: XCTestCase {
    func testRecipeWithHeaders() {
        let caption = """
        Creamy Tuscan Chicken 🍗 ready in 30 minutes!

        Ingredients:
        • 2 chicken breasts
        • 1 cup heavy cream
        • 1/2 cup parmesan
        • 3 cloves garlic, minced
        • a handful of spinach

        Instructions:
        1. Season and sear the chicken for 5 min per side.
        2. Add garlic, cream and parmesan, simmer 5 min.
        3. Stir in spinach and serve.

        Serves 4
        #dinnerideas #easyrecipes
        """
        let recipe = RecipeParser.parse(caption)
        XCTAssertEqual(recipe.ingredients, ["2 chicken breasts", "1 cup heavy cream", "1/2 cup parmesan", "3 cloves garlic, minced", "a handful of spinach"])
        XCTAssertEqual(recipe.steps.count, 3)
        XCTAssertEqual(recipe.steps.first, "Season and sear the chicken for 5 min per side.")
        XCTAssertEqual(recipe.servings, "4 servings")
        XCTAssertEqual(recipe.totalTime, "30 min")
    }

    func testRecipeWithoutHeaders() {
        let caption = """
        Easiest banana bread ever 🍌
        3 ripe bananas
        2 cups flour
        1/3 cup melted butter
        1 tsp baking soda
        Mash the bananas and mix everything together.
        Bake at 350°F for 60 minutes.
        """
        let recipe = RecipeParser.parse(caption)
        XCTAssertEqual(recipe.ingredients.count, 4)
        XCTAssertEqual(recipe.steps.count, 2)
    }

    func testInlineIngredientList() {
        let recipe = RecipeParser.parse("Ingredients: 2 eggs, 1 avocado, chili flakes, salt\nMethod: Toast the bread. Smash the avocado on top. Add the eggs.")
        XCTAssertEqual(recipe.ingredients, ["2 eggs", "1 avocado", "chili flakes", "salt"])
        XCTAssertEqual(recipe.steps.count, 3)
    }

    func testVlogCaptionIsNotARecipe() {
        let recipe = RecipeParser.parse("Spent the day at the beach with friends. Add this to your bucket list!")
        XCTAssertTrue(recipe.isEmpty)
    }

    func testPlaceFromPin() {
        let place = PlaceParser.parse(text: "Best croissant of my life 🥐\n📍 Maman, 239 Centre St, New York\nOpen daily 8am", url: nil, title: nil)
        XCTAssertEqual(place.name, "Maman")
        XCTAssertEqual(place.address, "239 Centre St, New York")
        XCTAssertEqual(place.city, "New York")
    }

    func testPlaceFromPinWithCity() {
        let place = PlaceParser.parse(text: "the best ramen 🍜 📍 Ichiran, Shibuya Tokyo #ramen", url: nil, title: nil)
        XCTAssertEqual(place.name, "Ichiran")
        XCTAssertEqual(place.city, "Shibuya Tokyo")
        XCTAssertEqual(place.kind, "Ramen")
    }

    func testMapLinks() {
        let apple = PlaceParser.parseMapLink(URL(string: "https://maps.apple.com/?q=Tartine&ll=37.7614,-122.4241"))
        XCTAssertEqual(apple?.name, "Tartine")
        XCTAssertEqual(apple?.latitude ?? 0, 37.7614, accuracy: 0.001)
        let google = PlaceParser.parseMapLink(URL(string: "https://www.google.com/maps/place/Blue+Bottle+Coffee/@37.78,-122.4,17z"))
        XCTAssertEqual(google?.name, "Blue Bottle Coffee")
        XCTAssertEqual(google?.longitude ?? 0, -122.4, accuracy: 0.001)
        let yelp = PlaceParser.parseMapLink(URL(string: "https://www.yelp.com/biz/joes-pizza-new-york"))
        XCTAssertEqual(yelp?.name, "Joes Pizza New York")
    }

    func testProductPrice() {
        let product = ProductParser.parse(text: "Obsessed with this lamp, only $39.99 right now! Link in bio", url: URL(string: "https://www.amazon.com/dp/B0123"), metadata: nil)
        XCTAssertEqual(product.price, "$39.99")
        XCTAssertEqual(product.store, "Amazon")
    }

    func testTripRoute() {
        let trip = TripParser.parse("PCH road trip 🚗\nSan Francisco → Big Sur → Santa Barbara → Los Angeles\n5 days, 450 miles #roadtrip")
        XCTAssertEqual(trip.stops, ["San Francisco", "Big Sur", "Santa Barbara", "Los Angeles"])
        XCTAssertEqual(trip.durationDays, 5)
    }

    func testTripDays() {
        let trip = TripParser.parse("Utah itinerary\nDay 1: Zion – Angels Landing\nDay 2: Bryce Canyon sunrise\nDay 3 - Capitol Reef")
        XCTAssertEqual(trip.stops, ["Day 1: Zion – Angels Landing", "Day 2: Bryce Canyon sunrise", "Day 3: Capitol Reef"])
        XCTAssertEqual(trip.durationDays, 3)
    }
}

final class ClassifierTests: XCTestCase {
    func testCategories() {
        XCTAssertEqual(Classifier.classify(text: "Ingredients: 2 cups flour, 1 tsp salt. Bake 20 min #recipe", url: nil), .recipe)
        XCTAssertEqual(Classifier.classify(text: "Hidden gem 📍 Lucali, 575 Henry St, Brooklyn. Best pizza in NYC, no reservations", url: nil), .place)
        XCTAssertEqual(Classifier.classify(text: "Amazon finds under $30! Link in bio #amazonfinds", url: nil), .product)
        XCTAssertEqual(Classifier.classify(text: "The ultimate 7 day Iceland road trip itinerary. Day 1: Reykjavik", url: nil), .trip)
        XCTAssertEqual(Classifier.classify(text: "Morning routine that changed my life", url: nil), .idea)
        XCTAssertEqual(Classifier.classify(text: "", url: URL(string: "https://www.yelp.com/biz/x")), .place)
        XCTAssertEqual(Classifier.classify(text: "", url: URL(string: "https://www.etsy.com/listing/1")), .product)
    }
}

final class PipelineTests: XCTestCase {
    func testInstagramRecipeReelEndToEnd() {
        let metadata = LinkMetadata(
            url: URL(string: "https://www.instagram.com/reel/C4abc/"),
            title: #"Anna on Instagram: "One-pan lemon orzo 🍋""#,
            description: #"""
            8,102 likes, 95 comments - chef.anna on May 2, 2024: "One-pan lemon orzo 🍋 dinner in 25 minutes!

            Ingredients
            1 cup orzo
            2 cups broth
            1 lemon, zested and juiced
            1/2 cup parmesan

            Method
            1. Toast the orzo in butter.
            2. Add broth and simmer until absorbed.
            3. Stir in lemon and parmesan.
            #recipe #orzo"
            """#,
            imageURL: URL(string: "https://scontent.cdninstagram.com/v/abc.jpg"))
        let item = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C4abc/?igsh=xyz")), metadata: metadata)
        XCTAssertEqual(item.category, .recipe)
        XCTAssertEqual(item.platform, .instagram)
        XCTAssertEqual(item.title, "One-pan lemon orzo")
        XCTAssertEqual(item.summary, "dinner in 25 minutes!")
        XCTAssertEqual(item.author, "@chef.anna")
        XCTAssertEqual(item.details.recipe?.ingredients.count, 4)
        XCTAssertEqual(item.details.recipe?.steps.count, 3)
        XCTAssertEqual(item.details.recipe?.totalTime, "25 min")
        XCTAssertEqual(item.sourceURL?.absoluteString, "https://www.instagram.com/reel/C4abc/")
        XCTAssertNotNil(item.imageURL)
    }

    func testTikTokPlaceShareWithTextOnly() {
        let item = ExtractionPipeline.parse(
            input: ShareInput(text: "this cafe is a hidden gem ☕️ 📍 Devoción, 69 Grand St, Brooklyn https://www.tiktok.com/@nyc/video/1"),
            metadata: nil)
        XCTAssertEqual(item.category, .place)
        XCTAssertEqual(item.title, "Devoción")
        XCTAssertEqual(item.details.place?.address, "69 Grand St, Brooklyn")
        XCTAssertEqual(item.details.place?.kind, "Café")
        XCTAssertEqual(item.platform, .tiktok)
    }

    func testWebProductPage() {
        let metadata = LinkMetadata(url: URL(string: "https://www.etsy.com/listing/1/ceramic-mug"),
                                    title: "Handmade Ceramic Mug | Etsy", description: "Speckled stoneware mug",
                                    siteName: "Etsy", priceAmount: "28.00", priceCurrency: "USD")
        let item = ExtractionPipeline.parse(input: ShareInput(url: metadata.url), metadata: metadata)
        XCTAssertEqual(item.category, .product)
        XCTAssertEqual(item.title, "Handmade Ceramic Mug")
        XCTAssertEqual(item.details.product?.price, "$28")
        XCTAssertEqual(item.details.product?.store, "Etsy")
    }

    /// What's in the head of a page from a shop we've never heard of.
    private func page(_ title: String, _ tags: [(String, String)], _ more: String = "") -> ParsedItem {
        let url = URL(string: "https://www.fernandfold.example/p/1")!
        let meta = tags.map { "<meta property=\"\($0.0)\" content=\"\($0.1)\">" }.joined()
        return ExtractionPipeline.parse(input: ShareInput(url: url), metadata: HTMLMetadataParser.parse(html: "<head><title>\(title)</title>\(meta)</head>\(more)", baseURL: url))
    }

    func testShopWithItsPriceOnlyInTagsIsShopping() {
        for tags in [[("og:type", "product"), ("product:price:amount", "128.00"), ("product:price:currency", "USD")],
                     [("og:type", "product"), ("og:price:amount", "128.00"), ("og:price:currency", "USD")],
                     [("og:type", "og:product"), ("price", "128"), ("priceCurrency", "USD")],
                     [("og:type", "website"), ("og:price:amount", "128.00"), ("og:price:currency", "USD")],
                     [("product:price:amount", "128.00"), ("product:price:currency", "USD")]] {
            for title in ["Linen wrap dress", "Walnut side table", "Vestido de lino", "린넨 원피스"] {
                let item = page(title, tags)
                XCTAssertEqual(item.category, .product, "\(title) \(tags)")
                XCTAssertEqual(item.details.product?.price, "$128", "\(title) \(tags)")
            }
        }
    }

    func testShopsNameComesFromItsAddress() {
        for (host, name) in [("fernandfold.co.uk", "Fernandfold"), ("www.fernandfold.co.uk", "Fernandfold"), ("shop.fernandfold.com.au", "Fernandfold"), ("fernandfold.co.kr", "Fernandfold"),
                             ("www.fernandfold.com", "Fernandfold"), ("fernandfold.de", "Fernandfold"), ("co.uk", "Co"), ("www.ikea.co.kr", "IKEA"), ("www.zara.com", "Zara"), ("pineapple.com", "Pineapple"), ("a.co", "Amazon"), ("smile.amazon.co.uk", "Amazon"), ("amzn.to", "Amazon"), ("t.co", "T")] {
            XCTAssertEqual(ProductParser.store(for: URL(string: "https://\(host)/p/1")), name, host)
        }
    }

    func testArticleThatMentionsAPriceIsNotShopping() {
        let price = [("product:price:amount", "128.00"), ("product:price:currency", "USD")]
        let title = "How I furnished a rented flat"
        XCTAssertEqual(page(title, price + [("og:type", "article")]).category, .idea)
        XCTAssertEqual(page(title, price + [("og:type", "video.other")]).category, .idea)
        XCTAssertEqual(page(title, price + [("article:published_time", "2026-05-01")]).category, .idea)
        for type in ["\"BlogPosting\"", "[\"Article\", \"NewsArticle\"]"] {
            XCTAssertEqual(page(title, price, "<script type=\"application/ld+json\">{\"@graph\":[{\"@type\":\(type)}]}</script>").category, .idea, type)
        }
        XCTAssertEqual(page(title, [("price", "128")]).category, .idea, "it may belong to anything on the page")
        XCTAssertEqual(page(title, [("og:type", "website"), ("og:description", "The table was $128 and the lamp was my aunt's.")]).category, .idea, "only in the words")
        for amount in ["0.00", "", "free"] { XCTAssertEqual(page(title, [("og:type", "product"), ("og:price:amount", amount)]).category, .idea, amount) }
        XCTAssertEqual(page(title, [("og:type", "product")]).category, .idea, "no price")
    }

    func testRecipeWithAPriceIsStillARecipe() {
        let recipe = "<script type=\"application/ld+json\">{\"@type\":\"Recipe\",\"name\":\"Lemon Bars\",\"recipeIngredient\":[\"1 cup flour\"]}</script>"
        XCTAssertEqual(page("Lemon Bars", [("product:price:amount", "4.50")], recipe).category, .recipe)
    }

    func testCategoryOverrideWins() {
        let item = ExtractionPipeline.parse(input: ShareInput(text: "Ingredients: 2 eggs, 1 cup milk"), metadata: nil, categoryOverride: .idea)
        XCTAssertEqual(item.category, .idea)
    }

    func testFallbackTitleWithoutMetadata() {
        let item = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/xyz/")), metadata: nil)
        XCTAssertEqual(item.title, "Reel from Instagram")
    }

    func testPipelineUsesFetcher() async {
        struct StubFetcher: MetadataFetching {
            func fetchMetadata(for url: URL) async throws -> LinkMetadata {
                LinkMetadata(url: url, title: "Zion → Bryce → Arches: 4 day Utah road trip")
            }
        }
        let item = await ExtractionPipeline(fetcher: StubFetcher()).extract(ShareInput(url: URL(string: "https://example.com/trip")))
        XCTAssertEqual(item.category, .trip)
        XCTAssertEqual(item.details.trip?.stops, ["Zion", "Bryce", "Arches"])
        XCTAssertEqual(item.details.trip?.durationDays, 4)
    }
}

final class RegressionTests: XCTestCase {
    func testInlineRouteAfterTitle() {
        let trip = TripParser.parse("Pacific Coast Highway road trip 🚗 San Francisco → Santa Cruz → Big Sur → Los Angeles. 5 days, 450 miles. #roadtrip")
        XCTAssertEqual(trip.stops, ["San Francisco", "Santa Cruz", "Big Sur", "Los Angeles"])
        XCTAssertEqual(trip.durationDays, 5)
    }

    func testPinLineStopsAtSentence() {
        let place = PlaceParser.parse(text: "Best tacos in LA 🌮 📍 Sonoratown, 208 E 8th St, Los Angeles. Get the chivichanga", url: nil, title: nil)
        XCTAssertEqual(place.name, "Sonoratown")
        XCTAssertEqual(place.address, "208 E 8th St, Los Angeles")
        XCTAssertEqual(place.city, "Los Angeles")
    }

    func testStepsWrittenOnOneLine() {
        let caption = "1. Fry the chicken 2. Warm the tortillas 3. Top and serve #recipes"
        let steps = ["Fry the chicken", "Warm the tortillas", "Top and serve"]
        XCTAssertEqual(RecipeParser.parse(caption).steps, steps)
        XCTAssertEqual(RecipeParser.parse("Crispy chicken tacos! 1) Fry the chicken 2) Warm the tortillas 3) Top and serve #recipes").steps, steps)
    }

    /// Amounts, prices, times and dates aren't the numbers of steps.
    func testNumbersInASentenceAreNotSteps() {
        for line in [
            "1. Whisk the milk with 2. 5 cups of flour until smooth",
            "1. Tickets are $2. Doors open at 8.30 and it all ends by 2.00",
            "Join us on 1. May or on 2. June from 10.15, 2 for 1.50 each",
            "Ranked my top 2. Honestly the second one won",
        ] { XCTAssertEqual(RecipeParser.lines(line).map(\.raw), [line]) }
    }

    func testInlineIngredientsThenParagraphOfSteps() {
        let recipe = RecipeParser.parse("""
        Brown butter chocolate chip cookies 🍪
        Ingredients: 1 cup butter, 1 cup brown sugar, 2 eggs, 2 1/4 cups flour
        Brown the butter and let it cool. Whisk in the sugar and eggs. Fold in the flour. Bake at 350°F for 11 minutes.
        """)
        XCTAssertEqual(recipe.ingredients.count, 4)
        XCTAssertEqual(recipe.steps, ["Brown the butter and let it cool.", "Whisk in the sugar and eggs.", "Fold in the flour.", "Bake at 350°F for 11 minutes."])
    }

    func testRecipeSummaryExcludesIngredients() {
        let item = ExtractionPipeline.parse(input: ShareInput(text: "Lemon orzo 🍋 my go-to weeknight dinner\nIngredients\n1 cup orzo\n2 cups broth\nMethod\n1. Toast the orzo in butter."), metadata: nil)
        XCTAssertEqual(item.title, "Lemon orzo")
        XCTAssertEqual(item.summary, "my go-to weeknight dinner")
    }

    func testRecipeWithoutTitleIsNamedFromIngredients() {
        let item = ExtractionPipeline.parse(input: ShareInput(text: "Ingredients: 2 eggs, 1 avocado, chili flakes. Toast the bread and smash the avocado on top."), metadata: nil)
        XCTAssertEqual(item.category, .recipe)
        XCTAssertEqual(item.title, "Eggs, avocado & chili flakes")
        XCTAssertEqual(RecipeParser.dishName(from: ["1 1/2 cups of flour", "a pinch of salt"]), "Flour & salt")
        XCTAssertEqual(RecipeParser.dishName(from: ["1 or 2 chiles", "2 to 3 cups rice", "orzo"]), "Chiles, rice & orzo")
    }

    func testPlaceSummaryDropsPinAndLink() {
        let item = ExtractionPipeline.parse(input: ShareInput(text: "the coziest cafe in the city ☕️ get the cardamom bun 📍 Devoción, 69 Grand St, Brooklyn https://www.tiktok.com/@a/video/1"), metadata: nil)
        XCTAssertEqual(item.title, "Devoción")
        XCTAssertEqual(item.summary, "the coziest cafe in the city ☕️ get the cardamom bun")
    }
}

final class InboxTests: XCTestCase {
    func testRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let inbox = SharedInbox(directory: dir)
        XCTAssertTrue(inbox.isEmpty)
        let entry = InboxEntry(input: ShareInput(url: URL(string: "https://example.com")), note: "for date night", categoryOverride: .place)
        try inbox.save(entry)
        let loaded = inbox.entries()
        XCTAssertEqual(loaded, [entry])
        inbox.remove(entry.id)
        XCTAssertTrue(inbox.isEmpty)
    }

    private let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: inbox.directory.path)) ?? []).sorted() }

    func testPictureWaitsWithItsEntryAndGoesWithIt() throws {
        let entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try inbox.save(entry, picture: Data("picture".utf8))
        XCTAssertEqual(inbox.entries(), [entry])
        XCTAssertTrue(inbox.unreadable().isEmpty, "the picture isn't a share")
        XCTAssertEqual(try inbox.picture(for: entry), Data("picture".utf8))

        // The share sheet adds a note after the app has read it.
        var changed = entry
        changed.note = "for Ana"
        try inbox.save(changed)
        inbox.removeIfUnchanged(entry)
        XCTAssertEqual(try inbox.picture(for: changed), Data("picture".utf8))
        inbox.removeIfUnchanged(changed)
        XCTAssertEqual(names, [])
        XCTAssertNil(try inbox.picture(for: changed))
    }

    /// Without an App Group, only the process that wrote a file could read it, so nothing may look saved.
    func testInboxWithoutAnAppGroupTakesNothing() {
        let inbox = SharedInbox.forAppGroup(nil)
        let entry = InboxEntry(input: ShareInput(text: "Lemon bars"))
        XCTAssertThrowsError(try inbox.save(entry))
        inbox.remove(entry.id)
    }

    func testSharesLeftInAProcessesOwnFolderStillArrive() throws {
        let own = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try SharedInbox(directory: own).save(entry, picture: Data("picture".utf8))

        XCTAssertEqual(SharedInbox.open(shared: nil, own: own).entries(), [entry], "without the group, it's still read")
        let shared = SharedInbox.open(shared: inbox.directory, own: own)
        XCTAssertFalse(shared.isMissing)
        XCTAssertEqual(shared.entries(), [entry])
        XCTAssertEqual(try shared.picture(for: entry), Data("picture".utf8))
        XCTAssertEqual(SharedInbox(directory: own).entries(), [])
    }

    func testEntryFromAnOlderVersionHasNoPicture() throws {
        let entry = InboxEntry(input: ShareInput(text: "Lemon bars"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        json["hasPicture"] = nil
        XCTAssertEqual(try JSONDecoder().decode(InboxEntry.self, from: JSONSerialization.data(withJSONObject: json)), entry)
    }

    func testPictureThatCantBeReadIsNotTakenForGone() throws {
        let entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try inbox.save(entry)
        // Something is there, but it isn't a file that can be read.
        try FileManager.default.createDirectory(at: inbox.pictureURL(for: entry.id), withIntermediateDirectories: true)
        XCTAssertThrowsError(try inbox.picture(for: entry))
    }

    func testOnlyOldPicturesWithoutAnEntryAreCleared() throws {
        let kept = InboxEntry(input: ShareInput(), hasPicture: true), damaged = UUID(), stray = UUID()
        try inbox.save(kept, picture: Data("a".utf8))
        try Data("b".utf8).write(to: inbox.pictureURL(for: stray))
        // An entry that can't be read now may be readable later, and will want its picture.
        try Data("{".utf8).write(to: inbox.directory.appendingPathComponent("\(damaged.uuidString).json"))
        try Data("c".utf8).write(to: inbox.pictureURL(for: damaged))
        inbox.removeStrayPictures()
        XCTAssertEqual(names.count, 5, "its entry may be on its way")
        inbox.removeStrayPictures(now: Date().addingTimeInterval(2 * 86_400))
        XCTAssertEqual(names.count, 4)
        XCTAssertFalse(names.contains("\(stray.uuidString).jpg"))
    }
}

final class YouTubeTitleTests: XCTestCase {
    private func parse(_ title: String, _ description: String) -> ParsedItem {
        let url = URL(string: "https://www.youtube.com/watch?v=jNQXAC9IVRw")!
        return ExtractionPipeline.parse(input: ShareInput(url: url), metadata: LinkMetadata(url: url, title: title, description: description))
    }

    func testSloganIsNotACaption() {
        let item = parse("Me at the zoo", "Share your videos with friends, family, and the world")
        XCTAssertEqual(item.title, "Me at the zoo")
        XCTAssertFalse(item.rawText.contains("Share your videos"))
    }

    func testVideoTitleBeatsFirstLineOfDescription() {
        let item = parse("Garlic Butter Noodles in 10 Minutes 🍜 #shorts - YouTube", "Get my new cookbook here!\n\nIngredients\n200g noodles\n2 tbsp butter")
        XCTAssertEqual(item.title, "Garlic Butter Noodles in 10 Minutes")
        XCTAssertEqual(item.category, .recipe)
    }
}
