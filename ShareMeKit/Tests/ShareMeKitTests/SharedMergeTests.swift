import XCTest
@testable import ShareMeKit

/// Several phones, one server, and everything that goes wrong between them.
final class SharedMergeTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func content(_ title: String) -> SharedContent { SharedContent(ParsedItem(category: .idea, title: title, platform: .web)) }

    private func start(_ names: [String]) throws -> (SharedServer, [SharedPhone]) {
        let owner = SharedPhone(names[0], try SharedAccess())
        let server = SharedServer(owner.access)
        let phones = [owner] + names.dropFirst().map { name in
            let guest = SharedIdentity()
            server.state.members.insert(guest.id)
            return SharedPhone(name, SharedAccess(joining: SharedWelcome(collection: owner.access.collection, owner: owner.id, change: owner.access.change!), as: guest))
        }
        for phone in phones { try phone.write(.member(name: phone.name, publicKey: phone.access.me.publicKey)) }
        try owner.write(.info(name: "Dinners"))
        for _ in 0..<2 { for phone in phones { try phone.sync(server) } }
        return (server, phones)
    }

    /// Until nobody has anything left to say.
    private func settle(_ server: SharedServer, _ phones: [SharedPhone]) throws {
        for _ in 0..<4 { for phone in phones { try phone.sync(server) } }
    }

    private func story(seed: UInt64, removesSomeone: Bool, restores: Bool) throws {
        var dice = Dice(state: seed)
        let story = "seed \(seed)"
        let (server, phones) = try start(["Ana", "Ben", "Cara"] + (removesSomeone ? ["Dan"] : []))
        let staying = Array(phones.prefix(3))
        var added: [SharedID: String] = [:], removed: Set<SharedID> = []
        var backup = server.state

        for step in 0..<30 {
            let phone = phones.randomElement(using: &dice)!
            let saves = phone.collection.saves(for: phone.access)
            switch Int.random(in: 0..<10, using: &dice) {
            case 0, 1, 2:
                let id = SharedID()
                try phone.write(.save(id, content("\(phone.name) \(step)")))
                if phone.name != "Dan" { added[id] = "\(phone.name) \(step)" }
            case 3:
                guard let mine = saves.filter({ $0.addedBy == phone.id }).randomElement(using: &dice) else { break }
                try phone.write(.save(mine.id, content("\(phone.name) again \(step)")))
                if added[mine.id] != nil { added[mine.id] = "\(phone.name) again \(step)" }
            case 4, 5:
                guard let save = saves.randomElement(using: &dice) else { break }
                try phone.write(.done(save.id, !save.isDone, at: nil))
            case 6:
                guard let save = saves.randomElement(using: &dice), phone.name != "Dan" else { break }
                try phone.write(.removed(save.id))
                removed.insert(save.id)
            default:
                try phone.sync(server, SharedPhone.Trouble.allCases.randomElement(using: &dice)!)
            }
            if restores, step == 12 { backup = server.state }
            if removesSomeone, step == 18 {
                let owner = phones[0]
                try owner.sync(server)
                try owner.sync(server) // sending moves the server on, and the cut-offs must cover everything
                let removal = try owner.collection.keyChange(removing: [phones[3].id], serverMembers: server.state.members, access: &owner.access)
                owner.store()
                XCTAssertTrue(server.change(removal), story)
                if Bool.random(using: &dice) { // otherwise the reply got lost, and the owner hears it like everyone else
                    try owner.collection.accept(removal, access: &owner.access)
                    owner.store()
                }
            }
            if restores, step == 22 { server.restore(backup) }
        }
        try settle(server, phones)

        let newPhone = SharedPhone("Ana's new phone", staying[0].access)
        let emptyHanded = SharedPhone("Ben's new phone", staying[1].access)
        try newPhone.sync(server)
        try emptyHanded.sync(server)
        for phone in staying.dropFirst() + [newPhone, emptyHanded] { XCTAssertEqual(phone.view, staying[0].view, "\(phone.name), \(story)") }

        let shown = Dictionary(uniqueKeysWithValues: staying[0].collection.saves(for: staying[0].access).map { ($0.id, $0.content.title) })
        for (id, title) in added where !removed.contains(id) { XCTAssertEqual(shown[id], title, "lost, \(story)") }
        for id in removed { XCTAssertNil(shown[id], "came back, \(story)") }
        for phone in staying {
            XCTAssertTrue(phone.collection.outbox.isEmpty, "\(phone.name) never sent something, \(story)")
            XCTAssertTrue(phone.collection.waiting.isEmpty, story)
        }
        if removesSomeone { XCTAssertFalse(server.state.members.contains(phones[3].id), story) }
    }

    /// A few of them each time. SHAREME_STORIES=1 runs them all, which takes minutes: do it after changing how things merge.
    private func stories(_ all: Int, _ few: Int) -> Range<Int> {
        0..<(ProcessInfo.processInfo.environment["SHAREME_STORIES"] == "1" ? all : few)
    }

    func testManyStories() throws {
        for seed in stories(700, 70) { try story(seed: UInt64(seed), removesSomeone: false, restores: false) }
    }

    func testStoriesWithARemovalAndARestore() throws {
        for seed in stories(100, 15) {
            try story(seed: UInt64(10_000 + seed), removesSomeone: true, restores: false)
            try story(seed: UInt64(20_000 + seed), removesSomeone: false, restores: true)
            try story(seed: UInt64(30_000 + seed), removesSomeone: true, restores: true)
        }
    }
}
