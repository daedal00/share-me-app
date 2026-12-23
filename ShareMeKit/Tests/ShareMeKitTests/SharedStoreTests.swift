import XCTest
@testable import ShareMeKit

final class SharedStoreTests: XCTestCase {
    private let store = SharedStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let access = try! SharedAccess()

    private func content(_ title: String, url: String? = nil) -> SharedContent {
        SharedContent(ParsedItem(category: .idea, title: title, platform: .web, sourceURL: url.flatMap { URL(string: $0) }))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: store.directory) }

    func testComesBackAsItWas() throws {
        XCTAssertEqual(try store.load().collections, [])
        var collection = SharedCollection(access, device: try store.device(), startedFrom: UUID())
        let id = SharedID(), item = UUID()
        try store.update(&collection) { try $0.write(.save(id, self.content("Orzo")), as: self.access, source: item) }
        XCTAssertEqual(try store.load().collections, [collection])
        XCTAssertEqual(collection.sources, [id: item])
        XCTAssertFalse(String(decoding: try SharedCrypto.json(collection.outbox), as: UTF8.self).contains(item.uuidString), "which item it was is nobody's business")
        XCTAssertFalse(store.url(for: collection).lastPathComponent.contains(collection.id.text))
        try store.remove(collection)
        XCTAssertEqual(try store.load().collections, [])
    }

    func testADamagedFileIsSetAsideAndKept() throws {
        let good = SharedCollection(access, device: try store.device())
        try store.save(good)
        for (name, text) in [("a", "{"), ("b", ""), ("c", #"{"format":1}"#)] {
            try Data(text.utf8).write(to: store.directory.appendingPathComponent("\(name).json"))
        }
        let contents = try store.load()
        XCTAssertEqual(contents.collections, [good])
        XCTAssertEqual(contents.setAside.count, 3)
        XCTAssertEqual(try contents.setAside.map { try Data(contentsOf: $0).count }.sorted(), [0, 1, 12])
        XCTAssertEqual(try store.load().setAside, [], "told once")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).filter { $0.hasSuffix(".damaged") }.count, 3)
    }

    func testANewerFileIsShownButNeverWritten() throws {
        var collection = SharedCollection(access, device: try store.device())
        collection.format = 2
        try JSONEncoder().encode(collection).write(to: store.url(for: collection))
        let strange = store.directory.appendingPathComponent("strange.json")
        try Data(#"{"format":3,"everything":"else"}"#.utf8).write(to: strange)
        let contents = try store.load()
        var newer = try XCTUnwrap(contents.collections.first)
        XCTAssertTrue(newer.isReadOnly)
        XCTAssertEqual(contents.newer.map(\.lastPathComponent), ["strange.json"])
        XCTAssertEqual(contents.setAside, [])
        XCTAssertThrowsError(try store.save(newer)) { XCTAssertEqual($0 as? SharedError, .needsUpdate) }
        XCTAssertThrowsError(try store.update(&newer) { $0.stop(.left) }) { XCTAssertEqual($0 as? SharedError, .needsUpdate) }
        XCTAssertThrowsError(try newer.write(.info(name: "A"), as: access))
    }

    /// A restored backup has the collections but not this file.
    func testTheDeviceIsNewAfterARestore() throws {
        var collection = SharedCollection(access, device: try store.device())
        try store.update(&collection) { try $0.write(.info(name: "A"), as: self.access) }
        XCTAssertEqual(try store.device(), try store.device())
        XCTAssertEqual(try store.load().collections.first?.installation, collection.installation)
        try FileManager.default.removeItem(at: store.directory.appendingPathComponent("device"))
        let restored = try XCTUnwrap(try store.load().collections.first)
        XCTAssertNotEqual(restored.installation, collection.installation)
        XCTAssertEqual(restored.lastCount, 0)
        XCTAssertEqual(restored.outbox, collection.outbox)
    }

    // MARK: What a person sees

    func testWhatTheServerWontTakeIsKept() throws {
        let server = SharedServer(access), phone = SharedPhone("Ana", access)
        try phone.sync(server)
        let first = SharedID(), second = SharedID()
        try phone.write(.save(first, content("First")))
        try phone.write(.save(second, content("Second")))
        let batch = try phone.collection.outgoing(phone.access)
        phone.collection.refused(batch[0])
        XCTAssertEqual(phone.collection.notShared.count, 1)
        XCTAssertEqual(phone.collection.saves(for: phone.access).count, 2, "still there")
        try phone.sync(server)
        XCTAssertEqual(server.state.last, 1)
        phone.collection.tryAgain()
        try phone.sync(server)
        XCTAssertEqual(server.state.last, 2)
        XCTAssertEqual(phone.collection.notShared, [])
    }

    func testBatchesFitInOneRequest() throws {
        let server = SharedServer(access), phone = SharedPhone("Ana", access)
        try phone.sync(server)
        var big = content("Big")
        big.details.recipe = RecipeDetails(steps: Array(repeating: String(repeating: "a", count: 3_900), count: 4))
        for _ in 0..<7 { try phone.write(.save(SharedID(), big)) }
        let batch = try phone.collection.outgoing(phone.access)
        XCTAssertEqual(batch.count, 2)
        XCTAssertLessThan(try JSONEncoder().encode(batch).count, 60_001)
        try phone.sync(server)
        XCTAssertEqual(server.state.last, 7)
        big.details.recipe?.steps.append(String(repeating: "a", count: 3_000))
        XCTAssertThrowsError(try phone.write(.save(SharedID(), big))) { XCTAssertEqual($0 as? SharedError, .tooLarge) }
    }

    func testTheSamePostFromTwoPeopleIsOnePost() throws {
        let phone = SharedPhone("Ana", access)
        try phone.write(.save(SharedID(), content("A", url: "https://www.instagram.com/reel/abc/")))
        try phone.write(.save(SharedID(), content("B", url: "https://www.instagram.com/p/abc/?igsh=x")))
        for title in ["C", "D"] { try phone.write(.save(SharedID(), content(title))) }
        XCTAssertEqual(phone.collection.posts(for: access).map(\.count).sorted(), [1, 1, 2])
    }

    /// Away so long that the server has forgotten what was removed.
    func testAFullCopyPutsMissingSavesAside() throws {
        let server = SharedServer(access), phone = SharedPhone("Ana", access)
        try phone.sync(server)
        let gone = SharedID(), unsent = SharedID()
        for (id, title) in [(gone, "Gone"), (SharedID(), "Kept")] { try phone.write(.save(id, content(title))) }
        try phone.sync(server)
        try phone.sync(server)
        try phone.write(.save(unsent, content("Unsent")))
        server.state.slots[SharedCollection.key(.save, gone)] = nil
        server.pageSize = 1
        let page = try XCTUnwrap(try server.page(for: phone.id, after: 0, isFull: true))
        phone.receive(page)
        try phone.sync(server)
        XCTAssertEqual(phone.collection.saves(for: phone.access).map(\.content.title), ["Kept", "Unsent"])
        XCTAssertEqual(phone.collection.recentlyRemoved.map(\.content.title), ["Gone"])
        XCTAssertNil(phone.collection.recentlyRemoved.first?.removedBy)
    }

    func testAnEndedCollectionIsOnlyForLooking() throws {
        let server = SharedServer(access), phone = SharedPhone("Ana", access)
        try phone.write(.save(SharedID(), content("A")))
        phone.collection.stop(.ended)
        XCTAssertThrowsError(try phone.write(.save(SharedID(), content("B"))))
        try phone.sync(server)
        XCTAssertEqual(server.state.last, 0)
        XCTAssertEqual(phone.collection.saves(for: phone.access).count, 1)
    }
}
