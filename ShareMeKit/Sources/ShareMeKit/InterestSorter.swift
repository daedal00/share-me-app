import Foundation

/// What people taught the app by moving saves between collections. Kept on the phone.
public struct LearnedTerm: Codable, Hashable, Sendable {
    /// "#tag", "@author" or a plain word.
    public var term: String
    public var collectionID: UUID
    /// One for each time a save with it was put in the collection, minus one for each time it was taken out.
    public var votes: Int

    public init(term: String, collectionID: UUID, votes: Int) {
        self.term = term
        self.collectionID = collectionID
        self.votes = votes
    }
}

public struct Learned: Equatable, Sendable {
    /// One correction only moves that save. This many that agree teach something.
    static let enough = 2
    /// A plain word says less than a tag or an author.
    static let wordsNeeded = 2

    private var votes: [UUID: [String: Int]] = [:]

    public init(_ terms: [LearnedTerm] = []) {
        for term in terms { votes[term.collectionID, default: [:]][term.term, default: 0] += term.votes }
    }

    public var terms: [LearnedTerm] {
        votes.flatMap { id, terms in terms.filter { $0.value != 0 }.map { LearnedTerm(term: $0.key, collectionID: id, votes: $0.value) } }
            .sorted { ($0.collectionID.uuidString, $0.term) < ($1.collectionID.uuidString, $1.term) }
    }

    /// Someone put `save` in a collection, took it out of one, or both.
    public mutating func moved(_ save: InterestSave, from: UUID? = nil, to: UUID? = nil) {
        guard from != to else { return }
        for term in Self.terms(of: save) {
            if let to { votes[to, default: [:]][term, default: 0] += 1 }
            if let from { votes[from, default: [:]][term, default: 0] -= 1 }
        }
    }

    public mutating func forget(_ collectionID: UUID) { votes[collectionID] = nil }

    /// The collection people put saves like this in. Nil if there's none, or two that are as likely.
    func collection(for save: InterestSave) -> UUID? {
        let terms = Self.terms(of: save)
        let scores = votes.keys.compactMap { id -> (id: UUID, score: Int)? in
            guard !isUnwanted(terms, in: id) else { return nil }
            let known = terms.filter { votes[id]?[$0, default: 0] ?? 0 >= Self.enough }
            guard known.contains(where: Self.isStrong) || known.count >= Self.wordsNeeded else { return nil }
            return (id, known.reduce(0) { $0 + (Self.isStrong($1) ? 3 : 1) })
        }
        guard let best = scores.map(\.score).max() else { return nil }
        let first = scores.filter { $0.score == best }
        return first.count == 1 ? first[0].id : nil
    }

    func isUnwanted(_ save: InterestSave, in id: UUID) -> Bool { isUnwanted(Self.terms(of: save), in: id) }

    private func isUnwanted(_ terms: Set<String>, in id: UUID) -> Bool {
        let refused = terms.filter { votes[id]?[$0, default: 0] ?? 0 <= -Self.enough }
        return refused.contains(where: Self.isStrong) || refused.count >= Self.wordsNeeded
    }

    private static func isStrong(_ term: String) -> Bool { term.hasPrefix("#") || term.hasPrefix("@") }

    private static func terms(of save: InterestSave) -> Set<String> {
        var terms = Set(save.words.tags.filter { !InterestSorter.isGeneric($0) }.map { "#\($0)" })
        terms.formUnion(Similarity.words(in: save.words.words.joined(separator: " ")))
        if let author = save.author { terms.insert("@\(author)") }
        return terms
    }
}

/// What sorting needs to know about a save.
public struct InterestSave: Sendable {
    public let id: UUID
    public let category: ItemCategory
    /// A person put it in a collection, or took it out of one. It stays where they left it.
    public let isFiled: Bool
    let words: Words
    let author: String?

    /// `text` is the title and the caption. Leave it empty for a save that's only a link: it has no subject yet.
    public init(id: UUID, category: ItemCategory, text: String, author: String? = nil, isFiled: Bool = false) {
        self.id = id
        self.category = category
        self.isFiled = isFiled
        words = Words(text)
        let name = Words.folded(TextTools.trimmed(author ?? "")).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        self.author = name.isEmpty ? nil : name
    }
}

/// Puts a whole library in collections by what each save is about.
public enum InterestSorter {
    /// What a collection is about.
    public enum Subject: Hashable, Sendable {
        /// The person's own collection, which they taught the app about.
        case learned(UUID)
        /// `Interest.id`.
        case interest(String)
        /// Without the "#".
        case hashtag(String)
    }

    public struct Group: Equatable, Sendable {
        public let subject: Subject
        /// In the order they were given.
        public let saves: [UUID]
    }

    /// Two saves about something could be chance.
    public static let minimum = 3

