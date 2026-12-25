import Foundation

/// The same thing said in English, Spanish and Korean, or in another word. It lets "green sofa" find a picture the
/// phone sees a couch in, and 카페 a café in Brooklyn. Nobody who speaks Spanish or Korean from birth has checked it.
struct SearchConcepts {
    static let shared = SearchConcepts()

    /// By the stem of a term's first word.
    private var phrases: [String: [(stems: [String], id: Int)]] = [:]
    private var korean: [String: [Int]] = [:]
    /// People's names, only as a whole word: 하니까 is "because", not Hanni.
    private var people: [String: [Int]] = [:]
    /// To find what a word with a typo was meant to be.
    private var spelled: [(letters: [UInt16], mask: UInt64, id: Int)] = []
    /// "Clothes" for a dress.
    private var broader: [Int: [Int]] = [:]

    private init() {
        var numbers: [String: Int] = [:]
        for (number, line) in (Self.same + Self.groups.map(\.names)).enumerated() {
            for term in line.split(separator: ",").map({ TextTools.trimmed(String($0)) }) {
                if numbers[term] == nil { numbers[term] = number }
                let words = SearchWords.split(term)
                guard let first = words.first else { continue }
                if words.count == 1 {
                    let letters = SearchWords.letters(first)
                    spelled.append((letters, SearchWords.mask(letters), number))
                    if Words.isKorean(first) { korean[first, default: []].append(number); continue }
                }
                let stems = words.map(SearchWords.stem)
                phrases[stems[0], default: []].append((stems, number))
            }
        }
        var next = Self.same.count + Self.groups.count
        for (offset, group) in Self.groups.enumerated() {
            for member in group.members.split(separator: ",") {
                for name in member.split(separator: "/").map({ TextTools.trimmed(String($0)) }) {
                    people[name, default: []].append(next)
                    let letters = SearchWords.letters(name)
                    spelled.append((letters, SearchWords.mask(letters), next))
                }
                broader[next] = [Self.same.count + offset]
                next += 1
            }
        }
        for (wide, narrow) in Self.kinds {
            guard let wide = numbers[wide] else { continue }
            for name in narrow.split(separator: ",").map({ TextTools.trimmed(String($0)) }) { if let id = numbers[name] { broader[id, default: []].append(wide) } }
        }
    }

    /// For each word, what it means, alone or with the words beside it.
    func meanings(of words: [String], stems: [String]) -> [[Int]] {
        var result = [[Int]](repeating: [], count: words.count)
        for start in words.indices {
            if Words.isKorean(words[start]) { result[start] += koreanMeanings(of: words[start]) }
            result[start] += person(words[start])
            for phrase in phrases[stems[start]] ?? [] {
                let end = start + phrase.stems.count
                guard end <= words.count, phrase.stems.count == 1 || stems[start..<end].elementsEqual(phrase.stems) else { continue }
                for index in start..<end where !result[index].contains(phrase.id) { result[index].append(phrase.id) }
            }
        }
        return result
    }

    /// 초록소파 is "green" and "sofa". Nil if it isn't two words that are known here.
    func halves(of word: String) -> [String]? {
        guard Words.isKorean(word), word.count >= 4, korean[word] == nil else { return nil }
        let stem = Words.withoutParticle(word)
        for length in 2..<(word.count - 1) {
            let start = String(word.prefix(length)), end = String(stem.dropFirst(length))
            if korean[start] != nil, korean[end] != nil { return [start, end] }
        }
        return nil
    }

    private func person(_ word: String) -> [Int] {
        if let ids = people[word] { return ids }
        guard Words.isKorean(word) else { return [] }
        let stem = Words.withoutParticle(word)
        if let ids = people[stem] { return ids }
        // With the family name, 전정국, or the group's, 뉴진스하니.
        if stem.count == 3, let first = stem.first, Self.familyNames.contains(first), let ids = people[String(stem.dropFirst())] { return ids }
        guard stem.count >= 4 else { return [] }
        for length in 2...(stem.count - 2) where korean[String(stem.prefix(length))] != nil {
            if let ids = people[String(stem.dropFirst(length))] { return ids }
        }
        return []
    }

    func kinds(of id: Int) -> [Int] { broader[id] ?? [] }

