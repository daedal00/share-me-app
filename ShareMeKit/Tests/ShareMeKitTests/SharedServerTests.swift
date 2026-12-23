import XCTest
@testable import ShareMeKit

/// The real server's tests run the same stories, so the one the merge tests use behaves like it.
final class SharedServerTests: XCTestCase {
    private struct Fixtures: Decodable {
        struct Story: Decodable { let name: String; let steps: [Step] }
        struct Step: Decodable {
            let `do`: String
            let who, person: String?
            let status, accepted, number, after, keyNumber, last, serverKey, position: Int?
            let refused, hasMore, hasKeys, newRun, isWaiting, isRepeat: Bool?
            let records, changes, members, stays, removes: [String]?
        }
        let pageSize: Int
        let ids: [String: SharedID]
        let page: SharedPage
        let good: [SealedRecord]
        let stories: [Story]
    }

    private let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../shared-server.json").standardizedFileURL

    /// Nothing opens these, so what's sealed can be anything of the right size.
    private func record(_ text: String, _ ids: [String: SharedID]) throws -> SealedRecord {
        let parts = text.split(separator: " ").map(String.init)
        let json: [String: Any] = ["format": 1, "kind": parts[0], "subject": ids[parts[1]]!.text, "author": ids[parts[2]]!.text, "installation": ids[parts[3]]!.text,
                                   "keyNumber": Int(parts[4])!, "count": Int(parts[5])!, "sealed": Data(count: 1_052).base64EncodedString()]
        return try JSONDecoder().decode(SealedRecord.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func status(_ answer: SharedServer.Answer) -> Int {
        switch answer {
        case .accepted: 200
        case .notAllowed: 403
        case .conflict: 409
        case .gone: 410
        }
    }

    func testStories() throws {
        let fixtures = try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: file)), ids = fixtures.ids
        let names = Dictionary(uniqueKeysWithValues: ids.map { ($0.value, $0.key) })
        XCTAssertGreaterThan(fixtures.stories.count, 5)
        for story in fixtures.stories {
            let server = SharedServer(collection: ids["dinners"]!, owner: ids["ana"]!)
            server.pageSize = fixtures.pageSize
            let run = server.state.run
            var backup = server.state
            for (index, step) in story.steps.enumerated() {
                let at = "\(story.name): step \(index + 1)", who = step.who.map { ids[$0]! }
                switch step.do {
                case "join": server.state.members.insert(who!)
                case "leave": server.state.members.remove(who!)
                case "backup": backup = server.state
                case "restore": server.restore(backup)
                case "confirm": XCTAssertEqual(status(server.confirm(step.keyNumber!, by: who!)), step.status, at)
                case "pause": XCTAssertEqual(status(server.pause(ids[step.person!]!, by: who!)), step.status, at)
                case "keys":
                    let messages = Dictionary(uniqueKeysWithValues: step.stays!.map { (ids[$0]!, Data(count: 100)) })
                    XCTAssertEqual(status(server.change(by: who!, to: step.keyNumber!, at: step.position!, isRepeat: step.isRepeat ?? false,
                                                        removing: Set(step.removes!.map { ids[$0]! }), messages: messages)), step.status, at)
                case "send":
                    let answer = server.send(try step.records!.map { try record($0, ids) }, from: who!)
                    XCTAssertEqual(status(answer), step.status, at)
                    if case .accepted(let accepted, let refused, let number) = answer {
                        XCTAssertEqual(accepted.count, step.accepted, at)
                        XCTAssertEqual(refused != nil, step.refused ?? false, at)
                        XCTAssertEqual(number, step.number, at)
                    }
                case "fetch":
                    let page = try server.page(for: who!, after: step.after!)
                    XCTAssertEqual(page == nil, step.status == 410, at)
                    guard let page else { continue }
                    XCTAssertEqual(page.changes.map { "\($0.number) \($0.record.kind.rawValue) \(names[$0.record.subject]!)" }, step.changes, at)
                    XCTAssertEqual(page.last, step.last, at)
                    XCTAssertEqual(page.hasMore, step.hasMore, at)
                    XCTAssertEqual(page.run != run, step.newRun ?? false, at)
                    XCTAssertEqual(page.isWaiting, step.isWaiting ?? false, at)
                    if let members = step.members { XCTAssertEqual(page.members.map { names[$0]! }.sorted(), members, at) }
                    if let key = step.serverKey { XCTAssertEqual(page.keyNumber, key, at) }
                    if step.hasKeys == true { XCTAssertNotNil(page.keys, at) }
                default: XCTFail(step.do)
                }
            }
        }
    }

    /// The server's tests check that it sends exactly this.
    func testTheServersReply() throws {
        let fixtures = try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: file)), page = fixtures.page
        XCTAssertEqual(page.keyNumber, 2)
        XCTAssertEqual(page.keys?.count, 1_073)
        XCTAssertEqual(page.members, [fixtures.ids["ana"]!, fixtures.ids["ben"]!])
        XCTAssertEqual(page.changes.map(\.number), [1, 2])
        XCTAssertEqual(page.changes.map(\.record.subject), [fixtures.ids["s1"]!, fixtures.ids["s2"]!])
        XCTAssertTrue(page.broken.isEmpty)
    }

    /// The server takes these, and they are what this app writes: one of each kind.
    func testRecordsTheServerTakes() throws {
        let fixtures = try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: file))
        XCTAssertEqual(fixtures.good.map(\.kind), [.info, .member, .save, .done, .removed])
        let access = try SharedAccess(), id = SharedID()
        for record in [SharedRecord.done(id, false, at: Date(timeIntervalSince1970: 1e12)), .removed(id)] {
            let sealed = try SealedRecord(record, in: access.collection, keys: access.change!.keys, by: access.me, installation: SharedID(), count: .max)
            XCTAssertEqual(sealed.sealed.count, 1_024 + 28, "the server takes no bigger ones of these")
        }
    }
}
