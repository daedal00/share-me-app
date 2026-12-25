import Foundation

/// Everything search knows about one save.
public struct SearchDocument: Sendable, Equatable {
    public var id: UUID
    public var category: ItemCategory
    public var platform: SourcePlatform
    public var title: String
    public var caption: String
    public var note: String
    public var author: String
    /// City, kind of place, address, store, brand, stops.
    public var details: [String]
    public var collections: [String]
    public var picture: PictureWords
    /// When it was saved, first and last.
    public var dates: [Date]
    /// `title` was made up, because nothing says what this is.
    public var isUnnamed: Bool
    /// What it costs, if it's a thing that was read as such. Otherwise the first price in its words counts.
    public var price: String?

    public init(id: UUID, category: ItemCategory, platform: SourcePlatform = .text, title: String, caption: String = "", note: String = "", author: String = "",
                details: [String] = [], collections: [String] = [], picture: PictureWords = PictureWords(), dates: [Date] = [], isUnnamed: Bool = false) {
        self.id = id
        self.category = category
        self.platform = platform
        self.title = title
        self.caption = caption
        self.note = note
        self.author = author
        self.details = details
        self.collections = collections
        self.picture = picture
        self.dates = dates
        self.isUnnamed = isUnnamed
    }

    public init(id: UUID, item: ParsedItem, note: String?, collections: [String], picture: PictureWords = PictureWords(), dates: [Date]) {
        let place = item.details.place, product = item.details.product
        self.init(id: id, category: item.category, platform: item.platform, title: item.title,
                  // A page's own data may never have been in the caption.
                  caption: ([item.rawText, item.summary ?? ""] + (item.details.recipe?.ingredients ?? [])).joined(separator: "\n"),
                  note: note ?? "", author: item.author ?? "",
                  details: ([place?.name, place?.city, place?.kind, place?.address, product?.store, product?.brand, product?.price,
                            item.platform == .web ? item.sourceURL?.host : nil].compactMap { $0 } + (item.details.trip?.stops ?? [])),
                  collections: collections, picture: picture, dates: dates, isUnnamed: SaveName.isMissing(in: item))
        price = product?.price
    }
}

extension SearchDocument {
    /// What someone might call this kind of thing though the post never does: nobody writes "food" under a recipe. It counts
    /// for less than anything the save says itself.
    fileprivate var everydayWords: (words: String, weight: Float) {
        let usual: Float = 0.35
        switch category {
        case .recipe: return (DinnerFit.isTreat(title) ? "food eat cook" : "food eat cook dinner", usual)
        case .place:
            // Its name may say what it is when nothing else does: "Joe's Pizza".
            let symbols = Set((details + [title]).map { PlaceDetails(kind: $0).symbolName }).subtracting(["mappin"])
            // Most places people save are for eating, but it's only a guess, so it comes after those that say so.
            if symbols.isEmpty { return ("restaurant food eat", 0.2) }
            return (symbols.isDisjoint(with: ["fork.knife", "cup.and.saucer.fill", "birthday.cake.fill", "mug.fill", "wineglass.fill"]) ? "" : "restaurant food eat", usual)
        case .product: return ("buy", usual)
        case .trip, .idea: return ("", usual)
        }
    }

    fileprivate var cost: String? {
        if let price { return price }
        let text = [isUnnamed ? "" : title, note, caption, picture.text].joined(separator: "\n")
        return Price.isMentioned(in: text) ? ProductParser.price(in: text) : nil
    }

    /// What a text shows without saying it: nobody writes "phone number" beside one.
    fileprivate var facts: String {
        let text = [caption, note, picture.text].joined(separator: "\n")
        // Cheap, and true of hardly any text without one.
        guard text.utf8.contains(where: { (48...57).contains($0) }),
              text.range(of: #"(\(\d{3}\) ?|\b\d{3}[-. ])\d{3}[-. ]\d{4}\b"#, options: .regularExpression) != nil else { return "" }
        return "phone number"
    }
}

/// Search across a whole library, on the phone, while someone types. The best match comes first.
///
/// Every word that was typed is looked up as it is, by its stem, by what it means in English, Spanish and Korean, as part
/// of a longer word, and, when nothing else fits, as a typo. A save counts for more the more of the words it has, the
/// rarer they are, and where it has them: a title says more than a caption. One that has all of them is always shown. One
/// that has only some is shown if it does nearly as well as the best, because people remember some things wrong.
///
/// A save nobody has named yet comes after those with a name, if all that fits is what kind of thing it is, what's in
/// its picture, where it's from or when it was saved. What its own words say counts like anyone's.
public struct SearchIndex: Sendable {
    private struct Posting {
        let slot: Int32; let weight: Float
        /// Only told apart for saves without a name.
        var source = Source.words
    }
    /// How much a match says about one save among many. "Food" and "red" are in hundreds of pictures, but "red nails" isn't.
    enum Source: Int, Comparable {
        case kind, picture, words
        static func < (one: Source, other: Source) -> Bool { one.rawValue < other.rawValue }
    }
    private struct Term {
        let letters: [UInt16]
        let mask: UInt64
        var postings: [Posting] = []
    }
    private struct Slot {
        let id: UUID
        let dates: [Date]
        let isUnnamed: Bool
        let price: Price?
        var isGone = false
    }