    private func koreanMeanings(of word: String) -> [Int] {
        let stem = Words.withoutParticle(word)
        if let ids = korean[word] ?? korean[stem] { return ids }
        guard word.count > 2 else { return [] }
        // Two words written as one, 초록소파, each say something.
        var found: [Int] = []
        for length in stride(from: word.count - 1, through: 2, by: -1) {
            if let ids = korean[String(word.prefix(length))] { found += ids; break }
        }
        for length in stride(from: stem.count - 1, through: 2, by: -1) where length < stem.count {
            if let ids = korean[String(stem.suffix(length))] { found += ids; break }
        }
        return found
    }

    /// What a word nobody knows was probably meant to be.
    func guess(_ word: String) -> [Int] {
        let letters = SearchWords.letters(word), limit = min(SearchWords.allowedTypos(letters), 1), mask = SearchWords.mask(letters)
        guard limit > 0, letters.count > 4 else { return [] }
        var ids: [Int] = []
        for term in spelled where (mask & ~term.mask).nonzeroBitCount <= limit && (term.mask & ~mask).nonzeroBitCount <= limit {
            if !ids.contains(term.id), SearchWords.typos(letters, term.letters, atMost: limit) != nil { ids.append(term.id) }
        }
        return ids
    }

    /// One line for each thing. The first word is its name.
    private static let same = """
    green, verde, 초록, 초록색, 그린, 녹색, olive, sage, emerald
    red, rojo, roja, 빨강, 빨간, 빨간색, 레드, crimson, burgundy, 버건디
    blue, azul, turquoise, teal, turquesa, 청록색, 파랑, 파란, 파란색, 블루, navy, 남색
    yellow, amarillo, amarilla, 노랑, 노란, 노란색, 옐로우, mustard
    orange, naranja, 주황, 주황색, 오렌지, terracotta
    purple, morado, morada, violeta, lila, violet, lilac, lavender, 보라, 보라색, 퍼플
    pink, rosa, rosado, 분홍, 분홍색, 핑크, fuchsia
    brown, marrón, castaño, 갈색, 브라운, chestnut, chocolate brown
    black, negro, negra, 검정, 검은, 검은색, 블랙
    white, blanco, blanca, 하양, 흰색, 하얀, 화이트, ivory
    gray, grey, gris, 회색, 그레이
    beige, cream colored, nude, tan, 베이지, 누드톤
    gold, golden, dorado, 골드, 금색
    silver, chrome, plateado, 실버, 은색

    nail, fingernail, manicure, nail polish, uña, manicura, 네일, 손톱, 매니큐어
    hair, haircut, hairstyle, pelo, cabello, peinado, 머리, 헤어, 헤어스타일
    bangs, fringe, flequillo, 앞머리
    braid, plait, trenza, 땋은머리
    makeup, maquillaje, 메이크업, 화장
    skincare, skin care, cuidado de la piel, 스킨케어
    sunscreen, sunblock, spf, protector solar, 선크림, 자외선차단제
    tattoo, tatuaje, 타투, 문신

    clothes, clothing, outfit, fashion, ropa, moda, 옷, 코디, 패션, 데일리룩
    dress, gown, vestido, 원피스, 드레스
    skirt, falda, 치마, 스커트
    trousers, pants, pantalones, pantalón, 바지, 팬츠, 슬랙스
    jeans, denim, vaqueros, 청바지, 데님
    coat, abrigo, 코트
    jacket, blazer, chaqueta, 자켓, 재킷, 블레이저
    sweater, jumper, cardigan, knitwear, jersey, suéter, 니트, 스웨터, 가디건
    shirt, blouse, camisa, blusa, 셔츠, 블라우스
    t-shirt, tee, tshirt, camiseta, 티셔츠
    shoes, footwear, zapatos, calzado, 신발, 구두
    sneakers, trainers, zapatillas, 운동화, 스니커즈
    boots, botas, 부츠
    bag, handbag, purse, tote, bolso, 가방
    suitcase, luggage, carry on, maleta, equipaje, 캐리어
    hat, beanie, gorro, 모자, 비니
    jewelry, jewellery, joyas, 주얼리
    ring, anillo, 반지
    earrings, pendientes, aretes, 귀걸이
    necklace, collar de perlas, 목걸이

    home, house, casa, hogar, 집
    apartment, flat, piso, apartamento, departamento, 아파트, 원룸
    room, habitación, cuarto, 방
    bedroom, dormitorio, 침실
    living room, lounge, salón, sala de estar, 거실
    kitchen, cocina, 주방, 부엌
    bathroom, baño, 욕실, 화장실
    balcony, balcón, terrace, terraza, 발코니, 테라스
    garden, yard, jardín, 정원
    decor, interior design, decoración, 인테리어, 꾸미기
    furniture, muebles, 가구
    sofa, couch, sofá, 소파
    table, mesa, 테이블, 식탁
    desk, escritorio, 책상
    chair, silla, 의자
    bed, cama, 침대
    lamp, light, lighting, lámpara, luz, 조명, 램프, 스탠드
    rug, carpet, alfombra, 러그, 카펫
    shelf, shelves, estante, estantería, 선반
    curtains, cortinas, 커튼
    mirror, espejo, 거울

    food, comida, 음식, 먹을거
    eat, eating, meal, lunch, comer, almuerzo, 점심
    cook, cooking, cocinar, 요리, bake, baked, baking
    recipe, receta, 레시피, 만드는 법
    breakfast, desayuno, 아침식사
    dinner, cena, 저녁메뉴
    dessert, postre, 디저트
    cake, tarta, pastel, 케이크
    cookie, biscuit, galleta, 쿠키
    bread, pan de molde, sourdough, 빵
    pasta, spaghetti, 파스타
    noodles, ramen, fideos, 국수, 면요리, 라면
    rice, arroz, 밥
    chicken, pollo, 닭고기, 치킨
    beef, carne de res, ternera, 소고기
    fish, salmon, pescado, salmón, 생선, 연어
    egg, huevo, 계란, 달걀
    potato, patata, papa, 감자
    lemon, limón, 레몬
    chocolate, 초콜릿
    cheese, queso, 치즈
    soup, sopa, stew, guiso, 국물, 수프, 찌개
    salad, ensalada, 샐러드
    kimchi, 김치
    coffee, espresso, latte, 커피, 라떼, 원두
    tea, matcha, 말차, 녹차
    wine, vino, 와인
    cocktail, cóctel, 칵테일

    restaurant, eatery, bistro, restaurante, 식당, 레스토랑, 맛집
    cafe, café, coffee shop, coffee place, cafetería, 카페
    bar, pub, cocktail bar, tapas, 술집
    bakery, panadería, pastelería, 빵집, 베이커리
    pizza, pizzeria, pizzería, 피자
    shop, store, boutique, tienda, 가게, 매장, 상점, 소품샵, 편집샵
    buy, buying, comprar, 쇼핑, 구매
    sale, on sale, discount, deal, clearance, add to cart, add to bag, rebaja, descuento, 세일, 할인
    market, flea market, mercado, mercadillo, 시장
    vintage, second hand, secondhand, thrift, thrifted, segunda mano, 빈티지, 중고
    hotel, hostel, cabin, airbnb, cabaña, 호텔, 숙소, 펜션
    museum, museo, gallery, 박물관, 미술관
    park, parque, 공원
    salon, hair salon, hair studio, barber, barbershop, peluquería, 미용실, 헤어샵
    gym, gimnasio, 헬스장

    trip, travel, vacation, holiday, itinerary, viaje, ruta, vacaciones, 여행, 여행코스
    road trip, roadtrip, driving, en coche, 드라이브, 렌터카
    packing, pack, hacer la maleta, 짐싸기, 준비물
    beach, playa, 해변, 바닷가
    sea, ocean, mar, 바다
    mountain, montaña, 산, 등산
    lake, lago, 호수
    river, río, 강
    forest, woods, bosque, 숲
    snow, snowy, nieve, 눈
    city, ciudad, 도시
    temple, templo, 사찰, 절

    book, novel, libro, novela, 책, 소설, 도서
    movie, film, película, 영화
    series, tv show, k-drama, serie de televisión, 드라마
    music, song, música, canción, 음악, 노래
    concert, concierto, 콘서트
    photocard, photo card, photocards, fotocard, 포토카드, 포카, playing card
    lightstick, light stick, 응원봉
    album, álbum, 앨범
    game, juego, 게임
    photo, picture, photography, foto, 사진

    plant, houseplant, planta, 식물, 화분, 다육이
    succulent, cactus, suculenta, cactus, 다육이, 선인장
    flower, flor, bouquet, ramo, 꽃, 꽃다발
    tomato, tomate, 토마토
    dog, puppy, perro, cachorro, 강아지, 개
    bug, insect, pest, gnat, mosquito, insecto, 벌레
    cat, kitten, gato, gatito, 고양이
    bird, pájaro, 새

    workout, exercise, fitness, training, ejercicio, entrenamiento, rutina, 운동, 홈트
    running, jogging, correr, 러닝, 달리기
    yoga, stretch, stretching, estiramiento, 요가, 스트레칭
    dumbbell, weights, mancuerna, 덤벨
    legs, leg day, lower body, piernas, 하체
    climbing, bouldering, escalada, 클라이밍, 볼더링
    bike, bicycle, cycling, bici, bicicleta, 자전거

    wedding, bride, bridal, boda, novia, 웨딩, 결혼식
    birthday, cumpleaños, 생일
    party, fiesta, 파티
    christmas, xmas, navidad, 크리스마스
    gift, present, regalo, 선물
    spring, primavera, 봄
    summer, verano, 여름
    autumn, fall, otoño, 가을
    winter, invierno, 겨울
    small, tiny, little, pequeño, pequeña, chico, 작은, 좁은
    cheap, budget, affordable, barato, 저렴한, 가성비
    easy, simple, quick, fácil, 쉬운, 간단한, 초간단
    beginner, beginners, principiante, 초보, 입문
    clean, cleaning, limpiar, limpieza, 청소
    organize, organizing, storage, tidy, ordenar, organizar, 정리, 수납
    trade, trading, swap, intercambio, 교환
    kids, children, toddler, niños, 아이들, 육아
    phone, móvil, celular, 휴대폰, 핸드폰
    computer, laptop, portátil, ordenador, 노트북, 컴퓨터
    headphones, earphones, earbuds, auriculares, 헤드폰, 이어폰
    bottle, botella, 물병, 텀블러
    cup, mug, taza, 컵, 머그

    seoul, seúl, 서울
    busan, 부산
    jeju, 제주, 제주도
    tokyo, tokio, 도쿄
    japan, japón, 일본
    korea, corea, 한국
    spain, españa, 스페인
    italy, italia, 이탈리아
    france, francia, 프랑스
    london, londres, 런던
    new york, nyc, nueva york, 뉴욕
    paris, parís, 파리
    lisbon, lisboa, 리스본
    rome, roma, 로마
    barcelona, 바르셀로나
    ikea, 이케아
    muji, 무인양품
    daiso, 다이소
    amazon, 아마존

    mom, mum, mother, mamá, madre, 엄마, 어머니
    dad, father, papá, padre, 아빠, 아버지
    dance, dancing, choreography, choreo, baile, bailar, coreografía, 댄스, 춤, 안무
    laundry, washer, dryer, washing machine, lavadora, lavandería, 세탁기, 빨래, 건조기
    taco, taqueria, 타코
    hanbok, 한복

    january, jan, enero, 1월
    february, feb, febrero, 2월
    march, marzo, 3월
    april, apr, abril, 4월
    june, junio, 6월
    july, jul, julio, 7월
    august, aug, agosto, 8월
    september, sept, sep, septiembre, 9월
    october, oct, octubre, 10월
    november, nov, noviembre, 11월
    december, dec, diciembre, 12월
    instagram, insta, 인스타, 인스타그램
    tiktok, tik tok, 틱톡
    youtube, yt, 유튜브
    """.split(separator: "\n").map(String.init).filter { !$0.isEmpty }

