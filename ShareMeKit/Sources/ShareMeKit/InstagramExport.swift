import Foundation

/// What someone saved on Instagram, from the file they can ask Instagram for. It has links, dates, account names, captions and
/// hashtags, and no pictures.
///
/// Instagram doesn't describe the file. Its labels can be in any language, and change. So this goes by what things look like
/// (a link to a post, a time, a name) and hardly at all by what they're called.
public struct InstagramExport: Equatable, Sendable {
    public struct Save: Codable, Equatable, Sendable {
        /// The post's own address.
        public let url: URL
        public internal(set) var savedAt: Date?
        /// Without the @.
        public internal(set) var author: String?
        /// The names of the collections it's in.
        public internal(set) var collections: [String]
        public internal(set) var caption: String?
        /// Without the #.
        public internal(set) var hashtags: [String]

        public init(url: URL, savedAt: Date? = nil, author: String? = nil, collections: [String] = [], caption: String? = nil, hashtags: [String] = []) {
            (self.url, self.savedAt, self.author, self.collections) = (url, savedAt, author, collections)
            (self.caption, self.hashtags) = (caption, hashtags)
        }

        /// "Reel by @mina".
        public var title: String {
            guard let author else { return ExtractionPipeline.placeholderTitle(for: url) }
            return "\(ExtractionPipeline.kind(of: url, on: .instagram)) by \(author.contains(" ") ? "" : "@")\(author)"
        }

        /// The same, in no collection.
        public var unfiled: Save {
            var save = self
            save.collections = []
            return save
        }

        public var key: String { PostIdentity.key(for: url) ?? url.absoluteString }

        /// The caption, and any hashtags it doesn't have in it. Nil if the file has neither.
        public var words: String? {
            let written = caption?.lowercased() ?? ""
            let tags = hashtags.map { "#\($0)" }.filter { !written.contains($0.lowercased()) }.joined(separator: " ")
            let words = [caption, tags].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            return words.isEmpty ? nil : words
        }

        /// What it is, going by its words alone, the same way as anything shared here. Nothing is fetched.
        public var parsed: ParsedItem {
            ExtractionPipeline.parse(input: ShareInput(url: url, text: words), metadata: LinkMetadata(url: url, author: author))
        }
    }

    /// Why there's nothing to bring in, in words to show.
    public enum Problem: Error, Equatable, Sendable {
        case webPage, unknown, noSaves, tooLarge, locked, damaged

        public var title: String {
            switch self {
            case .webPage: return "This One Is a Web Page"
            case .unknown: return "Not a File We Know"
            case .noSaves: return "No Saves in This File"
            case .tooLarge: return "This File Is Too Large"
            case .locked: return "Can’t Unpack This Zip"
            case .damaged: return "Couldn’t Open the File"
            }
        }

        public var message: String {
            switch self {
            case .webPage: return "Instagram can send your saves in two formats, and this is HTML. Ask for the file again and choose JSON as the format."
            case .unknown: return "Choose the zip file from Instagram, or saved_posts.json from inside it."
            case .noSaves: return "It has no links to posts you saved. When you ask Instagram for the file, make sure Saved is included."
            case .tooLarge: return "Ask Instagram for a file with only Saved in it. Or open the zip in the Files app, and choose saved_posts.json and saved_collections.json."
            case .locked: return "It has a password, or it’s packed in an unusual way. Open it in the Files app, and choose saved_posts.json and saved_collections.json from inside it."
            case .damaged: return "It may not have downloaded completely. Download it again, or open the zip in the Files app and choose saved_posts.json from inside it."
            }
        }
    }

    public internal(set) var saves: [Save] = []
    /// In the order the file has them.
    public internal(set) var collections: [String] = []
    /// There was more than we take at once.
    public internal(set) var isCut = false
    /// Files that couldn't be read, and entries that couldn't be read whole.
    public var unreadFiles = 0, unreadEntries = 0
    /// More files were chosen than are read at once.
    public internal(set) var hasMoreFiles = false


