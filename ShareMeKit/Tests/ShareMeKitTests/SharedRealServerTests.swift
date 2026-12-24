import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ShareMeKit

/// The app's side and the real server together. Needs the server's program:
///
///     cd server && CGO_ENABLED=0 go build -o /tmp/shareme-server ./cmd/shareme-server
///     SHAREME_TEST_SERVER=/tmp/shareme-server swift test --filter SharedRealServerTests
final class SharedRealServerTests: XCTestCase {
    private let clock = PretendClock()
    private var server: RealServer!
    private var connection: SharedConnection!

    override func setUpWithError() throws {
        guard let program = ProcessInfo.processInfo.environment["SHAREME_TEST_SERVER"] else { throw XCTSkip("SHAREME_TEST_SERVER isn't set") }
        server = try RealServer(program)
        connection = SharedConnection { _ in ["Authorization": "Bearer " + RealServer.token] }
    }

    override func tearDown() { server?.close() }

    private func phone() -> ClientPhone { ClientPhone(connection, clock) }

    private func join(_ name: String, _ ana: ClientPhone, _ id: UUID) async throws -> (phone: ClientPhone, id: UUID) {
        let invite = try await ana.client.invite(to: id).invite, link = try XCTUnwrap(invite.link(on: server.url))
        let guest = phone(), received = try XCTUnwrap(SharedInvite(link.absoluteString, on: server.url))
        let greeting = try await guest.client.look(received, on: server.url)
        XCTAssertEqual(greeting, SharedGreeting(name: "Secret dinners", ownerName: "Anastasia"))
        let its = try await guest.client.join(received, myName: name, on: server.url)
        try await guest.client.sync(its)
        await assertFails(.used) { try await self.phone().client.look(received, on: self.server.url) }
        return (guest, its)
    }

    /// Everyone syncs until nothing changes any more, and then sees the same.
    private func settle(_ phones: [(phone: ClientPhone, id: UUID)], file: StaticString = #filePath, line: UInt = #line) async throws -> [String] {
        for _ in 0..<2 { for (phone, id) in phones { try await phone.syncLater(id, 90) } }
        var views: [[String]] = []
        for (phone, id) in phones {
            let entry = try await phone.entry(id)
            XCTAssertNil(entry.problem, file: file, line: line)
            XCTAssertTrue(entry.collection.outbox.isEmpty, file: file, line: line)
            views.append(entry.collection.saves(for: entry.access).map { "\($0.content.title) \($0.isDone)" })
        }
        XCTAssertEqual(Set(views).count, 1, "\(views)", file: file, line: line)
        return views[0]
    }

    func testTwoPhones() async throws {
        let ana = phone()
        let id = try await ana.client.start(name: "Secret dinners", view: "looks", doneWord: "Cooked", myName: "Anastasia", on: server.url)
        try await ana.client.sync(id)
        let ben = try await join("Benedict", ana, id)

        // Both write without a connection.
        try await server.stop()
        try await ana.add("Lemon orzo", to: id, url: "https://hidden.example/orzo", picture: "https://i.ytimg.com/vi/hidden/a.jpg")
        try await ben.phone.add("Tacos", to: ben.id)
        clock.pass(4600)
        await assertFails(.offline) { try await ana.client.sync(id) }
        try await server.start()
        ana.reopen()
        var titles = try await settle([(ana, id), ben])
        XCTAssertEqual(Set(titles), ["Lemon orzo false", "Tacos false"])

        let hers = try await ana.entry(id), bens = try await ben.phone.entry(ben.id)
        XCTAssertEqual(bens.collection.info(for: bens.access), .info(name: "Secret dinners", view: "looks", doneWord: "Cooked"))
        XCTAssertEqual(Set(bens.collection.members(for: bens.access).map(\.name)), ["Anastasia", "Benedict"])

        // He ticks and removes what she added.
        let orzo = try XCTUnwrap(bens.collection.saves(for: bens.access).first { $0.content.title == "Lemon orzo" })
        try await ben.phone.client.write(.done(orzo.id, true, at: nil), to: ben.id)
        titles = try await settle([ben, (ana, id)])
        XCTAssertTrue(titles.contains("Lemon orzo true"))
        try await ben.phone.client.write(.removed(orzo.id), to: ben.id)
        titles = try await settle([ben, (ana, id)])
        XCTAssertEqual(titles, ["Tacos false"])

        // The server can't read any of it, and its log says nothing about who or what.
        try await server.stop()
        let file = try Data(contentsOf: server.data), log = try Data(contentsOf: server.log)
        for word in ["Secret dinners", "Anastasia", "Benedict", "Lemon orzo", "Tacos", "hidden.example", "ytimg", "Cooked"] {
            XCTAssertNil(file.range(of: Data(word.utf8)), word)
            XCTAssertNil(log.range(of: Data(word.utf8)), word)
        }
        for item in ana.secrets.stored + ben.phone.secrets.stored {
            guard case .pass(let pass) = item else { return XCTFail("still joining") }
            XCTAssertNil(file.range(of: Data(pass.token.text.utf8)))
            for word in [pass.token.text, pass.access.collection.text, pass.access.me.id.text] { XCTAssertNil(log.range(of: Data(word.utf8))) }
        }
        XCTAssertNotNil(file.range(of: Data(hers.access.collection.text.utf8)), "it looked in the right file")
        try await server.start()

        try await ana.client.leave(id)
        clock.pass(4600)
        await assertFails(.ended) { try await ben.phone.client.sync(ben.id) }
        let after = try await ben.phone.entry(ben.id)
        XCTAssertEqual(after.collection.status, .ended)
        XCTAssertEqual(after.collection.saves(for: after.access).map(\.content.title), ["Tacos"], "a copy can still be saved")
    }