    private var slots: [Slot] = []
    private var slotOf: [UUID: Int] = [:]
    private var known: [UUID: SearchDocument] = [:]
    private var numbers: [String: Int] = [:]
    private var terms: [Term] = []
    private var stems: [String: [Int]] = [:]
    /// By concept, and by interest.
    private var meanings: [Int: [Posting]] = [:]
    private var interests: [Int: [Posting]] = [:]

    public init() {}
    public init(_ documents: [SearchDocument]) { update(documents) }

    public var count: Int { slotOf.count }

    func document(_ id: UUID) -> SearchDocument? { known[id] }

    /// What search takes the save to cost.
    static func price(of document: SearchDocument) -> Price? { document.cost.flatMap(Price.init) }

    // MARK: Building

    /// Takes in what's new or changed, and lets go of what's no longer there.
    public mutating func update(_ documents: [SearchDocument]) {
        let ids = Set(documents.map(\.id))
        for id in slotOf.keys where !ids.contains(id) { remove(id) }
        for document in documents where known[document.id] != document { add(document) }
        // Most of it is about saves that are gone or were changed.
        if slots.count > 64, slotOf.count * 2 < slots.count { self = SearchIndex(documents) }
    }

    private mutating func remove(_ id: UUID) {
        if let slot = slotOf.removeValue(forKey: id) { slots[slot].isGone = true }
        known[id] = nil
    }

    private mutating func add(_ document: SearchDocument) {
        remove(document.id)
        let slot = Int32(slots.count)
        let cost = document.cost, price = cost.flatMap(Price.init)
        slots.append(Slot(id: document.id, dates: document.dates, isUnnamed: document.isUnnamed, price: price))
        slotOf[document.id] = Int(slot)
        known[document.id] = document

        var words: [Int: Float] = [:], ideas: [Int: Float] = [:]
        var wordSources: [Int: Source] = [:], ideaSources: [Int: Source] = [:]
        for (text, weight, source) in Self.fields(of: document) where !text.isEmpty {
            // Nobody reads that far, and one endless page mustn't slow down the rest.
            let split = SearchWords.split(String(text.prefix(8_000)))
            let stemmed = split.map(SearchWords.stem)
            for (word, stem) in zip(split, stemmed) {
                let number = number(of: word, stem: stem)
                words[number] = max(words[number] ?? 0, weight)
                if document.isUnnamed { wordSources[number] = max(wordSources[number] ?? .kind, source) }
            }
            for id in SearchConcepts.shared.meanings(of: split, stems: stemmed).joined() {
                ideas[id] = max(ideas[id] ?? 0, weight)
                let kinds = SearchConcepts.shared.kinds(of: id)
                for wide in kinds { ideas[wide] = max(ideas[wide] ?? 0, weight * 0.9) }
                if document.isUnnamed { for idea in kinds + [id] { ideaSources[idea] = max(ideaSources[idea] ?? .kind, source) } }
            }
        }
        // "1850" is the "$1,850" it costs, before it's a street number.
        if let cost, let joined = price?.unbroken(in: cost) {
            let number = number(of: joined, stem: joined)
            words[number] = 1
            wordSources[number] = .words
        }
        // By meaning alone. As words they would also come up for "seafood" and "foot".
        let (usual, weight) = document.everydayWords
        let everyday = SearchWords.split(usual)
        for id in SearchConcepts.shared.meanings(of: everyday, stems: everyday.map(SearchWords.stem)).joined() where ideas[id] == nil { ideas[id] = weight; ideaSources[id] = .kind }
        // "@pages.and.paws" is also typed as one word.
        let handle = SearchWords.split(document.author).joined()
        if !handle.isEmpty {
            let number = number(of: handle, stem: handle)
            words[number] = 0.8
            wordSources[number] = .words
        }
        for (number, weight) in words { terms[number].postings.append(Posting(slot: slot, weight: weight, source: wordSources[number] ?? .words)) }
        for (id, weight) in ideas { meanings[id, default: []].append(Posting(slot: slot, weight: weight, source: ideaSources[id] ?? .words)) }
        let subject = "\(document.isUnnamed ? "" : document.title)\n\(document.caption)\n\(document.picture.things.joined(separator: " "))"
        if let interest = InterestFinder.interest(in: subject, category: document.category), let number = Interest.all.firstIndex(of: interest) {
            interests[number, default: []].append(Posting(slot: slot, weight: 0.7, source: document.isUnnamed ? .kind : .words))
        }
    }

