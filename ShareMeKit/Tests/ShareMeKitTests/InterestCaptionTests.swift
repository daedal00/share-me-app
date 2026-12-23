import XCTest
@testable import ShareMeKit

/// Captions made up while writing the rules, and used to fix them, so passing here says little about new ones.
/// `BlindInterestTests` has those.
///
/// Every caption in both files, the Spanish and Korean ones too, was made up by the AI assistant that also wrote the
/// rules and the word list. None is a real post, and no native speaker of Spanish or Korean has checked them.
final class InterestCaptionTests: XCTestCase {
    /// `want` is an `Interest.id`, or nil when it belongs in none.
    struct Case { let want: String?; let text: String; init(_ want: String?, _ text: String) { (self.want, self.text) = (want, text) } }

    struct Score: Equatable, CustomStringConvertible {
        var right = 0, none = 0, wrong = 0
        var description: String { "\(right) right, \(none) not found, \(wrong) wrong" }
    }

    static func found(_ text: String) -> String? {
        let item = ExtractionPipeline.parse(input: ShareInput(text: text), metadata: nil)
        return InterestFinder.interest(in: text, category: item.category)?.id
    }

    static func score(_ cases: [Case]) -> (score: Score, problems: [String]) {
        var score = Score(), problems: [String] = []
        for c in cases {
            let id = found(c.text)
            if id == c.want { score.right += 1; continue }
            if id == nil { score.none += 1 } else { score.wrong += 1 }
            let category = ExtractionPipeline.parse(input: ShareInput(text: c.text), metadata: nil).category
            problems.append("\(id ?? "none"), not \(c.want ?? "none") [\(category.rawValue)]: \(c.text.prefix(90))")
        }
        return (score, problems)
    }