    /// Asking for the first finds the others too, but not the other way around.
    private static let kinds: [(String, String)] = [
        ("coat", "jacket"), ("jacket", "coat"), ("recipe", "cook"),
        ("clothes", "dress, skirt, trousers, jeans, coat, jacket, sweater, shirt, t-shirt, shoes, sneakers, boots"),
        ("shoes", "sneakers, boots"),
        ("jewelry", "ring, earrings, necklace"),
        ("furniture", "sofa, table, desk, chair, bed, shelf"),
        ("decor", "lamp, rug, curtains, mirror, furniture"),
        ("home", "apartment, bedroom, living room, kitchen, bathroom, decor"),
        ("room", "bedroom, living room, kitchen, bathroom"),
        ("dessert", "cake, cookie"), ("noodles", "pasta"),
        ("restaurant", "bar, pizza"), ("shop", "market"),
        ("trip", "road trip"), ("plant", "succulent, flower"),
        ("workout", "running, yoga, dumbbell, legs, climbing"),
        ("japan", "tokyo"), ("korea", "seoul, busan, jeju"), ("spain", "barcelona"), ("italy", "rome"), ("france", "paris"),
    ]

    private static let familyNames: Set<Character> = Set("김이박최정강조윤장임한오서신권황안송전홍유고문양손배백허남심노하곽성차주우구민류나진지")