    func testSixPhones() async throws {
        let ana = phone()
        let id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        var all = [(phone: ana, id: id)]
        for name in ["Ben", "Cara", "Dan", "Eve", "Fay"] { all.append(try await join(name, ana, id)) }
        for (index, one) in all.enumerated() { try await one.phone.add("From \(index)", to: one.id) }
        var titles = try await settle(all)
        XCTAssertEqual(titles.count, 6)
        let seven = try await ana.client.invite(to: id).invite
        await assertFails(.full) { try await self.phone().client.join(seven, myName: "Gus", on: self.server.url) }

        try await server.stop()
        let backup = try Data(contentsOf: server.data)
        try await server.start()

        // Ben is removed and Cara leaves.
        let ben = try await all[1].phone.entry(all[1].id).access.me.id
        clock.pass(90)
        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        XCTAssertEqual([plan.stays.count, plan.leaves.count, plan.strangers.count], [5, 1, 0])
        try await ana.client.remove(plan, from: id)
        await assertFails(.removed) { try await all[1].phone.syncLater(all[1].id, 90) }
        try await all[2].phone.client.leave(all[2].id)
        try await ana.syncLater(id, 90)
        let rest = [all[0], all[3], all[4], all[5]]
        try await all[3].phone.add("Later", to: all[3].id)
        titles = try await settle(rest)
        XCTAssertEqual(titles.count, 7)
        for one in rest {
            let entry = try await one.phone.entry(one.id)
            XCTAssertEqual(entry.access.keyNumber, 3)
        }

        // The server is restored from before that. Nobody writes until Ana's phone has put both out again.
        try await server.stop()
        try backup.write(to: server.data)
        try await server.start(restored: "again")
        try await all[4].phone.add("While waiting", to: all[4].id)
        try await all[4].phone.syncLater(all[4].id, 90)
        let waiting = try await all[4].phone.entry(all[4].id)
        XCTAssertEqual(waiting.problem, .waitingForOwner)
        XCTAssertEqual(waiting.collection.saves(for: waiting.access).count, 8, "nothing is gone meanwhile")
        clock.pass(86_400)
        await all[2].phone.client.syncAll()
        try await ana.syncLater(id, 90)
        titles = try await settle(rest)
        XCTAssertEqual(titles.count, 8)
        let last = try await ana.entry(id)
        XCTAssertEqual(last.collection.present(last.access).count, 4)
        XCTAssertTrue(last.strangers.isEmpty)

        // Ben can come back only with a new invite, as someone new. His phone never heard that he was removed the first time.
        let back = try await join("Ben", ana, id), new = try await back.phone.entry(back.id).access.me.id
        XCTAssertNotEqual(new, ben)
        titles = try await settle(rest + [back])
        XCTAssertEqual(titles.count, 8)
    }

    /// Someone who has only asked for the keys.
    private func joinQuietly(_ ana: ClientPhone, _ id: UUID) async throws -> (phone: ClientPhone, id: UUID) {
        let invite = try await ana.client.invite(to: id).invite, guest = phone()
        return (guest, try await guest.client.join(invite, myName: "Eve", on: server.url))
    }

    func testNewKeysWhenSomeoneNobodySawLeaves() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        try await ana.client.sync(id)
        let ben = try await join("Benedict", ana, id), open = try await ana.client.invite(to: id).invite
        let eve = try await joinQuietly(ana, id)
        try await eve.phone.client.leave(eve.id)
        await assertFails(.notFound) { try await self.phone().client.look(open, on: self.server.url) }

