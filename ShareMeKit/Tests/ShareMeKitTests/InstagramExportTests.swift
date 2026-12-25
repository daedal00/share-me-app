import XCTest
@testable import ShareMeKit

/// Everyone and everything in these files is invented.
final class InstagramExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    // MARK: Helpers

    private func post(_ id: String, by name: String = "mina.makes", at time: Int = 1_700_000_000, kind: String = "reel", label: String = "Saved on") -> String {
        #"{"title":"\#(name)","string_map_data":{"\#(label)":{"href":"https://www.instagram.com/\#(kind)/\#(id)/","timestamp":\#(time)}}}"#
    }

    private func start(_ name: String, title: String = "Collection", label: String = "Name") -> String {
        #"{"title":"\#(title)","string_map_data":{"\#(label)":{"value":"\#(name)"},"Creation Time":{"timestamp":1600000000}}}"#
    }

    private func filed(_ id: String, by name: String = "mina.makes", at time: Int = 1_700_000_500, label: String = "Name", added: String = "Added Time") -> String {
        #"{"string_map_data":{"\#(label)":{"href":"https://www.instagram.com/p/\#(id)/","value":"\#(name)"},"\#(added)":{"timestamp":\#(time)}}}"#
    }

    private func posts(_ entries: String...) -> String { #"{"saved_saved_media":[\#(entries.joined(separator: ","))]}"# }
    private func collections(_ entries: String...) -> String { #"{"saved_saved_collections":[\#(entries.joined(separator: ","))]}"# }

    private func read(_ json: String, _ name: String = "saved_posts.json") throws -> InstagramExport { try InstagramExport.read([(name, Data(json.utf8))]) }

    private func problem(_ body: () throws -> InstagramExport) -> InstagramExport.Problem? {
        do { _ = try body() } catch { return error as? InstagramExport.Problem }
        return nil
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    /// A zip whose files aren't packed, which every system can read.
    private func zip(_ files: [(name: String, text: String)], claiming size: Int? = nil, method: Int = 0, flags: Int = 0) -> Data {
        func number(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        var body: [UInt8] = [], directory: [UInt8] = []
        for (name, text) in files {
            let contents = Array(text.utf8), start = body.count
            let common = number(20, 2) + number(flags, 2) + number(method, 2) + number(0, 4) + number(0, 4)
                + number(contents.count, 4) + number(size ?? contents.count, 4) + number(name.utf8.count, 2) + number(0, 2)
            body += number(0x0403_4b50, 4) + common + Array(name.utf8) + contents
            directory += number(0x0201_4b50, 4) + number(20, 2) + common + number(0, 2) + number(0, 2) + number(0, 2) + number(0, 4) + number(start, 4) + Array(name.utf8)
        }
        let end = number(0x0605_4b50, 4) + number(0, 4) + number(files.count, 2) + number(files.count, 2) + number(directory.count, 4) + number(body.count, 4) + number(0, 2)
        return Data(body + directory + end)
    }

    // MARK: What's in it

    func testSavesKeepTheirDateAndAccount() throws {
        let export = try read(posts(post("C1a"), post("C2b", by: "jo_travels", at: 1_650_000_000, kind: "p")))
        XCTAssertEqual(export.saves.map(\.url.absoluteString), ["https://www.instagram.com/reel/C1a/", "https://www.instagram.com/p/C2b/"])
        XCTAssertEqual(export.saves.map(\.title), ["Reel by @mina.makes", "Post by @jo_travels"])
        XCTAssertEqual(export.saves.map { $0.savedAt?.timeIntervalSince1970 }, [1_700_000_000, 1_650_000_000])
        XCTAssertEqual(export.collections, [])
        XCTAssertEqual(export.looseCount, 2)
    }

    func testCollectionsJoinTheSamePosts() throws {
        let export = try InstagramExport.read([
            ("saved_collections.json", Data(collections(start("Nails"), filed("C1a"), filed("C2b"), start("Road trip"), filed("C2b"), filed("C3c", by: "jo_travels")).utf8)),
            ("saved_posts.json", Data(posts(post("C1a", kind: "p"), post("C2b", kind: "p"), post("C9z")).utf8)),
        ])
        XCTAssertEqual(export.collections, ["Nails", "Road trip"])
        XCTAssertEqual(export.saves.count, 4)
        XCTAssertEqual(export.counts, ["Nails": 2, "Road trip": 2])
        XCTAssertEqual(export.looseCount, 1)
        XCTAssertEqual(export.saves[0].savedAt?.timeIntervalSince1970, 1_700_000_000, "when it was saved, not filed")
        XCTAssertEqual(export.saves[2].title, "Post by @jo_travels")

        XCTAssertEqual(export.choosing(["Nails"], loose: false).map(\.collections), [["Nails"], ["Nails"]])
        XCTAssertEqual(export.choosing([], loose: true).map(\.url.lastPathComponent), ["C9z"])
    }

    func testAPostThatIsGoneStartsNoCollection() throws {
        let gone = #"{"string_map_data":{"Name":{"value":"someone"},"Added Time":{"timestamp":1700000000}}}"#
        let export = try read(collections(start("Nails"), gone, filed("C1a")), "saved_collections.json")
        XCTAssertEqual(export.collections, ["Nails"])
        XCTAssertEqual(export.saves.map(\.collections), [["Nails"]])
        XCTAssertEqual(try read(posts(#"{"title":"mina","string_map_data":{"Saved on":{"href":"","timestamp":1700000000}}}"#, post("C1a"))).collections, [])
    }

    func testAnyLanguage() throws {
        let export = try read(collections(start("U\u{C3}\u{B1}as", title: "Colecci\u{C3}\u{B3}n", label: "Nombre"),
                                          filed("C1a", label: "Nombre", added: "Fecha")), "saved_collections.json")
        XCTAssertEqual(export.collections, ["Uñas"])
        XCTAssertEqual(try read(posts(post("C1a", label: "Gespeichert am"))).saves.count, 1)
    }

    /// Other names for everything, and labels as values.
    func testOtherShapes() throws {
        let owner = #"{"title":"Owner","dict":[{"dict":[{"label":"URL","value":"https://www.instagram.com/mina.makes/"},{"label":"Name","value":"Mina Makes"}]}]}"#
        let one = #"{"timestamp":1700000000,"label_values":[{"label":"URL","value":"https://www.instagram.com/reel/C1a/","href":"https://www.instagram.com/reel/C1a/"},\#(owner)],"fbid":"123"}"#
        XCTAssertEqual(try read("[\(one)]").saves.map(\.title), ["Reel by @mina.makes"])

        let two = one.replacingOccurrences(of: "C1a", with: "C2b")
        let nested = #"[{"label_values":[{"label":"Name","value":"Nails"},{"label":"Type","value":"Private"},{"title":"Media","dict":[\#(one),\#(two)]}]}]"#
        let export = try read(nested, "saved_collections.json")
        XCTAssertEqual(export.collections, ["Nails"])
        XCTAssertEqual(export.saves.map(\.collections), [["Nails"], ["Nails"]])
        // One alone in its collection.
        XCTAssertEqual(try read(nested.replacingOccurrences(of: ",\(two)", with: ""), "saved_collections.json").saves.map(\.collections), [["Nails"]])
    }

    func testOnlyInstagramPosts() throws {
        func link(_ address: String) -> String { #"{"title":"x","string_map_data":{"Saved on":{"href":"\#(address)","timestamp":1700000000}}}"# }
        let bad = ["https://instagram.com.example.com/reel/C2b/", "https://example.com/reel/C2b/", "javascript:alert(1)", "file:///reel/C2b/", "https://www.instagram.com/stories/mina/1/",
                   "https://www.instagram.com/mina.makes/", "https://www.instagram.com/share/reel/C2b/", "https://example.com/?u=https://www.instagram.com/reel/C2b/"]
        let export = try read(#"{"saved_saved_media":[\#((bad.map(link) + [post("C1a")]).joined(separator: ","))]}"#)
        XCTAssertEqual(export.saves.map(\.url.absoluteString), ["https://www.instagram.com/reel/C1a/"])
        XCTAssertEqual(export.collections, [])
        // Without what says who shared it.
        XCTAssertEqual(try read(posts(link("https://www.instagram.com/mina.makes/reel/C7g/?igsh=abc"))).saves.first?.url.absoluteString, "https://www.instagram.com/reel/C7g/")
    }

    func testDates() throws {
        func date(_ time: Int) throws -> Double? { try read(posts(post("C1a", at: time))).saves.first?.savedAt?.timeIntervalSince1970 }
        XCTAssertEqual(try date(1_700_000_000_000), 1_700_000_000)
        XCTAssertEqual(try date(1_700_000_000_000_000), 1_700_000_000)
        for wrong in [0, -5, 12, 99_999_999_999] { XCTAssertNil(try date(wrong), "\(wrong)") }
    }

    func testNames() {
        XCTAssertEqual(InstagramExport.name("Caf\u{C3}\u{A9} \u{F0}\u{9F}\u{92}\u{85}"), "Café 💅")
        XCTAssertEqual(InstagramExport.name("Café"), "Café")
        XCTAssertEqual(InstagramExport.name("네일"), "네일")
        XCTAssertEqual(InstagramExport.name(" Road\n\u{202E}trip\u{0} "), "Road trip")
        XCTAssertNil(InstagramExport.name("\u{200B}\n"))
        XCTAssertLessThanOrEqual(InstagramExport.name(String(repeating: "a", count: 100_000))?.count ?? .max, 101)
    }

    func testCollectionsThatDifferInCaseAreOne() throws {
        XCTAssertEqual(try read(collections(start("Nails"), filed("C1a"), start("NAILS"), filed("C2b")), "saved_collections.json").counts, ["Nails": 2])
    }

    func testThousands() throws {
        let many = (0..<InstagramExport.mostSaves + 5).map { post("C\($0)x", at: 1_600_000_000 + $0) }.joined(separator: ",")
        let export = try read(#"{"saved_saved_media":[\#(many)]}"#)
        XCTAssertEqual(export.saves.count, InstagramExport.mostSaves)
        XCTAssertTrue(export.isCut)
    }

    // MARK: The layout with captions

    /// A post as Instagram writes it now: a list of labelled things.
    private func record(_ id: String, caption: String = "", tags: [String] = [], user: String = "mina.nails", site: String = "https://www.tiktok.com/@mina",
                        labels: [String] = ["URL", "Caption", "Title", "Name", "Username", "Hashtags", "Owner"]) -> [[String: Any]] {
        let link = "https://www.instagram.com/reel/\(id)/"
        func field(_ label: String, _ value: String) -> [String: Any] { ["label": label, "value": value] }
        return [["label": labels[0], "value": link, "href": link], field(labels[1], caption), field(labels[2], ""),
                ["title": labels[5], "dict": tags.map { ["title": "", "dict": [field(labels[3], $0)]] }],
                ["title": labels[6], "dict": [["title": "", "dict": [field(labels[0], site), field(labels[3], "Mina Example"), field(labels[4], user)]]]],
                ["title": "More", "dict": [Any]()]]
    }

    private func savedPosts(_ records: [[String: Any]]...) throws -> String {
        try text(records.enumerated().map { ["timestamp": 1_700_000_000 + $0.offset, "media": [Any](), "label_values": $0.element] })
    }

    private func savedCollections(_ named: [(name: String, records: [[[String: Any]]])]) throws -> String {
        try text(named.map { collection in
            ["timestamp": 1_600_000_000, "media": [Any](), "label_values": [
                ["label": "Name", "value": collection.name], ["label": "Type", "value": "Default"], ["label": "Privacy", "value": "Private"],
                ["label": "Update time", "timestamp_value": 1_700_000_900],
                ["title": "Media", "dict": collection.records.map { ["title": "", "dict": $0] }],
            ] as [Any]]
        })
    }

    private func text(_ json: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self) }

    func testReadsAccountCaptionAndHashtags() throws {
        let caption = "Chrome tips 💅\n\nAsk for a milky base.\n#nails #chrome"
        let export = try read(savedPosts(record("C1a", caption: caption, tags: ["nails", "chrome"]), record("C2b")))
        XCTAssertEqual(export.saves.map(\.author), ["mina.nails", "mina.nails"])
        XCTAssertEqual(export.saves.map(\.caption), [caption, nil])
        XCTAssertEqual(export.saves.map(\.hashtags), [["nails", "chrome"], []])
        XCTAssertEqual(export.saves.map { $0.savedAt?.timeIntervalSince1970 }, [1_700_000_000, 1_700_000_001])
        XCTAssertEqual(export.collections, [])
    }

    func testCollectionsWithCaptions() throws {
        let export = try InstagramExport.read([
            ("saved_collections.json", Data(try savedCollections([("Nails", [record("C1a", caption: "one"), record("C3c", caption: "only here")]),
                                                                  ("Lisbon", [record("C2b", caption: "two", user: "jo_travels")])]).utf8)),
            ("saved_posts.json", Data(try savedPosts(record("C1a", caption: "one"), record("C2b", caption: "two", user: "jo_travels")).utf8)),
        ])
        XCTAssertEqual(export.collections, ["Nails", "Lisbon"])
        XCTAssertEqual(export.saves.map(\.collections), [["Nails"], ["Nails"], ["Lisbon"]])
        XCTAssertEqual(export.saves.map(\.caption), ["one", "only here", "two"])
        XCTAssertEqual(export.saves.map(\.author), ["mina.nails", "mina.nails", "jo_travels"])
        XCTAssertNil(export.saves[1].savedAt, "only the posts file says when")
    }

    func testCaptionsInAnyLanguage() throws {
        let labels = ["Enlace", "Texto", "Título", "Nombre", "Usuario", "Etiquetas", "Autor"]
        let save = try XCTUnwrap(read(savedPosts(record("C1a", caption: "Uñas de cromo", tags: ["uñas"], labels: labels))).saves.first)
        XCTAssertEqual([save.author, save.caption], ["mina.nails", "Uñas de cromo"])
        XCTAssertEqual(save.hashtags, ["uñas"])
    }

    /// Instagram may write each byte as a letter of its own.
    func testCaptionsWrittenAsBytes() throws {
        let bytes = String("Café ❤\u{FE0F}\nnext\u{0}line".utf8.map { Character(Unicode.Scalar($0)) })
        XCTAssertEqual(try read(savedPosts(record("C1a", caption: bytes))).saves.first?.caption, "Café ❤\u{FE0F}\nnextline")
        XCTAssertEqual(try read(savedPosts(record("C1a", caption: "Café ❤"))).saves.first?.caption, "Café ❤")
    }

    /// The owner's own website is neither the post nor the account.
    func testTheOwnersWebsiteIsNothing() throws {
        for site in ["", "https://linktr.ee/other", "https://www.instagram.com/someone.else/", "https://www.instagram.com/reel/Theirs/"] {
            let export = try read(savedPosts(record("C1a", site: site)))
            XCTAssertEqual(export.saves.map(\.url.lastPathComponent), ["C1a"], site)
            XCTAssertEqual(export.saves.first?.author, "mina.nails", site)
            XCTAssertEqual(export.collections, [], site)
            XCTAssertNil(try read(savedPosts(record("C1a", user: "", site: site))).saves.first?.author, site)
        }
    }

    func testHostileCaptionsAndNames() throws {
        for caption in ["https://www.instagram.com/reel/Other/", "see https://www.instagram.com/p/Other/ and https://example.com"] {
            let export = try read(savedPosts(record("C1a", caption: caption), record("C2b")))
            XCTAssertEqual(export.saves.map(\.url.lastPathComponent), ["C1a", "C2b"], caption)
            XCTAssertEqual(export.saves.first?.caption, caption)
            XCTAssertEqual(export.collections, [])
        }
        let huge = try XCTUnwrap(read(savedPosts(record("C1a", caption: String(repeating: "word ", count: 200_000)))).saves.first?.caption)
        XCTAssertLessThanOrEqual(huge.count, ShareInput.maximumText)
        XCTAssertLessThanOrEqual(huge.utf8.count, FieldLimit.caption)
        XCTAssertEqual(try read(savedPosts(record("C1a", caption: "a\u{0}\u{7}\u{202E}b"))).saves.first?.caption, "ab")
        for user in ["https://www.instagram.com/reel/Evil/", "evil.com/x", "Two Words", String(repeating: "a", count: 10_000)] {
            let export = try read(savedPosts(record("C1a", user: user)))
            XCTAssertEqual(export.saves.map(\.url.lastPathComponent), ["C1a"])
            XCTAssertNil(export.saves.first?.author, user)
        }
        let many = try XCTUnwrap(read(savedPosts(record("C1a", tags: (0..<5_000).map { "tag\($0)" }))).saves.first)
        XCTAssertEqual(many.hashtags.count, 30)
    }

    /// One that's gone has its words and no link. It's not the start of a collection.
    func testARecordWithoutItsLink() throws {
        var gone = record("C9z", caption: "gone now")
        gone[0] = ["label": "URL", "value": ""]
        let export = try read(savedPosts(gone, record("C1a")))
        XCTAssertEqual(export.saves.map(\.url.lastPathComponent), ["C1a"])
        XCTAssertEqual(export.collections, [])
    }

    func testTwentyThousandWithCaptions() throws {
        let many = try savedPosts(record("C0x", caption: "nails"))
        let one = String(many.dropFirst().dropLast())
        let all = (0..<InstagramExport.mostSaves).map { one.replacingOccurrences(of: "C0x", with: "C\($0)x") }.joined(separator: ",")
        let export = try read("[\(all)]")
        XCTAssertEqual(export.saves.count, InstagramExport.mostSaves)
        XCTAssertEqual(export.saves.last?.caption, "nails")
    }

    // MARK: What a save says

    func testACaptionSaysWhatItIs() throws {
        let recipe = "Lemon orzo\n\nIngredients\n1 cup orzo\n2 cups broth\n1 lemon\n\nMethod\n1. Toast the orzo.\n2. Add broth and simmer."
        let export = try read(savedPosts(record("C1a", caption: recipe), record("C2b", caption: "Chrome tips 💅 ask for a milky base #nails", tags: ["nails", "chrome"]),
                                         record("C3c"), record("C4d", tags: ["pottery"])))
        let parsed = export.saves.map(\.parsed)
        XCTAssertEqual(parsed.map(\.title), ["Lemon orzo", "Chrome tips", "Reel by @mina.nails", "Reel by @mina.nails"])
        XCTAssertEqual(parsed[0].category, .recipe)
        XCTAssertEqual(parsed[0].details.recipe?.ingredients.count, 3)
        XCTAssertEqual(parsed[1].rawText, "Chrome tips 💅 ask for a milky base #nails\n\n#chrome", "each hashtag once")
        XCTAssertEqual(parsed[2].rawText, "")
        XCTAssertEqual(parsed[3].rawText, "#pottery")
        XCTAssertEqual(parsed.map(\.author), Array(repeating: "@mina.nails", count: 4))
        XCTAssertEqual(parsed.map(\.sourceURL), export.saves.map(\.url))
        XCTAssertEqual(parsed.map(\.platform), Array(repeating: .instagram, count: 4))
    }

    func testWithoutItsCollectionsASaveKeepsTheRest() throws {
        let export = try InstagramExport.read([("saved_collections.json", Data(try savedCollections([("Nails", [record("C1a", caption: "one", tags: ["nails"])])]).utf8))])
        let save = try XCTUnwrap(export.saves.first?.unfiled)
        XCTAssertEqual(save.collections, [])
        XCTAssertEqual([save.caption, save.author, save.hashtags.first], ["one", "mina.nails", "nails"])
    }

    func testALinkInACaptionIsNotTheSave() throws {
        let save = try XCTUnwrap(read(savedPosts(record("C1a", caption: "https://example.com/shop"))).saves.first)
        XCTAssertEqual(save.parsed.sourceURL, save.url)
        XCTAssertEqual(save.parsed.title, "Reel by @mina.nails")
    }

    // MARK: Files that aren't it

    func testSaysWhatIsWrong() {
        XCTAssertEqual(problem { try read("<!DOCTYPE html><html></html>") }, .webPage)
        XCTAssertEqual(problem { try read(#"{"followers":[{"string_list_data":[{"href":"https://www.instagram.com/mina.makes","value":"mina.makes"}]}]}"#) }, .noSaves)
        XCTAssertEqual(problem { try read("My saves") }, .unknown)
        XCTAssertEqual(problem { try read("") }, .unknown)
        XCTAssertEqual(problem { try read(#"{"saved_saved_media":[{"title":"mi"#) }, .damaged)
        XCTAssertEqual(problem { try read(String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)) }, .damaged)
        let deep = String(repeating: #"{"a":["#, count: 100) + post("C1a") + String(repeating: "]}", count: 100)
        XCTAssertEqual(problem { try read(deep) }, .noSaves)
        XCTAssertEqual(problem { try InstagramExport.read([folder.appendingPathComponent("missing.json")]) }, .damaged)
    }

    func testOneBadFileDoesNotSpoilTheOther() throws {
        XCTAssertEqual(try InstagramExport.read([("a.html", Data("<html>".utf8)), ("saved_posts.json", Data(posts(post("C1a")).utf8))]).saves.count, 1)
    }

    /// Half of a character, as a damaged caption may have it, spoils only that character.
    func testABrokenCharacterCodeDoesNotSpoilTheFile() throws {
        for (written, shown) in [(#"a\ud800b"#, "a\u{FFFD}b"), (#"a\udc00"#, "a\u{FFFD}"), (#"\ud800\ud800\udc00"#, "\u{FFFD}\u{10000}"),
                                 (#"\ud83d\udc85"#, "💅"), (#"\\ud800"#, #"\ud800"#)] {
            let file = try savedPosts(record("C1a", caption: "HERE"), record("C2b")).replacingOccurrences(of: "HERE", with: written)
            let export = try? read(file)
            XCTAssertEqual(export?.saves.count, 2, written)
            XCTAssertEqual(export?.saves.first?.caption, shown, written)
        }
    }

    // MARK: What couldn't be read

    func testADamagedFileBesideAGoodOneIsCounted() throws {
        let files = [try write(Data(posts(post("C1a")).utf8), "saved_posts.json"), try write(Data(#"{"saved_saved_collections":[{"ti"#.utf8), "saved_collections.json")]
        XCTAssertEqual(try InstagramExport.read(files).unreadFiles, 1)
        XCTAssertEqual(try InstagramExport.read(files + [folder.appendingPathComponent("missing.json")]).unreadFiles, 2)
        XCTAssertEqual(try InstagramExport.read([files[0]]).unreadFiles, 0)
        // One that was read and has no saves in it is no trouble.
        XCTAssertEqual(try InstagramExport.read([files[0], write(Data("{}".utf8), "saved_music.json")]).unreadFiles, 0)
    }

    func testADamagedFileInAZipDoesNotSpoilTheOthers() throws {
        var data = zip([("saved/saved_posts.json", posts(post("C1a"))), ("saved/saved_collections.json", "{}")])
        // The second one's place in the directory now points nowhere.
        data[try XCTUnwrap(data.range(of: Data([0x50, 0x4B, 1, 2]), options: .backwards)).lowerBound + 42] = 1
        let export = try InstagramExport.read([write(data, "a.zip")])
        XCTAssertEqual([export.saves.count, export.unreadFiles], [1, 1])
    }

    func testMoreThanTwentyFilesAreSaid() throws {
        let files = try (0..<25).map { try write(Data(posts(post("C\($0)x")).utf8), "saved_\($0).json") }
        XCTAssertTrue(try InstagramExport.read(files).hasMoreFiles)
        XCTAssertFalse(try InstagramExport.read(Array(files.prefix(20))).hasMoreFiles)
        let many = zip((0..<21).map { ("saved/saved_\($0).json", posts(post("C\($0)x"))) })
        XCTAssertTrue(try InstagramExport.read([write(many, "a.zip")]).hasMoreFiles)
    }

    /// The one with `HERE` in it is spoiled.
    private func spoiled(_ json: String, with bytes: [UInt8], _ name: String = "saved_posts.json") throws -> InstagramExport {
        var data = Data(json.utf8)
        data.replaceSubrange(try XCTUnwrap(data.range(of: Data("HERE".utf8))), with: bytes)
        return try InstagramExport.read([(name, data)])
    }

    func testOneBadByteOrNumberSpoilsNoMoreThanItsOwnEntry() throws {
        let caption = try savedPosts(record("C1a", caption: "aHEREb"), record("C2b", caption: "two"))
        let byte = try spoiled(caption, with: [0xFF])
        XCTAssertEqual(byte.saves.map(\.url.lastPathComponent), ["C1a", "C2b"])
        XCTAssertEqual(byte.saves.map(\.caption), ["a\u{FFFD}b", "two"])
        XCTAssertEqual(byte.unreadEntries, 1)

        let entry = #"{"title":"x","string_map_data":{"Saved on":{"href":"https://www.instagram.com/reel/C9z/","timestamp":HERE}}}"#
        let number = try spoiled(posts(post("C1a"), entry, post("C2b")), with: Array("1e400".utf8))
        XCTAssertEqual(Set(number.saves.map(\.url.lastPathComponent)).subtracting(["C9z"]), ["C1a", "C2b"])
        XCTAssertNil(number.saves.first { $0.url.lastPathComponent == "C9z" }?.savedAt)

        let nothing = try spoiled(posts(post("C1a"), "HERE", post("C2b")), with: Array("{oops}".utf8))
        XCTAssertEqual(nothing.saves.map(\.url.lastPathComponent), ["C1a", "C2b"])
        XCTAssertEqual(nothing.unreadEntries, 1)
    }

    func testABadEntryInACollectionSpoilsNeitherTheOthersNorTheCollection() throws {
        let nested = try savedCollections([("Nails", [record("C1a", caption: "HERE"), record("C2b")]), ("Lisbon", [record("D1x")])])
        for bytes: [UInt8] in [[0xFF], Array(#"","x":1e400,"y":""#.utf8)] {
            let export = try spoiled(nested, with: bytes, "saved_collections.json")
            XCTAssertEqual(export.counts, ["Nails": 2, "Lisbon": 1])
            XCTAssertLessThanOrEqual(export.unreadEntries, 1)
        }
        let flat = collections(start("Nails"), filed("C1a"), start("Road HERE"), filed("C2b"))
        XCTAssertEqual(try spoiled(flat, with: [0xFF], "saved_collections.json").counts, ["Nails": 1, "Road \u{FFFD}": 1])
    }

    func testNothingButBadEntriesIsDamaged() {
        XCTAssertEqual(problem { try read(posts("{oops}")) }, .damaged)
    }

    /// Going over a huge entry again and again for what's left of it costs far more than it's worth.
    func testABadEntryTooLargeToGoThroughAgainIsOnlyCounted() throws {
        let entry = #"{"title":"x","string_map_data":{"Saved on":{"href":"https://www.instagram.com/reel/C9z/","timestamp":HERE}},"more":"MORE"}"#
        let large = entry.replacingOccurrences(of: "MORE", with: String(repeating: "x", count: 1_100_000))
        let export = try spoiled(posts(post("C1a"), large, post("C2b")), with: Array("1e400".utf8))
        XCTAssertEqual(export.saves.map(\.url.lastPathComponent), ["C1a", "C2b"])
        XCTAssertEqual(export.unreadEntries, 1)
    }

    /// Each value that can't be read costs memory and time, so only so many are tried: in one entry, and in one file.
    func testAnEntryFullOfValuesThatCannotBeReadIsGivenUpOn() throws {
        let row = "[" + Array(repeating: "x", count: 480).joined(separator: ",") + "]"
        /// The post's own words come after `rows` of what can't be read.
        func spoiled(_ id: String, rows: Int) -> String {
            #"{"0":[\#(Array(repeating: row, count: rows).joined(separator: ","))],"# + post(id).dropFirst()
        }
        let one = try read(posts(post("C1a"), spoiled("C9z", rows: 5), post("C2b"), spoiled("C3c", rows: 1)))
        XCTAssertEqual(one.saves.map(\.url.lastPathComponent), ["C1a", "C2b", "C3c"])
        XCTAssertEqual(one.unreadEntries, 2)

        // Ten entries use up what one file may, and another file starts again.
        let many = posts(post("C1a"), (0..<10).map { spoiled("C9z\($0)", rows: 5) }.joined(separator: ","), spoiled("C3c", rows: 1), post("C2b"))
        let file = try read(many)
        XCTAssertEqual(file.saves.map(\.url.lastPathComponent), ["C1a", "C2b"])
        XCTAssertEqual(file.unreadEntries, 11)
        let two = try InstagramExport.read([("saved_posts.json", Data(many.utf8)), ("saved_more.json", Data(posts(spoiled("C4d", rows: 1)).utf8))])
        XCTAssertEqual(two.saves.map(\.url.lastPathComponent), ["C1a", "C2b", "C4d"])
    }

    /// Going through a broken entry costs by its size too, so one file gets only so much of that.
    func testLargeBrokenEntriesUseUpWhatOneFileGets() throws {
        let deep = String(repeating: "[", count: 11) + "\"" + String(repeating: "x", count: 900_000) + "\",x" + String(repeating: "]", count: 11)
        let last = #"{"0":x,"# + post("C9z").dropFirst()
        let one = try read(posts(post("C1a"), deep, last))
        XCTAssertEqual(one.saves.map(\.url.lastPathComponent), ["C1a", "C9z"])
        let many = try read(posts(post("C1a"), Array(repeating: deep, count: 6).joined(separator: ","), last))
        XCTAssertEqual(many.saves.map(\.url.lastPathComponent), ["C1a"])
        XCTAssertEqual(many.unreadEntries, 7)
    }

    /// A caption cut off in the middle of an emoji is common, and a collection is one entry with all its posts.
    func testHalfAnEmojiInALargeCollectionCostsNothing() throws {
        let filler = String(repeating: "glaze ", count: 100)
        let records = (0..<1_500).map { record("C\($0)x", caption: $0 == 700 ? "aHEREb" : filler) }
        let json = try savedCollections([("Nails", records)])
        XCTAssertGreaterThan(json.utf8.count, InstagramExport.largestRescued)
        let export = try spoiled(json, with: Array(#"\ud83d"#.utf8), "saved_collections.json")
        XCTAssertEqual(export.counts, ["Nails": 1_500])
        XCTAssertEqual(export.saves.first { $0.url.lastPathComponent == "C700x" }?.caption, "a\u{FFFD}b")
        XCTAssertEqual(export.unreadEntries, 0)
    }

    // MARK: One after the other

    func testTwoReadingsJoinAsTwoFilesReadTogether() throws {
        let saved = posts(post("C1a", kind: "p"), post("C9z"))
        let filed = collections(start("Nails"), filed("C1a"), filed("C2b"))
        let together = try InstagramExport.read([("saved_posts.json", Data(saved.utf8)), ("saved_collections.json", Data(filed.utf8))])
        let joined = try read(saved).joined(read(filed, "saved_collections.json"))
        XCTAssertEqual(joined, together)
        XCTAssertEqual(joined.joined(try read(saved)), together, "again changes nothing")
        let other = try read(collections(start("NAILS"), self.filed("C3c")), "saved_collections.json")
        XCTAssertEqual(joined.joined(other).collections, ["Nails"])
        XCTAssertEqual(joined.joined(other).counts, ["Nails": 3])
    }

    // MARK: Limits

    func testACollectionWithThousandsInItIsReadQuickly() throws {
        let filed = (0..<16_000).map { record("C\($0)x") }
        let file = try savedCollections([("Nails", filed)])
        let start = Date()
        XCTAssertEqual(try read(file, "saved_collections.json").counts, ["Nails": 16_000])
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
    }


    /// Small values take far more memory once read than in the file, so there's an end to how many one entry has.
    func testAnEntryWithTooManyValuesIsNotRead() throws {
        let many = "{" + (0..<500_001).map { "\"\($0)\":1" }.joined(separator: ",") + "}"
        XCTAssertEqual(problem { try read("[\(many)]") }, .tooLarge)
        // What's written inside a text is no value.
        let commas = #"{"title":"\#(String(repeating: #",[{\""#, count: 4_000_000))"}"#
        XCTAssertEqual(try read(posts(commas, post("C1a"))).saves.count, 1)
    }

    /// Many entries are read one by one, however many values they have together.
    func testManySmallValuesAreNoTrouble() throws {
        let many = Array(repeating: #"{"a":1}"#, count: 5_000_000).joined(separator: ",")
        let export = try read("[\(post("C1a")),\(many)]")
        XCTAssertEqual(export.saves.count, 1)
        XCTAssertTrue(export.isCut)
    }

    /// Also in what's left out of a long list, nesting is followed only so far.
    func testNestingWithoutEndIsRefused() {
        let deep = String(repeating: "[", count: 2_000_000) + String(repeating: "]", count: 2_000_000)
        let long = String(repeating: "1,", count: 1_000)
        XCTAssertEqual(problem { try read("[{\"a\":[\(long)\(deep)]}]") }, .damaged)
    }

    /// Each post with a caption and as many hashtags as it can have, saved and in a collection.
    func testSavesWithAllTheirHashtagsAreAllRead() throws {
        let records = (0..<2_000).map { record("C\($0)x", caption: "Chrome, {nails} [and] more", tags: (0..<30).map { "tag\($0)" }) }
        let saved = try text(records.map { ["timestamp": 1_700_000_000, "media": [Any](), "label_values": $0] as [String: Any] })
        let export = try InstagramExport.read([("saved_posts.json", Data(saved.utf8)), ("saved_collections.json", Data(try savedCollections([("Nails", records)]).utf8))])
        XCTAssertEqual(export.counts, ["Nails": 2_000])
        XCTAssertEqual(export.saves.map(\.hashtags.count), Array(repeating: 30, count: 2_000))
        XCTAssertFalse(export.isCut)
    }

    /// More than an entry is read with at first. All of them are there, and in their collection.
    func testALargeCollectionIsWhole() throws {
        let file = try savedCollections([("Nails", (0..<2_500).map { record("C\($0)x", tags: ["a", "b"]) }), ("Lisbon", [record("D1x")])])
        XCTAssertEqual(try read(file, "saved_collections.json").counts, ["Nails": 2_500, "Lisbon": 1])
    }

    /// Only its start is gone through, and that reads the same: also when written as bytes, wherever it's cut.
    func testAVeryLongCaptionIsCutAsAnyOther() throws {
        for start in ["", "a", "ab", "abc"] {
            let caption = start + String(repeating: "💅é", count: 100_000)
            let written = String(String.UnicodeScalarView(caption.utf8.map { Unicode.Scalar($0) }))
            for text in [caption, written] {
                let read = try read(savedPosts(record("C1a", caption: text))).saves.first?.caption
                XCTAssertEqual(read, InstagramExport.words(String(caption.prefix(30_000))), start)
            }
        }
    }

    /// Only as UTF-8, which is what Instagram writes and what the values can be counted in.
    func testOtherEncodingsAreNotRead() {
        let wide = posts(post("C1a")).data(using: .utf16LittleEndian)!
        XCTAssertEqual(problem { try InstagramExport.read([("saved_posts.json", wide)]) }, .damaged)
    }

    func testOnlySoMuchOfAListIsLookedAt() throws {
        let export = try read(#"{"saved_saved_media":[\#(post("C1a")),\#(String(repeating: "1,", count: 100_000))1]}"#)
        XCTAssertEqual(export.saves.count, 1)
        XCTAssertTrue(export.isCut)
    }

    /// As a zip's files together have one limit.
    func testLooseFilesShareOneSizeLimit() throws {
        let half = posts(post("C1a")) + String(repeating: " ", count: 35_000_000)
        let files = [try write(Data(half.utf8), "saved_posts.json"), try write(Data(half.utf8), "saved_collections.json")]
        XCTAssertEqual(problem { try InstagramExport.read(files) }, .tooLarge)
        XCTAssertEqual(try InstagramExport.read([files[0]]).saves.count, 1)
    }

    // MARK: Zip

    func testZip() throws {
        let file = try write(zip([("activity/saved/saved_posts.json", posts(post("C1a", kind: "p"))), ("activity/saved/saved_collections.json", collections(start("Nails"), filed("C1a"))),
                                  ("activity/messages/inbox.json", posts(post("C5e")))]), "export.zip")
        let export = try InstagramExport.read([file])
        XCTAssertEqual(export.saves.map(\.collections), [["Nails"]], "and nothing from other files")
    }

    func testZipWithAComment() throws {
        var data = zip([("saved/saved_posts.json", posts(post("C1a")))])
        data[data.count - 2] = 5
        data += Data("hello".utf8)
        XCTAssertEqual(try InstagramExport.read([write(data, "a.zip")]).saves.count, 1)
    }

    func testZipsWithoutSaves() throws {
        XCTAssertEqual(problem { try InstagramExport.read([write(zip([("saved/saved_posts.html", "<html>")]), "a.zip")]) }, .webPage)
        XCTAssertEqual(problem { try InstagramExport.read([write(zip([("photos/list.json", "{}")]), "b.zip")]) }, .noSaves)
        XCTAssertEqual(problem { try InstagramExport.read([write(zip([]), "c.zip")]) }, .noSaves)
    }

    /// Names are never used as a place to write to.
    func testPathsLeadNowhere() throws {
        let file = try write(zip([("../../../saved/saved_posts.json", posts(post("C1a"))), ("/saved/more.json", posts(post("C2b")))]), "a.zip")
        XCTAssertEqual(try InstagramExport.read([file]).saves.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.zip"])
    }

    func testZipsThatLie() throws {
        let files = [("saved/saved_posts.json", posts(post("C1a")))]
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, claiming: 2_000_000_000), "a.zip")]) }, .tooLarge)
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, claiming: 3), "b.zip")]) }, .damaged)
        // Locked, or packed in a way we don't know: that's not a matter of size.
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, method: 99), "c.zip")]) }, .locked)
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, flags: 1), "d.zip")]) }, .locked)
        XCTAssertEqual(problem { try InstagramExport.read([write(Data([0x50, 0x4B, 3, 4]), "e.zip")]) }, .damaged)
    }

    /// Cut short or with any byte changed, it may fail and must not crash.
    func testDamagedZips() throws {
        let whole = zip([("saved/saved_posts.json", posts(post("C1a"))), ("saved/saved_collections.json", collections(start("Nails"), filed("C1a")))])
        for place in stride(from: 0, to: whole.count, by: 3) {
            _ = try? InstagramExport.read([write(whole.prefix(place), "cut.zip")])
            for value: UInt8 in [0, 0x7F, 0xFF] {
                var changed = whole
                changed[place] = value
                _ = try? InstagramExport.read([write(changed, "changed.zip")])
            }
        }
    }
}
