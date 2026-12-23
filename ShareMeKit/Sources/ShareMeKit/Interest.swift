import Foundation

/// How a collection shows what's in it. Raw values are stored, so they never change.
public enum CollectionView: String, Codable, CaseIterable, Sendable {
    case list
    /// A grid of pictures, for nails, hair and rooms.
    case looks
    /// What someone has, and what they're still after.
    case haveWant
    case map
}

/// What finishing something is called. Raw values are stored, so they never change.
public enum DoneWord: String, Codable, CaseIterable, Sendable {
    case done, tried, have, bought, been, read, watched, played, made
}

/// Something people save a lot of, that isn't one of the five categories.
public struct Interest: Identifiable, Hashable, Sendable {
    /// Stored, so it never changes.
    public let id: String
    public let name: String
    public let view: CollectionView
    public let doneWord: DoneWord
    /// Categories a save can have and still belong here. A recipe with a plant in it isn't about plants.
    let fits: Set<ItemCategory>
    /// Say it alone, as a word or a hashtag.
    let telling: [String]
    /// Only say it together with another one.
    let hinting: [String]
    /// Say it as a hashtag, but mean too many other things in a sentence.
    let tags: [String]

    init(_ id: String, _ name: String, _ view: CollectionView, _ doneWord: DoneWord, fits: Set<ItemCategory> = [.idea, .product],
         telling: String, hinting: String = "", tags: String = "") {
        func terms(_ list: String) -> [String] { list.split(separator: ",").map { TextTools.trimmed(String($0)) }.filter { !$0.isEmpty } }
        self.id = id
        self.name = name
        self.view = view
        self.doneWord = doneWord
        self.fits = fits
        self.telling = terms(telling)
        self.hinting = terms(hinting)
        self.tags = terms(tags)
    }

