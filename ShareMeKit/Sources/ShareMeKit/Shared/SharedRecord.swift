import Foundation

public enum SharedError: Error, Equatable {
    /// Made by a newer version of the app.
    case needsUpdate
    /// Wrong key, changed on the way, or not one of ours. They look the same on purpose.
    case unreadable
    /// Encrypted with a key this phone hasn't fetched yet.
    case missingKey
    /// Fewer keys than we have, or different ones: an old message, or a change the server didn't accept.
    case outdatedKeys
    case tooLarge
    /// Not this person's to change, or the collection has ended.
    case notAllowed
    /// As many saves as a shared collection holds.
    case full
    /// Fetch everything first, then try again.
    case notReady
}

/// One thing people in a shared collection tell each other.
public enum SharedRecord: Codable, Equatable, Sendable {
    /// Raise this with every new kind, so phones that skipped some while they were older fetch them again.
    static let version = 1

    /// The view and the word for "done" are the owner's choice for everyone, as another version may have written them. Compare
    /// the view with those this version has, and do nothing else with one it doesn't know. The word is only shown.
    case info(name: String, view: String? = nil, doneWord: String? = nil)
    /// The author's own name, and the key others use to send them new collection keys.
    case member(name: String, publicKey: Data)
    case save(SharedID, SharedContent)
    case done(SharedID, Bool, at: Date?)
    case removed(SharedID)

    /// Raw values are part of the format.
    enum Kind: String, Codable {
        case info, member, save, done, removed
    }

    var kind: Kind {
        switch self {
        case .info: return .info
        case .member: return .member
        case .save: return .save
        case .done: return .done
        case .removed: return .removed
        }
    }

    /// What the record is about: a save, or else the collection or the author.
    func subject(collection: SharedID, author: SharedID) -> SharedID {
        switch self {
        case .info: return collection
        case .member: return author
        case .save(let id, _), .done(let id, _, _), .removed(let id): return id
        }
    }
}

extension SharedRecord {
    /// As everyone else will see it.
    func cleaned() throws -> SharedRecord {
        let subject = subject(collection: SharedID(bytes: Data(count: SharedID.size))!, author: SharedID(bytes: Data(count: SharedID.size))!)
        return try SharedRecord(kind, subject: subject, json: encoded())
    }
}

// MARK: What gets encrypted

extension SharedRecord.Info {
    /// The name counts even if another version wrote the rest differently.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        view = try? container.decode(String.self, forKey: .view)
        doneWord = try? container.decode(String.self, forKey: .doneWord)
    }
}

extension SharedRecord {
    fileprivate struct Info: Codable {
        var name: String
        var view, doneWord: String?
    }
    private struct Member: Codable { var name: String; var publicKey: Data }
    private struct Done: Codable { var done: Bool; var at: Int? }
    private struct Removed: Codable {}

    func encoded() throws -> Data {
        switch self {
        case .info(let name, let view, let doneWord):
            return try SharedCrypto.json(Info(name: SharedLimit.collectionName(name), view: SharedLimit.view(view), doneWord: SharedLimit.doneWord(doneWord)))
        case .member(let name, let key): return try SharedCrypto.json(Member(name: SharedLimit.personName(name), publicKey: key))
        case .save(_, let content): return try SharedCrypto.json(content.limited())
        case .done(_, let done, let at): return try SharedCrypto.json(Done(done: done, at: at.flatMap { Int(exactly: $0.timeIntervalSince1970.rounded()) }))
        case .removed: return try SharedCrypto.json(Removed())
        }
    }

    init(_ kind: Kind, subject: SharedID, json: Data) throws {
        let decoder = JSONDecoder()
        switch kind {
        case .info:
            let info = try decoder.decode(Info.self, from: json)
            self = .info(name: SharedLimit.collectionName(info.name), view: SharedLimit.view(info.view), doneWord: SharedLimit.doneWord(info.doneWord))
        case .member:
            let member = try decoder.decode(Member.self, from: json)
            _ = try SharedIdentity.receivingKey(member.publicKey)
            self = .member(name: SharedLimit.personName(member.name), publicKey: member.publicKey)
        case .save:
            self = .save(subject, try decoder.decode(SharedContent.self, from: json).limited())
        case .done:
            let done = try decoder.decode(Done.self, from: json)
            self = .done(subject, done.done, at: done.at.flatMap(SharedLimit.date))
        case .removed:
            _ = try decoder.decode(Removed.self, from: json)
            self = .removed(subject)
        }
    }
}

/// The part of a save that others see. There's no place here for a note, a photo or the raw caption.
public struct SharedContent: Codable, Equatable, Sendable {
    public var title: String
    public var summary: String?
    public var category: ItemCategory
    public var platform: SourcePlatform
    public var author: String?
    public var url: URL?
    public var imageURL: URL?
    public var details: ItemDetails

    public init(_ item: ParsedItem) {
        title = item.title
        summary = item.summary
        category = item.category
        platform = item.platform
        author = item.author
        url = item.sourceURL
        imageURL = item.imageURL
        details = item.details
        self = limited()
    }

