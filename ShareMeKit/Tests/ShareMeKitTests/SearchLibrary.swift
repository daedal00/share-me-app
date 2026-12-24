import Foundation
@testable import ShareMeKit

/// A made-up library of 300 saves about 12 things and a few others, to measure search on: 100 written one by one, which the searches in
/// `SearchTests` look for, and 200 put together from lists of words, which get in their way.
///
/// All of it was made up by the AI assistant that also wrote the search, and no native speaker of Spanish or Korean has
/// checked it. What pictures show is a guess at what the phone would see in them, not something it saw.
enum SearchLibrary {
    /// A Tuesday.
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 18))!
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 1
        return calendar
    }()

    struct Save {
        var key: String
        var category: ItemCategory
        var title, caption, author, place, collection, note: String
        /// What the phone would make of the picture.
        var labels, colors, pictureText: String
        var daysAgo: Int

        var date: Date { SearchLibrary.now.addingTimeInterval(-Double(daysAgo) * 86_400) }
        var parts: [String] { place.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
        var details: ItemDetails {
            switch category {
            case .place: return ItemDetails(place: PlaceDetails(name: title, city: parts.last, kind: parts.first))
            case .product: return ItemDetails(product: ProductDetails(price: parts.first, store: parts.last))
            case .trip: return ItemDetails(trip: TripDetails(stops: parts))
            case .recipe, .idea: return ItemDetails()
            }
        }
        /// What search looked in before it had an index.
        var oldText: String {
            [title, note, author, caption, category == .trip ? "\(parts.count) stops" : parts.joined(separator: " · ")].joined(separator: " ")
        }
    }

    /// key | category | title | caption | author | kind and city, price and store, or stops | collection | picture: things; colors; words | days ago | note
    private static let written = """
    n1|idea|Picture|||||fingernail, hand; green, white;|12|
    n2|idea|Chrome french tips|chrome french tips on almond nails, short #nailinspo|@gelbymarta|||hand; silver, pink;|40|
    n3|idea|가을 네일 추천|버건디 자석젤에 골드 포인트 #가을네일|@nail.haru|||hand; red, gold;|75|
    n4|idea|Uñas de Navidad|rojo oscuro con copos de nieve blancos #uñasnavidad|@unas.lola|||hand; red, white;|5|
    n5|idea|Press ons that last two weeks|buff, dehydrate, glue, press for 30 seconds|@tiptoptips|||;;|200|
    n6|place|Gloss Bar||@glossbar|Nail salon, Chicago|||60|ask for Dana
    n7|idea|Picture|||||hand, flower; purple;|3|
    n8|idea|Cherry nails|tiny cherries on a milky base 🍒 #nailart|@pinkypaints||Wedding prep|hand; red, white;|22|
    h1|idea|Honey balayage on dark hair|ask for face framing and a gloss at the end|@colorbyines|||hair, portrait; brown, yellow;|31|
    h2|idea|Corte bob con flequillo|a la altura de la mandíbula, sin capas ✂️|@pelo.recto|||portrait, hair; black;|90|
    h3|idea|허쉬컷 스타일링|드라이기로 뿌리만 살리고 끝은 고데기|@hair_mina|||portrait;;|16|
    h4|idea|Five minute braided bun|for second day hair, two pins only|@braidsandpins|||hair; yellow;|140|
    h5|idea|Picture|||||hair, portrait; pink;|50|show this to Tess
    h6|product|Heatless curling rod|satin, comes with two scrunchies||$14, Amazon|||8|
    h7|idea|How to cut curtain bangs yourself|small sections, point cut, stop before you think you should|@scissorhappy|||;;|260|
    h8|idea|Mechas miel para castañas|mantenimiento cada cuatro meses|@salon.vera|||hair; brown;|44|
    o1|product|Linen wide leg trousers|run long, size down||$79, Uniqlo||trousers, clothing; beige;|18|
    o2|idea|What I wore to a winter wedding|velvet dress, tights, block heels|@nadiagetsdressed||Wedding prep|dress, person; green;|28|
    o3|idea|키 작은 사람 코트 고르는 법|기장은 무릎 위, 어깨선은 딱 맞게|@daily_seo|||coat, person; gray;|37|
    o4|product|Leather ankle boots|resoleable, comes in brown and black||€145, Vinted||boots; brown;|65|
    o5|idea|Tres looks con blazer negro|oficina, cena y domingo|@armariodeclara|||jacket, person; black;|11|
    o6|product|Silk slip skirt|midi length, elastic waist||$48, Quince||skirt; blue;|120|
    o7|idea|Picture|||||dress, person; yellow;|33|
    o8|idea|Capsule wardrobe for travel|10 pieces, 14 outfits, one carry on|@packlightpaula|||clothing, suitcase; beige, white;|170|
    o9|product|Chunky knit cardigan|wool blend, runs big||$60, Zara||sweater; red;|9|
    d1|idea|Small bedroom makeover|limewash walls, thrifted lamp, linen curtains|@tinyflatbigdreams||Our flat|bedroom, bed, lamp; beige;|55|
    d2|product|Mushroom table lamp|dimmable, warm light||$35, IKEA|Our flat|lamp, table; orange;|21|
    d3|idea|원룸 거실 꾸미기|소파를 창가로 옮겼더니 넓어 보여요|@oneroom.log|||sofa, living_room; white;|47|
    d4|idea|Cocina pequeña antes y después|azulejos adhesivos y estantes de madera|@casa.mini|||kitchen; white, brown;|80|
    d5|idea|Picture|||||sofa, living_room; green;|26|
    d6|idea|How to hang a gallery wall without measuring|paper templates and painter's tape|@frameitfiona|||picture_frame, wall;;|150|
    d7|product|Vintage kilim rug|2x3 metres, some fading||$210, Etsy||rug; red, blue;|14|
    d8|place|Fern Street Flat|two bedrooms, balcony, no lift||Apartment, Lisbon|Flats to see|building, balcony; yellow;|6|call them monday
    d9|idea|Laundry room shelves for under $50|pine boards and black brackets|@builtbybo|||shelf;;|310|
    r1|recipe|Lemon orzo with chicken|one pan, 30 minutes|@cookwithjamie|||food, pasta; yellow;|4|
    r2|recipe|Gochujang butter noodles|noodles, 2 tbsp gochujang, butter, scallions|@noodlenora|||food, noodles; red;|19|
    r3|recipe|김치볶음밥|밥 1공기, 김치 1컵, 스팸, 계란|@jipbap.daily|||food, rice; red;|52|
    r4|recipe|Tortilla de patatas|4 huevos, 3 patatas, 1 cebolla|@abuela.pilar|||food; yellow;|100|
    r5|recipe|Brown butter chocolate chip cookies|chill the dough overnight|@bakerbea||Christmas baking|cookie, food; brown;|24|
    r6|recipe|Tiramisú sin huevo|mascarpone, café y bizcochos|@dulce.vero|||dessert, food; brown;|66|
    r7|recipe|떡볶이|떡, 고추장, 어묵, 설탕 1큰술|@bunsik_lab|||food; red;|13|
    r8|recipe|Sheet pan salmon and broccoli|400F for 12 minutes, miso glaze|@weeknightwes|||food, fish; orange, green;|35|
    r9|recipe|Overnight oats three ways|oats, yogurt, chia, berries|@bakerbea|||food;;|230|
    c1|place|Devoción|get the cardamom bun|@brooklynbites|Café, Brooklyn|NYC with Mia|coffee, cup; brown;|34|
    c2|place|Bar Sotano|tiny, no reservations, order the squid||Tapas bar, Barcelona|||29|
    c3|place|온기 커피|조용하고 창가 자리가 좋아요|@seongsu.note|카페, 서울||coffee, window; white;|23|
    c4|place|Lucali|cash only, go before five|@slicequest|Pizzeria, Brooklyn|NYC with Mia|pizza; red;|88|
    c5|place|Mercado de la Reina|terraza y buen vermut|@madridcome|Restaurante, Madrid||;;|41|
    c6|place|Sunday Sheep Coffee|the one with the blue door||Coffee shop, Portland||door, building; blue;|2|
    c7|place|Ramen Nagi|open until 2am, solo seats|@latenightlou|Ramen restaurant, Tokyo|Japan 2027|noodles, food;;|125|
    c8|place|La Pepita|croquetas de jamón y queso azul||Restaurante, Barcelona|||70|
    c9|place|Tartine|line moves fast, morning bun|@slicequest|Bakery, San Francisco||bread, pastry;;|250|
    s1|place|Muji Flagship|stationery on the second floor||Store, Tokyo|Japan 2027||126|
    s2|place|Beacon's Closet|sells by colour, go on a weekday|@thriftwithtam|Vintage shop, Brooklyn|NYC with Mia|clothing, store;;|36|
    s3|product|Ceramic pour over set|handmade, takes standard filters||$42, Etsy||cup, pottery; white;|58|
    s4|place|El Rastro|domingos hasta las tres, llega pronto|@madridcome|Mercadillo, Madrid|||43|
    s5|product|Noise cancelling headphones|refurbished, one year warranty||$180, Best Buy||headphones; black;|15|
    s6|place|성수 소품샵 거리|주말엔 사람 많아요|@seongsu.note|소품샵, 서울|||27|
    s7|product|Rechargeable bike light|USB-C, waterproof||$22, Decathlon||;;|95|
    s8|product|Botella térmica 750 ml|aguanta el frío 24 horas||25 €, Decathlon||bottle; green;|20|
    t1|trip|Utah road trip|five parks, rent a camper in Vegas|@vanlifevic|Zion, Bryce Canyon, Moab||canyon, desert; orange;|110|
    t2|trip|Ruta por Andalucía|cinco días en coche|@viajaconsol|Sevilla, Ronda, Granada|||62|
    t3|trip|제주도 2박 3일|렌터카 필수, 바람 많이 불어요|@jeju.walk|애월, 성산일출봉, 서귀포||beach, sea; blue;|48|
    t4|idea|Carry on packing list|roll, don't fold, wear the boots|@packlightpaula|||suitcase;;|171|
    t5|trip|Weekend in Lisbon|tram 28 early, pastéis after|@miradouromax|Alfama, Belém, Sintra|Flats to see|city, tram; yellow;|7|
    t6|place|Cabana Rio|wake up on the river, two night minimum||Cabin, Asheville||cabin, forest, river; green;|82|birthday idea
    t7|idea|Picture|||||mountain, lake, snow; blue, white;|56|
    t8|trip|Kyoto in three days|temples before eight, market after|@slowmaps|Fushimi Inari, Arashiyama, Nishiki||temple; red;|127|
    k1|idea|WTS seventeen photocards|heng garae set, $12 each, dm to claim|@pcswithpri|||playing_card, person;;|10|
    k2|idea|에스파 윈터 포카 교환|A버전 있음 B버전 구함|@winterbear|||person; blue;|17|
    k3|idea|How I sleeve and store my photocards|inner sleeve, toploader, binder|@binderbabe|||book, playing_card; pink;|85|
    k4|idea|응원봉 배터리 교체하는 법|건전지는 AAA 세 개|@fan.tip|||;;|130|
    k5|product|Album display shelf|holds 40 albums, acrylic||$32, Amazon||shelf; white;|45|
    k6|idea|Concert checklist|lightstick, power bank, clear bag, earplugs|@binderbabe|||concert, crowd; purple;|38|
    k7|idea|Colección de fotocards de mi hermana|tres años de álbumes y una carpeta rosa|@carpeta.rosa|||playing_card, book; pink;|61|
    b1|idea|5 fantasy books that ruined me|Babel, Jade City, Piranesi, The Raven Tower, Circe|@pagesandpaws|||book; brown;|25|
    b2|idea|Libros cortos para una tarde|Pedro Páramo, La tregua, Aura|@lecturas.ali|||book;;|72|
    b3|idea|올해 읽은 책 중 최고|작별하지 않는다, 아몬드|@chaek.nook|||book, table;;|30|
    b4|idea|If you liked Normal People|quiet, sad, Irish, under 300 pages|@pagesandpaws|||book; blue;|98|
    b5|product|The Midnight Library|paperback||$12, Bookshop||book; blue;|39|for Dad
    b6|idea|Picture|||||book, bookshelf;;THE SECRET HISTORY Donna Tartt|32|
    b7|idea|How to get out of a reading slump|re-read a favourite, no phone after ten|@slowchapter|||;;|180|
    p1|idea|Why your monstera has yellow leaves|overwatering, almost always|@leafitalone|||houseplant, leaf; green, yellow;|46|
    p2|idea|Cómo reproducir un potus en agua|corta debajo del nudo|@verdeencasa|||houseplant, glass; green;|78|
    p3|idea|겨울철 다육이 물주기|한 달에 한 번이면 충분해요|@dayuk.home|||succulent, plant_pot; green;|1|
    p4|product|Self watering planter|terracotta look, 20 cm||$28, The Sill||plant_pot; orange;|53|
    p5|idea|Balcony tomatoes from seed|start indoors in march, stake early|@dirtunderdana|||tomato, plant; red, green;|275|
    p6|idea|Picture|||||flower, garden; pink;|105|mum's birthday
    p7|idea|Cactus soil mix|half grit, half compost, a handful of perlite|@leafitalone|||cactus; green;|160|
    w1|idea|10 minute core, no equipment|plank, dead bug, mountain climbers, repeat|@sweatwithsam|||person, exercise;;|42|
    w2|idea|Rutina de glúteos en casa|sentadillas, puente, zancadas, 4 series|@fitconmar|||exercise;;|68|
    w3|idea|하체 운동 루틴|스쿼트 4세트, 런지 3세트|@oh.unwan|||gym, person;;|49|
    w4|idea|Couch to 5k week one|run a minute, walk ninety seconds, eight times|@slowrunnerclub|||running, person;;|115|
    w5|product|Adjustable dumbbells|2 to 24 kg, small footprint||$189, Decathlon||dumbbell; black;|57|
    w6|idea|Hip stretches for desk people|pigeon, couch stretch, ninety ninety|@bendybex|||yoga, person;;|92|
    w7|place|Vertical Bouldering|beginner nights on thursdays||Climbing gym, Denver||climbing;;|64|
    w8|idea|Dumbbell full body for beginners|goblet squat, row, press, 3x10|@sweatwithsam|||dumbbell, person;;|205|
    x1|idea|How to clean white sneakers|baking soda, dish soap, old toothbrush|@freshbyfred|||shoes; white;|73|
    x2|idea|Trucos para doblar camisetas|caben el doble en el cajón|@orden.ana|||clothing, drawer;;|51|
    x3|idea|Questions to ask on a first call with a landlord|deposit, heating, who fixes what|@movingwithmo||Flats to see|;;|27|
    """

    static let saves: [Save] = written.split(separator: "\n").map { line in
        var fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        // A place without a picture was written with one bar less.
        if fields.count == 9 { fields.insert("", at: 7) }
        let picture = fields[7].split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } + ["", "", ""]
        return Save(key: fields[0], category: ItemCategory(rawValue: fields[1])!, title: fields[2], caption: fields[3], author: fields[4], place: fields[5],
                    collection: fields[6], note: fields[9], labels: picture[0], colors: picture[1], pictureText: picture[2], daysAgo: Int(fields[8])!)
    } + filler

    /// Other saves about the same things. Always the same ones.
    private static let filler: [Save] = {
        let subjects: [(ItemCategory, [String], [String], String)] = [
            (.idea, ["Matte nude nails", "Marble gel set", "Spring nail ideas", "젤네일 모음", "Uñas cortas nude", "Aura nails"], ["two thin coats and a top coat", "short and easy to grow out", "오래가는 팁도 있어요", "ideas para la semana"], "hand"),
            (.idea, ["Layered cut for thin hair", "Copper hair color", "Slick back ponytail", "레이어드컷 모음", "Trenzas fáciles", "Scalp care routine"], ["bring a photo to your stylist", "works on damp hair", "손질이 쉬워요", "en cinco minutos"], "hair"),
            (.product, ["Oversized denim jacket", "Ribbed tank top", "Wool scarf", "Canvas tote", "Vestido de lino", "니트 조끼"], ["fits true to size", "washes well", "talla grande", "사이즈 여유 있어요"], "clothing"),
            (.idea, ["Hallway storage ideas", "Neutral living room", "Bathroom shelf styling", "작은 방 수납", "Dormitorio en tonos tierra", "Window seat DIY"], ["renter friendly", "all thrifted", "공간이 넓어 보여요", "con poco presupuesto"], "furniture"),
            (.recipe, ["Creamy tomato soup", "Chickpea curry", "Garlic shrimp pasta", "된장찌개", "Arroz con pollo", "Banana bread"], ["ready in 25 minutes", "one pot", "재료는 간단해요", "para cuatro personas"], "food"),
            (.place, ["Corner Table", "Night Owl", "Casa Lola", "밤의 식탁", "Little Fern", "Harbor House"], ["book ahead on fridays", "great lunch menu", "분위기 좋아요", "buena relación calidad precio"], "restaurant"),
            (.product, ["Stackable storage boxes", "Glass water bottle", "Desk organizer", "수납 바구니", "Mochila urbana", "Wool blanket"], ["ships in three days", "on sale until sunday", "가성비 좋아요", "envío gratis"], "box"),
            (.trip, ["Three days in Rome", "Scotland by train", "Croatia by ferry", "부산 1박 2일", "Fin de semana en Oporto", "Pacific coast drive"], ["book the train early", "best in september", "바다가 예뻐요", "mejor en primavera"], "landscape"),
            (.idea, ["Album unboxing", "Photocard binder layout", "Light stick decor", "앨범 포카 정리", "Mi estantería de álbumes", "Concert outfit ideas"], ["all versions", "comeback season", "버전별로 정리했어요", "por fin completa"], "book"),
            (.idea, ["Cozy mysteries for winter", "Sci-fi for beginners", "My reading journal", "에세이 추천", "Novelas para el verano", "Audiobooks for long drives"], ["all under 300 pages", "library finds", "잠들기 전에 읽기 좋아요", "de autoras nuevas"], "book"),
            (.idea, ["Snake plant care", "Propagation station", "Herb garden on a windowsill", "관엽식물 분갈이", "Orquídeas en casa", "Low light plants"], ["water every two weeks", "bright indirect light", "통풍이 중요해요", "riego una vez por semana"], "houseplant"),
            (.idea, ["Upper body in 20 minutes", "Morning mobility", "Glute day", "전신 홈트", "Rutina de espalda", "Treadmill intervals"], ["three rounds", "rest 60 seconds", "매트만 있으면 돼요", "sin equipo"], "exercise"),
        ]
        let authors = ["@daily.finds", "@mika.saves", "@thelistclub", "@todo.bonito", "@joah.log", "@studio.oak", "@westwardwill", ""]
        let cities = ["Austin", "Rome", "Seattle", "부산", "Valencia", "Toronto", "Berlin"], stores = ["Target", "H&M", "Etsy", "Amazon", "오늘의집", "Mango"]
        let colors = ["white", "beige", "black", "gray", "brown", "white, black", ""]
        return (0..<200).map { i in
            let (category, titles, captions, label) = subjects[i % 12]
            let turn = i / 12
            let place = switch category {
            case .place: "Restaurant, \(cities[turn % 7])"
            case .product: "$\(15 + i % 90), \(stores[(turn + i) % 6])"
            case .trip: "One, Two"
            default: ""
            }
            return Save(key: "f\(i)", category: category, title: titles[turn % 6], caption: captions[(turn / 6 + i) % 4], author: authors[(i * 5 + turn) % 8], place: place,
                        collection: "", note: "", labels: label, colors: colors[(i * 3 + turn) % 7], pictureText: "", daysAgo: 1 + (i * 37) % 360)
        }
    }()
}
