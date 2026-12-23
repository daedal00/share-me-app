import XCTest
@testable import ShareMeKit

/// 50 captions written after the rules and the word list were finished and committed, and run once before anything was
/// changed for them. Then 18 of the 40 that have an interest were found (45%), 22 weren't, and none was wrong. The 10
/// that belong in none were all left alone. The aim was 70% found and at most 5% wrong, so it missed the first.
/// The rules were then widened with these captions in view, so what they score now says nothing about new ones.
///
/// They were made up by the same AI assistant that wrote the rules, which makes them easier than what people really
/// save, and no native speaker of Spanish or Korean has checked them. Real captions should replace them.
final class BlindInterestTests: XCTestCase {
    typealias Case = InterestCaptionTests.Case

    static let cases: [Case] = [
        Case("nails", "obsessed with this set 😍 cat eye topped with tiny pearls, booked again for december"),
        Case("nails", "Mis favoritas para Navidad 🎄 rojo oscuro con detalles dorados. ¿Cuál te harías? #unasnavidad #nailsdesign"),
        Case("nails", "이달의 아트 💅 시럽 그라데이션에 진주 파츠 올렸어요. 예약은 프로필 링크 #네일샵 #이달의네일"),
        Case("hair", "tell your colorist you want a shadow root and money piece, not a full bleach. lasts me 4 months"),
        Case("hair", "Recogido fácil para pelo corto en 2 minutos, solo necesitas 4 horquillas"),
        Case("hair", "얼굴형별 어울리는 앞머리 총정리 ✂️ 둥근형은 시스루, 긴형은 풀뱅"),
        Case("kpop", "trading my extra jungwon pc for sunoo, us only, will send proof 💌 #enhypen #pcs"),
        Case("kpop", "세븐틴 콘서트 준비물 정리: 캐럿봉, 보조배터리, 망원경 🩷"),
        Case("kpop", "Así organizo mis photocards por miembro y por era ✨ #kpopcollection"),
        Case("yarn", "beginner friendly bucket hat, one skein of cotton, 4 mm hook, works up in an evening. pattern on my page"),
        Case("yarn", "Cómo hacer el punto alto paso a paso 🧶 para mantas y bufandas"),
        Case("yarn", "처음 뜨는 목도리 🧣 겉뜨기만 알면 돼요. 바늘 7mm, 굵은 털실 2볼"),
        Case("workouts", "upper body burner 🔥 push ups x12, rows x10, shoulder press x10, rest 60s, 4 rounds"),
        Case("workouts", "Haz esto 3 veces por semana y verás cambios: puente de glúteo, peso muerto, zancada búlgara. 4 series de 10"),
        Case("workouts", "집에서 하는 10분 뱃살 운동 💪 매트만 있으면 돼요 #홈트레이닝"),
        Case("books", "finished this in one sitting and stared at the wall for an hour. if you like slow burn and unreliable narrators, this one. #bookrecommendations"),
        Case("books", "Mi lista de pendientes para 2027 📚 ocho novelas de autoras latinoamericanas"),
        Case("books", "잠 안 올 때 읽기 좋은 단편소설 세 권 🌙"),
        Case("home", "renter friendly ways to hide ugly kitchen tile: peel and stick, a big wooden board, and a warm lamp"),
        Case("home", "Antes y después de mi dormitorio con menos de 200 € 🛏️ pintura, textiles y luz cálida"),
        Case("home", "거실 가구 배치 바꾸기 🛋️ 소파를 창가 쪽으로 옮겼더니 두 배 넓어 보여요 #집스타그램"),
        Case("weddings", "things I’d skip if we got married again: favors, a videographer for the whole day, the second dress"),
        Case("weddings", "Discurso de la dama de honor: cuenta una anécdota, no diez 🥂 #bodas2027"),
        Case("weddings", "브라이덜샤워 준비 이렇게 했어요 💍 풍선이랑 드레스코드는 화이트"),
        Case("outfits", "what I wore this week to the office: monday trousers + vest, tuesday slip skirt + big sweater"),
        Case("outfits", "Cómo combinar una falda larga en invierno: botas altas, jersey corto y cinturón 🧣"),
        Case("outfits", "키 작은 사람 코트 고르는 법 🧥 기장은 무릎 위, 어깨선은 딱 맞게 #겨울코디"),
        Case("plants", "bottom water, wipe the leaves once a month, and stop moving it around. my fiddle leaf finally grew 🌿"),
        Case("plants", "Tomates cherry en el balcón 🍅 maceta de 20 litros, sol directo y riego por la mañana"),
        Case("plants", "겨울철 화분 관리법 🪴 과습 조심하고 창가에서 조금 떨어뜨려 주세요"),
        Case("screen", "if you have two hours tonight watch Aftersun, then call your dad 🎬"),
        Case("screen", "Series cortas para terminar en un fin de semana 📺 todas en Netflix, máximo 8 capítulos"),
        Case("screen", "올겨울 꼭 봐야 할 로맨스 영화 5편 ❄️ 러브레터는 매년 봐도 좋아요"),
        Case("pets", "she learned “touch” in three days with cheese and zero yelling 🐕 #puppytraining"),
        Case("pets", "Mi gato no usaba el arenero hasta que cambié esto 🐈"),
        Case("pets", "강아지 산책할 때 꼭 챙기는 5가지 🐾"),
        Case("makeup", "no concealer, just spot blush and a brown pencil smudged into the lash line"),
        Case("skincare", "Orden correcto: limpiador, sérum de vitamina C, hidratante y protector ☀️ piel mixta"),
        Case("games", "보드게임 처음이면 이거부터 🎲 두 명이서 30분이면 끝나요"),
        Case("running", "my first 10k plan: tuesday intervals, thursday tempo, sunday slow and long 🏃‍♀️"),
        // Belong in none
        Case(nil, "how I plan my week in 15 minutes every sunday: calendar, three priorities, one thing I’m looking forward to"),
        Case(nil, "48 hours in Porto 🇵🇹 Day 1: Ribeira and Livraria Lello. Day 2: Foz and Matosinhos"),
        Case(nil, "la mejor carbonara: 4 yemas, 100 g de guanciale, pecorino, 320 g de espagueti. sin nata 🙏"),
        Case(nil, "비 오는 날 듣기 좋은 빗소리 1시간 ☔"),
        Case(nil, "say this instead of “sorry for the delay”: thank you for your patience"),
        Case(nil, "성수동 새로 생긴 소품샵 📍 주말엔 웨이팅 있어요"),
        Case(nil, "Tres señales de que necesitas cambiar de trabajo"),
        Case(nil, "the hook on this door has been broken since 2019 and I finally fixed it with one screw"),
        Case(nil, "crispy chilli oil noodles, 10 minutes: noodles, 2 tbsp chilli oil, 1 tbsp soy sauce, scallions"),
        Case(nil, "월급 들어오면 제일 먼저 하는 일 3가지 💸"),
    ]