    public var parsed: ParsedItem {
        ParsedItem(category: category, title: title, summary: summary, imageURL: imageURL, author: author, platform: platform, sourceURL: url, details: details)
    }

    private enum CodingKeys: String, CodingKey { case title, summary, category, platform, author, url, imageURL, details }

    /// "Idea" is what a save is when nobody said more, so that isn't sent.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(summary, forKey: .summary)
        if category != .idea { try container.encode(category, forKey: .category) }
        try container.encode(platform, forKey: .platform)
        try container.encodeIfPresent(author, forKey: .author)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(imageURL, forKey: .imageURL)
        try container.encode(details, forKey: .details)
    }

    /// From another phone, maybe a newer one: whatever this version doesn't understand is left out, and the rest is kept.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? container.decode(T.self, forKey: key) }
        title = try container.decode(String.self, forKey: .title)
        summary = value(.summary)
        category = value(.category) ?? .idea
        platform = value(.platform) ?? .web
        author = value(.author)
        url = value(.url)
        imageURL = value(.imageURL)
        var details: ItemDetails = value(.details) ?? .empty
        if var recipe = details.recipe {
            recipe.ingredients = Array(recipe.ingredients.prefix(FieldLimit.listItems))
            recipe.steps = Array(recipe.steps.prefix(FieldLimit.listItems))
            details.recipe = recipe
        }
        if var trip = details.trip {
            trip.stops = Array(trip.stops.prefix(FieldLimit.listItems))
            trip.durationDays = trip.durationDays.flatMap { (1...1_000).contains($0) ? $0 : nil }
            details.trip = trip
        }
        details.places = Array(details.places.prefix(FieldLimit.places))
        details.facts = Array(details.facts.prefix(FieldLimit.facts))
        details.list = Array(details.list.prefix(FieldLimit.listItems))
        details.steps = Array(details.steps.prefix(FieldLimit.listItems))
        self.details = details
    }

    /// Applied before sending and again after receiving, because the sender may not be this app.
    func limited() -> SharedContent {
        func link(_ url: URL?) -> URL? {
            guard let url, ShareInput.isWebLink(url), url.absoluteString.utf8.count <= FieldLimit.address else { return nil }
            return url
        }
        func name(_ text: String?) -> String? { text.map { SharedLimit.oneLine($0, FieldLimit.name) } }
        func line(_ text: String?) -> String? { text.map { SharedLimit.oneLine($0, FieldLimit.line) } }
        var result = self
        result.title = SharedLimit.oneLine(title, FieldLimit.name)
        result.summary = summary.map(SharedLimit.paragraph)
        result.author = name(author)
        result.url = link(url).flatMap { SharedLink.cleaned(ShareInput.stripTracking($0.withoutInviteSecret)).flatMap(link) }
        // Only the link says where something is from.
        result.platform = SourcePlatform.detect(from: result.url)
        result.imageURL = link(imageURL).flatMap { Self.isKnownPictureHost($0) ? $0 : nil }
        if let recipe = details.recipe {
            result.details.recipe = RecipeDetails(servings: name(recipe.servings), totalTime: name(recipe.totalTime),
                                                  ingredients: recipe.ingredients.map { SharedLimit.oneLine($0, FieldLimit.line) },
                                                  steps: recipe.steps.map(SharedLimit.paragraph))
        }
        func limited(_ place: PlaceDetails) -> PlaceDetails {
            var result = PlaceDetails(name: name(place.name), address: line(place.address), city: name(place.city), kind: name(place.kind))
            result.setCoordinate(latitude: place.latitude, longitude: place.longitude)
            return result
        }
        result.details.place = details.place.map(limited)
        result.details.places = details.places.prefix(FieldLimit.places).map(limited)
        result.details.facts = details.facts.prefix(FieldLimit.facts).map { SharedLimit.oneLine($0, FieldLimit.name) }
        result.details.list = details.list.prefix(FieldLimit.listItems).map { SharedLimit.oneLine($0, FieldLimit.line) }
        result.details.steps = details.steps.prefix(FieldLimit.listItems).map(SharedLimit.paragraph)
        if let product = details.product {
            result.details.product = ProductDetails(price: name(product.price), store: name(product.store), brand: name(product.brand))
        }
        result.details.trip?.stops = (details.trip?.stops ?? []).map { SharedLimit.oneLine($0, FieldLimit.name) }
        return result
    }

    /// What can be left out when a save is too big to share, in this order.
    public enum Part: CaseIterable, Sendable { case steps, list, places, facts }

    /// As others will get it, and what had to be left out for that. Throws `tooLarge` if even that isn't enough.
    public func fitted() throws -> (content: SharedContent, leftOut: [Part]) {
        var content = limited(), leftOut: [Part] = []
        for part in Part.allCases {
            if (try? content.checkSize()) != nil { return (content, leftOut) }
            switch part {
            case .steps where !content.details.steps.isEmpty: content.details.steps = []
            case .list where !content.details.list.isEmpty: content.details.list = []
            case .places where !content.details.places.isEmpty: content.details.places = []
            case .facts where !content.details.facts.isEmpty: content.details.facts = []
            default: continue
            }
            leftOut.append(part)
        }
        try content.checkSize()
        return (content, leftOut)
    }

    private func checkSize() throws { _ = try SharedCrypto.padded(SharedCrypto.json(self), after: SealedRecord.proofSize) }

    /// Loading a picture tells its server who looked, and when. So only the platforms' own picture servers: a member
    /// could run any other. A save from another site has no picture.
    private static let pictureHosts = ["cdninstagram.com", "fbcdn.net", "lookaside.instagram.com", "lookaside.fbsbx.com", "tiktokcdn.com",
                                       "tiktokcdn-us.com", "tiktokcdn-eu.com", "ytimg.com", "pinimg.com", "twimg.com"]

    static func isKnownPictureHost(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.port == nil, url.user == nil, let host = url.host?.lowercased() else { return false }
        return pictureHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

enum SharedLimit {
    /// The most a record holds before encryption, with its signature and padding.
    static let record = 16_384
    /// Changing keys adds one, and every phone's copy has them all. With this many, and this many people and phones
    /// that have left, a key change still fits in a record.
    static let keys = 100
    static let departed = 150
    static let phonesPerPerson = 20
    static let saves = 200
    /// Under the server's 64 KB for one request.
    static let batch = 60_000
    static let waiting = 500
    /// More than a collection's six people, for those who come and go between two key changes.
    static let memberKeys = 50

    static func personName(_ name: String) -> String {
        let name = visible(name, 30)
        return name.isEmpty || meansYou(name) ? "Someone" : name
    }

    /// Whether it reads like the "you" in "Added by you".
    static func meansYou(_ name: String) -> Bool {
        let letters = name.precomposedStringWithCompatibilityMapping.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.compactMap { lookAlikes[$0] ?? ($0.properties.isAlphabetic ? Character($0) : nil) }
        return String(letters).lowercased() == "you"
    }

    /// Letters that look like the ones in "you". The capital of the Greek one that looks like a u looks like a Y.
    private static let lookAlikes: [Unicode.Scalar: Character] = {
        var result: [Unicode.Scalar: Character] = [:]
        for scalar in "уУүҮұҰγΥʏỿ".unicodeScalars { result[scalar] = "y" }
        for scalar in "оОοΟօՕ0ᴏ".unicodeScalars { result[scalar] = "o" }
        for scalar in "υսՍᴜʊ".unicodeScalars { result[scalar] = "u" }
        return result
    }()

    static func collectionName(_ name: String) -> String {
        let name = visible(name, 60)
        return name.isEmpty ? "Shared Collection" : name
    }

    /// The name of a view, which a later version may have added. Nil if it can't be one.
    static func view(_ name: String?) -> String? {
        name.flatMap { !$0.isEmpty && $0.utf8.count <= 40 && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) } ? $0 : nil }
    }

    static func doneWord(_ word: String?) -> String? {
        let word = visible(word ?? "", 30)
        return word.isEmpty ? nil : word
    }

    static func oneLine(_ text: String, _ maximumBytes: Int) -> String {
        TextTools.trimmed(clean(TextTools.tidied(text, maximumBytes: maximumBytes)) { isControl($0) ? " " : $0 })
    }

    static func paragraph(_ text: String) -> String {
        TextTools.trimmed(clean(TextTools.tidied(text, maximumBytes: 4_000)) { isControl($0) && $0 != "\n" ? " " : $0 })
    }

    /// Without characters nobody can see, which could make two names look the same. The ones that join emoji and
    /// letters stay, but don't make a name by themselves.
    private static func visible(_ text: String, _ limit: Int) -> String {
        let joiners: Set<UInt32> = [0x200C, 0x200D, 0xFE0F]
        func isInvisible(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x2800 }
        let name = clean(oneLine(text, limit * 16)) { !isInvisible($0) || joiners.contains($0.value) || (0xE0020...0xE007F).contains($0.value) ? $0 : nil }
        guard name.unicodeScalars.contains(where: { !isInvisible($0) && !$0.properties.isWhitespace }) else { return "" }
        return TextTools.trimmed(String(TextTools.trimmed(name).prefix(limit)))
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.generalCategory == .control }

    /// Always drops the marks that reverse text, which could make it read as something else.
    private static func clean(_ text: String, _ change: (Unicode.Scalar) -> Unicode.Scalar?) -> String {
        let reversing: Set<UInt32> = [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !reversing.contains(scalar.value) { if let scalar = change(scalar) { result.append(scalar) } }
        return String(result)
    }

    /// Another phone's clock, only ever shown. Nil if it isn't from this century.
    static func date(_ seconds: Int) -> Date? {
        (946_684_800..<4_102_444_800).contains(seconds) ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil
    }
}