    /// This and another reading as one, as if their files had been chosen together.
    public func joined(_ other: InstagramExport) -> InstagramExport {
        var reader = Reader(self)
        for name in other.collections { _ = reader.add(collection: name) }
        for var save in other.saves {
            save.collections = save.collections.compactMap { reader.add(collection: $0) }
            reader.add(save)
        }
        reader.export.isCut = reader.export.isCut || other.isCut
        reader.export.hasMoreFiles = hasMoreFiles || other.hasMoreFiles
        reader.export.unreadFiles += other.unreadFiles
        reader.export.unreadEntries += other.unreadEntries
        return reader.export
    }

    public init(saves: [Save] = [], collections: [String] = []) {
        (self.saves, self.collections) = (saves, collections)
    }

    public static let mostSaves = 20_000
    /// As many as Instagram lets a post have.
    static let mostHashtags = 30
    static let mostCollections = 500
    static let largestFile = 60_000_000
    public static let mostFiles = 20

    /// Values in one entry of a list. A post with thirty hashtags has about two hundred.
    static let mostValues = 500_000
    /// In bytes. A larger entry that can't be read, also with its broken codes put right, isn't gone through level by level
    /// for what's left of it: that takes many times its size in memory, or a minute.
    static let largestRescued = 1_000_000
    /// Values and names that can't be read, while going through such entries for what's left. Each try costs memory and time,
    /// so after this many nothing more of the entry, or of the file, is gone through, and the entry counts as unread.
    static let mostFailedInEntry = 2_000, mostFailedInFile = 20_000
    /// And so many bytes of one file are tried: large entries nested deep take a second each and hardly any tries.
    static let mostTriedBytesInFile = 50_000_000
    static let longestList = 100_000

    // MARK: Files

    /// Some of what was chosen: the files about saves, how many of them couldn't be opened, and whether there were too many.
    private struct Opened {
        var parts: [(name: String, data: Data)] = []
        var unread = 0
        var hasMore = false
    }

    /// Reads the zip, or files from inside it, together. Throws a `Problem`.
    public static func read(_ files: [URL]) throws -> InstagramExport {
        var found: [(name: String, data: Data)] = [], problem: Problem?, left = largestFile
        var unread = 0, hasMore = files.count > mostFiles
        for file in files.prefix(mostFiles) {
            do {
                let opened = try contents(of: file, limit: left)
                left -= opened.parts.reduce(0) { $0 + $1.data.count }
                found += opened.parts
                unread += opened.unread
                hasMore = hasMore || opened.hasMore
            } catch Problem.tooLarge {
                // Part of what was chosen isn't what was meant.
                throw Problem.tooLarge
            } catch {
                problem = problem ?? (error as? Problem ?? .damaged)
                // One with no saves in it was read all right.
                if error as? Problem != .noSaves { unread += 1 }
            }
        }
        do {
            var export = try read(found)
            export.unreadFiles += unread
            export.hasMoreFiles = hasMore
            return export
        } catch {
            // What's wrong with one file says more than that the others have nothing in them.
            throw problem ?? error
        }
    }