        // Also when the server starts again meanwhile.
        try await server.stop()
        try await server.start()
        try await ben.phone.syncLater(ben.id, 90)
        let before = try await ben.phone.entry(ben.id)
        XCTAssertEqual(before.access.keyNumber, 1)
        try await ana.add("Lemon orzo", to: id)
        for _ in 0..<2 { _ = try await settle([(ana, id), ben]) }
        for (phone, its) in [(ana, id), ben] {
            let entry = try await phone.entry(its)
            XCTAssertEqual(entry.access.keyNumber, 2)
        }
        _ = try await join("Cara", ana, id)
    }

    func testStrangersWhoHoldUpNewKeys() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        try await ana.client.sync(id)
        let ben = try await join("Benedict", ana, id), zoe = try await join("Zoe", ana, id)
        try await ana.syncLater(id, 90)
        let eve = try await joinQuietly(ana, id)
        try await zoe.phone.client.leave(zoe.id)
        try await ana.syncLater(id, 90)
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .strangersHoldUpKeys)
        await assertFails(.waiting) { try await ana.client.invite(to: id) }
        try await ana.client.remove(ana.client.planRemoval(of: entry.strangers, from: id), from: id)
        await assertFails(.removed) { try await eve.phone.syncLater(eve.id, 90) }
        _ = try await settle([(ana, id), ben])
        let after = try await ana.entry(id)
        XCTAssertEqual(after.access.keyNumber, 2)
        XCTAssertEqual(after.collection.present(after.access).count, 2)
    }

    /// Whoever joined after the backup and left again is no longer known to anyone, but still has the keys.
    func testNewKeysAfterARestore() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        try await ana.client.sync(id)
        let ben = try await join("Benedict", ana, id)
        try await ana.syncLater(id, 90)
        try await server.stop()
        let backup = try Data(contentsOf: server.data)
        try await server.start()
        let eve = try await joinQuietly(ana, id)
        try await eve.phone.client.leave(eve.id)
        try await server.stop()
        try backup.write(to: server.data)
        try await server.start(restored: "again")
        for _ in 0..<2 { _ = try await settle([(ana, id), ben]) }
        let entry = try await ben.phone.entry(ben.id)
        XCTAssertEqual(entry.access.keyNumber, 2, "once")
    }

    func testLostPhones() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        let ben = try await join("Benedict", ana, id), cara = try await join("Cara", ana, id)

        // Ben's: a new invite for his new phone, and the old one is removed.
        let old = try await ben.phone.entry(ben.id).access.me.id, new = try await join("Benedict", ana, id)
        try await ana.syncLater(id, 90)
        try await ana.client.remove(ana.client.planRemoval(of: [old], from: id), from: id)
        var titles = try await settle([(ana, id), new, cara])
        XCTAssertEqual(titles, ["Lemon orzo false"])
        await assertFails(.removed) { try await ben.phone.syncLater(ben.id, 90) }

        // Ana's: Cara starts her own and invites Ben to it.
        let own = try await cara.phone.client.startOwn(from: cara.id, withDone: false, on: server.url)
        let invite = try await cara.phone.client.invite(to: own).invite
        let bens = try await new.phone.client.join(invite, myName: "Benedict", on: server.url)
        try await new.phone.add("Tacos", to: bens)
        titles = try await settle([(new.phone, bens), (cara.phone, own)])
        XCTAssertEqual(Set(titles), ["Lemon orzo false", "Tacos false"])
        titles = try await settle([(ana, id), new, cara])
        XCTAssertEqual(titles, ["Lemon orzo false"], "the old one goes on")
    }

    /// With sharing off the routes aren't there, and that changes nothing here.
    func testSharingSwitchedOff() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Secret dinners", myName: "Anastasia", on: server.url)
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        try await server.stop()
        try await server.start(isSharing: false)
        clock.pass(4600)
        await assertFails(.notFound) { try await ana.client.sync(id) }
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .notFound)
        XCTAssertEqual(entry.collection.saves(for: entry.access).count, 1)
        try await server.stop()
        try await server.start()
        let titles = try await settle([(ana, id)])
        XCTAssertEqual(titles, ["Lemon orzo false"])
    }
}

private final class RealServer: @unchecked Sendable {
    static let token = "only-for-tests"
    let url: URL, data: URL, log: URL
    private let program: String, port = Int.random(in: 20_000...45_000), folder: URL
    private var process: Process?

    init(_ program: String) throws {
        self.program = program
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("server-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        data = folder.appendingPathComponent("shared.db")
        log = folder.appendingPathComponent("log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        url = URL(string: "http://127.0.0.1:\(port)")!
        try run()
    }

    private func run(isSharing: Bool = true, restored: String = "") throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.currentDirectoryURL = folder
        process.environment = ["PORT": String(port), "SHAREME_API_TOKEN": Self.token, "ANTHROPIC_API_KEY": "x", "SHAREME_SHARED": isSharing ? "on" : "off",
                               "SHAREME_SHARED_RESTORED": restored]
        let output = try FileHandle(forWritingTo: log)
        output.seekToEndOfFile()
        (process.standardOutput, process.standardError) = (output, output)
        try process.run()
        self.process = process
        for _ in 0..<100 {
            if (try? Data(contentsOf: url.appendingPathComponent("healthz"))) != nil { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw SharedFailure.unreachable
    }

    func start(isSharing: Bool = true, restored: String = "") async throws { try run(isSharing: isSharing, restored: restored) }

    func stop() async throws {
        process?.terminate()
        process?.waitUntilExit()
        process = nil
    }

    func close() {
        process?.terminate()
        process?.waitUntilExit()
        try? FileManager.default.removeItem(at: folder)
    }
}
