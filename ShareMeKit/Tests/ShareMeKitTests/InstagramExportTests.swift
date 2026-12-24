import XCTest
@testable import ShareMeKit

/// Everyone and everything in these files is invented. What Instagram really sends still has to be tried.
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
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, method: 99), "c.zip")]) }, .tooLarge)
        XCTAssertEqual(problem { try InstagramExport.read([write(zip(files, flags: 1), "d.zip")]) }, .tooLarge)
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