    private static func contents(of file: URL, limit: Int) throws -> Opened {
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw Problem.damaged }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 4)) ?? Data()
        if start.starts(with: [0x50, 0x4B]) {
            do { return try contents(of: try ZipReader(handle), limit: limit) } catch ZipReader.Failure.tooLarge { throw Problem.tooLarge } catch ZipReader.Failure.unsupported { throw Problem.locked }
        }
        guard let size = try? handle.seekToEnd() else { throw Problem.damaged }
        guard size <= limit else { throw Problem.tooLarge }
        try handle.seek(toOffset: 0)
        return Opened(parts: [(file.lastPathComponent, try handle.readToEnd() ?? Data())])
    }

    /// Only the files about saves. An export can have everything someone ever did in it, and that's none of our business.
    private static func contents(of zip: ZipReader, limit: Int) throws -> Opened {
        let about = zip.entries.filter { $0.size > 0 && $0.name.lowercased().contains("saved") }
        let wanted = about.filter { $0.name.lowercased().hasSuffix(".json") }
        if wanted.isEmpty {
            throw about.contains { $0.name.lowercased().hasSuffix(".html") } ? Problem.webPage : Problem.noSaves
        }
        var opened = Opened(hasMore: wanted.count > mostFiles), left = limit, failure: Error?
        for entry in wanted.prefix(mostFiles) {
            do {
                let data = try zip.contents(of: entry, limit: left)
                left -= data.count
                opened.parts.append((entry.name, data))
            } catch ZipReader.Failure.tooLarge {
                throw ZipReader.Failure.tooLarge
            } catch {
                failure = failure ?? error
                opened.unread += 1
            }
        }
        if opened.parts.isEmpty, let failure { throw failure }
        return opened
    }

    static func read(_ files: [(name: String, data: Data)]) throws -> InstagramExport {
        var reader = Reader(), problem: Problem?, unread = 0
        func fail(_ why: Problem) {
            problem = problem ?? why
            unread += 1
        }
        for file in files {
            switch file.data.first(where: { !($0 <= 0x20 || [0xEF, 0xBB, 0xBF].contains($0)) }) {
            case UInt8(ascii: "<"): fail(.webPage)
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                // Another encoding would look different to `JSONParts`.
                guard !file.data.contains(0) else {
                    fail(.damaged)
                    continue
                }
                let known = reader
                reader.left = Allowance()
                do {
                    try reader.read(JSONParts(file.data), isAboutCollections: file.name.lowercased().contains("collection"))
                } catch {
                    reader = known
                    fail(error as? Problem ?? .damaged)
                }
            default: fail(.unknown)
            }
        }
        guard !reader.export.saves.isEmpty else { throw problem ?? (reader.export.unreadEntries > 0 ? .damaged : .noSaves) }
        reader.export.unreadFiles = unread
        return reader.export
    }

    /// "\\ud800" alone is half a character, and the system refuses the whole file for it. Each such half becomes "\\ufffd".
    fileprivate static func withoutBrokenCodes(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        /// The code written at `place`, if that is where one starts.
        func code(at place: Int) -> Int? {
            guard place + 6 <= bytes.count, bytes[place] == UInt8(ascii: "\\"), bytes[place + 1] == UInt8(ascii: "u") else { return nil }
            return Int(String(decoding: bytes[place + 2..<place + 6], as: UTF8.self), radix: 16)
        }
        var place = 0
        while place < bytes.count {
            guard bytes[place] == UInt8(ascii: "\\") else {
                place += 1
                continue
            }
            guard let first = code(at: place) else {
                // Another escape, whose second character starts nothing.
                place += 2
                continue
            }
            if 0xD800..<0xDC00 ~= first, let second = code(at: place + 6), 0xDC00..<0xE000 ~= second {
                place += 12
                continue
            }
            if 0xD800..<0xE000 ~= first { bytes.replaceSubrange(place + 2..<place + 6, with: Array("fffd".utf8)) }
            place += 6
        }
        return Data(bytes)
    }

    // MARK: Choosing

    /// The ones in at least one of these collections, filed only in these. `loose` adds those that are in none at all.
    public func choosing(_ names: Set<String>, loose: Bool) -> [Save] {
        saves.compactMap { save in
            if save.collections.isEmpty { return loose ? save : nil }
            var save = save
            save.collections.removeAll { !names.contains($0) }
            return save.collections.isEmpty ? nil : save
        }
    }

    public var looseCount: Int { saves.count { $0.collections.isEmpty } }

    /// How many are in each collection.
    public var counts: [String: Int] {
        saves.reduce(into: [:]) { counts, save in for name in save.collections { counts[name, default: 0] += 1 } }
    }
}

// MARK: - By shape

private struct Reader {
    var export: InstagramExport
    /// For the file being read.
    var left = Allowance()
    private var places: [String: Int]
    private var names: [String: String]

