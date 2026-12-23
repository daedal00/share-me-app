import XCTest
@testable import ShareMeKit

final class InterestSorterTests: XCTestCase {
    private func save(_ text: String, _ category: ItemCategory = .idea, by author: String? = nil, isFiled: Bool = false) -> InterestSave {
        InterestSave(id: UUID(), category: category, text: text, author: author, isFiled: isFiled)
    }

    private func subjects(_ saves: [InterestSave], learned: Learned = Learned(), existing: [InterestSorter.Subject: UUID] = [:]) -> [InterestSorter.Subject: Int] {
        Dictionary(uniqueKeysWithValues: InterestSorter.sort(saves, learned: learned, existing: existing).map { ($0.subject, $0.saves.count) })
    }

    // MARK: The list

    func testListIsSound() {
        XCTAssertGreaterThanOrEqual(Interest.all.count, 40)
        XCTAssertEqual(Set(Interest.all.map(\.id)).count, Interest.all.count)
        XCTAssertEqual(Set(Interest.all.map(\.name)).count, Interest.all.count)
        XCTAssertEqual(Interest.with(id: "nails")?.name, "Nails")
        for interest in Interest.all {
            for term in interest.telling + interest.hinting + interest.tags {
                XCTAssertFalse(PrivateSubjects.isIn(Words(term)) || PrivateSubjects.isTag(term.filter(\.isLetter)), "\(term) is private")
                XCTAssertFalse(Words.split(term).isEmpty, term)
            }
            XCTAssertFalse(interest.emoji.isEmpty, interest.id)
            for tag in interest.tags { XCTAssertFalse(tag.contains(" "), "\(tag) can't be a hashtag") }
        }
        // Two interests can't both be told by one word: neither would ever win.
        let telling = Interest.all.flatMap { interest in Set(interest.telling.map { Words.split($0).joined(separator: " ") }).map { ($0, interest.id) } }
        let shared = Dictionary(grouping: telling, by: \.0).filter { $0.value.count > 1 }
        XCTAssertTrue(shared.isEmpty, "\(shared.keys.sorted())")
    }

    func testHashtagsWithNothingBetweenThem() {
        XCTAssertEqual(Words("가을#네일#젤네일 https://a.example/#menu a@b.example #nail_art").tags, ["nailart"])
        XCTAssertEqual(Words("#네일#젤네일 ＃포카").tags, ["네일", "젤네일", "포카"])
        // Typed on a Mac, Korean can arrive in pieces.
        XCTAssertEqual(Words("네일".decomposedStringWithCanonicalMapping).words, ["네일"])
    }

    func testKoreanWordsMatchWithTheirEndingsOnly() {
        XCTAssertEqual(InterestFinder.interest(in: "고양이가 자는 중", category: .idea)?.id, "pets")
        XCTAssertNil(InterestFinder.interest(in: "투자수익 계산", category: .idea))
        XCTAssertNil(InterestFinder.interest(in: "디카페인", category: .idea))
    }

    func testOneUnsureWordIsNotEnough() {
        XCTAssertNil(InterestFinder.interest(in: "just finished my book", category: .idea))
        XCTAssertEqual(InterestFinder.interest(in: "just finished my book, the author is a genius", category: .idea)?.id, "books")
        XCTAssertEqual(InterestFinder.interest(in: "zapatillas de correr en oferta", category: .idea)?.id, "running", "not sneakers")
        XCTAssertNil(InterestFinder.interest(in: "crochet and watercolor", category: .idea), "two that are as likely")
    }

    func testEmojiHelpsAWordButSaysNothingAlone() {
        XCTAssertNil(InterestFinder.interest(in: "my week 💅💅📚", category: .idea))
        XCTAssertNil(InterestFinder.interest(in: "that spine", category: .idea))
        XCTAssertNil(InterestFinder.interest(in: "a chapter a day", category: .idea))
        XCTAssertEqual(InterestFinder.interest(in: "a chapter a day 📚", category: .idea)?.id, "books")
        XCTAssertEqual(InterestFinder.interest(in: "sunday pace 🏃🏽‍♀️", category: .idea)?.id, "running", "whatever the skin tone")
    }

    func testCategoryHasToFit() {
        XCTAssertNil(InterestFinder.interest(in: "monstera cake", category: .recipe))
        XCTAssertEqual(InterestFinder.interest(in: "sourdough", category: .recipe)?.id, "baking")
    }

