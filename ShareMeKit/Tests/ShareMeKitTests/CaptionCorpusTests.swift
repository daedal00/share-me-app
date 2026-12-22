import XCTest
@testable import ShareMeKit

/// Invented captions in the shapes people really save, with what a person would expect to see.
/// Expectations are what a user wants, not what the parser did when this was written, so some fail:
/// see `knownFailures`, and delete an entry from it when it's fixed.
final class CaptionCorpusTests: XCTestCase {
    struct Case {
        let id: String
        let text: String
        var url: String? = nil
        /// Any of these is a fair reading. The first is the best one.
        let category: [ItemCategory]
        /// Titles that are acceptable. Compared without case.
        var titles: [String] = []
        /// The short title for a poster, when it matters.
        var short: String? = nil
        /// Exactly how many ingredients there are. Nil: not checked.
        var ingredients: Int? = nil
        /// Lines that must not be read as ingredients (matched by "contains").
        var notIngredients: [String] = []
        var steps: ClosedRange<Int>? = nil
        var servings: String? = nil
        var time: String? = nil
        var price: String? = nil
        var place: String? = nil
        var city: String? = nil
        var stops: [String]? = nil
        var days: Int? = nil
        var summaryLacks: [String] = []
    }

    static let cases: [Case] = [
        // MARK: Recipes in English
        Case(id: "R01 emoji bullets", text: """
        CRISPY GARLIC PARM POTATOES 🥔🧄 you NEED these!!

        🥔 1.5 lbs baby potatoes
        🧈 3 tbsp butter, melted
        🧄 4 cloves garlic, minced
        🧀 1/2 cup grated parmesan
        🧂 salt + pepper to taste

        1️⃣ Boil the potatoes until fork tender.
        2️⃣ Smash them on a sheet pan and brush with garlic butter.
        3️⃣ Bake at 425°F for 25 minutes until golden.

        Save this for later! #potatoes #sidedish
        """, category: [.recipe], titles: ["CRISPY GARLIC PARM POTATOES"], ingredients: 5, steps: 3...3, summaryLacks: ["Save this", "salt + pepper"]),
        Case(id: "R02 comment RECIPE", text: """
        Comment RECIPE and I’ll send you the full recipe straight to your DMs 💌

        Hot honey chicken bowls with whipped feta. High protein, 30 minutes, zero stress.
        """, category: [.recipe], titles: ["Hot honey chicken bowls with whipped feta", "Hot honey chicken bowls with whipped feta. High protein, 30 minutes, zero stress"], ingredients: 0),
        Case(id: "R03 metric with weights in brackets", text: """
        Basque burnt cheesecake

        Ingredients (20cm tin)
        900g full-fat cream cheese, room temp
        300g caster sugar
        6 medium eggs
        400ml double cream
        40g plain flour
        1 tsp vanilla bean paste

        Method
        Beat the cream cheese and sugar until smooth.
        Add the eggs one at a time.
        Pour in the cream, then sift in the flour.
        Bake at 220°C for 45 minutes. It should still wobble!
        Cool completely before slicing.
        """, category: [.recipe], titles: ["Basque burnt cheesecake"], ingredients: 6, steps: 5...6),
        Case(id: "R04 unicode fractions, two components", text: """
        Marry me chickpeas (vegan!)

        For the sauce:
        ½ cup sun-dried tomatoes
        1¼ cups coconut milk
        2 Tbsp tomato paste

        For the chickpeas:
        2 cans chickpeas, drained
        ¾ tsp smoked paprika

        Directions:
        Sauté the tomatoes, stir in the paste, add everything else and simmer for 10 min.
        """, category: [.recipe], titles: ["Marry me chickpeas (vegan!)", "Marry me chickpeas"], short: "Marry me chickpeas", ingredients: 5, notIngredients: ["For the"], steps: 1...3),
        Case(id: "R05 comma run-on sentence", text: "Lazy girl dinner: 1 can of tuna, 2 tbsp kewpie mayo, 1 tsp sriracha, a cup of rice, nori to scoop. That’s it. That’s the recipe.",
             category: [.recipe], titles: ["Lazy girl dinner"], ingredients: 5),
        Case(id: "R06 headers inside ingredients", text: """
        Weeknight bulgogi tacos 🌮

        INGREDIENTS:
        Beef
        - 1 lb ribeye, thinly sliced
        - 1/4 cup soy sauce
        - 2 tbsp brown sugar
        Slaw
        - 2 cups shredded cabbage
        - 1 tbsp rice vinegar
        To serve
        - 8 small tortillas

        INSTRUCTIONS:
        1. Marinate the beef for 30 minutes.
        2. Toss the slaw.
        3. Sear the beef in a hot pan, 2 minutes per side.
        4. Pile into tortillas.
        Serves 4
        """, category: [.recipe], titles: ["Weeknight bulgogi tacos"], ingredients: 6, notIngredients: ["To serve", "Slaw", "Beef"], steps: 4...4, servings: "4 servings"),
        Case(id: "R07 macros at the end", text: """
        62g protein breakfast burrito 💪

        Ingredients:
        3 eggs
        100g egg whites
        2 turkey sausage patties
        1 high protein wrap
        30g cheddar

        Macros:
        540 calories
        62g protein
        28g carbs
        19g fat
        """, category: [.recipe], titles: ["62g protein breakfast burrito"], ingredients: 5, notIngredients: ["protein breakfast", "carbs", "fat", "calories"]),
        Case(id: "R08 macros, no ingredients header", text: """
        Cottage cheese ice cream

        2 cups cottage cheese
        1/4 cup honey
        1 cup frozen strawberries

        Blend until smooth, then freeze for 4 hours.

        Per serving:
        180 calories
        14g protein
        22g carbs
        """, category: [.recipe], titles: ["Cottage cheese ice cream"], ingredients: 3, notIngredients: ["calories", "protein", "carbs"]),
        Case(id: "R09 US units, abbreviations", text: """
        Grandma’s buttermilk biscuits
        2 c. flour
        1 T sugar
        1 t salt
        1 stick cold butter
        3/4 c. buttermilk
        Cut in the butter, fold in the buttermilk, pat and cut.
        Bake 450 for 12-14 min
        Makes 8
        """, category: [.recipe], titles: ["Grandma’s buttermilk biscuits"], ingredients: 5, steps: 2...2, servings: "8 servings"),
        Case(id: "R10 truncated", text: "The creamiest one pot french onion pasta 🧅🍝 Caramelized onions, gruyere, and a splash of sherry. Ingredients: 3 large yellow onions, 2 tbsp butter, 1 lb pas... more",
             category: [.recipe], titles: ["The creamiest one pot french onion pasta"], ingredients: 3, notIngredients: ["more"]),
        Case(id: "R11 all caps", text: """
        THE BEST BANANA BREAD OF YOUR LIFE!!!

        INGREDIENTS
        3 RIPE BANANAS
        1/2 CUP BUTTER
        1 CUP SUGAR
        1 1/2 CUPS FLOUR

        MASH BANANAS. MIX EVERYTHING. BAKE 350 FOR 1 HOUR.
        """, category: [.recipe], titles: ["THE BEST BANANA BREAD OF YOUR LIFE!!!", "THE BEST BANANA BREAD OF YOUR LIFE"], ingredients: 4, steps: 1...3),
        Case(id: "R12 no quantities", text: """
        Tomato burrata toast

        Ingredients:
        Sourdough
        Burrata
        Cherry tomatoes
        Balsamic glaze
        Flaky salt

        Toast, top, drizzle, devour.
        """, category: [.recipe], titles: ["Tomato burrata toast"], ingredients: 5, notIngredients: ["devour"], steps: 1...4),
        Case(id: "R13 hook first line", text: """
        POV: you finally learned how to make crispy tofu 😮‍💨

        Crispy sesame tofu
        1 block extra firm tofu
        3 tbsp cornstarch
        2 tbsp soy sauce
        1 tbsp sesame seeds
        Press the tofu for 15 minutes, then toss in cornstarch.
        Fry until golden on every side.
        """, category: [.recipe], titles: ["Crispy sesame tofu", "POV: you finally learned how to make crispy tofu"], ingredients: 4, steps: 2...2),
        Case(id: "R14 follow and link in bio", text: """
        Sheet pan gnocchi with sausage and peppers 🌶️
        Full recipe is on my blog, link in bio! Shop my sheet pan there too.
        Follow @weeknight.pans for more easy dinners
        #sheetpandinner #gnocchi
        """, category: [.recipe], titles: ["Sheet pan gnocchi with sausage and peppers"], ingredients: 0, summaryLacks: ["Follow @weeknight"]),
        Case(id: "R15 steps in arrows", text: """
        3 ingredient brownies
        • 1 cup nutella
        • 2 eggs
        • 1/2 cup flour
        ➡️ mix it all together
        ➡️ pour into a lined pan
        ➡️ bake at 350 for 20 mins
        """, category: [.recipe], titles: ["3 ingredient brownies"], ingredients: 3, notIngredients: ["3 ingredient"], steps: 3...3),
        Case(id: "R16 drink", text: """
        Iced brown sugar oat shaken espresso ☕️
        2 shots espresso
        1 tbsp brown sugar syrup
        Dash of cinnamon
        ¾ cup oat milk
        Ice
        Shake the espresso, syrup, cinnamon and ice, pour, top with oat milk.
        """, category: [.recipe], titles: ["Iced brown sugar oat shaken espresso"], ingredients: 5, steps: 1...1),
        Case(id: "R17 numbered ingredient list", text: """
        5 ingredient pesto orzo salad
        Ingredients
        1. 1 cup orzo
        2. 1/2 cup pesto
        3. 1 pint cherry tomatoes
        4. 1 cup mozzarella pearls
        5. Basil
        """, category: [.recipe], titles: ["5 ingredient pesto orzo salad"], ingredients: 5, steps: 0...0),
        Case(id: "R18 what I eat in a day", text: "What I eat in a day as a busy nurse 👩‍⚕️ breakfast: overnight oats, lunch: chicken caesar wrap, dinner: whatever my husband made 😂 #whatieatinaday",
             category: [.idea, .recipe], titles: ["What I eat in a day as a busy nurse"], ingredients: 0),

        // MARK: Recipes in other languages
        Case(id: "L01 Spanish", text: """
        Tortilla de patatas jugosa 🍳

        Ingredientes:
        6 huevos
        500 g de patatas
        1 cebolla grande
        200 ml de aceite de oliva
        Sal

        Preparación:
        1. Pela y corta las patatas en láminas finas.
        2. Fríe las patatas y la cebolla a fuego lento.
        3. Mezcla con los huevos batidos y cuaja la tortilla.

        Para 4 personas #recetas #cocinaespañola
        """, category: [.recipe], titles: ["Tortilla de patatas jugosa"], ingredients: 5, notIngredients: ["Pela", "Fríe", "Mezcla", "Preparación"], steps: 3...3, servings: "4 servings", summaryLacks: ["Ingredientes", "Preparación"]),
        Case(id: "L02 French", text: """
        Gâteau au yaourt comme chez mamie 🍰
        Ingrédients :
        1 pot de yaourt nature
        2 pots de sucre
        3 pots de farine
        3 œufs
        1 sachet de levure chimique
        Préparation :
        Préchauffez le four à 180°C.
        Mélangez tous les ingrédients dans un saladier.
        Enfournez 35 minutes.
        """, category: [.recipe], titles: ["Gâteau au yaourt comme chez mamie"], ingredients: 5, notIngredients: ["Préchauffez", "Mélangez"], steps: 3...3, summaryLacks: ["Ingrédients", "Préparation"]),
        Case(id: "L03 Korean", text: """
        초간단 김치볶음밥 🍚
        재료 (1인분)
        밥 1공기
        김치 1/2컵
        계란 1개
        참기름 1큰술
        고추장 1작은술
        만드는 법
        1. 팬에 기름을 두르고 김치를 볶아주세요.
        2. 밥과 고추장을 넣고 섞어요.
        3. 계란 프라이를 올리면 끝!
        #김치볶음밥 #자취요리 #레시피
        """, category: [.recipe], titles: ["초간단 김치볶음밥"], ingredients: 5, steps: 3...3),
        Case(id: "L04 German", text: """
        Omas Kartoffelsuppe 🥔
        Zutaten für 4 Portionen:
        800 g Kartoffeln
        2 Möhren
        1 Zwiebel
        1 l Gemüsebrühe
        2 EL Butter
        1 TL Majoran
        Zubereitung:
        Das Gemüse schälen und würfeln.
        In Butter anschwitzen, mit der Brühe ablöschen.
        20 Minuten köcheln lassen und pürieren.
        """, category: [.recipe], titles: ["Omas Kartoffelsuppe"], ingredients: 6, notIngredients: ["Das Gemüse", "20 Minuten"], steps: 3...3, servings: "4 servings"),
        Case(id: "L05 Spanish place", text: "La mejor paella de Valencia 🥘 📍 Casa Marisol, Calle de la Reina 14, Valencia. Reserva con antelación!",
             category: [.place], titles: ["Casa Marisol"], place: "Casa Marisol", city: "Valencia"),
        Case(id: "L06 French place", text: "Le meilleur café du Marais ☕️ On y va pour les cookies pistache.\n📍 Café Lanterne, 12 rue des Archives, 75004 Paris",
             category: [.place], titles: ["Café Lanterne"], place: "Café Lanterne", city: "Paris"),
        Case(id: "L07 Korean place", text: "성수동 신상 카페 추천 ☕️ 소금빵이 진짜 맛있어요\n📍 온기 베이커리, 서울 성동구 연무장길 20\n⏰ 매일 10:00 - 21:00",
             category: [.place], titles: ["온기 베이커리"], place: "온기 베이커리"),

        // MARK: Places
        Case(id: "P01 pin with neighborhood", text: "date night spot you need to book rn 🍷 candlelit, tiny, and the vodka rigatoni is unreal\n\n📍 Bar Lucette, West Village NYC\n💰 $$$\n🗓️ resy opens 14 days ahead",
             category: [.place], titles: ["Bar Lucette"], place: "Bar Lucette", city: "West Village NYC"),
        Case(id: "P02 list of restaurants", text: """
        5 cheap eats in Chicago under $15 🌭

        1. Paulie’s Dogs - get the char dog
        2. Taqueria Sol - al pastor tacos
        3. Phở Linh - rare beef phở
        4. Nonna’s Slice - grandma square
        5. Golden Bao House - pork buns

        Save this for your next trip!
        """, category: [.place], titles: ["5 cheap eats in Chicago under $15"], city: "Chicago", summaryLacks: ["Save this"]),
        Case(id: "P03 several pins", text: """
        My favorite coffee shops in Austin ☕️

        📍 Daydrift Coffee, East 6th
        📍 Small Hours, Clarksville
        📍 Figment Roasters, Mueller
        """, category: [.place], titles: ["My favorite coffee shops in Austin"], city: "Austin"),
        Case(id: "P04 no pin", text: "We finally tried Osteria Vento in Portland and I am still thinking about the lamb ragu. Reservations open at midnight, set an alarm.",
             category: [.place], titles: ["Osteria Vento"], place: "Osteria Vento", city: "Portland"),
        Case(id: "P05 address on the next line", text: "Hidden speakeasy behind a laundromat 🤫\n📍 The Rinse Cycle\n1422 N Milwaukee Ave, Chicago, IL\nOpen until 2am Fri + Sat",
             category: [.place], titles: ["The Rinse Cycle"], place: "The Rinse Cycle", city: "Chicago"),
        Case(id: "P06 pin is only a city", text: "Sunrise at the prettiest beach I’ve ever seen 🌅 📍 Oahu, Hawaii", category: [.place, .trip],
             titles: ["Sunrise at the prettiest beach I’ve ever seen", "Oahu"]),
        Case(id: "P07 bar inside another word", text: "New barbecue joint alert 🔥 best brisket in town, line out the door by 11\n📍 Smoke & Oak, Nashville TN", category: [.place],
             titles: ["Smoke & Oak"], place: "Smoke & Oak", city: "Nashville TN"),
        Case(id: "P08 priced menu", text: "Omakase for $65 in Midtown?! 🍣 14 courses, BYOB, no corkage.\n📍 Sushi Kaze, 211 E 43rd St, New York", category: [.place],
             titles: ["Sushi Kaze"], place: "Sushi Kaze", city: "New York"),

        // MARK: Shopping
        Case(id: "S01 dollars and store", text: "RUN to Target 🏃‍♀️ this $12 candle smells exactly like the $80 one!! dupe of the year", category: [.product], price: "$12"),
        Case(id: "S02 euros after the number", text: "Trouvé chez Zara : la robe en lin parfaite pour l’été, 39,95 € seulement 😍 lien en bio", category: [.product], price: "39,95 €"),
        Case(id: "S03 pounds", text: "The viral M&S cardigan is back in stock! £35, comes in 4 colours, size down. Link in bio 🧶", category: [.product], price: "£35"),
        Case(id: "S04 won", text: "올리브영 세일 추천템 🛒 수분크림 28,000원 → 19,600원 링크는 프로필에!", category: [.product], price: "28,000원"),
        Case(id: "S05 thousands", text: "The sofa you keep asking about! It’s $1,299.99 on sale (was $1,850). Discount code LOUNGE10 for 10% off.", category: [.product], price: "$1,299.99"),
        Case(id: "S06 haul of several", text: """
        Amazon home finds I’d buy again 🏡
        1. Under-sink organizer $24.99
        2. Motion sensor lights $17.99
        3. Glass soap dispensers $13.50
        Everything’s in my storefront, link in bio
        """, category: [.product], titles: ["Amazon home finds I’d buy again"]),
        Case(id: "S07 free shipping threshold", text: "Obsessed with these linen pants 😭 free shipping over $50! They’re only $38 and come in tall. #ootd", category: [.product], price: "$38"),
        Case(id: "S08 yen", text: "Tokyo stationery haul ✏️ this pen is only ¥330 and it writes like a dream. Worth it!", category: [.product], price: "¥330"),
        Case(id: "S09 Canadian dollars", text: "Best winter boots I’ve ever owned. CA$189 at the outlet, waterproof, warm to -30. Buy them before they restock at full price", category: [.product], price: "CA$189"),
        Case(id: "S10 skincare routine amounts", text: "My pm skincare routine for dry skin 🌙 1. oil cleanser 2. 2 pumps hydrating toner 3. retinol (pea size) 4. thick cream. All linked in my LTK #skincare",
             category: [.product, .idea], titles: ["My pm skincare routine for dry skin"]),

        // MARK: Trips
        Case(id: "T01 days with emoji", text: """
        10 days in Portugal 🇵🇹 save this itinerary!

        Day 1-3: Lisbon
        Day 4: Sintra
        Day 5-7: Porto
        Day 8-10: Algarve

        #portugal #travelguide
        """, category: [.trip], titles: ["10 days in Portugal"], stops: ["Day 1-3: Lisbon", "Day 4: Sintra", "Day 5-7: Porto", "Day 8-10: Algarve"], days: 10),
        Case(id: "T02 route with dashes", text: "Dream Scotland road trip: Edinburgh - Glencoe - Isle of Skye - Inverness. 7 days, one tiny car, endless rain ☔️",
             category: [.trip], titles: ["Dream Scotland road trip: Edinburgh - Glencoe - Isle of Skye - Inverness", "Dream Scotland road trip", "Dream Scotland road trip: Edinburgh - Glencoe - Isle of Skye…"],
             stops: ["Edinburgh", "Glencoe", "Isle of Skye", "Inverness"], days: 7),
        Case(id: "T03 pins in a trip", text: """
        Weekend getaway from Seattle 🌲
        📍 Leavenworth
        📍 Lake Wenatchee
        📍 Snoqualmie Falls
        2 nights, all doable by car
        """, category: [.trip], titles: ["Weekend getaway from Seattle"], stops: ["Leavenworth", "Lake Wenatchee", "Snoqualmie Falls"], days: 2),
        Case(id: "T04 hike", text: "The most underrated hike near Vancouver 🥾 9 km round trip, 600 m elevation, free parking at the trailhead. Go early!",
             category: [.trip, .place], titles: ["The most underrated hike near Vancouver"]),
        Case(id: "T05 hotel with a price", text: "This treehouse Airbnb 2 hours from Atlanta has a hot tub and a sauna 😍 $210 a night, sleeps 4. Bucket list!!",
             category: [.trip, .place], titles: ["This treehouse Airbnb 2 hours from Atlanta has a hot tub and a sauna"]),
        Case(id: "T06 packing list", text: "What I packed for 2 weeks in Italy with only a carry on ✈️ 3 linen shirts, 2 pairs of shorts, 1 dress, comfy sneakers. #travel",
             category: [.trip, .idea], titles: ["What I packed for 2 weeks in Italy with only a carry on"], ingredients: 0, days: 14),

        // MARK: Ideas and noise
        Case(id: "I01 hashtags only", text: "#cleaningtok #sundayreset #homehacks #fyp", url: "https://www.tiktok.com/@tidy/video/77", category: [.idea], titles: ["Video from TikTok"]),
        Case(id: "I02 workout", text: """
        20 min full body dumbbell workout 🔥
        12 goblet squats
        10 push ups
        15 romanian deadlifts
        30 sec plank
        Repeat 4x
        """, category: [.idea], titles: ["20 min full body dumbbell workout"], ingredients: 0),
        Case(id: "I03 book list", text: """
        5 books that got me out of a reading slump 📚
        1. The Paper Garden
        2. Salt Roads Home
        3. Nine Quiet Winters
        """, category: [.idea], titles: ["5 books that got me out of a reading slump"]),
        Case(id: "I04 cleaning recipe", text: "Get grout white again: mix 1/2 cup baking soda, 1/4 cup hydrogen peroxide and 1 tsp dish soap, leave 10 minutes and scrub.",
             category: [.idea, .recipe], titles: ["Get grout white again: mix 1/2 cup baking soda, 1/4 cup hydrogen…", "Get grout white again"]),
        Case(id: "I05 diy with a drive", text: "How I organized my entire drive and photo library in one afternoon. Step 1: make one folder per year. Step 2: delete duplicates.",
             category: [.idea], titles: ["How I organized my entire drive and photo library in one afternoon"]),
        Case(id: "I06 app boilerplate", text: "Check out this video! https://www.tiktok.com/t/ZTabc123/", category: [.idea], titles: ["Post from TikTok"]),
        Case(id: "I07 quote", text: "Reminder: rest is productive too 🤍", category: [.idea], titles: ["Reminder: rest is productive too"], short: "Reminder: rest is productive too"),
        Case(id: "I08 single emoji", text: "😭😭😭", url: "https://www.instagram.com/reel/Cabc/", category: [.idea], titles: ["Reel from Instagram"]),
    ]