    /// K-pop groups with what fans call them for short, and members who are known by one name in both scripts. Names that
    /// are also everyday words, such as Rosé, Han or 가을, are left out, and so is anyone this list's author wasn't sure of.
    private static let groups: [(names: String, members: String)] = [
        ("bts, bangtan, bangtan sonyeondan, 방탄, 방탄소년단", "jungkook/정국, jimin/지민, taehyung/태형, yoongi/윤기, seokjin/석진, namjoon/남준, hoseok/호석, jhope/제이홉"),
        ("blackpink, 블랙핑크, 블핑", "jisoo/지수, jennie/제니, lisa/리사"),
        ("seventeen, svt, 세븐틴", "mingyu/민규, wonwoo/원우, hoshi/호시, jeonghan/정한, joshua/조슈아, woozi/우지, vernon/버논, seungkwan/승관, scoups/에스쿱스"),
        ("stray kids, straykids, skz, 스트레이키즈, 스트레이 키즈, 스키즈", "felix/필릭스, hyunjin/현진, changbin/창빈, seungmin/승민, bangchan/방찬"),
        ("txt, tomorrow x together, 투모로우바이투게더, 투바투", "yeonjun/연준, soobin/수빈, beomgyu/범규, taehyun/태현, hueningkai/휴닝카이"),
        ("enhypen, 엔하이픈", "jungwon/정원, heeseung/희승, sunghoon/성훈, sunoo/선우"),
        ("newjeans, new jeans, 뉴진스", "minji/민지, hanni/하니, danielle/다니엘, haerin/해린, hyein/혜인"),
        ("ive, 아이브", "wonyoung/원영, yujin/유진, leeseo/이서"),
        ("aespa, 에스파", "karina/카리나, winter/윈터, giselle/지젤, ningning/닝닝"),
        ("le sserafim, lesserafim, lsf, 르세라핌", "kazuha/카즈하, chaewon/채원, yunjin/윤진, eunchae/은채, sakura/사쿠라"),
        ("gidle, g idle, g i dle, g dle, 여자아이들, 여자 아이들", "miyeon/미연, minnie/민니, soyeon/소연, yuqi/우기, shuhua/슈화"),
        ("twice, 트와이스", "nayeon/나연, jeongyeon/정연, momo/모모, sana/사나, jihyo/지효, dahyun/다현, chaeyoung/채영, tzuyu/쯔위"),
        ("nct, 엔시티, nct dream, nct 127, 엔시티 드림", "jaemin/재민, jeno/제노, haechan/해찬, renjun/런쥔, taeyong/태용, jaehyun/재현, doyoung/도영"),
        ("exo, 엑소", "baekhyun/백현, chanyeol/찬열, sehun/세훈"), ("red velvet, 레드벨벳, 레벨", "irene/아이린, seulgi/슬기, yeri/예리"),
        ("ateez, 에이티즈", "hongjoong/홍중, seonghwa/성화, wooyoung/우영, mingi/민기"), ("itzy", "yeji/예지, ryujin/류진, chaeryeong/채령, yuna/유나"),
        ("riize, 라이즈", "wonbin/원빈, sungchan/성찬"), ("illit, 아일릿", "wonhee/원희, minju/민주"), ("zerobaseone, zb1, 제로베이스원, 제베원", "zhanghao/장하오, hanbin/한빈"),
        ("nmixx, 엔믹스", "haewon/해원, sullyoon/설윤"), ("babymonster, 베이비몬스터, 베몬", ""), ("the boyz, theboyz, 더보이즈", ""), ("boynextdoor, bnd, 보이넥스트도어", ""),
        ("stayc, 스테이씨", ""), ("mamamoo, 마마무", ""), ("bigbang, big bang, 빅뱅", ""), ("shinee, 샤이니", ""), ("got7, 갓세븐", ""), ("monsta x, 몬스타엑스", ""),
        ("day6, 데이식스", ""), ("tws, 투어스", ""), ("girls generation, snsd, 소녀시대", ""), ("iu, 아이유", ""),
    ]
}
