#if DEBUG
import Foundation

/// 800 made-up messy saves of many interests, as people's libraries are: captions full of emoji and hashtags, screenshots,
/// pictures without words and links that came by themselves. Search is measured on it (`MessySearchTests`) and the debug
/// build can be filled with it (`-messyLibrary`). Every name in it is invented.
public enum MessyLibrary {
    public struct Save: Sendable {
        /// Set for the ones a test looks for.
        public let key: String
        public let item: ParsedItem
        public let note: String?
        public let collections: [String]
        public let picture: PictureWords
        public let daysAgo: Int

        /// A drawing the debug build has that is something like the picture, where there is one.
        public var drawing: String? {
            let things = picture.things.joined(separator: " ")
            let drawings = [("fingernail", "nail-red"), ("nail", "nails"), ("cake", "cookies"), ("food", "orzo"), ("sofa", "home"), ("furniture", "home"), ("tile", "home"),
                            ("cup", "cafe"), ("flower", "nail-daisy"), ("tree", "redwoods"), ("water", "pier"), ("sky", "coast")]
            return drawings.first { things.contains($0.0) }?.1
        }
    }

    public static var saves: [Save] { sought + filler }

    /// key | caption | labels | colors | text in the picture. A key starting with `c` is a link with a caption, `s` a
    /// screenshot, `p` a picture and `b` a link alone.
    private static let written = """
    c1|POV you finally ripped out the uppers 😮‍💨 comment KITCHEN for the full source list #renovation #whitekitchen #openshelving #fyp|||
    c2|we waited 2 hrs and i would do it again. cacio e pepe >>> 📍Trattoria Bellvista, Chicago #chicagoeats #foodie|||
    c3|38g of protein and it tastes like dessert?? cottage cheese + eggs + blueberries, blend, bake 350 for 30 #highprotein #breakfastideas|||
    c4|ok this is THE chore coat. workwear, navy, runs big. link in bio #menswear #thebear|||
    c5|do this every night before bed your back will thank you 🙏 child's pose, cat cow, 90/90 #mobility #backpain|||
    c6|healed fine line by me ✨ books open for march #finelinetattoo #smalltattoo #eartattoo|||
    c7|adding this to the list immediately 🌴 Casa Marisol, Tulum. the plunge pool is private!! #tulum #boutiquehotel|||
    c8|stop overwatering. sticky traps + mosquito bits, two weeks, gone. #plantcare #houseplanttips|||
    c9|small biz alert 🕯️ hand poured fig + cedar, comes in a ceramic you can reuse $38 #giftideas #smallbusiness|||
    c10|my first ever beanie!! took one evening, 6mm hook, chunky yarn, free pattern on my page #crochettok #beginnercrochet|||
    s1||document|white|9:41  NestFinder  $1,950/mo 1 bd 1 ba 640 sqft  In unit laundry  Available Feb 1  Contact property
    s2||person, crowd|black, purple|TICKETS ON SALE FRIDAY  Paper Lantern Club  March 14  The Foundry Room  Doors 7PM
    s3||screenshot|white|Dana  omg get the Moonmeadow one  the rice one spf 50  its like $18
    s4||shoes|gray|Stridewell Cirrus 9  $145 $108.95  Select size  Add to cart  Free returns
    s5||document|white|Welcome to Pine Hollow!  Network: pinehollow_guest  Password: trout-lantern-88  Checkout 11am
    s6||document, handwriting|beige|3 ripe bananas  1/2 c butter  1 c sugar  2 eggs  bake 1 hr 350
    s7||book|blue|The Eight-Armed Tide  Marlo Finch  A Novel
    s8||screenshot|black|Grief is just love with no place to go.  @thequietpage
    s9||document|white|Fox & Finch Hair Studio  (512) 555-0148  Tue-Sat 10-6
    s10||document|white|Shopwell  DESKRA Single Monitor Mount, Gas Spring  $29.99  4.6 stars
    p1||fingernail, hand|red|
    p2||sofa, living_room|blue|
    p3||hair, portrait|brown|
    p4||dress, person|green|
    p5||bathroom, tile|white, green|
    p6||flower, bouquet|white, pink|
    p7||cake, dessert|pink|
    p8||shoes, boots|black|
    p9||tattoo, arm|black|
    p10||bookshelf, furniture|brown|
    b1||||
    b2||||
    b3||||
    b4||||
    b5||||
    b6||||
    b7||||
    b8||||
    b9||||
    b10||||
    c11|centering finally clicked 🏺 cone your clay up and down three times before you open it #pottery #wheelthrowing|||
    c12|white sneakers looking dingy?? baking soda + dish soap + an old toothbrush, air dry, do NOT use the machine #cleaninghacks|||
    c13|knight f7 and your opponent cries. the fried liver, move by move ♟️ #chess #chessopenings|||
    c14|toddler wont sleep? we moved bedtime EARLIER and it changed everything 😴 #parentingtips #toddlermom|||
    c15|paid off $11k this year using the envelope method, here is my exact spreadsheet 💸 #debtfree #budgeting|||
    c16|seal your tent seams before the trip not after you wake up in a puddle ⛺️ #camping #gearcare|||
    c17|reverse sear is the only way i cook a ribeye now 🥩 250 until 120 inside then screaming hot pan|||
    c18|my pothos was crispy for a month. moved it off the radiator and look 🌿 #plantrevival|||
    c19|the 3 chords that play half the songs you know 🎸 G C D, switch slowly #guitarlesson #beginnerguitar|||
    c20|golden hour isnt the only trick. put the window BESIDE your subject, not behind #photographytips|||
    s11||document|white|Harbor Vet Clinic  Puppy schedule  8 wks first shots  12 wks booster  16 wks rabies
    s12||document|white|Lakeside Library  Story time Saturdays 10:30am  Ages 2-5  Free
    s13||screenshot|white|Priya  the ferry to Gull Island leaves at 7:40 and 2:15, buy tickets at the dock
    s14||document|white|Cedar Ridge Trail  5.8 mi loop  1,100 ft gain  Dogs on leash  Parking fills by 9
    s15||screenshot|black|Settings to film the night sky: ISO 3200, f/2.8, 20 seconds, manual focus
    s16||document|white|Thread & Bobbin  Intro to Sewing  make a zip pouch  Sundays  $45
    p11||bicycle|red|
    p12||fish, aquarium|blue, orange|
    p13||snow, mountain, person|white, blue|
    p14||board_game, table|brown, green|
    """