    public static func == (a: Interest, b: Interest) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static func with(id: String) -> Interest? { byID[id] }
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Words in English, Spanish and Korean, written without anyone who speaks Spanish or Korean from birth checking them.
    /// Nothing here may be about someone's health, body weight, beliefs, politics, sexuality, pregnancy or debts.
    public static let all: [Interest] = [
        // MARK: Looks
        Interest("nails", "Nails", .looks, .tried, fits: [.idea, .product, .place],
                 telling: "nail art, nail inspo, nail ideas, nail design, nail designs, gel nails, acrylic nails, press on nails, french tips, manicure, pedicure, nail polish, gel polish, nail tech, uñas, manicura, pedicura, uñas acrílicas, esmalte de uñas, esmalte en gel, esmalte semipermanente, 네일, 매니큐어, 페디큐어",
                 hinting: "nails, almond shape, coffin, chrome powder, cuticle, cuticles, acrylics, esmalte, cutícula, 손톱, 자석젤", tags: "nail, nails, unas, unasdecoradas, unasacrilicas"),
        Interest("hair", "Hair", .looks, .tried, fits: [.idea, .product, .place],
                 telling: "haircut, haircuts, hairstyle, hairstyles, curtain bangs, balayage, hair color, hair colour, hair inspo, hairdresser, hairstylist, layered hair, wolf cut, braids, corte de pelo, corte de cabello, peinado, peinados, mechas, 헤어스타일, 레이어드컷, 허쉬컷, 단발, 앞머리, 염색, 펌",
                 hinting: "hair, bangs, layers, highlights, stylist, salon, curls, pelo, cabello, flequillo, trenzas, 머리, 미용실, 헤어, 컷", tags: "hair, pelo, cabello"),
        Interest("makeup", "Makeup", .looks, .tried,
                 telling: "makeup, make up tutorial, eyeshadow, eyeliner, lip combo, lip tint, foundation routine, maquillaje, delineador, sombras de ojos, labial, 메이크업, 아이섀도우, 아이라이너, 립틴트, 쿠션팩트",
                 hinting: "blush, contour, lashes, lipstick, mascara, concealer, bronzer, lip liner, rubor, pestañas, 화장, 블러셔, 마스카라, 틴트"),
        Interest("skincare", "Skincare", .list, .tried,
                 telling: "skincare, skin care, skincare routine, retinol, niacinamide, cuidado de la piel, rutina facial, 스킨케어, 피부관리, 선크림, 토너패드",
                 hinting: "serum, sunscreen, moisturizer, cleanser, toner, spf, exfoliate, protector solar, limpiador, crema hidratante, 세럼, 앰플, 피부"),
        Interest("tattoos", "Tattoos", .looks, .done, fits: [.idea, .place],
                 telling: "tattoo, tattoos, tattoo ideas, tatuaje, tatuajes, tatuador, tatuadora, 타투, 문신", hinting: "fine line, flash sheet, ink, 도안"),
        Interest("outfits", "Outfits", .looks, .tried,
                 telling: "outfit, outfits, ootd, capsule wardrobe, street style, streetwear, outfit ideas, outfit inspo, look del día, armario cápsula, 데일리룩, 코디, 오오티디",
                 hinting: "wardrobe, styling, jeans, blazer, trench coat, loafers, knit, denim, vestido, falda, abrigo, conjunto, moda, 룩, 코트, 자켓, 니트, 데님", tags: "fashion, fashiontok, style, moda, outfitoftheday, 패션"),
        Interest("sneakers", "Sneakers", .haveWant, .have,
                 telling: "sneaker, sneakers, sneakerhead, kicks on feet, air jordan, jordan 1, jordan 4, zapatillas, tenis nike, 스니커즈, 운동화",
                 hinting: "nike, adidas, new balance, asics, colorway, retro, restock, dunk, 나이키, 아디다스"),
        Interest("jewelry", "Jewelry", .looks, .bought,
                 telling: "jewelry, jewellery, earrings, necklace, necklaces, engagement ring, ear stack, joyería, joyas, pendientes, aretes, collares, 주얼리, 귀걸이, 목걸이",
                 hinting: "ring, rings, bracelet, pearls, sterling silver, anillo, anillos, pulsera, plata, 반지, 팔찌, 실버"),
        Interest("home", "Home", .looks, .done,
                 telling: "home decor, room decor, interior design, room makeover, bedroom makeover, living room, kitchen remodel, apartment decor, gallery wall, decoración del hogar, decoración de interiores, interiorismo, decoración de habitación, 인테리어, 방꾸미기, 원룸꾸미기, 집꾸미기, 홈스타일링",
                 hinting: "sofa, lamp, curtains, rug, bedroom, shelves, wallpaper, furniture, thrifted, cortinas, lámpara, sofá, dormitorio, salón, muebles, 조명, 소파, 커튼, 가구", tags: "decor, homedecor, interiordesign, roomtour, decoracion, hogar"),
        Interest("weddings", "Weddings", .looks, .done, fits: [.idea, .product, .place],
                 telling: "wedding, weddings, bride to be, wedding dress, bridesmaid, bridesmaids, wedding venue, bodas, vestido de novia, damas de honor, 웨딩, 결혼식, 웨딩드레스, 청첩장",
                 hinting: "bride, groom, bouquet, centerpiece, reception, boda, novia, novio, ramo, 신부, 부케, 스냅", tags: "boda, bride, novias"),
        Interest("parties", "Parties", .looks, .done,
                 telling: "birthday party, party decor, party ideas, balloon arch, party favors, dinner party, fiesta de cumpleaños, decoración de fiesta, arco de globos, 생일파티, 파티용품, 홈파티, 생일상",
                 hinting: "balloons, birthday, themed, tablescape, globos, cumpleaños, fiesta, 생일, 풍선, 파티"),
        // MARK: Fans and collectors
        Interest("kpop", "K-pop", .haveWant, .have,
                 telling: "k-pop, kpop, photocard, photocards, lightstick, weverse, fancam, photocard binder, fotocard, fotocards, 포토카드, 포카, 응원봉, 직캠, 앨범깡, 케이팝, 아이돌",
                 hinting: "wts, wtb, wtt, album, bias, comeback, concept photo, era, encore, idol, unboxing, álbum, 앨범, 콘서트, 멤버, 팬싸, 교환, 굿즈, 구해요, 양도, 컴백, 최애"),
        Interest("anime", "Anime & Manga", .list, .watched,
                 telling: "anime, manga, cosplay, manhwa, webtoon, studio ghibli, otaku, 애니메이션, 웹툰, 만화책, 코스프레, 지브리",
                 hinting: "figure, figures, episode, season, shonen, volume, figura, temporada, 피규어, 만화", tags: "weeb, animetok"),
        Interest("collectibles", "Collectibles", .haveWant, .have,
                 telling: "blind box, blind boxes, labubu, sonny angel, pop mart, funko pop, funko, trading cards, pokemon cards, lego set, legos, hot wheels, figuras coleccionables, cartas pokémon, 피규어수집, 랜덤박스, 레고, 포켓몬카드, 라부부, 가챠",
                 hinting: "collection, collector, collectible, rare, sealed, mint condition, colección, coleccionista, unboxing, 컬렉션, 한정판, 수집", tags: "lego, collectibles, coleccion"),
        Interest("screen", "Films & TV", .list, .watched,
                 telling: "films to watch, movies to watch, movie recommendations, film recommendations, what to watch, shows to watch, series to watch, k-drama, kdrama, kdramas, letterboxd, películas para ver, películas que, series para ver, qué ver en netflix, doramas, 영화추천, 드라마추천, 넷플릭스, 정주행, 볼만한 영화",
                 hinting: "movie, movies, film, films, netflix, series, episode, director, plot twist, trailer, película, películas, cine, dirigida, 영화, 드라마, 감독, 시즌, 배우", tags: "filmtok, movietok, cinema, cine, peliculas, movies, series"),
        Interest("music", "Music", .list, .done,
                 telling: "playlist, playlists, vinyl collection, vinyl records, songs to, song recommendations, album review, guitar chords, guitar tutorial, piano tutorial, guitar tabs, canciones para, lista de reproducción, vinilos, acordes, 플레이리스트, 플리, 노래추천, 기타코드, 피아노악보, 엘피",
                 hinting: "song, songs, album, spotify, lyrics, chords, vinyl, guitar, piano, canción, canciones, guitarra, disco, 노래, 음악, 앨범, 기타, 피아노", tags: "music, musica, newmusic, 음악"),
        Interest("books", "Books", .list, .read,
                 telling: "books to read, book recommendations, book recs, tbr, booktok, bookstagram, reading list, currently reading, romantasy, libros para leer, libros recomendados, recomendaciones de libros, reseña de libro, 책추천, 북스타그램, 독서, 소설추천, 베스트셀러",
                 hinting: "book, books, novel, novels, author, chapter, trilogy, paperback, fantasy, thriller, read, libro, libros, novela, novelas, autora, lectura, leer, 책, 소설, 작가, 에세이, 읽은", tags: "books, reading, libros, lectura, book"),
        Interest("games", "Games", .list, .played,
                 telling: "video game, video games, board game, board games, nintendo switch, playstation, steam deck, cozy games, stardew valley, animal crossing, elden ring, minecraft, indie game, videojuegos, juegos de mesa, 보드게임, 닌텐도, 플스, 스팀게임, 게임추천, 모동숲",
                 hinting: "game, games, gaming, gameplay, boss, co-op, ps5, xbox, steam, juego, juegos, consola, 게임, 공략", tags: "gaming, gamer, gametok, games, videojuego"),
        // MARK: Making things
        Interest("yarn", "Crochet & Knitting", .looks, .made,
                 telling: "crochet, crocheting, knitting, knitted, amigurumi, granny square, granny squares, yarn, ganchillo, tejer, tejido a mano, dos agujas, 뜨개질, 뜨개, 코바늘, 대바늘, 아미구루미",
                 hinting: "hook, stitch, stitches, pattern, skein, needles, chain, lana, punto, puntos, patrón, 실, 도안, 니트", tags: "knit, tejido, knittersofinstagram"),
        Interest("sewing", "Sewing", .looks, .made,
                 telling: "sewing, sewing pattern, sewing machine, seam allowance, embroidery, cross stitch, quilting, upcycled clothes, costura, máquina de coser, bordado, punto de cruz, 재봉틀, 바느질, 자수, 미싱, 퀼트",
                 hinting: "sew, fabric, thread, seam, hem, pattern, needle, coser, tela, hilo, aguja, patrón, 원단, 실, 도안"),
        Interest("art", "Art & Drawing", .looks, .made,
                 telling: "watercolor, watercolour, how to draw, drawing tutorial, sketchbook, procreate, oil painting, gouache, acuarela, cómo dibujar, dibujo a lápiz, cuaderno de bocetos, 수채화, 그림그리기, 드로잉, 스케치북, 프로크리에이트",
                 hinting: "draw, drawing, painting, paint, sketch, brush, canvas, dibujo, dibujar, pintura, pincel, lienzo, 그림, 물감, 붓", tags: "art, arte, drawing, dibujo, illustration, painting, artist, 일러스트"),
        Interest("crafts", "Crafts & DIY", .looks, .made,
                 telling: "diy project, diy projects, craft ideas, crafts for, polymer clay, air dry clay, candle making, pottery, ceramics, woodworking, resin art, manualidades, arcilla polimérica, cerámica, carpintería, 공예, 도자기, 클레이, 캔들만들기, 목공",
                 hinting: "diy, craft, crafts, clay, glue, wood, kiln, glaze, resin, sandpaper, madera, pegamento, arcilla, resina, 점토, 레진, 나무", tags: "diy, crafts, crafttok, handmade, hechoamano, 핸드메이드"),
        Interest("stationery", "Stationery & Journals", .looks, .tried,
                 telling: "bullet journal, journaling, journal with me, scrapbook, scrapbooking, stationery, fountain pen, washi tape, planner setup, papelería, diario creativo, 다이어리, 다꾸, 문구류, 만년필, 스티커추천, 불렛저널",
                 hinting: "journal, notebook, stickers, planner, pens, washi, cuaderno, pegatinas, bolígrafos, agenda, 스티커, 노트, 펜", tags: "journal, bujo"),
        Interest("photography", "Photography", .looks, .tried,
                 telling: "photography, photo poses, pose ideas, film camera, digital camera, lightroom preset, lightroom, camera settings, golden hour photos, fotografía, poses para fotos, cámara analógica, 사진찍는법, 포즈추천, 필름카메라, 디카추천, 보정법, 라이트룸",
                 hinting: "camera, lens, poses, pose, aperture, iso, shutter, preset, photo, photos, cámara, fotos, poses, lente, 카메라, 포즈, 사진, 보정, 렌즈"),
        // MARK: Moving
        Interest("workouts", "Workouts", .list, .done,
                 telling: "workout, workouts, leg day, push day, pull day, glute workout, core workout, home workout, strength training, dumbbell, dumbbells, pilates, rutina de ejercicio, rutina de gimnasio, entrenamiento, sentadillas, 홈트, 운동루틴, 헬스장, 필라테스, 스쿼트, 전신운동",
                 hinting: "reps, sets, squats, plank, lunges, deadlift, gym, glutes, abs, warm up, burpees, series, repeticiones, gimnasio, glúteos, abdominales, zancadas, 세트, 운동, 복근, 런지, 데드리프트", tags: "gym, fitness, gymtok, gimnasio, ejercicio, 운동, 헬스"),
        Interest("running", "Running", .list, .done,
                 telling: "running tips, running shoes, half marathon, marathon training, couch to 5k, 5k training, long run, easy run, running plan, correr un maratón, media maratón, zapatillas de correr, plan para correr, 러닝, 마라톤, 러닝화, 러닝크루, 조깅",
                 hinting: "run, runs, runner, marathon, pace, 5k, 10k, intervals, tempo, correr, maratón, ritmo, km, 달리기, 페이스", tags: "running, runtok, runner, runnersofinstagram, marathon, correr"),
        Interest("yoga", "Yoga & Stretching", .list, .done,
                 telling: "yoga, yoga flow, vinyasa, stretching routine, mobility routine, hip openers, morning stretch, estiramientos, rutina de estiramiento, 요가, 스트레칭",
                 hinting: "stretch, stretches, flexibility, hamstrings, mobility, hips, downward dog, splits, estirar, flexibilidad, movilidad, 유연성, 골반"),
        Interest("sports", "Sports", .list, .done,
                 telling: "soccer drills, football drills, basketball drills, tennis tips, tennis serve, golf swing, padel, pickleball, bouldering, rock climbing, surfing, snowboarding, skateboarding, ejercicios de fútbol, saque de tenis, escalada, 클라이밍, 볼더링, 테니스, 골프스윙, 배드민턴, 풋살, 서핑, 스노보드",
                 hinting: "drill, drills, serve, forehand, backhand, dribble, swing, coach, climbing, tennis, golf, basketball, soccer, fútbol, tenis, baloncesto, 축구, 농구, 골프, 레슨", tags: "tennis, golf, soccer, basketball, climbing, futbol, tenis, football"),
        Interest("outdoors", "Hiking & Camping", .map, .been, fits: [.idea, .product, .trip, .place],
                 telling: "camping, campsite, camping gear, backpacking gear, hiking gear, hiking boots, tent setup, camp stove, acampar, acampada, senderismo, equipo de montaña, 캠핑, 차박, 등산, 백패킹, 텐트",
                 hinting: "hike, hiking, trail, tent, campfire, backpack, summit, sleeping bag, sendero, montaña, tienda de campaña, mochila, ruta, 산, 등산로", tags: "hiking, hikingtok, outdoors, montana"),
        // MARK: Living
        Interest("plants", "Plants & Garden", .looks, .done,
                 telling: "houseplant, houseplants, plant care, plant parent, plant mom, monstera, pothos, philodendron, succulents, repotting, vegetable garden, raised bed, seedlings, gardening, plantas de interior, cuidado de plantas, suculentas, huerto, jardinería, trasplantar, 식물, 반려식물, 몬스테라, 다육이, 분갈이, 텃밭, 가드닝",
                 hinting: "plant, plants, soil, watering, leaves, pot, perlite, sunlight, seeds, cuttings, garden, propagate, planta, plantas, riego, maceta, hojas, esqueje, tierra, jardín, 화분, 물주기, 잎, 흙", tags: "plants, garden, plantas, jardin, planttok, 플랜테리어"),
        Interest("pets", "Pets", .looks, .done,
                 telling: "dog training, puppy training, new puppy, cat toys, cat tree, dog treats, dog mom, cat mom, crate training, kitten, kittens, adiestramiento canino, cachorro, gatito, gatitos, 강아지, 고양이, 반려견, 반려묘, 댕댕이, 냥이",
                 hinting: "dog, dogs, puppy, cat, cats, leash, treats, paws, litter box, perro, perros, gato, gatos, mascota, mascotas, correa, 산책, 간식, 사료", tags: "dogs, cats, dogsofinstagram, catsofinstagram, perros, gatos, mascotas, pets, dog, cat, puppy"),
        Interest("tidying", "Cleaning & Organizing", .list, .tried,
                 telling: "cleaning hacks, cleaning tips, cleaning routine, cleantok, declutter, decluttering, pantry organization, closet organization, organization ideas, laundry hacks, stain remover, trucos de limpieza, limpieza del hogar, organizar el armario, ordenar la casa, 청소, 정리정돈, 정리수납, 수납, 얼룩제거, 빨래",
                 hinting: "clean, cleaning, organize, organizer, bins, vinegar, baking soda, stains, storage, laundry, limpiar, limpieza, ordenar, organizar, vinagre, bicarbonato, manchas, 세제, 옷장, 정리", tags: "cleaning, organization, limpieza, organizacion, homeorganization"),
        Interest("study", "Study", .list, .tried,
                 telling: "study tips, study with me, studytok, study routine, note taking, exam tips, flashcards, study hacks, técnicas de estudio, consejos para estudiar, apuntes bonitos, 공부법, 공스타그램, 시험공부, 필기법, 공부자극, 스터디플래너",
                 hinting: "study, studying, exam, exams, notes, revision, homework, active recall, estudiar, examen, exámenes, apuntes, 공부, 시험, 필기, 암기", tags: "study, studygram, estudio, 공부"),
        Interest("languages", "Languages", .list, .done,
                 telling: "learn korean, learn spanish, learn english, learn japanese, learn french, language learning, korean phrases, spanish phrases, english phrases, aprender inglés, aprender coreano, frases en inglés, vocabulario en inglés, 영어회화, 영어공부, 영어표현, 일본어공부, 스페인어",
                 hinting: "phrases, vocabulary, grammar, pronunciation, fluent, slang, vocabulario, gramática, pronunciación, idioma, idiomas, frases, 단어, 문법, 표현, 발음, 회화", tags: "languages, idiomas, polyglot"),
        Interest("tech", "Tech & Setups", .looks, .bought,
                 telling: "desk setup, mechanical keyboard, keycaps, gaming setup, iphone tips, iphone tricks, notion template, notion setup, smart home, home screen setup, configuración de escritorio, teclado mecánico, trucos de iphone, plantilla de notion, 데스크테리어, 데스크셋업, 기계식키보드, 키보드추천, 아이폰꿀팁, 노션템플릿",
                 hinting: "desk, monitor, keyboard, gadget, gadgets, setup, macbook, ipad, app, apps, widget, escritorio, teclado, pantalla, 책상, 모니터, 키보드, 어플, 아이패드", tags: "setup, techtok, tech, gadgets, notion"),
        Interest("cars", "Cars & Bikes", .looks, .done,
                 telling: "car detailing, car build, project car, car mods, jdm, motorcycle, motorcycles, road bike, gravel bike, mountain bike, coches clásicos, motocicleta, bicicleta de carretera, 세차, 자동차튜닝, 오토바이, 로드자전거, 드라이빙",
                 hinting: "car, cars, engine, wheels, turbo, exhaust, ride, bike, cycling, coche, coches, moto, bici, bicicleta, motor, 자동차, 자전거, 바이크, 엔진", tags: "cars, cartok, cycling, ciclismo, coches, motos, carsofinstagram"),
        Interest("kids", "Kids’ Activities", .list, .done,
                 telling: "toddler activities, kids activities, activities for kids, kids crafts, sensory bin, sensory play, rainy day activities, preschool activities, actividades para niños, juegos para niños, manualidades para niños, 아이랑, 엄마표놀이, 유아놀이, 촉감놀이, 놀이추천",
                 hinting: "toddler, toddlers, kids, preschool, play, playroom, toys, niños, niñas, peques, juguetes, jugar, 아이, 놀이, 장난감, 육아", tags: "toddlermom, kidsactivities, momlife, 육아"),
        // MARK: Food that isn't a recipe category of its own
        Interest("baking", "Baking", .looks, .made, fits: [.recipe, .idea],
                 telling: "sourdough, sourdough starter, cake decorating, cupcakes, bread baking, home baker, macarons, croissants, repostería, masa madre, decoración de pasteles, 홈베이킹, 베이킹, 케이크만들기, 소금빵, 마카롱, 쿠키만들기",
                 hinting: "cake, cookies, bread, dough, frosting, buttercream, loaf, brownies, pastel, galletas, bizcocho, pan casero, 케이크, 쿠키, 빵, 반죽", tags: "baking, bakingtok, cake, cookies, reposteria"),
        Interest("coffee", "Coffee & Tea", .list, .tried, fits: [.recipe, .idea, .product],
                 telling: "latte art, espresso machine, home barista, pour over, cold brew, matcha latte, espresso shot, café de especialidad, café en casa, 홈카페, 라떼아트, 핸드드립, 에스프레소, 원두추천, 말차라떼",
                 hinting: "coffee, espresso, latte, matcha, beans, grinder, roast, tea, café, molinillo, granos, 커피, 원두, 라떼, 말차, 차", tags: "coffee, coffeetok, matcha, coffeelover, cafe"),
        Interest("cocktails", "Drinks", .list, .made, fits: [.recipe, .idea],
                 telling: "cocktail, cocktails, mocktail, mocktails, negroni, espresso martini, aperol spritz, home bar, cóctel, cócteles, coctelería, 칵테일, 하이볼, 홈텐딩, 목테일",
                 hinting: "margarita, gin, vodka, tequila, mezcal, rum, vermouth, shaker, lime juice, simple syrup, garnish, ron, ginebra, hielo, 위스키, 진토닉, 시럽"),
    ]
}