    static func fields(of document: SearchDocument) -> [(text: String, weight: Float, source: Source)] {
        [(document.title, document.isUnnamed ? 0.5 : 1, document.isUnnamed ? .kind : .words), (document.note, 0.95, .words), (document.author, 0.85, .words),
         (document.caption, 0.65, .words), (document.picture.things.joined(separator: " . ").replacingOccurrences(of: "_", with: " "), 0.65, .picture),
         (document.picture.colors.joined(separator: " . "), 0.6, .picture), (document.picture.text, 0.6, .words), (document.facts, 0.6, .words),
         (document.category == .idea ? "" : document.category == .product ? "shopping" : document.category.displayName, 0.6, .kind),
         (document.platform == .web || document.platform == .text ? "" : document.platform.displayName, 0.6, .kind)]
            + document.details.map { ($0, 0.95, .words) } + document.collections.map { ($0, 0.9, .kind) }
    }

    private mutating func number(of word: String, stem: String) -> Int {
        if let number = numbers[word] { return number }
        let letters = SearchWords.letters(word)
        numbers[word] = terms.count
        stems[stem, default: []].append(terms.count)
        terms.append(Term(letters: letters, mask: SearchWords.mask(letters)))
        return terms.count - 1
    }

    // MARK: Searching

    /// Saves without all of the words are shown if they have at least this much of what the best one has.
    private static let enough: Float = 0.5

    /// What a word has to fit at least to count as being there. Two short words in a long one don't say it's the same.
    private static let isThere: Float = 0.35

    /// The saves that fit what was typed, best first. All of them, newest first, for nothing. Those not in `among` are left
    /// out and compared with nothing, so what's in a collection can be searched as if it were all there is.
    public func search(_ typed: String, among: Set<UUID>? = nil, now: Date = Date(), calendar: Calendar = .current) -> [UUID] {
        find(typed, among: among, now: now, calendar: calendar).ids
    }

    /// The same, and whether it may have missed: something was typed and no save has all of it. One word alone also has to
    /// fit some save as more than a typo of another word or a piece of it: "fryer" isn't surely "dryer".
    public func find(_ typed: String, among: Set<UUID>? = nil, now: Date = Date(), calendar: Calendar = .current) -> (ids: [UUID], isWeak: Bool) {
        let found = ranked(typed, among: among, now: now, calendar: calendar)
        return (found.ids, found.isWeak)
    }

    /// A sure match has every word and does nearly as well as the best.
    private static let sure: Float = 0.75