    static let cases: [Case] = [
        Case("nails", "chrome french tips for fall 🍂 almond shape, medium length. gel polish: OPI Bubble Bath + silver chrome powder #nailinspo #nails"),
        Case("nails", "가을 네일 추천 🍁 버건디 자석젤에 골드 포인트! 짧은 손톱에도 잘 어울려요 #네일아트 #가을네일 #젤네일"),
        Case("nails", "Uñas cortas con efecto espejo 💅 esmalte en gel color vino #uñas #nailart #manicura"),
        Case("nails", "bring this to your next appointment: milky pink, micro french, short squoval 🤍 #nailsofinstagram"),
        Case("nails", "press on nails that lasted me 12 days?? prep is everything, buff and dehydrate first"),
        Case("kpop", "wts photocards! seventeen heng garae hoshi + woozi lucky draw, $12 each, dm to claim #photocard #kpop #seventeen"),
        Case("kpop", "에스파 윈터 포토카드 교환 구해요 위플래시 앨범 A버전 있음 / B버전 구함 #에스파 #포카교환 #포토카드"),
        Case("kpop", "my NewJeans binder is finally complete 🐰 all 5 members, Get Up weverse version #photocardcollection #kpopcollector"),
        Case("kpop", "포카 정리하는 법 💿 바인더 속지는 4포켓이 제일 편해요"),
        Case("kpop", "Unboxing de mi lightstick nuevo y tres álbumes 😭 qué bonitas las fotocards"),
        Case("yarn", "free granny square cardigan pattern 🧶 you need 6 balls of worsted yarn, 5mm hook. chain 4, join, repeat 48 squares #crochet"),
        Case("yarn", "Patrón gratis: gorro a crochet para principiantes. Lana gruesa y aguja de 6 mm #crochet #tejido"),
        Case("yarn", "코바늘 가방 도안 공유해요 🧶 실은 면사 3합, 모사용 5호 #뜨개질"),
        Case("yarn", "knitting my first sweater, top down raglan, 4 skeins of merino #knittersofinstagram"),
        Case("workouts", "10 min core, no equipment: 3 rounds of 40s plank, 40s dead bug, 40s mountain climbers. save this for leg day after #homeworkout"),
        Case("workouts", "Rutina de glúteos en casa: 4x12 sentadillas, 4x15 puente, 3x20 patadas #fitness #entrenamiento"),
        Case("workouts", "하체 운동루틴 🔥 스쿼트 4세트, 런지 3세트, 데드리프트 3세트 #헬스 #오운완"),
        Case("workouts", "beginner dumbbell full body: goblet squat 3x10, row 3x12, press 3x10. two dumbbells is enough"),
        Case("books", "5 fantasy books that ruined me: Babel, The Will of the Many, Jade City, Piranesi, The Raven Tower #booktok"),
        Case("books", "올해 읽은 책 중 최고 📚 한강 '작별하지 않는다' 꼭 읽어보세요 #책추천 #북스타그램"),
        Case("books", "Tres novelas cortas que se leen en una tarde 📖 la autora de la segunda es increíble #libros"),
        Case("books", "books to read if you loved Normal People, all under 300 pages"),
        Case("hair", "ask your stylist for: long layers, curtain bangs, face framing. hair color is honey balayage #hairinspo"),
        Case("hair", "허쉬컷 + 애쉬브라운 염색 조합 💇‍♀️ 미용실에 이 사진 보여주세요 #허쉬컷 #머리추천"),
        Case("hair", "Corte de pelo bob con flequillo recto, pide que te lo dejen a la altura de la mandíbula ✂️"),
        Case("hair", "5 minute heatless curls with a robe belt, works on thick hair too #hairtutorial"),
        Case("tattoos", "fine line peony on the forearm, 3 hours, done at our studio 🖋️ books open for March #finelinetattoo"),
        Case("tattoos", "Ideas de tatuajes pequeños para la muñeca: luna, ola, flor #tatuajes #tattoo"),
        Case("tattoos", "작은 레터링 타투 모음 🖤 손목이랑 발목 추천"),
        Case("home", "small bedroom makeover: limewash walls, thrifted lamp, linen curtains hung high #roomdecor #homedecor"),
        Case("home", "원룸 인테리어 🛋️ 조명만 바꿔도 분위기가 달라져요 #원룸꾸미기 #인테리어"),
        Case("home", "Cómo decorar un salón pequeño: cortinas largas, sofá claro y una lámpara de pie #decoracion"),
        Case("plants", "your monstera is dying because: too much water, no drainage, low light. repot in spring with orchid bark + perlite #plantparent"),
        Case("plants", "Cómo reproducir un potus en agua 🌱 corta debajo del nudo y cambia el agua cada semana #plantas"),
        Case("plants", "초보도 키우기 쉬운 식물 5가지 🌿 물주기는 2주에 한 번 #플랜테리어"),
        Case("weddings", "wedding table ideas 🤍 taper candles, bud vases, menu cards tied with ribbon #weddinginspo #tablescape"),
        Case("weddings", "Ideas para una boda en el jardín: luces, flores silvestres y una mesa larga #boda"),
        Case("weddings", "셀프웨딩 스냅 준비물 체크리스트 💐 부케는 전날 꽃시장에서"),
        Case("outfits", "capsule wardrobe for winter: wool coat, straight jeans, loafers, grey knit #ootd #capsulewardrobe"),
        Case("outfits", "겨울 데일리룩 🧥 코트에 와이드 데님, 로퍼 조합 #데일리룩 #코디"),
        Case("outfits", "Tres outfits con el mismo blazer negro: oficina, cena y domingo"),
        Case("screen", "films to watch when you feel lost: Past Lives, Paterson, Columbus, Perfect Days #filmtok"),
        Case("screen", "이번 주말 넷플릭스 정주행 드라마추천 🍿 1. 나의 아저씨 2. 비밀의 숲"),
        Case("screen", "4 películas para ver en pareja un domingo de lluvia 🎬 #cine"),
        Case("skincare", "my evening skincare in order: oil cleanser, gel cleanser, retinol 2x a week, moisturizer. sunscreen in the morning!!"),
        Case("skincare", "Rutina facial para piel grasa: limpiador suave, niacinamida, protector solar #cuidadodelapiel"),
        Case("skincare", "건성 피부 스킨케어 순서 💧 토너 - 세럼 - 크림, 아침엔 선크림 필수"),
        Case("makeup", "soft brown eyeliner + this lip combo is all you need for uni #makeup"),
        Case("makeup", "Maquillaje natural en 5 pasos: corrector, rubor en crema, máscara, cejas y labial nude"),
        Case("makeup", "쿨톤 메이크업 💄 아이섀도우는 모브, 립틴트는 체리"),
        Case("games", "3 cozy games on nintendo switch that feel like a warm blanket: Spiritfarer, Unpacking, Stardew Valley"),
        Case("games", "둘이서 하기 좋은 보드게임 추천 🎲 패치워크, 스플렌더 대결"),
        Case("running", "couch to 5k week 1: run 60 sec, walk 90 sec, repeat 8 times. three runs a week, easy pace"),
        Case("running", "Plan para correr tu primera media maratón en 12 semanas 🏃 zapatillas de correr nuevas un mes antes"),
        Case("running", "러닝 초보 페이스 잡는 법, 러닝화는 매장에서 꼭 신어보세요"),
        Case("pets", "teaching my puppy to walk on a leash 🐶 treats at the hip, stop when he pulls #dogtraining"),
        Case("pets", "우리집 고양이가 제일 좋아하는 장난감 TOP3 🐱"),
        Case("pets", "Cómo enseñar a tu cachorro a no morder: redirige, premia y paciencia 🐾"),
        Case("photography", "pose ideas for when you hate being in front of the camera 📸 walk, look away, fix your sleeve"),
        Case("photography", "필름카메라 입문 📷 첫 카메라로 좋은 3대"),
        Case("study", "study with me: 50/10 timer, active recall, flashcards before bed. exam season tips"),
        Case("study", "시험공부 3주 플랜 📝 1주차 개념, 2주차 문제, 3주차 암기"),
        Case("languages", "10 korean phrases you’ll hear in every cafe ☕ save to practise your pronunciation #learnkorean"),
        Case("languages", "영어회화 이 표현 꼭 외우세요: I'm down = 나도 할래"),
        Case("art", "watercolor sunset for beginners 🎨 wet on wet, three colors, big brush"),
        Case("art", "아이패드 드로잉 브러쉬 공유 ✏️ 프로크리에이트 기본 브러쉬만 썼어요"),
        Case("stationery", "bullet journal spread for january ✏️ washi tape, habit tracker, one line a day"),
        Case("stationery", "11월 다꾸 📔 스티커는 다 직접 만들었어요 #다이어리꾸미기"),
        Case("crafts", "air dry clay trinket dish 🐚 roll, cut, dry 24h, sand and varnish"),
        Case("crafts", "Manualidades con cartón para una tarde en casa: una casita con ventanas de papel vegetal"),
        Case("sewing", "sew a tote bag in an hour: 1/2 m of canvas fabric, matching thread, straight seams only"),
        Case("tech", "my desk setup under $300: monitor arm, mechanical keyboard, warm light bar"),
        Case("tidying", "정리정돈 꿀팁 🧺 옷장은 색깔별로, 수납 바구니는 같은 걸로"),
        Case("tidying", "declutter with me: 10 things to throw out today. expired spices, dead pens, odd socks"),
        Case("collectibles", "labubu blind box unboxing, I got the secret one 😱"),
        Case("collectibles", "라부부 랜덤박스 까봤어요! 중복 나온 건 교환해요"),
        Case("anime", "anime with a perfect ending, no filler: Vinland Saga, Erased, Mob Psycho"),
        Case("music", "guitar chords for this song: G, D, Em, C. capo on 2 🎸"),
        Case("cars", "weekend car detailing kit: snow foam, two buckets, clay bar, wax #cartok"),
        Case("outdoors", "camping gear I regret not buying sooner ⛺ inflatable pillow, head torch, camp stove"),
        Case("outdoors", "차박 준비물 리스트 🏕️ 매트, 무시동 히터, 랜턴"),
        Case("yoga", "10 minute morning stretch for tight hips: pigeon, lizard, downward dog, breathe"),
        Case("kids", "rainy day activities for a 3 year old: tape roads on the floor, sensory bin with rice, shadow puppets"),
        Case("jewelry", "ear stack inspo ✨ two hoops, one tiny stud, nothing matching. all sterling silver"),
        Case("sneakers", "jordan 4 bred reimagined on feet, go half a size up #sneakerhead"),
        Case("coffee", "홈카페 레시피 ☕ 말차라떼는 물 온도 80도가 포인트"),
        // Belong in none
        Case(nil, "Utah road trip 🚐 Day 1: Zion. Day 2: Bryce Canyon. Day 3: Moab #roadtrip"),
        Case(nil, "Ruta en coche por Andalucía 🚗 Sevilla → Ronda → Granada en 5 días #viaje"),
        Case(nil, "제주도 2박 3일 여행 코스 🌊 1일차 애월, 2일차 성산일출봉, 3일차 서귀포 #제주여행"),
        Case(nil, "초간단 김치볶음밥 레시피 🍳 재료: 밥 1공기, 김치 1컵, 스팸 반 캔, 계란 1개 #집밥"),
        Case(nil, "Receta de tortilla de patatas: 4 huevos, 3 patatas, 1 cebolla, aceite de oliva #receta"),
        Case(nil, "Reminder: rest is productive too 🤍"),
        Case(nil, "I nailed the interview!! here’s what I said when they asked about my weakness"),
        Case(nil, "the best book a table spots in Lisbon, reserve two weeks ahead"),
        Case(nil, "투자수익 계산하는 법 쉽게 알려드려요 📈"),
        Case(nil, "hook your audience in 3 seconds: start with the result, then the story"),
        Case(nil, "how to read a balance sheet in five minutes, no finance degree"),
        Case(nil, "디카페인 원두가 왜 더 비쌀까?"),
        Case(nil, "running late again 😅 my 5 minute lunch box trick"),
        Case(nil, "오늘 하루도 수고했어요 🌙"),
        Case(nil, "Cinco frases para decir que no sin sentirte culpable"),
        Case(nil, "this playground slide is a wild ride 😂 send to a friend"),
    ]

    func testCaptions() {
        let (score, problems) = Self.score(Self.cases)
        XCTAssertTrue(problems.isEmpty, "\(score)\n" + problems.joined(separator: "\n"))
    }
}
