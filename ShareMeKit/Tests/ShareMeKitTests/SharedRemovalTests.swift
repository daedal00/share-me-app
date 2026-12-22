import XCTest
@testable import ShareMeKit

/// Removing people when something goes wrong, from the security review's own attempts.
final class SharedRemovalTests: XCTestCase {
    private func content(_ title: String) -> SharedContent { SharedContent(ParsedItem(category: .idea, title: title, platform: .web)) }

    private func start(_ names: [String]) throws -> (SharedServer, [SharedPhone]) {
        let owner = SharedPhone(names[0], try SharedAccess()), server = SharedServer(owner.access)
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

    private func attempt(_ server: SharedServer, _ owner: SharedPhone, _ people: SharedPhone...) throws -> SharedRemoval {
        let removal = try owner.collection.keyChange(removing: Set(people.map(\.id)), serverMembers: server.state.members, access: &owner.access)
        owner.store()
        return removal
    }

    private func remove(_ server: SharedServer, _ owner: SharedPhone, _ person: SharedPhone) throws {
        for _ in 0..<2 { try owner.sync(server) }
        let removal = try attempt(server, owner, person)
        XCTAssertTrue(server.change(removal))
        try owner.collection.accept(removal, access: &owner.access)
        owner.store()
    }

    private func titles(_ phone: SharedPhone) -> Set<String> { Set(phone.collection.saves(for: phone.access).map(\.content.title)) }

    // MARK: B1

    func testARefusedRemovalIsFinishedLater() throws {
        for hasEarlierChange in [false, true] {
            let (server, phones) = try start(["Ana", "Ben", "Cara", "Dan"])
            if hasEarlierChange { try remove(server, phones[0], phones[3]) }
            for phone in phones.prefix(3) { for _ in 0..<2 { try phone.sync(server) } }
            let removal = try attempt(server, phones[0], phones[2])
            try phones[1].write(.save(SharedID(), content("Meanwhile")))
            try phones[1].sync(server)
            XCTAssertFalse(server.change(removal))
            try phones[0].sync(server)
            XCTAssertFalse(server.state.members.contains(phones[2].id), "earlier change: \(hasEarlierChange)")
            XCTAssertNil(phones[0].access.pending)
        }
    }

    func testASecondRemovalSurvivesTheFirstOnesLateReply() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara", "Dan"])
        XCTAssertTrue(server.change(try attempt(server, phones[0], phones[3])))
        let second = try attempt(server, phones[0], phones[2])
        try phones[1].write(.save(SharedID(), content("Meanwhile")))
        for _ in 0..<2 { try phones[1].sync(server) }
        XCTAssertFalse(server.change(second))
        try phones[0].sync(server)
        XCTAssertEqual(server.state.members, [phones[0].id, phones[1].id])
        try phones[1].sync(server)
        XCTAssertEqual(phones[1].access.change, phones[0].access.change)
    }

    // MARK: B2