    /// `existing` are collections made this way before, by subject. They take new saves one at a time, and are the
    /// ones `learned` can say no to. The result doesn't depend on the order of `saves`, except for the order inside a group.
    public static func sort(_ saves: [InterestSave], learned: Learned = Learned(), existing: [Subject: UUID] = [:]) -> [Group] {
        var found: [UUID: Subject] = [:]
        var rest: [InterestSave] = []
        for save in saves where !save.isFiled {
            func isWanted(_ subject: Subject) -> Bool { existing[subject].map { !learned.isUnwanted(save, in: $0) } ?? true }
            if let id = learned.collection(for: save) {
                found[save.id] = existing.first { $0.value == id }?.key ?? .learned(id)
            } else if let interest = InterestFinder.interest(in: save.words, category: save.category) {
                if isWanted(.interest(interest.id)) { found[save.id] = .interest(interest.id) }
            } else {
                rest.append(save)
            }
        }
        for (id, tag) in hashtags(of: rest, learned: learned, existing: existing) { found[id] = .hashtag(tag) }

        var groups: [Subject: [UUID]] = [:]
        for save in saves { if let subject = found[save.id] { groups[subject, default: []].append(save.id) } }
        return groups.filter { subject, ids in
            if case .learned = subject { return true }
            return existing[subject] != nil || ids.count >= minimum
        }
        .map { Group(subject: $0.key, saves: $0.value) }
        .sorted { ($1.saves.count, name($0.subject)) < ($0.saves.count, name($1.subject)) }
    }

    private static func name(_ subject: Subject) -> String {
        switch subject {
        case .learned(let id): return id.uuidString
        case .interest(let id): return id
        case .hashtag(let tag): return "#\(tag)"
        }
    }

    /// A tag that keeps coming back in what the list knows nothing about. The most common one goes first.
    private static func hashtags(of saves: [InterestSave], learned: Learned, existing: [Subject: UUID]) -> [UUID: String] {
        var tagged: [String: [InterestSave]] = [:]
        for save in saves where !PrivateSubjects.isIn(save.words, category: save.category) {
            for tag in save.words.tags where !isGeneric(tag) {
                if let id = existing[.hashtag(tag)], learned.isUnwanted(save, in: id) { continue }
                tagged[tag, default: []].append(save)
            }
        }
        var found: [UUID: String] = [:]
        for (tag, saves) in tagged.sorted(by: { ($1.value.count, $0.key) < ($0.value.count, $1.key) }) {
            let left = saves.filter { found[$0.id] == nil }
            if existing[.hashtag(tag)] == nil {
                // One account that puts its own name under everything isn't a subject.
                let authors = Set(left.compactMap(\.author))
                guard left.count >= minimum, authors.count != 1 || left.contains(where: { $0.author == nil }) else { continue }
            }
            for save in left { found[save.id] = tag }
        }
        return found
    }

    /// Says nothing about the subject, or no more than the category does.
    static func isGeneric(_ tag: String) -> Bool {
        let isShort = tag.count < (tag.unicodeScalars.allSatisfy(\.isASCII) ? 3 : 2)
        return isShort || !tag.contains(where: \.isLetter) || generic.contains(tag) || generic.contains(Words.singular(tag))
            || genericStarts.contains { tag.hasPrefix($0) } || genericEnds.contains { tag.hasSuffix($0) }
    }

    private static let genericStarts = ["fyp", "foryou", "viral", "trending", "explor", "parati", "추천", "insta", "tiktok", "reel", "follow", "like4", "l4l", "f4f", "맞팔", "선팔", "좋아요"]
    private static let genericEnds = ["ofinstagram", "oftiktok", "viral", "스타그램", "gram", "tiktok", "fyp"]
    private static let generic: Set<String> = Set("""
    xyzbca short shorts video videos youtube ytshorts pinterest pinterestinspired capcut edit edits aesthetic vibe vibes mood inspo inspiration inspired idea ideas ideastagram
    tip tips hack hacks lifehack tutorial tutorials howto diy trend trends new love cute beautiful photooftheday picoftheday beauty life lifestyle daily dailylife vlog
    ad ads gifted sponsored partner collab giveaway sale haul unboxing musthave musthaves amazonfinds amazon tiktokmademebuyit learnontiktok asmr satisfying relatable funny
    meme memes comedy humor storytime grwm save share saveforlater link linkinbio smallbusiness shopsmall monday friday weekend summer winter spring fall autumn christmas
    recipe food foodie foodies yum yummy delicious dinner lunch breakfast easyrecipe easyrecipes homemade cooking foodporn travel trip vacation wanderlust place places shopping shop
    idea consejo consejos truco trucos tutorial video videos tendencia tendencias viral humor amor vida receta recetas recetasfaciles comida cocina viaje viajes viajar lugares compras
    inspiracion ideas nuevo bonito verano invierno navidad regalo regalos mexico espana usa korea seoul 서울 한국
    일상 일상기록 데일리 꿀팁 정보 팁 추천템 인기 유행 신상 선물 소통 공감 유머 브이로그 쇼츠 릴스 틱톡 유튜브 인스타 감성 이벤트 협찬 광고 공동구매 공구 맛집 레시피 요리 여행 쇼핑 집밥 저녁메뉴 주말 여름 겨울 봄 가을
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
