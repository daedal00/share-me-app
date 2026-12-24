import XCTest
@testable import ShareMeKit

/// Shared collections about anything: how they're shown, and details that aren't a recipe's.
final class SharedInterestTests: XCTestCase {
    private let save = SharedID()

    private func info(_ json: String) throws -> SharedRecord { try SharedRecord(.info, subject: SharedID(), json: Data(json.utf8)) }
    private func text(_ record: SharedRecord) throws -> String { String(decoding: try record.encoded(), as: UTF8.self) }

    func testEmptyFieldsAreLeftOut() throws {
        XCTAssertEqual(try text(.info(name: "A")), #"{"name":"A"}"#)
        XCTAssertEqual(try text(.info(name: "A", view: "looks", doneWord: "Tried it")), #"{"doneWord":"Tried it","name":"A","view":"looks"}"#)
        let plain = SharedContent(ParsedItem(category: .idea, title: "T", platform: .web))
        XCTAssertEqual(try text(.save(save, plain)), #"{"category":"idea","details":{},"platform":"text","title":"T"}"#)
        XCTAssertEqual(ItemDetails().encoded(), Data("{}".utf8))
    }

    func testARenameKeepsAViewThatThisVersionDoesntKnow() throws {
        let access = try SharedAccess(startedBy: SharedIdentity())
        var collection = SharedCollection(access, device: SharedID())
        try collection.write(info(#"{"name":"Cards","view":"hologram3","doneWord":"Tengo"}"#), as: access)
        try collection.write(collection.info(for: access, name: "Photocards"), as: access)
        XCTAssertEqual(collection.name(for: access), "Photocards")
        XCTAssertEqual(collection.view(for: access), "hologram3")
        XCTAssertEqual(collection.doneWord(for: access), "Tengo")
        try collection.write(collection.info(for: access, view: "list"), as: access)
        XCTAssertEqual(try text(collection.info(for: access)), #"{"doneWord":"Tengo","name":"Photocards","view":"list"}"#)
    }

    func testUnknownValuesAreCapped() throws {
        for bad in [String(repeating: "a", count: 41), "", "a b", "../x", "https://x.example", "vüe", "a\\n"] {
            XCTAssertEqual(try info(#"{"name":"A","view":"\#(bad)"}"#), .info(name: "A"), bad)
        }
        XCTAssertEqual(try info(#"{"name":"A","view":7,"doneWord":["x"],"later":{"a":1}}"#), .info(name: "A"), "the name is still good")
        guard case .info(_, _, let word) = try info(#"{"name":"A","doneWord":"\u202e\#(String(repeating: "가", count: 10_000))"}"#) else { return XCTFail("not info") }
        XCTAssertEqual(word, String(repeating: "가", count: 30))
        XCTAssertEqual(try info(#"{"name":"A","doneWord":"\u200b "}"#), .info(name: "A"))
    }

    func testDetailsAreReadPartByPart() throws {
        let json = #"{"title":"T","details":{"recipe":{"ingredients":7},"place":{"name":"Lucali"},"product":"x","facts":["Shape: almond"],"list":[1],"steps":["Paint"],"colors":[3]}}"#
        guard case .save(_, let content) = try SharedRecord(.save, subject: save, json: Data(json.utf8)) else { return XCTFail("not a save") }
        XCTAssertEqual(content.details, ItemDetails(place: PlaceDetails(name: "Lucali"), facts: ["Shape: almond"], steps: ["Paint"]))
        XCTAssertEqual(ItemDetails.decode(Data(#"{"recipe":3,"trip":{"stops":["Busan"]}}"#.utf8)), ItemDetails(trip: TripDetails(stops: ["Busan"])))
        XCTAssertEqual(ItemDetails.decode(Data(#"{"places":[{"name":"x","latitude":999,"longitude":0}]}"#.utf8)).places, [PlaceDetails(name: "x")])
    }

    func testListsHaveLimits() throws {
        let wall = "\u{202E}" + String(repeating: "wörd\u{7}\n", count: 4_000), many = Array(repeating: "x", count: 1_000)
        let long = SharedContent(ParsedItem(category: .idea, title: "T", platform: .web, details: ItemDetails(
            places: [PlaceDetails(name: wall, address: wall, city: wall, kind: wall, latitude: 91, longitude: 0)], facts: [wall], list: [wall], steps: [wall])))
        let place = try XCTUnwrap(long.details.places.first)
        XCTAssertNil(place.latitude)
        for line in [place.name, place.address, place.city, place.kind, long.details.facts[0], long.details.list[0]] {
            XCTAssertLessThanOrEqual(line?.utf8.count ?? .max, 1_000)
            XCTAssertFalse(line?.contains("\n") ?? true)
        }
        XCTAssertLessThanOrEqual(long.details.steps[0].utf8.count, 4_000)

        let content = SharedContent(ParsedItem(category: .idea, title: "T", platform: .web, details: ItemDetails(
            places: many.map { PlaceDetails(name: $0) }, facts: many, list: many, steps: many)))
        func counts(_ details: ItemDetails) -> [Int] { [details.places.count, details.facts.count, details.list.count, details.steps.count] }
        XCTAssertEqual(counts(content.details), [50, 12, 200, 200])
        let received = try JSONDecoder().decode(SharedContent.self, from: Data(#"{"title":"T","details":{"facts":\#(many.map { "\"\($0)\"" }),"list":\#(many.map { "\"\($0)\"" })}}"#.utf8))
        XCTAssertEqual(counts(received.details), [0, 12, 200, 0])
    }

    /// Steps go first, then the list, places and facts. The recipe never does: without room for it there's nothing to share.
    func testWhatIsLeftOutWhenItsTooBig() throws {
        func content(steps: Int = 0, list: Int = 0, places: Int = 0, facts: Int = 0, recipe: Int = 0) -> SharedContent {
            func lines(_ kilobytes: Int, _ size: Int = 1_000) -> [String] { Array(repeating: String(repeating: "x", count: size), count: kilobytes * 1_000 / size) }
            return SharedContent(ParsedItem(category: .idea, title: "T", platform: .web, details: ItemDetails(
                recipe: recipe > 0 ? RecipeDetails(ingredients: lines(recipe), steps: []) : nil, places: lines(places).map { PlaceDetails(address: $0) },
                facts: lines(facts, 250), list: lines(list), steps: lines(steps))))
        }
        for (content, leftOut) in [(content(steps: 5, list: 5, facts: 2), [SharedContent.Part]()), (content(steps: 20), [.steps]),
                                   (content(steps: 1, list: 10, places: 10, facts: 2), [.steps, .list]), (content(list: 1, places: 20, facts: 1), [.list, .places]),
                                   (content(steps: 1, list: 1, places: 1, facts: 2, recipe: 15), [.steps, .list, .places, .facts])] {
            let fitted = try content.fitted()
            XCTAssertEqual(fitted.leftOut, leftOut)
            XCTAssertEqual(try fitted.content.fitted().leftOut, [])
            XCTAssertEqual(fitted.content.details.recipe, content.details.recipe)

            // The same happens by itself, and every phone gets what this one shows.
            let access = try SharedAccess(startedBy: SharedIdentity())
            var collection = SharedCollection(access, device: SharedID())
            try collection.write(.save(save, content), as: access)
            XCTAssertEqual(collection.saves(for: access).map(\.content), [fitted.content])
        }
        XCTAssertThrowsError(try content(facts: 1, recipe: 20).fitted()) { XCTAssertEqual($0 as? SharedError, .tooLarge) }
    }

    func testReadingAgainKeepsTheLists() {
        let old = ItemDetails(facts: ["Shape: almond"], steps: ["Paint"]), new = ItemDetails(facts: ["Shape: square"], list: ["Top coat"])
        XCTAssertEqual(old.updated(with: new, for: .idea, keepsOld: false), ItemDetails(facts: ["Shape: square"], list: ["Top coat"], steps: ["Paint"]))
        XCTAssertEqual(old.updated(with: new, for: .idea, keepsOld: true), ItemDetails(facts: ["Shape: almond"], list: ["Top coat"], steps: ["Paint"]))
    }
}