    func testEnormousTextIsQuick() {
        let start = Date()
        for text in [String(repeating: "네일 nail crochet ", count: 100_000), String(repeating: "#네일", count: 100_000), String(repeating: "가", count: 300_000)] {
            _ = InterestFinder.interest(in: text, category: .idea)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    // MARK: A whole library

    /// 40 saves: four interests, one hashtag, and the rest.
    private func library() -> (saves: [InterestSave], expected: [InterestSorter.Subject: Int]) {
        let captions = InterestCaptionTests.cases
        func some(_ id: String?, _ count: Int) -> [InterestSave] {
            captions.filter { $0.want == id }.prefix(count).map {
                save($0.text, ExtractionPipeline.parse(input: ShareInput(text: $0.text), metadata: nil).category)
            }
        }
        var saves = some("nails", 5) + some("kpop", 4) + some("books", 4) + some("workouts", 3)
        // Two of each: not enough.
        for id in ["home", "plants", "pets", "study"] { saves += some(id, 2) }
        saves += some(nil, 11)
        saves += ["cabin at the lake #cabinlife #fyp", "tiny house tour #cabinlife #viral", "off grid week 3 #cabinlife"].enumerated().map { save($1, by: "a\($0)") }
        saves += ["", ""].map { save($0) }
        return (saves, [.interest("nails"): 5, .interest("kpop"): 4, .interest("books"): 4, .interest("workouts"): 3, .hashtag("cabinlife"): 3])
    }

    func testMixedLibraryGivesTheRightCollectionsInAnyOrder() {
        var (saves, expected) = library()
        XCTAssertEqual(saves.count, 40)
        var ids: [Set<UUID>]?
        for _ in 0..<50 {
            saves.shuffle()
            XCTAssertEqual(subjects(saves), expected)
            let groups = InterestSorter.sort(saves).map { Set($0.saves) }
            XCTAssertEqual(groups, ids ?? groups, "the order the saves came in decided something")
            ids = groups
        }
    }

    func testAddingOneAtATimeEndsTheSame() {
        let (saves, expected) = library()
        var existing: [InterestSorter.Subject: UUID] = [:]
        for count in 1...saves.count {
            for group in InterestSorter.sort(Array(saves.prefix(count)), existing: existing) where existing[group.subject] == nil {
                XCTAssertNotNil(expected[group.subject], "\(group.subject) after \(count)")
                existing[group.subject] = UUID()
            }
        }
        XCTAssertEqual(subjects(saves, existing: existing), expected)
    }

    func testTwoAreNotACollectionUntilThereIsOne() {
        let nails = Array(library().saves.prefix(2))
        XCTAssertTrue(subjects(nails).isEmpty)
        XCTAssertEqual(subjects(nails, existing: [.interest("nails"): UUID()]), [.interest("nails"): 2])
    }

    func testWhatAPersonFiledStays() {
        let saves = (0..<4).map { save("gel nails \($0)", isFiled: $0 == 0) }
        XCTAssertEqual(InterestSorter.sort(saves).first?.saves, saves.dropFirst().map(\.id))
        XCTAssertTrue(InterestSorter.sort(Array(saves.prefix(3))).isEmpty, "one a person filed doesn't count towards three")
    }

    // MARK: Hashtags

    func testGenericTagsNeverMakeACollection() {
        for tag in ["fyp", "FYPシ", "foryoupage", "viral", "추천", "추천템", "parati", "explorepage", "일상", "맞팔", "recipe", "food", "travel", "2026", "ad", "reels", "선팔환영", "catsoftiktok_viral"] {
            XCTAssertTrue(subjects((0..<5).map { save("something \($0) #\(tag)", by: "a\($0)") }).isEmpty, tag)
        }
    }

    func testOneAccountsOwnTagIsNotASubject() {
        XCTAssertTrue(subjects((0..<4).map { save("look \($0) #studiolumen", by: "lumen") }).isEmpty)
        XCTAssertEqual(subjects((0..<4).map { save("look \($0) #studiolumen", by: "lumen\($0 % 2)") }), [.hashtag("studiolumen"): 4])
    }

    func testMostCommonTagWinsAndEachSaveGoesOnce() {
        let saves = (0..<5).map { save("\($0) #lakehouse #cabinlife", by: "a\($0)") } + (0..<2).map { save("\($0) #cabinlife", by: "b\($0)") }
        XCTAssertEqual(subjects(saves), [.hashtag("cabinlife"): 7])
    }

    // MARK: Private subjects

    func testPrivateSubjectsNeverMakeACollection() {
        let captions = ["#ivfjourney", "#pregnancytips", "#embarazo", "#임신일기", "#ttc", "#endometriosis", "#ansiedad", "#우울증", "#adhdtiktoklife", "#christianlife", "#교회언니", "#ramadanrecipes",
                        "#lgbtq", "#queerjoy", "#퀴어", "#debtfreejourney", "#deudas", "#개인회생", "#sobriety", "#weightlossjourney", "#다이어트식단", "#vote2026", "#divorcecoach", "#translife", "#godisgood"]
        XCTAssertFalse(["decoracion", "selection", "seleccion", "transport", "goddess"].contains(where: PrivateSubjects.isTag))
        for tag in captions { XCTAssertTrue(subjects((0..<5).map { save("day \($0) \(tag)", by: "a\($0)") }).isEmpty, tag) }
    }

    /// A harmless tag gives it away too when it's only ever on posts about it.
    func testHarmlessTagOnPrivatePostsIsLeftAlone() {
        let texts = ["second round of ivf starts today #ourjourney", "embarazada de 20 semanas #ourjourney", "산후 우울 극복기 #ourjourney"]
        XCTAssertTrue(subjects(texts.enumerated().map { save($1, by: "a\($0)") }).isEmpty)
    }

    func testAPersonCanStillMakeOne() {
        let mine = UUID()
        var learned = Learned()
        for number in 0..<2 { learned.moved(save("week \(number) #pregnancydiary"), to: mine) }
        XCTAssertEqual(subjects([save("week 3 #pregnancydiary")], learned: learned), [.learned(mine): 1])
    }

    // MARK: Learning

    func testTwoCorrectionsThatAgreeTeachATagAndAnAuthor() {
        let mine = UUID()
        var learned = Learned()
        learned.moved(save("first one #lakehouse #fyp", by: "@Ana"), to: mine)
        XCTAssertTrue(subjects([save("second #lakehouse", by: "ana")], learned: learned).isEmpty, "one correction only moves that save")
        learned.moved(save("another entirely #lakehouse #fyp", by: "ana"), to: mine)
        XCTAssertEqual(subjects([save("third #lakehouse")], learned: learned), [.learned(mine): 1])
        XCTAssertEqual(subjects([save("nothing else to go on", by: "ANA")], learned: learned), [.learned(mine): 1])
        XCTAssertTrue(subjects([save("day out #fyp")], learned: learned).isEmpty, "a generic tag teaches nothing")
    }

    func testOnePlainWordTeachesTooLittle() {
        let mine = UUID()
        var learned = Learned()
        learned.moved(save("glazed ceramic lighthouse"), to: mine)
        learned.moved(save("ceramic lighthouse by the shore"), to: mine)
        XCTAssertTrue(subjects([save("a lighthouse visit")], learned: learned).isEmpty)
        XCTAssertEqual(subjects([save("ceramic lighthouse, painted")], learned: learned), [.learned(mine): 1])
    }

    func testWhatAPersonTaughtComesBeforeTheList() {
        let mine = UUID()
        var learned = Learned()
        for number in 0..<2 { learned.moved(save("gel nails \(number) #bridalnails"), to: mine) }
        XCTAssertEqual(subjects([save("gel nails #bridalnails")], learned: learned), [.learned(mine): 1])
    }

    func testTakingOutTwiceMeansNotHere() {
        let nails = UUID()
        var learned = Learned()
        let existing: [InterestSorter.Subject: UUID] = [.interest("nails"): nails]
        let another = save("acrylic nails set", by: "toolshop")
        learned.moved(save("gel nails one", by: "toolshop"), from: nails)
        XCTAssertEqual(subjects([another], learned: learned, existing: existing), [.interest("nails"): 1])
        learned.moved(save("press on nails two", by: "toolshop"), from: nails)
        XCTAssertTrue(subjects([another], learned: learned, existing: existing).isEmpty)
        XCTAssertEqual(subjects([save("french tips", by: "someone")], learned: learned, existing: existing), [.interest("nails"): 1])
    }

    func testTwoCollectionsThatAreAsLikelyGetNothing() {
        let a = UUID(), b = UUID()
        var learned = Learned()
        for _ in 0..<2 { learned.moved(save("#lakehouse"), to: a); learned.moved(save("#lakehouse"), to: b) }
        XCTAssertTrue(subjects([save("#lakehouse")], learned: learned).isEmpty)
        learned.forget(b)
        XCTAssertEqual(subjects([save("#lakehouse")], learned: learned), [.learned(a): 1])
    }

    func testLearnedTermsSurviveStoring() throws {
        let mine = UUID()
        var learned = Learned()
        for _ in 0..<2 { learned.moved(save("#lakehouse", by: "ana"), to: mine) }
        let stored = try JSONEncoder().encode(learned.terms)
        XCTAssertEqual(Learned(try JSONDecoder().decode([LearnedTerm].self, from: stored)), learned)
        XCTAssertEqual(learned.terms.map(\.term), ["#lakehouse", "@ana"])
    }
}