    /// What `find` gives, and which of those are sure, in the same order.
    func ranked(_ typed: String, among: Set<UUID>?, now: Date, calendar: Calendar) -> (ids: [UUID], isWeak: Bool, sure: [UUID]) {
        let whole = SearchWords.folded(String(typed.prefix(200)))
        let limit = PriceLimit.find(in: whole)
        let text = limit?.rest ?? whole
        let when = SearchDates(now: now, calendar: calendar).find(in: text)
        let all = SearchWords.split(when?.rest ?? text)
        var asked = all.filter { !SearchWords.empty.contains($0) }
        if asked.isEmpty, when == nil { asked = all }
        asked = asked.flatMap { SearchConcepts.shared.halves(of: $0) ?? [$0] }
        // Ages, for what fits equally well.
        let ages = slots.map { slot in Float(max(0, now.timeIntervalSince(slot.dates.max() ?? .distantPast)) / 86_400) }

        guard !asked.isEmpty || TextTools.trimmed(typed).isEmpty || when != nil || limit != nil else { return ([], true, []) }
        // 0 for a price that fits, 1 where none can be compared, 2 for one that doesn't.
        let cost = limit.map { limit in slots.map { slot in limit.fits(slot.price).map { $0 ? 0 : 2 } ?? 1 } }
        let isWanted = slots.map { slot in !slot.isGone && among?.contains(slot.id) != false }
        // How far a price that doesn't fit is from the limit.
        let distance = { (slot: Int) in cost?[slot] == 2 ? abs(slots[slot].price!.amount - limit!.price.amount) : 0 }
        let dated = when.map(fit)
        guard !asked.isEmpty else {
            // With only a date: what's about that month, then what was saved in it.
            let ids = slots.indices.filter { isWanted[$0] && (dated == nil || dated![$0] >= 0.9) }
                .sorted { (cost?[$0] ?? 1, distance($0), -(dated?[$0] ?? 1), slots[$0].isUnnamed ? 1 : 0, ages[$0]) < (cost?[$1] ?? 1, distance($1), -(dated?[$1] ?? 1), slots[$1].isUnnamed ? 1 : 0, ages[$1]) }
                .map { slots[$0].id }
            return (ids, when != nil && ids.isEmpty, [])
        }

        var scores = [Float](repeating: 0, count: slots.count), total: Float = 0
        var hasAll = isWanted, isPlain = isWanted, telling = [Int](repeating: 0, count: slots.count)
        let size = Float(isWanted.reduce(0) { $0 + ($1 ? 1 : 0) })
        for (best, isThere, source, plainly) in matches(for: Array(asked.prefix(12))) {
            if asked.count == 1 { isPlain = plainly }
            for slot in telling.indices { telling[slot] += source[slot].rawValue }
            for slot in hasAll.indices where !isThere[slot] { hasAll[slot] = false }
            // How many it's in says how much it means. One nobody has can't tell saves apart.
            var count: Float = 0
            for slot in best.indices where best[slot] > 0.3 && isWanted[slot] { count += 1 }
            let weight = log(1 + size / (count + 1))
            total += weight
            for slot in best.indices where best[slot] > 0 { scores[slot] += best[slot] * weight }
        }
        guard total > 0 else { return ([], true, []) }
        for slot in scores.indices where scores[slot] > 0 {
            if !isWanted[slot] { scores[slot] = 0; continue }
            if let dated {
                scores[slot] *= dated[slot]
                if dated[slot] < 0.6 { hasAll[slot] = false }
            }
        }
        var best = scores.max() ?? 0
        var isShown = scores.map { $0 > 0 && $0 >= best * Self.enough }
        for slot in scores.indices where hasAll[slot] && scores[slot] > 0 { isShown[slot] = true }
        // "April trip": a save that names the month has one of the words, even if it has none of the others. That only
        // ever adds saves to those found without it.
        let naming = when?.isNamed == true ? slots.indices.filter { isWanted[$0] && (dated?[$0] ?? 0) > 1 } : []
        if !naming.isEmpty {
            let weight = log(1 + size / Float(naming.count + 1))
            for slot in naming { scores[slot] += weight }
            best = scores.max() ?? 0
            for slot in naming where scores[slot] >= best * Self.enough { isShown[slot] = true }
        }
        guard best > 0 else { return ([], true, []) }
        let shown = scores.indices.filter { isShown[$0] }
        var order = Dictionary(uniqueKeysWithValues: shown.map { ($0, scores[$0] / best + 0.06 / (1 + ages[$0] / 60)) })
        // One without a name that fits only by its kind, picture or month goes right after those that have a name and fit
        // about as well. When some of the words are missing, a picture may be the best there is to go by.
        let isBroad = { (slot: Int) in hasAll[slot] && slots[slot].isUnnamed && telling[slot] < Source.words.rawValue && (dated?[slot] ?? 0) <= 1 }
        let broad = shown.filter(isBroad)
        let named = broad.isEmpty ? [] : shown.filter { hasAll[$0] && !isBroad($0) }.map { order[$0]! }
        for slot in broad {
            let own = order[slot]!
            guard let last = named.filter({ $0 >= own * 0.85 }).min(), last <= own else { continue }
            // Between themselves they stay in order.
            order[slot] = last - 0.001 * (2 - own)
        }
        var ranked = shown.sorted { (order[$0]!, slots[$0].id.uuidString) > (order[$1]!, slots[$1].id.uuidString) }
        if let cost {
            // What costs too much goes last, the nearest price first. Before that, those with all the words stay ahead, and a
            // price that fits leads.
            let place = { (slot: Int) in (cost[slot] == 2 ? 1 : 0, hasAll[slot] ? 0 : 1, cost[slot], distance(slot)) }
            ranked = ranked.enumerated().sorted { one, other in
                let (a, b) = (place(one.element), place(other.element))
                return (a.0, a.1, a.2, a.3, one.offset) < (b.0, b.1, b.2, b.3, other.offset)
            }.map(\.element)
        }
        let ids = ranked.map { slots[$0].id }
        let sure = ranked.filter { hasAll[$0] && scores[$0] >= best * Self.sure }.map { slots[$0].id }
        return (ids, !shown.contains { hasAll[$0] && isPlain[$0] }, sure)
    }