    /// What's wrong with one caption's reading. Empty means it's right.
    static func problems(_ c: Case) -> (item: ParsedItem, problems: [String]) {
        let item = ExtractionPipeline.parse(input: ShareInput(url: c.url.flatMap(URL.init(string:)), text: c.text), metadata: nil)
        var found: [String] = []
        if !c.category.contains(item.category) { found.append("category \(item.category.rawValue), not \(c.category.map(\.rawValue).joined(separator: "/"))") }
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        if !c.titles.isEmpty, !c.titles.contains(where: { same($0, item.title) }) { found.append("title “\(item.title)”") }
        if let short = c.short, !same(ShortTitle.make(item.title), short) { found.append("short title “\(ShortTitle.make(item.title))”") }
        // Details are checked in the right category, so one wrong guess doesn't hide what else is wrong.
        let read = c.category.contains(item.category) ? item
            : ExtractionPipeline.parse(input: ShareInput(url: c.url.flatMap(URL.init(string:)), text: c.text), metadata: nil, categoryOverride: c.category[0])
        let recipe = read.details.recipe
        if let expected = c.ingredients, (recipe?.ingredients.count ?? 0) != expected { found.append("\(recipe?.ingredients.count ?? 0) ingredients, not \(expected): \(recipe?.ingredients ?? [])") }
        for bad in c.notIngredients where recipe?.ingredients.contains(where: { $0.localizedCaseInsensitiveContains(bad) }) == true { found.append("“\(bad)” is an ingredient") }
        if let steps = c.steps, !steps.contains(recipe?.steps.count ?? 0) { found.append("\(recipe?.steps.count ?? 0) steps, not \(steps): \(recipe?.steps ?? [])") }
        if let servings = c.servings, recipe?.servings != servings { found.append("servings \(recipe?.servings ?? "none")") }
        if let time = c.time, recipe?.totalTime != time { found.append("time \(recipe?.totalTime ?? "none")") }
        if let price = c.price, read.details.product?.price != price { found.append("price \(read.details.product?.price ?? "none"), not \(price)") }
        if let place = c.place, read.details.place?.name != place { found.append("place \(read.details.place?.name ?? "none")") }
        if let city = c.city, read.details.place?.city != city { found.append("city \(read.details.place?.city ?? "none"), not \(city)") }
        if let stops = c.stops, read.details.trip?.stops != stops { found.append("stops \(read.details.trip?.stops ?? [])") }
        if let days = c.days, read.category == .trip, read.details.trip?.durationDays != days { found.append("days \(read.details.trip?.durationDays.map(String.init) ?? "none"), not \(days)") }
        for bad in c.summaryLacks where item.summary?.localizedCaseInsensitiveContains(bad) == true { found.append("summary has “\(bad)”") }
        return (item, found)
    }

    /// Fails when something that worked stops working, and when a known failure is fixed but still listed.
    func testCaptions() {
        for c in Self.cases {
            let problems = Self.problems(c).problems
            if Self.knownFailures.contains(String(c.id.prefix(3))) {
                XCTAssertFalse(problems.isEmpty, "\(c.id) reads correctly now. Remove it from knownFailures.")
            } else {
                XCTAssertTrue(problems.isEmpty, "\(c.id): \(problems.joined(separator: "; "))")
            }
        }
    }

    static let knownFailures: Set<String> = []
}