    private static func link(_ number: Int) -> URL? { URL(string: "https://www.instagram.com/reel/M\(number)x/") }

    private static func parsed(_ input: ShareInput, isPicture: Bool = false) -> ParsedItem {
        var item = ExtractionPipeline.parse(input: input, metadata: nil)
        if isPicture { item.title = InboxEntry.pictureTitle }
        return item
    }

    private static func words(_ labels: String, _ colors: String, _ text: String = "") -> PictureWords {
        func list(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        return PictureWords(things: list(labels), colors: list(colors), text: text)
    }

    /// The ones a test looks for, as the app makes them from what was shared.
    private static let sought: [Save] = written.split(separator: "\n").enumerated().map { number, line in
        let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let (key, caption, text) = (fields[0], fields[1], fields[4])
        let input: ShareInput
        switch key.first {
        case "c": input = ShareInput(url: link(number), text: caption)
        case "s": input = ShareInput(text: text)
        case "p": input = ShareInput()
        default: input = ShareInput(url: link(number))
        }
        return Save(key: key, item: parsed(input, isPicture: key.first == "p"), note: nil, collections: [], picture: words(fields[2], fields[3], text),
                    daysAgo: 20 + number * 17 % 500)
    }

    /// Everything that gets in their way.
    private static let filler: [Save] = {
        var all = SearchLibrary.saves.map { save in
            Save(key: "", item: ParsedItem(category: save.category, title: save.title, author: save.author, platform: .instagram, rawText: save.caption, details: save.details),
                 note: save.note.isEmpty ? nil : save.note, collections: save.collection.isEmpty ? [] : [save.collection], picture: words(save.labels, save.colors, save.pictureText), daysAgo: save.daysAgo)
        }
        func add(_ item: ParsedItem, _ picture: PictureWords = PictureWords(), daysAgo: Int) {
            all.append(Save(key: "", item: item, note: nil, collections: [], picture: picture, daysAgo: daysAgo))
        }
        for number in 0..<270 { add(parsed(ShareInput(url: link(1000 + number))), daysAgo: number * 7 % 700) }
        let things = ["fingernail, hand", "hair, portrait", "person, clothing", "food", "sofa, living_room", "houseplant", "dress, person", "shoes", "cake, dessert", "flower", "document"]
        let colors = ["red", "white", "blue", "green", "black", "brown", "pink", "beige", ""]
        for number in 0..<110 { add(parsed(ShareInput(), isPicture: true), words(things[number % 11], colors[number * 4 % 9]), daysAgo: number * 5 % 600) }
        let shots = ["Order confirmed  arriving Tuesday  $24.10", "Lena  are we still on for saturday  yes!!", "Boarding pass  Gate B14  Seat 22C", "Notes  milk eggs paper towels",
                     "Your appointment  Feb 3 at 2:30 PM", "Wi-Fi  Network  Settings"]
        for number in 0..<60 { add(parsed(ShareInput(text: shots[number % 6] + " \(number)")), words("document", "white", shots[number % 6]), daysAgo: number * 11 % 600) }
        return all
    }()
}
#endif