    func testKeysNeverFork() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara", "Dan"])
        let backup = server.state
        let first = try attempt(server, phones[0], phones[3])
        XCTAssertTrue(server.change(first))
        try phones[1].sync(server)
        server.restore(backup)
        try phones[0].sync(server)
        XCTAssertEqual(server.state.members, [phones[0].id, phones[1].id, phones[2].id])
        let second = try attempt(server, phones[0], phones[2])
        XCTAssertTrue(second.change.keys.continues(first.change.keys))
        XCTAssertTrue(server.change(second))
        try phones[1].sync(server)
        XCTAssertEqual(phones[1].access.change, second.change)
        XCTAssertTrue(phones[1].collection.canSend(phones[1].access))
    }

    /// The same, but the first change is still pending when the second is made.
    func testNewKeysFollowTheOnesSomeoneMayHave() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara", "Dan"])
        let first = try attempt(server, phones[0], phones[3]), second = try attempt(server, phones[0], phones[2])
        XCTAssertEqual(second.change.keys.number, 3)
        XCTAssertTrue(second.change.keys.continues(first.change.keys))
        XCTAssertTrue(server.change(second), "two numbers higher")
        try phones[1].sync(server)
        XCTAssertEqual(phones[1].access.keyNumber, 3)
    }

    func testNothingIsSentWhileTheServersKeysAreRefused() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        try remove(server, phones[0], phones[2])
        try phones[1].sync(server)
        XCTAssertTrue(phones[1].collection.canSend(phones[1].access))
        let good = server.state.keys[phones[1].id]
        server.state.keys[phones[1].id] = try SharedKeyChange(keys: SharedKeys().changed(), members: server.state.members, attempt: 9)
            .sealed(for: phones[1].id, publicKey: phones[1].access.me.publicKey, in: server.collection, by: phones[0].access.me)
        phones[1].receive(try XCTUnwrap(server.page(for: phones[1].id, after: phones[1].collection.position)))
        XCTAssertFalse(phones[1].collection.canSend(phones[1].access), "the number is right and the key isn't")
        server.state.keys[phones[1].id] = good
        try phones[1].sync(server)
        XCTAssertTrue(phones[1].collection.canSend(phones[1].access))
    }

    // MARK: B3

    func testAnOlderPhoneOfTheOwnersCantLockTheCollection() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let tablet = SharedPhone("Ana's iPad", phones[0].access)
        try tablet.sync(server)
        let backup = server.state
        try phones[1].write(.save(SharedID(), content("Ben")))
        try phones[1].sync(server)
        try remove(server, phones[0], phones[2])
        try phones[1].sync(server)
        server.restore(backup)
        XCTAssertFalse(try phones[1].sync(server), "nobody has said which keys are the latest")
        try tablet.sync(server)
        XCTAssertFalse(server.state.isWaiting)
        try phones[2].write(.save(SharedID(), content("Cara is back")))
        try phones[2].sync(server)
        XCTAssertTrue(try phones[0].sync(server))
        XCTAssertFalse(server.state.members.contains(phones[2].id))
        for _ in 0..<2 { for phone in [phones[1], tablet] { XCTAssertTrue(try phone.sync(server)) } }
        for phone in [phones[0], phones[1], tablet] {
            try phone.sync(server)
            XCTAssertEqual(titles(phone), ["Ben"])
        }
    }

    func testTheOwnersNewPhoneCanRepeatARemoval() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let backup = server.state
        try remove(server, phones[0], phones[2])
        server.restore(backup)
        let new = SharedPhone("Ana's new phone", try SharedAccess(data: phones[0].access.data()))
        XCTAssertTrue(try new.sync(server))
        XCTAssertEqual(server.state.members, [phones[0].id, phones[1].id])
        XCTAssertTrue(try phones[1].sync(server))
        XCTAssertFalse(try SharedAccess(data: new.access.data()).memberKeys.keys.contains(phones[2].id))
    }

    func testTheOwnersPhoneConfirmsOnlyWhenNothingIsMissing() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        server.restore(server.state)
        func next(_ phone: SharedPhone) throws -> SharedOutcome.Next {
            var next = SharedOutcome.Next.fetch
            while next == .fetch { next = phone.receive(try XCTUnwrap(server.page(for: phone.id, after: phone.collection.position))).next }
            return next
        }
        XCTAssertEqual(try next(phones[1]), .waitForOwner)
        XCTAssertEqual(try next(phones[0]), .confirmKeys)
        XCTAssertTrue(server.state.isWaiting, "asking isn't confirming")
        XCTAssertThrowsError(try attempt(server, phones[0], phones[2]), "another of her phones may know of a later change")
        phones[0].access.pending = try SharedKeyChange(keys: phones[0].access.change!.keys.changed(), members: [phones[0].id, phones[1].id], departed: [phones[2].id: [:]], attempt: 2)
        XCTAssertEqual(try next(phones[0]), .finishKeyChange)
        XCTAssertTrue(try attempt(server, phones[0]).isRepeat)
        XCTAssertTrue(try phones[0].sync(server))
        XCTAssertFalse(server.state.members.contains(phones[2].id))
    }

    func testLeavingAndStoppingAreRepeatedAfterARestore() throws {
        let (server, phones) = try start(["Ana", "Ben"])
        for (phone, status, next) in [(phones[0], SharedCollection.Status.ended, SharedOutcome.Next.stopAgain), (phones[1], .left, .leaveAgain)] {
            phone.collection.stop(status)
            XCTAssertEqual(phone.receive(try XCTUnwrap(server.page(for: phone.id, after: 0))).next, next)
        }
    }

    // MARK: Two phones of the owner's

    /// The older one makes new keys before the newer one is back. That can't be put right, so it has to be shown.
    func testKeysThatForkedAreReported() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara", "Dan"])
        let tablet = SharedPhone("Ana's iPad", phones[0].access)
        try tablet.sync(server)
        let backup = server.state
        try remove(server, phones[0], phones[2])
        try phones[1].sync(server)
        server.restore(backup)
        try remove(server, tablet, phones[3])
        for phone in phones.prefix(2) {
            var next = SharedOutcome.Next.fetch
            while next == .fetch { next = phone.receive(try XCTUnwrap(server.page(for: phone.id, after: phone.collection.position))).next }
            XCTAssertEqual(next, .keysRefused, phone.name)
            XCTAssertFalse(phone.collection.canSend(phone.access))
        }
        XCTAssertTrue(try tablet.sync(server))
    }

    func testNewerKeysFromAnotherPhoneAreRepeated() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let tablet = SharedPhone("Ana's iPad", phones[0].access)
        try tablet.sync(server)
        let backup = server.state
        try remove(server, phones[0], phones[2])
        server.restore(backup)
        try tablet.sync(server)
        XCTAssertTrue(server.state.members.contains(phones[2].id))
        tablet.access = phones[0].access // through iCloud Keychain
        XCTAssertTrue(try tablet.sync(server))
        XCTAssertFalse(server.state.members.contains(phones[2].id))
        for phone in [phones[0], phones[1], tablet] { XCTAssertTrue(try phone.sync(server), phone.name) }
    }

    // MARK: B4

    /// She signs new removals under counts she used before, and the server pretends to be restored and shows those first.
    func testWhoeverLeftCantRemoveWhatOthersAdded() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        server.pageSize = 500
        let ids = [SharedID(), SharedID(), SharedID()]
        for (index, id) in ids.enumerated() { try phones[0].write(.save(id, content("Ana \(index)"))) }
        try phones[0].sync(server)
        for index in 0..<4 { try phones[2].write(.save(SharedID(), content("Cara \(index)"))) }
        for phone in phones { try phone.sync(server) }
        let oldKeys = phones[2].access.change!.keys, installation = phones[2].collection.installation
        try remove(server, phones[0], phones[2])
        try phones[1].sync(server)
        let before = titles(phones[1])
        XCTAssertEqual(before.count, 7)

        server.state.run = "pretended"
        server.state.slots = server.state.slots.mapValues { SharedNumbered(number: $0.number + 3, record: $0.record) }
        server.state.last += 3
        for (index, id) in ids.enumerated() {
            let forged = try SealedRecord(.removed(id), in: server.collection, keys: oldKeys, by: phones[2].access.me, installation: installation, count: index + 2)
            server.state.slots[SharedCollection.key(.removed, id)] = SharedNumbered(number: index + 1, record: forged)
        }
        for phone in [phones[1], SharedPhone("Ben's new phone", phones[1].access)] {
            try phone.sync(server)
            XCTAssertEqual(titles(phone), before)
            XCTAssertEqual(phone.refusals.filter { $0.reason == .notMember }.count, 3)
        }
    }

    func testWhatWhoeverLeftHadMarkedAndRemovedStaysThatWay() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let done = SharedID(), removed = SharedID(), kept = SharedID()
        for (id, title) in [(done, "Done"), (removed, "Removed"), (kept, "Kept")] { try phones[0].write(.save(id, content(title))) }
        try phones[0].sync(server)
        try phones[2].sync(server)
        try phones[2].write(.done(done, true, at: nil))
        try phones[2].write(.removed(removed))
        for _ in 0..<2 { for phone in [phones[2], phones[0]] { try phone.sync(server) } }
        let removal = try attempt(server, phones[0], phones[2]) // Ben hasn't heard of any of it
        XCTAssertTrue(server.change(removal))
        try phones[0].crash() // and the reply got lost
        for _ in 0..<2 { for phone in phones.prefix(2) { try phone.sync(server) } }
        XCTAssertFalse(server.state.slots.values.contains { $0.record.author == phones[2].id && [.done, .removed].contains($0.record.kind) })
        for phone in [phones[0], phones[1], SharedPhone("Ben's new phone", phones[1].access)] {
            try phone.sync(server)
            XCTAssertEqual(titles(phone), ["Done", "Kept"], phone.name)
            XCTAssertEqual(phone.collection.saves(for: phone.access).first { $0.id == done }?.isDone, true)
        }
    }

    /// Ben changed it back before the owner's phone had repeated what Cara did.
    func testARepeatedMarkGivesWayToANewerOne() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let save = SharedID()
        try phones[0].write(.save(save, content("Soup")))
        try phones[0].sync(server)
        try phones[2].sync(server)
        try phones[2].write(.done(save, true, at: nil))
        try phones[2].sync(server)
        try remove(server, phones[0], phones[2])
        XCTAssertEqual(phones[0].collection.outbox.count, 1)
        try phones[1].sync(server)
        try phones[1].write(.done(save, false, at: nil))
        for _ in 0..<2 { for phone in [phones[1], phones[0]] { try phone.sync(server) } }
        for phone in phones.prefix(2) { XCTAssertEqual(phone.collection.saves(for: phone.access).map(\.isDone), [false]) }
    }

    // MARK: B5

    func testAnEarlierAttemptIsRefused() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let first = try attempt(server, phones[0], phones[2])
        try phones[2].write(.save(SharedID(), content("Just in time")))
        try phones[2].sync(server)
        XCTAssertFalse(server.change(first))
        for phone in phones.prefix(2) { try phone.sync(server) }
        let accepted = try XCTUnwrap(phones[1].access.change)
        XCTAssertEqual(accepted.keys, first.change.keys)
        server.state.keys[phones[1].id] = first.messages[phones[1].id]
        try phones[1].sync(server)
        XCTAssertEqual(phones[1].refusals.map(\.reason), [.keys(.outdatedKeys)])
        XCTAssertEqual(phones[1].access.change, accepted)
        XCTAssertEqual(titles(phones[1]), ["Just in time"])
    }

    // MARK: B6

    func testARemovalAlwaysFits() throws {
        var departed: [SharedID: [SharedID: Int]] = [:]
        func leave(phones: Int) throws {
            let person = SharedID()
            departed[person] = Dictionary(uniqueKeysWithValues: (0..<phones).map { (SharedID(), $0 + 1) })
            departed = SharedCollection.shortened(departed, keeping: [person])
            XCTAssertNotNil(departed[person])
            XCTAssertNoThrow(try SharedKeyChange(keys: SharedKeys(), members: [], departed: departed))
        }
        for _ in 0..<12 { try leave(phones: 20) }
        XCTAssertEqual(departed.count, 12)
        XCTAssertGreaterThan(departed.values.map(\.count).min()!, 5)
        XCTAssertTrue(departed.values.allSatisfy { $0.values.contains(20) }, "the oldest phones go first")
        for _ in 0..<300 { try leave(phones: 1) }
    }

    // MARK: B7

    func testMoreThanCanWaitIsFetchedAgain() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        server.pageSize = 100
        for _ in 0..<600 {
            let id = SharedID()
            server.state.last += 1
            let record = try SealedRecord(.removed(id), in: server.collection, keys: phones[0].access.change!.keys, by: phones[0].access.me, installation: SharedID(), count: 1)
            server.state.slots[SharedCollection.key(.removed, id)] = SharedNumbered(number: server.state.last, record: record)
        }
        let new = SharedPhone("Ben's new phone", phones[1].access)
        new.access.change = nil
        try new.sync(server)
        XCTAssertTrue(new.collection.hasSkipped)
        try remove(server, phones[0], phones[2]) // which is when Ben gets keys again
        try new.sync(server)
        XCTAssertEqual(new.collection.entries.values.filter { $0.record.kind == .removed }.count, 600)
        XCTAssertFalse(new.collection.hasSkipped)
    }

    /// So the server can tell a phone in the middle of a full copy from one that was away too long.
    func testRemembersWhatWasForgottenAtTheStart() throws {
        let (_, phones) = try start(["Ana", "Ben"])
        func page(after: Int, last: Int, forgotten: Int, isFull: Bool = false) throws -> SharedPage {
            try JSONDecoder().decode(SharedPage.self, from: Data(#"{"run":"1","keyNumber":1,"after":\#(after),"last":\#(last),"hasMore":true,"isFull":\#(isFull),"forgotten":\#(forgotten),"members":[],"changes":[]}"#.utf8))
        }
        let phone = phones[1], at = phone.collection.position
        phone.receive(try page(after: at, last: at + 1, forgotten: 7))
        XCTAssertEqual(phone.collection.forgotten, 0, "it didn't begin at zero")
        phone.receive(try page(after: 0, last: 2, forgotten: 7, isFull: true))
        XCTAssertEqual(phone.collection.forgotten, 7)
        phone.receive(try page(after: 2, last: 4, forgotten: 9))
        XCTAssertEqual(phone.collection.forgotten, 7)
    }

    func testAServerThatNeverEnds() throws {
        let (_, phones) = try start(["Ana", "Ben"])
        let at = phones[1].collection.position
        let page = try JSONDecoder().decode(SharedPage.self, from: Data(#"{"run":"1","keyNumber":1,"after":\#(at),"last":\#(at),"hasMore":true,"members":[],"changes":[]}"#.utf8))
        XCTAssertEqual(phones[1].receive(page).next, .tryLater)
        XCTAssertFalse(phones[1].collection.canSend(phones[1].access))
    }

    // MARK: The server

    func testPausingLetsARemovalThrough() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        for isPaused in [false, true] {
            if isPaused { XCTAssertTrue(server.pause(phones[2].id, by: phones[0].id).isYes) }
            var next = SharedOutcome.Next.fetch
            while next == .fetch { next = phones[0].receive(try XCTUnwrap(server.page(for: phones[0].id, after: phones[0].collection.position))).next }
            let removal = try attempt(server, phones[0], phones[2])
            try phones[2].write(.save(SharedID(), content("Not yet")))
            try phones[2].sync(server)
            XCTAssertEqual(server.change(removal), isPaused)
        }
    }

    /// Only a save can be removed. Otherwise anyone could hide a person, or stop the owner from changing the name.
    func testNobodyCanBeHidden() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let dan = SharedIdentity(), cara = phones[2]
        let forged = try [server.collection, dan.id].enumerated().map { index, id in
            try SealedRecord(.removed(id), in: server.collection, keys: cara.access.change!.keys, by: cara.access.me, installation: SharedID(), count: index + 1)
        }
        XCTAssertTrue(server.send(forged, from: cara.id).isYes)
        try phones[0].write(.info(name: "Suppers"))
        server.state.members.insert(dan.id)
        let new = SharedPhone("Dan", SharedAccess(joining: SharedWelcome(collection: server.collection, owner: phones[0].id, change: phones[0].access.change!), as: dan))
        try new.write(.member(name: "Dan", publicKey: dan.publicKey))
        try new.write(.save(SharedID(), content("Dan's")))
        for phone in [new, phones[0], phones[1]] { try phone.sync(server) }
        XCTAssertEqual(phones[1].collection.name(for: phones[1].access), "Suppers")
        XCTAssertTrue(phones[1].collection.members(for: phones[1].access).contains { $0.name == "Dan" })
        XCTAssertEqual(titles(phones[1]), ["Dan's"])
    }

    func testAPersonWhoJustJoinedIsntDropped() throws {
        let (server, phones) = try start(["Ana", "Ben", "Cara"])
        let removal = try attempt(server, phones[0], phones[2]), dan = SharedID()
        server.state.members.insert(dan)
        XCTAssertFalse(server.change(removal))
        XCTAssertTrue(server.state.members.contains(dan))
    }
}