    func testCaptions() {
        let (score, problems) = InterestCaptionTests.score(Self.cases)
        XCTAssertEqual(score.wrong, 0, problems.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(score.right, 46, "\(score)\n" + problems.joined(separator: "\n"))
    }
}

/// A second set, written after the rules were widened for the first, with fewer hashtags, and run once before anything
/// was changed for it. Then 11 of the 30 that have an interest were found (37%), 18 weren't, and one was taken for
/// another interest. Of the 10 that belong in none, two were given one. That's 3 of 40 wrong (7.5%). So the widening
/// didn't help new captions, and words alone find fewer than half. The three wrong ones were fixed afterwards.
///
/// The same author made these up too, and no native speaker of Spanish or Korean has checked them.
final class SecondBlindInterestTests: XCTestCase {
    typealias Case = InterestCaptionTests.Case

    static let cases: [Case] = [
        Case("nails", "the only two polishes I need all winter: a sheer pink and the deepest cherry 🍒 two thin coats, cap the edge"),
        Case("nails", "Diseño sencillo para principiantes: puntitos con un palillo y top coat mate"),
        Case("hair", "slept in these rollers and woke up looking like a shampoo ad 😂 set on damp ends only"),
        Case("hair", "숱 많은 사람은 이렇게 잘라 달라고 하세요. 겉은 길게, 속은 가볍게 ✂️"),
        Case("kpop", "pulled my bias on the first try and screamed in the shop. full album opening on my channel"),
        Case("kpop", "트레카 슬리브 뭐 써요? 저는 이중으로 끼우고 탑로더에 넣어요"),
        Case("yarn", "tiny frog plushie made from leftover wool 🐸 magic ring, 6 sc, increase around. free pattern"),
        Case("yarn", "Chaleco calado para el verano, talla S a XL. El patrón está en mis destacados 🧶"),
        Case("workouts", "if you only have 20 minutes: kettlebell swings, push ups, lunges, repeat until the timer goes"),
        Case("workouts", "어깨 넓어지는 운동 세 가지, 덤벨 하나로 끝내기 🏋️"),
        Case("books", "a quiet one about two sisters and a lighthouse. I underlined half of it. 4.5 stars ⭐ #currentread"),
        Case("books", "Si te gustó Cien años de soledad, prueba con estos tres títulos 📖"),
        Case("home", "we painted the hallway dark green and it changed the whole flat. sample pots first, always"),
        Case("home", "좁은 주방 이렇게 바꿨어요. 선반 두 개랑 자석 후크면 충분해요"),
        Case("weddings", "seating chart hack: sticky notes on a big board, one color per family. saved us so many fights"),
        Case("weddings", "Ramos de novia con flor seca, duran para siempre 💐"),
        Case("outfits", "three ways to style a white shirt: tucked with jeans, open over a tank, knotted with a midi skirt"),
        Case("outfits", "출근룩 일주일치 모아봤어요. 슬랙스 두 벌로 돌려 입기"),
        Case("plants", "stop throwing away avocado pits. toothpicks, a glass of water, a sunny window, patience 🥑🌱"),
        Case("plants", "Mis orquídeas volvieron a florecer cuando dejé de regarlas tanto"),
        Case("screen", "the ending of this show ruined my week. eight episodes, no filler, do not google it"),
        Case("screen", "Documentales que te cambian la forma de ver el mundo 🎥 el tercero está en Filmin"),
        Case("pets", "nobody warned me about the zoomies at 3am 🐈‍⬛ how do I make him sleep"),
        Case("pets", "노견 케어할 때 도움 됐던 용품들 🐶 미끄럼 방지 매트부터"),
        Case("photography", "how to shoot indoors without flash: window to the side, lower your shutter speed, hold your breath"),
        Case("games", "Juegos cooperativos para dos en el sofá 🎮 el segundo nos llevó 30 horas"),
        Case("running", "negative splits finally clicked today. first half boring, last 5k flying"),
        Case("art", "Cómo mezclar tonos de piel con solo cuatro colores 🎨 acrílico o gouache"),
        Case("tidying", "신발장 냄새 없애는 법. 베이킹소다 작은 통에 담아 넣어두세요"),
        Case("music", "learning this riff took me a week, tab in the comments. drop D tuning 🎸"),
        // Belong in none, though some use the same words
        Case(nil, "the cover letter that got me three interviews. first paragraph: why them. second: proof"),
        Case(nil, "how to pack for five days in a carry on: roll, don’t fold, and wear the boots 🧳"),
        Case(nil, "Pan con tomate como en casa de mi abuela 🍅 pan de ayer, tomate maduro, aceite y sal"),
        Case(nil, "회의 짧게 끝내는 법: 안건 하나, 담당자 하나, 마감 하나"),
        Case(nil, "let’s run through the numbers: rent, food, transport. here’s how I split my paycheck"),
        Case(nil, "a series of small wins is still a win. keep going 💪"),
        Case(nil, "Marca la diferencia en tu próxima presentación: una idea por diapositiva"),
        Case(nil, "best sunset spots in Lisbon 🌅 Miradouro da Graça, Santa Catarina, Ponte 25 de Abril"),
        Case(nil, "버스 놓쳤을 때 제일 빠른 환승 방법 알려드려요"),
        Case(nil, "plot twist: the parcel was at my neighbour’s all along 😅"),
    ]

    func testCaptions() {
        let (score, problems) = InterestCaptionTests.score(Self.cases)
        XCTAssertEqual(score.wrong, 0, problems.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(score.right, 21, "\(score)\n" + problems.joined(separator: "\n"))
    }
}