    /// "over $100", when that was typed and none of these costs that. Nil when one does, or none has a price to go by.
    public func priceNothingFits(_ typed: String, among ids: [UUID]) -> String? {
        guard let limit = PriceLimit.find(in: SearchWords.folded(String(typed.prefix(200)))) else { return nil }
        let fits = ids.compactMap { id in slotOf[id].flatMap { limit.fits(slots[$0].price) } }
        return fits.isEmpty || fits.contains(true) ? nil : limit.words
    }

    /// What to keep of a search that missed: all of it, or without the words that ask when or how much, since what's found
    /// later may fit neither. "" if nothing else was typed.
    public static func wordsToKeep(_ typed: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let whole = SearchWords.folded(String(typed.prefix(200)))
        let limit = PriceLimit.find(in: whole)
        let text = limit?.rest ?? whole
        let when = SearchDates(now: now, calendar: calendar).find(in: text)
        guard limit != nil || when != nil else { return typed }
        let rest = Set(SearchWords.split(when?.rest ?? text))
        // As they were typed, since folding takes accents off and Korean apart.
        var kept = typed.split(whereSeparator: \.isWhitespace).map { (word: String($0), parts: SearchWords.split(SearchWords.folded(String($0)))) }
            .filter { !$0.parts.isEmpty && $0.parts.allSatisfy(rest.contains) }
        // "Sofa from", with the month gone.
        let isEmpty = { (parts: [String]) in parts.allSatisfy(SearchWords.empty.contains) }
        while let last = kept.last, isEmpty(last.parts) { kept.removeLast() }
        while let first = kept.first, isEmpty(first.parts) { kept.removeFirst() }
        return kept.map(\.word).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
    }

    /// Whether a save was saved around the date that was typed, going by when it was saved, first and last. Nil if none was.
    public static func savedAround(_ typed: String, now: Date = Date(), calendar: Calendar = .current) -> (([Date]) -> Bool)? {
        let text = SearchWords.folded(String(typed.prefix(200)))
        guard let interval = SearchDates(now: now, calendar: calendar).find(in: text)?.interval else { return nil }
        return { nearness($0, to: interval) >= 0.6 }
    }

    /// How well each save fits a date: by when it was saved, or because it says so itself.
    private func fit(_ when: SearchDates.Found) -> [Float] {
        var fit = slots.map { Self.nearness($0.dates, to: when.interval) }
        var words = [Float](repeating: 1, count: slots.count)
        for word in when.words {
            var best = [Float](repeating: 0, count: slots.count)
            // Letter for letter or in another language, but not just the same stem: "mayo" isn't May.
            for posting in numbers[word].map({ terms[$0].postings }) ?? [] { best[Int(posting.slot)] = max(best[Int(posting.slot)], posting.weight) }
            for id in SearchConcepts.shared.meanings(of: [word], stems: [SearchWords.stem(word)])[0] where when.isNamed {
                for posting in meanings[id] ?? [] { best[Int(posting.slot)] = max(best[Int(posting.slot)], posting.weight) }
            }
            for slot in words.indices { words[slot] = min(words[slot], best[slot]) }
        }
        for slot in fit.indices where words[slot] > 0 {
            // "You may like" is seldom about May.
            let isClear = when.isNamed && (words[slot] > 0.8 || !["may", "march"].contains(when.words[0]))
            fit[slot] = max(fit[slot], isClear ? 1.15 : 0.9)
        }
        return fit
    }

    /// 1 inside, less just outside, since nobody remembers dates well.
    private static func nearness(_ dates: [Date], to interval: DateInterval) -> Float {
        let slack = max(3 * 86_400, interval.duration * 0.2)
        return dates.map { date -> Float in
            if interval.contains(date) { return 1 }
            return date > interval.start.addingTimeInterval(-slack) && date < interval.end.addingTimeInterval(slack) ? 0.6 : 0.15
        }.max() ?? 0.15
    }