    init(_ export: InstagramExport = InstagramExport()) {
        self.export = export
        places = Dictionary(export.saves.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        names = Dictionary(export.collections.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static let deepest = 12
    /// Instagram began in October 2010.
    private static let first = 1_285_000_000.0
    private static let handle = Pattern(#"^@?[a-z0-9._]{1,30}$"#)

    /// What an entry says, wherever in it that is.
    private struct Entry {
        var posts: [URL] = []
        var hasLink = false
        var date: Date?
        var title: String?
        /// Words that aren't a link or a label, with how deep they are.
        var words: [(text: String, depth: Int, isBesideLink: Bool)] = []
        /// From a link to someone's page.
        var account: String?
        /// What the file calls the account that posted it.
        var username: String?
        var caption: String?
        var hashtags: [String] = []
        var postDepth = 0
    }

    /// One entry at a time: all of a large file at once would take many times the memory.
    mutating func read(_ json: JSONParts, isAboutCollections: Bool, collection: String? = nil, depth: Int = 0) throws {
        guard depth < Self.deepest else { return }
        let (parts, isCut) = try json.parts(most: InstagramExport.longestList)
        if isCut { export.isCut = true }
        if json.isObject {
            // More than one thing in it: nothing says which comes first, so always the same one does.
            for part in parts.sorted(by: { $0.key < $1.key }) {
                try read(part.value, isAboutCollections: isAboutCollections, collection: collection, depth: depth + 1)
            }
            return
        }
        let entries = try parts.map { part -> (json: JSONParts, entry: Entry, isWhole: Bool) in
            var entry = Entry(), isWhole = true
            try releasing {
                let object = try part.value.object(left: &left)
                isWhole = object.isWhole
                if let json = object.json { Self.look(at: json, key: "", into: &entry, depth: 0) }
            }
            return (part.value, entry, isWhole)
        }
        // "Collection" with a name starts one, and what follows is in it. A post that's gone also has a name and no link, but
        // not that title.
        let starts = entries.map(\.entry).filter { !$0.hasLink && $0.words.contains { !$0.isBesideLink } }
        let haveTitle = starts.contains { $0.title != nil }
        var current = collection
        for (json, entry, isWhole) in entries {
            let name = entry.words.filter { !$0.isBesideLink }.min { $0.depth < $1.depth }
            let holdsPosts = entry.posts.count > 1 || (isAboutCollections && !entry.posts.isEmpty && name.map { $0.depth + 1 < entry.postDepth } == true)
            // What's in one with posts inside is counted as they're read.
            if !isWhole, !holdsPosts { export.unreadEntries += 1 }
            if entry.posts.isEmpty {
                // Inside a collection, other words only describe it.
                if collection == nil, !entry.hasLink, let name, entry.title != nil || !haveTitle { current = add(collection: name.text) }
            } else if holdsPosts {
                // A collection with its posts inside.
                let name = name.flatMap { $0.depth < entry.postDepth ? $0.text : nil } ?? entry.title
                let inside = collection ?? name.flatMap { add(collection: $0) } ?? current
                try read(json, isAboutCollections: false, collection: inside, depth: depth + 1)
            } else {
                add(entry, to: current)
            }
        }
    }

    private static func look(at json: Any, key: String, into entry: inout Entry, depth: Int) {
        guard depth < deepest else { return }
        if let parts = json as? [String: Any] {
            let links = parts.values.contains { ($0 as? String).map(isLink) == true } || parts["href"] != nil
            for (key, part) in parts.sorted(by: { $0.key < $1.key }) {
                if let text = part as? String {
                    note(text, key: key, isBesideLink: links, in: &entry, depth: depth)
                } else if let number = part as? NSNumber {
                    if entry.date == nil { entry.date = date(number.doubleValue) }
                } else {
                    look(at: part, key: key, into: &entry, depth: depth + 1)
                }
            }
        } else if let list = json as? [Any] {
            if record(list, into: &entry, depth: depth) { return }
            for part in list { look(at: part, key: key, into: &entry, depth: depth + 1) }
        }
    }

    /// A post written as a list of labelled things: its link, caption and title, then groups for its hashtags and its owner.
    /// False if this isn't one.
    private static func record(_ list: [Any], into entry: inout Entry, depth: Int) -> Bool {
        let parts = list.compactMap { $0 as? [String: Any] }
        let fields = parts.filter { $0["label"] is String && $0["dict"] == nil }
        func isPost(_ text: Any?) -> Bool { (text as? String).flatMap(URL.init(string:)).map { PostIdentity.postURL($0) != nil && SourcePlatform.detect(from: $0) == .instagram } == true }
        let link = fields.first { isPost($0["href"]) } ?? fields.first { $0["label"] as? String == "URL" && isPost($0["value"]) }
        // One that's gone still has its words. They're not the name of a collection.
        guard link != nil || fields.contains(where: { $0["label"] as? String == "URL" || $0["href"] != nil }) else { return false }
        guard let link, let address = (isPost(link["href"]) ? link["href"] : link["value"]) as? String else { return true }
        note(address, key: "href", isBesideLink: true, in: &entry, depth: depth + 1)

        // By its label, or else the longest of what's neither a link nor the title.
        let words: String?
        if let caption = fields.first(where: { $0["label"] as? String == "Caption" }) {
            words = caption["value"] as? String
        } else {
            words = fields.filter { $0["href"] == nil && !["URL", "Title"].contains($0["label"] as? String) }
                .compactMap { $0["value"] as? String }
                .filter { !isLink($0) || $0.contains(where: \.isWhitespace) }
                .max { $0.utf8.count < $1.utf8.count }
        }
        entry.caption = words.flatMap(InstagramExport.words)

        for group in parts {
            let inside = (group["dict"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["dict"] as? [Any] }
            for inner in inside {
                let fields = inner.compactMap { $0 as? [String: Any] }
                let username = fields.first { $0["label"] as? String == "Username" }
                if username == nil, fields.count == 1 {
                    if entry.hashtags.count < InstagramExport.mostHashtags, let tag = hashtag(fields[0]["value"]) { entry.hashtags.append(tag) }
                } else {
                    owner(fields, username: username, into: &entry)
                }
            }
        }
        return true
    }

    /// Its own website is nothing to us: it's neither the post nor, when there's a username, the account.
    private static func owner(_ fields: [[String: Any]], username: [String: Any]?, into entry: inout Entry) {
        // The username comes last, whatever it's called.
        if let name = (username ?? fields.last)?["value"] as? String, handle.matches(name) {
            entry.username = name
        } else if username == nil {
            for text in fields.compactMap({ $0["value"] as? String }) where isLink(text) {
                guard let url = URL(string: text), SourcePlatform.detect(from: url) == .instagram else { continue }
                let path = url.path.split(separator: "/")
                if path.count == 1, handle.matches(String(path[0])) { entry.account = entry.account ?? String(path[0]) }
            }
        }
    }

    private static func hashtag(_ value: Any?) -> String? {
        guard let text = (value as? String).flatMap(InstagramExport.name) else { return nil }
        let tag = String(text.drop { $0 == "#" })
        return tag.isEmpty || tag.contains(" ") ? nil : tag
    }

    private static func isLink(_ text: String) -> Bool { text.hasPrefix("https://") || text.hasPrefix("http://") }

    private static func note(_ text: String, key: String, isBesideLink: Bool, in entry: inout Entry, depth: Int) {
        if isLink(text) {
            entry.hasLink = true
            guard text.utf8.count <= FieldLimit.address, let url = URL(string: text), SourcePlatform.detect(from: url) == .instagram else { return }
            if let post = PostIdentity.postURL(url) {
                // One, or more than one: which others there are is found out later.
                if entry.posts.count < 2, !entry.posts.contains(post) { entry.posts.append(post) }
                if entry.postDepth == 0 { entry.postDepth = depth }
                entry.account = entry.account ?? SaveName.author(in: url, on: .instagram).map { String($0.dropFirst()) }
            } else {
                let path = url.path.split(separator: "/")
                if path.count == 1, handle.matches(String(path[0])) { entry.account = String(path[0]) }
            }
        } else if let words = InstagramExport.name(text) {
            if key == "title" { if depth == 0 { entry.title = words } } else if key != "label", key != "fbid" { entry.words.append((words, depth, isBesideLink)) }
        }
    }

    /// In seconds, though Instagram also writes thousandths and millionths. Nil if it's no time anyone could have saved something.
    private static func date(_ number: Double) -> Date? {
        let seconds = number > 1e14 ? number / 1e6 : number > 1e11 ? number / 1e3 : number
        guard seconds >= first, seconds <= Date().timeIntervalSince1970 + 86_400 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// Two that differ only in large and small letters are one, as they are in the library.
    mutating func add(collection name: String) -> String? {
        if let known = names[name.lowercased()] { return known }
        guard export.collections.count < InstagramExport.mostCollections else {
            export.isCut = true
            return nil
        }
        names[name.lowercased()] = name
        export.collections.append(name)
        return name
    }

    private mutating func add(_ entry: Entry, to collection: String?) {
        guard let url = entry.posts.first else { return }
        // A post's title is the account that posted it. In a collection that's the words of its link.
        let beside = entry.words.first { $0.isBesideLink && Self.handle.matches($0.text) }?.text
        let author = (entry.username ?? entry.account ?? entry.title.flatMap { collection == nil || Self.handle.matches($0) ? $0 : nil } ?? beside)
            .map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }.flatMap { $0.isEmpty ? nil : $0 }
        add(InstagramExport.Save(url: url, savedAt: entry.date, author: author, collections: collection.map { [$0] } ?? [],
                                 caption: entry.caption, hashtags: entry.hashtags))
    }

    /// One that's there already gets what this one knows and it doesn't.
    mutating func add(_ save: InstagramExport.Save) {
        guard let place = places[save.key] else {
            guard export.saves.count < InstagramExport.mostSaves else {
                export.isCut = true
                return
            }
            places[save.key] = export.saves.count
            export.saves.append(save)
            return
        }
        var known = export.saves[place]
        // It's in the list of all saves and in its collections. It was saved before it was put in one.
        known.savedAt = [known.savedAt, save.savedAt].compactMap { $0 }.min()
        known.author = known.author ?? save.author
        known.caption = known.caption ?? save.caption
        if known.hashtags.isEmpty { known.hashtags = save.hashtags }
        known.collections += save.collections.filter { !known.collections.contains($0) }
        export.saves[place] = known
    }
}

extension InstagramExport {
    /// A name from the file on one line, without anything invisible that could turn the words around it. Nil if there's nothing.
    static func name(_ text: String) -> String? {
        let limited = text.utf8.count > 2_000 ? String(text.prefix(500)) : text
        let scalars = repaired(limited).unicodeScalars.filter { scalar in
            // The joiner holds emoji together.
            scalar == "\u{200D}" || scalar.properties.isWhitespace || ![.control, .format, .privateUse, .unassigned].contains(scalar.properties.generalCategory)
        }
        let words = String(String.UnicodeScalarView(scalars)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : TextTools.truncated(TextTools.tidied(words, maximumBytes: FieldLimit.name), limit: 100)
    }

    /// A caption from the file: its lines as written, without anything invisible that could turn the words around, and no
    /// longer than what someone could share with us. Nil if there's nothing.
    static func words(_ text: String) -> String? {
        let scalars = repaired(start(of: text)).unicodeScalars.filter { scalar in
            scalar == "\u{200D}" || scalar.properties.isWhitespace || ![.control, .format, .privateUse, .unassigned].contains(scalar.properties.generalCategory)
        }
        let limited = TextTools.tidied(String(String.UnicodeScalarView(scalars)), maximumBytes: FieldLimit.caption)
        let words = TextTools.trimmed(String(limited.prefix(ShareInput.maximumText)))
        return words.isEmpty ? nil : words
    }

    /// Far more than is kept of a caption, and no more: each step of cleaning it up makes a copy of all it's given.
    private static func start(of text: String) -> String {
        let most = FieldLimit.caption * 4
        guard text.utf8.count > most * 2 else { return text }
        var scalars = text.unicodeScalars.prefix(most)
        // Not in the middle of a letter written as several, or none of it would be repaired.
        while let last = scalars.last, 0x80...0xBF ~= last.value { scalars.removeLast() }
        if let last = scalars.last, 0xC0...0xFF ~= last.value { scalars.removeLast() }
        return String(scalars)
    }

    /// Instagram writes each byte of "é" as a letter of its own: "Ã©". Text that isn't like that stays as it is.
    static func repaired(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard scalars.contains(where: { $0.value >= 0x80 }), scalars.allSatisfy({ $0.value <= 0xFF }) else { return text }
        // Not as a C string: that would stop at the first NUL.
        return String(bytes: scalars.map { UInt8($0.value) }, encoding: .utf8) ?? text
    }
}

// MARK: - In parts

/// What may still be spent on going through broken entries.
private struct Allowance {
    var tries = InstagramExport.mostFailedInFile, bytes = InstagramExport.mostTriedBytesInFile
    var isSpent: Bool { tries <= 0 || bytes <= 0 }
}

/// Frees what reading one part left behind before the next. There's nothing to free that way on Linux.
private func releasing<T>(_ work: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
    try autoreleasepool(invoking: work)
    #else
    try work()
    #endif
}

/// A part of a JSON file, as written. Finds where the parts inside it begin and end without reading them.
private struct JSONParts {
    private let data: Data
    private let range: Range<Int>
    /// In one entry, no list is read further than this. It's only to see what the entry is: the posts in a collection are
    /// read one by one afterwards.
    private static let longestInside = 1_000
    /// What `JSONSerialization` takes. Deeper is refused also where it's left out, or every level would be remembered.
    private static let deepestInside = 512

    init(_ data: Data) { (self.data, range) = (data, 0..<data.count) }
    private init(_ data: Data, _ range: Range<Int>) { (self.data, self.range) = (data, range) }

    /// Where it starts, after any space, and what with.
    private func opening(_ bytes: UnsafeRawBufferPointer) -> (place: Int, byte: UInt8)? {
        var place = range.lowerBound
        while place < range.upperBound, bytes[place] <= 0x20 || [0xEF, 0xBB, 0xBF].contains(bytes[place]) { place += 1 }
        return place < range.upperBound ? (place, bytes[place]) : nil
    }

    var isObject: Bool { data.withUnsafeBytes { opening($0)?.byte == 0x7B } }

    /// What's directly in it, in order. Nothing if it's neither a list nor an object.
    func parts(most: Int) throws -> (parts: [(key: String, value: JSONParts)], isCut: Bool) {
        try data.withUnsafeBytes { bytes in
            guard let (start, first) = opening(bytes), first == 0x7B || first == 0x5B else { return ([], false) }
            let isObject = first == 0x7B
            var found: [(key: String, value: JSONParts)] = [], depth = 0, isCut = false
            var from = start + 1, colon: Int?, end: Int?
            func add(until place: Int) {
                let key = colon.map { String(decoding: bytes[from..<$0], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let value = (colon.map { $0 + 1 } ?? from)..<place
                guard value.contains(where: { bytes[$0] > 0x20 }) else { return }
                if found.count < most { found.append((key, JSONParts(data, value))) } else { isCut = true }
            }
            var place = start
            while place < range.upperBound {
                let byte = bytes[place]
                defer { place += 1 }
                switch byte {
                case 0x22: place = Self.textEnd(bytes, from: place, to: range.upperBound)
                case 0x7B, 0x5B: depth += 1
                case 0x7D, 0x5D:
                    depth -= 1
                    if depth == 0 { add(until: place); end = place }
                case 0x3A where depth == 1 && isObject && colon == nil: colon = place
                case 0x2C where depth == 1:
                    add(until: place)
                    (from, colon) = (place + 1, nil)
                default: break
                }
                if end != nil { break }
            }
            guard let end, bytes[(end + 1)..<range.upperBound].allSatisfy({ $0 <= 0x20 }) else { throw InstagramExport.Problem.damaged }
            return (found, isCut)
        }
    }

    /// The quote that ends the text beginning at `start`, or `end` if there's none.
    private static func textEnd(_ bytes: UnsafeRawBufferPointer, from start: Int, to end: Int) -> Int {
        guard let base = bytes.baseAddress else { return end }
        var place = start + 1
        while place < end, let found = memchr(base + place, 0x22, end - place) {
            let quote = base.distance(to: UnsafeRawPointer(found))
            var slashes = 0
            while quote - 1 - slashes > start, bytes[quote - 1 - slashes] == 0x5C { slashes += 1 }
            if slashes.isMultiple(of: 2) { return quote }
            place = quote + 1
        }
        return end
    }

    /// All of it, with long lists cut short. Not whole when something in it can't be read: a bad byte becomes "\u{FFFD}",
    /// and anything else is left out, as little of it as can be. Nil if that's everything.
    func object(left: inout Allowance) throws -> (json: Any?, isWhole: Bool) {
        let text = try brief()
        if let json = Self.json(text) { return (json, true) }
        guard range.count <= InstagramExport.largestRescued else { return (nil, false) }
        var entry = left
        entry.tries = min(InstagramExport.mostFailedInEntry, left.tries)
        let most = entry.tries
        let json = salvaged(depth: 0, left: &entry)
        (left.tries, left.bytes) = (left.tries - (most - entry.tries), entry.bytes)
        return (json, false)
    }

    private static func json(_ text: Data) -> Any? {
        // Refuses anything nested hundreds deep, so going through it can't go too far down.
        (try? JSONSerialization.jsonObject(with: text, options: .fragmentsAllowed))
            ?? (try? JSONSerialization.jsonObject(with: InstagramExport.withoutBrokenCodes(text), options: .fragmentsAllowed))
    }

    /// What can be read of it, part by part, until `left` is spent.
    private func salvaged(depth: Int, left: inout Allowance) -> Any? {
        guard !left.isSpent else { return nil }
        left.bytes -= range.count
        let whole: Any? = releasing {
            (try? brief()).flatMap { text in Self.json(text) ?? Self.json(Data(String(decoding: text, as: UTF8.self).utf8)) }
        }
        if let whole { return whole }
        left.tries -= 1
        // No further than an entry is looked at.
        guard depth < 12, let parts = try? parts(most: Self.longestInside).parts, !parts.isEmpty else { return nil }
        guard isObject else { return parts.compactMap { $0.value.salvaged(depth: depth + 1, left: &left) } }
        return Dictionary(parts.compactMap { part -> (String, Any)? in
            guard !left.isSpent else { return nil }
            left.bytes -= part.key.utf8.count
            guard let key = releasing({ Self.json(Data(part.key.utf8)) }) as? String else {
                left.tries -= 1
                return nil
            }
            return part.value.salvaged(depth: depth + 1, left: &left).map { (key, $0) }
        }, uniquingKeysWith: { _, last in last })
    }

    private func brief() throws -> Data {
        // Too small to have too many values in it.
        if range.count <= InstagramExport.mostValues * 2 { return data.subdata(in: data.startIndex + range.lowerBound..<data.startIndex + range.upperBound) }
        return try data.withUnsafeBytes { bytes in
            var result = Data(), kept = range.lowerBound, values = 0
            /// For each level, whether it's a list and how many commas it has had.
            var levels: [(isList: Bool, count: Int)] = []
            /// How deep the list is that's being left out.
            var skipping: Int?
            var place = range.lowerBound
            while place < range.upperBound {
                let byte = bytes[place]
                defer { place += 1 }
                switch byte {
                case 0x22: place = Self.textEnd(bytes, from: place, to: range.upperBound)
                case 0x7B, 0x5B:
                    levels.append((byte == 0x5B, 0))
                    if levels.count > Self.deepestInside { throw InstagramExport.Problem.damaged }
                    if skipping == nil { values += 1 }
                case 0x7D, 0x5D:
                    if skipping == levels.count { (skipping, kept) = (nil, place) }
                    _ = levels.popLast()
                case 0x2C where skipping == nil && !levels.isEmpty:
                    values += 1
                    levels[levels.count - 1].count += 1
                    if levels[levels.count - 1].isList, levels[levels.count - 1].count >= Self.longestInside {
                        result.append(contentsOf: bytes[kept..<place])
                        skipping = levels.count
                    }
                default: break
                }
                if values > InstagramExport.mostValues { throw InstagramExport.Problem.tooLarge }
            }
            if skipping == nil { result.append(contentsOf: bytes[kept..<range.upperBound]) }
            return result
        }
    }
}
