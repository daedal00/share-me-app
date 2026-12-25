import XCTest
@testable import ShareMeKit

final class CollectionChoiceTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var inbox: SharedInbox { SharedInbox(directory: root.appendingPathComponent("Inbox")) }
    private var file: URL { inbox.collectionChoicesURL }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func choice(_ name: String) -> CollectionChoice { CollectionChoice(id: UUID(), name: name) }

    func testWhatIsWrittenIsRead() {
        XCTAssertEqual(inbox.collectionChoices(), [], "no file")
        let two = [choice("New home"), choice("Nails")]
        inbox.saveCollectionChoices(two)
        XCTAssertEqual(inbox.collectionChoices(), two)
        inbox.saveCollectionChoices([two[1]])
        XCTAssertEqual(inbox.collectionChoices(), [two[1]])
        XCTAssertTrue(inbox.entries().isEmpty)
        XCTAssertTrue(inbox.unreadable().isEmpty, "it isn’t taken for a share")
    }

    func testTheFileGoesWithTheLastCollection() {
        inbox.saveCollectionChoices([choice("Nails")])
        inbox.saveCollectionChoices([])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(inbox.collectionChoices(), [])
    }

    func testOnlyThreeWithNamesCut() throws {
        inbox.saveCollectionChoices([choice(String(repeating: "a", count: 900)), choice("b"), choice("c"), choice("d")])
        let read = inbox.collectionChoices()
        XCTAssertEqual(read.map(\.name), [String(repeating: "a", count: FieldLimit.name), "b", "c"])
    }

    func testADamagedOrHugeFileMeansNone() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for damaged in [Data("not json".utf8), Data("{\"name\":1}".utf8), Data(), Data(repeating: 32, count: 100_000) + Data("[]".utf8)] {
            try damaged.write(to: file)
            XCTAssertEqual(inbox.collectionChoices(), [])
        }
        inbox.saveCollectionChoices([choice("Nails")])
        XCTAssertEqual(inbox.collectionChoices().map(\.name), ["Nails"], "written over")
    }

    func testWithoutAnAppGroupThereAreNone() {
        let missing = SharedInbox.forAppGroup(nil, own: root.appendingPathComponent("Inbox"))
        missing.saveCollectionChoices([choice("Nails")])
        XCTAssertEqual(missing.collectionChoices(), [])
    }
}