    /// For each word, how well each save has it, whether that's enough to say it's there, what says so, and whether it's
    /// there without guessing at a typo or going by a piece of the word.
    private func matches(for words: [String]) -> [(best: [Float], isThere: [Bool], source: [Source], plainly: [Bool])] {
        let stemmed = words.map(SearchWords.stem)
        let concepts = SearchConcepts.shared.meanings(of: words, stems: stemmed)
        return words.indices.map { index in
            let word = words[index], stem = stemmed[index]
            var best = [Float](repeating: 0, count: slots.count), isThere = [Bool](repeating: false, count: slots.count)
            var source = [Source](repeating: .kind, count: slots.count)
            var plainly = [Bool](repeating: false, count: slots.count)
            func take(_ postings: [Posting], _ quality: Float, isGuess: Bool = false) {
                for posting in postings {
                    best[Int(posting.slot)] = max(best[Int(posting.slot)], posting.weight * quality)
                    guard quality >= Self.isThere else { continue }
                    isThere[Int(posting.slot)] = true
                    if !isGuess { plainly[Int(posting.slot)] = true }
                    source[Int(posting.slot)] = max(source[Int(posting.slot)], posting.source)
                }
            }
            var isKnown = false
            for number in stems[stem] ?? [] { take(terms[number].postings, 0.92); isKnown = true }
            if let number = numbers[word] { take(terms[number].postings, 1); isKnown = true }
            for id in concepts[index] { take(meanings[id] ?? [], 0.85); isKnown = isKnown || meanings[id] != nil }
            for clue in InterestFinder.index.clues(in: Words("#\(word)")) where clue.points >= InterestFinder.telling { take(interests[clue.interest] ?? [], 0.8) }
            // "Sun screen" for sunscreen.
            for other in [index - 1, index + 1] where words.indices.contains(other) {
                let joined = other < index ? words[other] + word : word + words[other]
                if let number = numbers[joined] { take(terms[number].postings, 0.95); isKnown = true }
            }
            partial(word, isKnown: isKnown, take: { take($0, $1) }, guess: { take($0, $1, isGuess: true) })
            if !isKnown { for id in SearchConcepts.shared.guess(word) { take(meanings[id] ?? [], 0.55, isGuess: true) } }
            return (best, isThere, source, plainly)
        }
    }

    /// Looks through every word there is.
    private func partial(_ word: String, isKnown: Bool, take: ([Posting], Float) -> Void, guess: ([Posting], Float) -> Void) {
        let letters = SearchWords.letters(word), mask = SearchWords.mask(letters)
        let isKorean = Words.isKorean(word)
        let typos = isKnown ? 0 : SearchWords.allowedTypos(letters)
        // A few letters in the middle of a word are chance, "ana" in "banana", except in Korean, where one can be all of it.
        let canBeInside = letters.count >= 4 || isKorean
        for term in terms where !term.postings.isEmpty {
            if mask & ~term.mask == 0, term.letters.count > letters.count {
                if term.letters.starts(with: letters) {
                    take(term.postings, 0.6 + 0.3 * Float(letters.count) / Float(term.letters.count))
                    continue
                }
                if canBeInside, Self.contains(term.letters, letters) { take(term.postings, 0.35 + 0.3 * Float(letters.count) / Float(term.letters.count)); continue }
            }
            // "Greensofa": both words are in there.
            if !isKnown, term.letters.count >= 4, term.letters.count < letters.count, term.mask & ~mask == 0,
               letters.starts(with: term.letters) || letters.suffix(term.letters.count).elementsEqual(term.letters) {
                guess(term.postings, 0.6 * Float(term.letters.count) / Float(letters.count))
            }
            if typos > 0, (mask & ~term.mask).nonzeroBitCount <= typos, (term.mask & ~mask).nonzeroBitCount <= typos,
               let count = SearchWords.typos(letters, term.letters, atMost: typos) {
                guess(term.postings, count == 1 ? 0.75 : 0.55)
            }
        }
    }

    private static func contains(_ whole: [UInt16], _ part: [UInt16]) -> Bool {
        guard whole.count > part.count, let first = part.first else { return false }
        for start in 1...(whole.count - part.count) where whole[start] == first {
            if whole[start..<(start + part.count)].elementsEqual(part) { return true }
        }
        return false
    }
}
