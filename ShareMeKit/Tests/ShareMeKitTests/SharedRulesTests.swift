import XCTest
@testable import ShareMeKit

/// The eleven rules from the security review, in its order. Here the server is hostile: it hands over whatever a test wants.
final class SharedRulesTests: XCTestCase {
    private var ana: SharedAccess!, ben: SharedAccess!, cara: SharedAccess!
    private var phone: SharedCollection! // Ben's
    private var number = 0
    private let anaPhone = SharedID(), benPhone = SharedID(), caraPhone = SharedID()
    private let save = SharedID()

    override func setUpWithError() throws {
        number = 0
        ana = try SharedAccess()
        let welcome = SharedWelcome(collection: ana.collection, owner: ana.owner, change: ana.change!)
        ben = SharedAccess(joining: welcome, as: SharedIdentity())
        cara = SharedAccess(joining: welcome, as: SharedIdentity())
        phone = SharedCollection(ben, device: SharedID())
        XCTAssertEqual(try give([introduction(ana, anaPhone, "Ana"), introduction(ben, benPhone, "Ben"), introduction(cara, caraPhone, "Cara")]), [])
    }

    private func sealed(_ record: SharedRecord, _ person: SharedAccess, _ installation: SharedID, _ count: Int, keys: SharedKeys? = nil) throws -> SealedRecord {
        try SealedRecord(record, in: ana.collection, keys: keys ?? person.change!.keys, by: person.me, installation: installation, count: count)
    }

    private func introduction(_ person: SharedAccess, _ installation: SharedID, _ name: String) throws -> SealedRecord {
        try sealed(.member(name: name, publicKey: person.me.publicKey), person, installation, 1)
    }

    private func content(_ title: String) -> SharedContent { SharedContent(ParsedItem(category: .idea, title: title, platform: .web)) }

    private func page(_ changes: [Any], run: String = "1", keyNumber: Int = 1, keys: Data? = nil, after: Int, last: Int, hasMore: Bool = false, isFull: Bool = false) throws -> SharedPage {
        var json: [String: Any] = ["run": run, "keyNumber": keyNumber, "after": after, "last": last, "hasMore": hasMore, "isFull": isFull,
                                   "members": [ana, ben, cara].map { $0!.me.id.text }, "changes": changes]
        json["keys"] = keys?.base64EncodedString()
        return try JSONDecoder().decode(SharedPage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func numbered(_ records: [SealedRecord]) throws -> [Any] {
        try records.map { record in
            number += 1
            return ["number": number, "record": try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))]
        }
    }

    /// Hands these to Ben's phone as the next records, and says what it refused.
    private func give(_ records: [SealedRecord], keyNumber: Int = 1, keys: Data? = nil, hasMore: Bool = false) throws -> [SharedRefusal.Reason] {
        let after = number
        let page = try page(numbered(records), keyNumber: keyNumber, keys: keys, after: after, last: number, hasMore: hasMore)
        return phone.apply(page, access: &ben).refused.map(\.reason)
    }

    private var titles: [String] { phone.saves(for: ben).map(\.content.title) }

    /// Ana removes Cara, as Ben's phone hears it.
    private func removeCara(lastCount: Int) throws -> (change: SharedKeyChange, message: Data) {
        let change = try SharedKeyChange(keys: ana.change!.keys.changed(), members: [ana.me.id, ben.me.id], departed: [cara.me.id: [caraPhone: lastCount]],
                                         attempt: ana.change!.attempt + 1)
        let message = try change.sealed(for: ben.me.id, publicKey: ben.me.publicKey, in: ana.collection, by: ana.me)
        ana.change = change
        return (change, message)
    }

    // MARK: 1. One at a time

    func test1_ABrokenRecordDoesntHoldUpTheOthers() throws {
        let good = try sealed(.save(save, content("Good")), ana, anaPhone, 2)
        var newer = try XCTUnwrap(numbered([sealed(.removed(save), ana, anaPhone, 3)]).first as? [String: Any])
        var record = try XCTUnwrap(newer["record"] as? [String: Any])
        record["kind"] = "comment"
        newer["record"] = record
        record["kind"] = "removed"
        record["sealed"] = String(repeating: "A", count: 40_000)
        let changes: [Any] = [newer, ["number": 5, "record": record], ["number": 6], "x", NSNull(), ["number": 7, "record": ["format": "?"]]]
        number = 7
        let outcome = phone.apply(try page(changes + numbered([good]), after: 3, last: 8), access: &ben)
        XCTAssertEqual(outcome.refused.map(\.reason), [.broken(.needsUpdate), .broken(.tooLarge)] + Array(repeating: .broken(.unreadable), count: 4))
        XCTAssertEqual(outcome.refused.map(\.number), [4, 5, 6, nil, nil, 7])
        XCTAssertEqual(titles, ["Good"])
        XCTAssertEqual(phone.position, 8)
    }

    /// Whoever skipped a kind they didn't know gets it once the app does.
    func test1_AnUpdatedAppFetchesWhatItSkipped() {
        XCTAssertEqual(phone.position, 3)
        phone.recordVersion = 0
        phone.wake(device: phone.device)
        XCTAssertEqual(phone.position, 0)
    }

    // MARK: 2. Counts

    func test2_ACountThatIsntHigherIsRefused() throws {
        let first = try sealed(.save(save, content("First")), ana, anaPhone, 2), second = try sealed(.save(save, content("Second")), ana, anaPhone, 3)
        XCTAssertEqual(try give([first, second]), [])
        XCTAssertEqual(try give([first, second]), [.old, .old], "a replay")
        XCTAssertEqual(titles, ["Second"])
    }

    func test2_AMemberCantSilenceAnothersPhone() throws {
        XCTAssertEqual(try give([sealed(.save(SharedID(), content("Cara")), cara, anaPhone, Int.max)]), [], "Cara uses the ID of Ana's phone")
        XCTAssertEqual(try give([sealed(.save(save, content("Ana")), ana, anaPhone, 2)]), [])
        XCTAssertEqual(titles, ["Cara", "Ana"])
    }

    func test2_ARestoreDoesntBringBackAnEarlierVersion() throws {
        let first = try sealed(.save(save, content("First")), ana, anaPhone, 2), second = try sealed(.save(save, content("Second")), ana, anaPhone, 3)
        XCTAssertEqual(try give([first, second]), [])
        let outcome = phone.apply(try page(numbered([first]), run: "2", after: 0, last: number), access: &ben)
        XCTAssertEqual(outcome.refused.map(\.reason), [.old])
        XCTAssertEqual(titles, ["Second"])
    }

    // MARK: 3. This phone's own count

    func test3_ARestoredPhoneCountsUnderANewID() throws {
        try phone.write(.save(save, content("Before")), as: ben)
        let before = phone.installation, device = phone.device
        phone.wake(device: device)
        XCTAssertEqual(phone.installation, before, "the same phone")
        phone.wake(device: SharedID())
        XCTAssertNotEqual(phone.installation, before)
        try phone.write(.done(save, true, at: nil), as: ben)
        XCTAssertEqual(phone.outbox.map(\.count), [1, 1])
        XCTAssertEqual(phone.outbox.map(\.installation), [before, phone.installation], "what was waiting keeps its count, so the server can tell a repeat")
    }

    func test3_TwoPhonesWithTheSameIDSeparate() throws {
        try phone.write(.save(save, content("Mine")), as: ben)
        let before = phone.installation
        XCTAssertEqual(try give([sealed(.save(SharedID(), content("The other phone")), ben, before, 5)]), [])
        XCTAssertNotEqual(phone.installation, before)
        XCTAssertEqual(phone.outbox.map(\.installation), [phone.installation], "not taken for something already sent")
        XCTAssertEqual(titles, ["The other phone", "Mine"])
    }

    func test3_NothingIsSentBeforeItIsStored() throws {
        var store = SharedStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        phone.device = try store.device()
        try store.save(phone)
        let write = store.write
        store.write = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertThrowsError(try store.update(&phone) { try $0.write(.save(self.save, self.content("A")), as: self.ben) })
        XCTAssertEqual(try phone.outgoing(ben).count, 0, "it isn't on disk, so it must not leave")
        store.write = write
        try store.update(&phone) { try $0.write(.save(self.save, self.content("A")), as: self.ben) }
        XCTAssertEqual(try phone.outgoing(ben).map(\.count), [1])
        XCTAssertEqual(try store.load().collections.first?.lastCount, 1)
    }

    // MARK: 4. Who may write what

    func test4_WhoMayWriteWhat() throws {
        XCTAssertEqual(try give([sealed(.info(name: "Cara's"), cara, caraPhone, 2)]), [.notAllowed])
        XCTAssertEqual(try give([sealed(.info(name: "Ana's"), ana, anaPhone, 2), sealed(.save(save, content("Ana")), ana, anaPhone, 3)]), [])
        XCTAssertEqual(try give([sealed(.save(save, content("Cara")), cara, caraPhone, 3)]), [.notAllowed])
        XCTAssertEqual(phone.name(for: ben), "Ana's")
        XCTAssertEqual(titles, ["Ana"])
        XCTAssertEqual(try give([sealed(.done(save, true, at: nil), cara, caraPhone, 4)]), [])
        XCTAssertEqual(phone.saves(for: ben).first?.doneBy, cara.me.id)
        XCTAssertEqual(try give([sealed(.removed(save), cara, caraPhone, 5)]), [])
        XCTAssertEqual(titles, [])
        XCTAssertEqual(try give([sealed(.save(save, content("Back")), ana, anaPhone, 4), sealed(.done(save, true, at: nil), ana, anaPhone, 5)]), [])
        XCTAssertEqual(titles, [], "removal is final")
        XCTAssertEqual(phone.recentlyRemoved.map(\.content.title), ["Ana"])
        XCTAssertEqual(phone.recentlyRemoved.first?.removedBy, cara.me.id)
    }

    func test4_TheSameRulesForWhatIWrite() throws {
        XCTAssertEqual(try give([sealed(.save(save, content("Ana")), ana, anaPhone, 2)]), [])
        for record in [SharedRecord.info(name: "Ben's"), .save(save, content("Ben")), .done(SharedID(), true, at: nil), .removed(SharedID()),
                       .member(name: "Ben", publicKey: cara.me.publicKey)] {
            XCTAssertThrowsError(try phone.write(record, as: ben)) { XCTAssertEqual($0 as? SharedError, .notAllowed) }
        }
        try phone.write(.removed(save), as: ben)
        XCTAssertThrowsError(try phone.write(.save(save, content("Again")), as: ben))
        for index in 0..<200 { try phone.write(.save(SharedID(), content("\(index)")), as: ben) }
        XCTAssertThrowsError(try phone.write(.save(SharedID(), content("One more")), as: ben)) { XCTAssertEqual($0 as? SharedError, .full) }
    }

    // MARK: 5. Only members

    func test5_StrangersAreRefused() throws {
        let dan = SharedAccess(joining: SharedWelcome(collection: ana.collection, owner: ana.owner, change: ana.change!), as: SharedIdentity()), danPhone = SharedID()
        XCTAssertEqual(try give([sealed(.save(save, content("Dan")), dan, danPhone, 2)]), [.notMember], "he hasn't introduced himself")
        // On another page, his introduction comes after what he wrote, because he changed his name since.
        XCTAssertEqual(try give([sealed(.save(save, content("Dan")), dan, danPhone, 3)], hasMore: true), [])
        XCTAssertEqual(titles, [])
        XCTAssertEqual(try give([sealed(.member(name: "Dan", publicKey: dan.me.publicKey), dan, danPhone, 4)]), [])
        XCTAssertEqual(titles, ["Dan"])
    }

    func test5_SomeoneNewNeedsTheCurrentKey() throws {
        let dan = SharedAccess(joining: SharedWelcome(collection: ana.collection, owner: ana.owner, change: ana.change!), as: SharedIdentity())
        let removal = try removeCara(lastCount: 1)
        XCTAssertEqual(try give([sealed(.member(name: "Dan", publicKey: dan.me.publicKey), dan, SharedID(), 1)], keyNumber: 2, keys: removal.message), [.notMember],
                       "Cara lets a friend in with the old key")
        XCTAssertEqual(try give([sealed(.member(name: "Dan", publicKey: dan.me.publicKey), dan, SharedID(), 1, keys: removal.change.keys)], keyNumber: 2), [])
        XCTAssertTrue(phone.members(for: ben).contains { $0.name == "Dan" && !$0.hasLeft })
    }

    func test5_WhoeverLeftStopsAtTheirLastAcceptedChange() throws {
        XCTAssertEqual(try give([sealed(.save(save, content("In time")), cara, caraPhone, 2)]), [])
        // This phone took it before it heard that the owner's phone hadn't.
        XCTAssertEqual(try give([sealed(.save(SharedID(), content("Too late")), cara, caraPhone, 3)]), [])
        let kept = SharedID()
        XCTAssertEqual(try give([sealed(.save(kept, content("Ana")), ana, anaPhone, 2), sealed(.removed(kept), cara, caraPhone, 4)]), [])
        let oldKeys = cara.change!.keys, removal = try removeCara(lastCount: 2)
        XCTAssertEqual(try give([sealed(.save(SharedID(), content("After")), cara, caraPhone, 5, keys: oldKeys),
                                 sealed(.save(SharedID(), content("Another phone")), cara, SharedID(), 1, keys: oldKeys)], keyNumber: 2, keys: removal.message), [.notMember, .notMember])
        XCTAssertEqual(titles, ["In time", "Ana"])
        XCTAssertEqual(phone.recentlyRemoved.map(\.content.title), ["Too late"], "put aside, not lost")

        // A phone that never had the old state comes to the same.
        var newPhone = SharedCollection(ben, device: SharedID()), access = ben!
        let everything = try [introduction(ben, benPhone, "Ben"), sealed(.save(save, content("In time")), cara, caraPhone, 2, keys: oldKeys),
                              sealed(.save(SharedID(), content("Too late")), cara, caraPhone, 3, keys: oldKeys)]
        let outcome = newPhone.apply(try page(numbered(everything), keyNumber: 2, after: 0, last: number), access: &access)
        XCTAssertEqual(outcome.refused.map(\.reason), [.notMember])
        XCTAssertEqual(newPhone.saves(for: access).map(\.content.title), ["In time"])
    }

    func test5_WhoeverLeftCantComeBackEvenWithTheNewKey() throws {
        let removal = try removeCara(lastCount: 1)
        XCTAssertEqual(try give([sealed(.member(name: "Cara", publicKey: cara.me.publicKey), cara, caraPhone, 2, keys: removal.change.keys)], keyNumber: 2, keys: removal.message), [.notMember])
        XCTAssertTrue(phone.members(for: ben).contains { $0.name == "Cara" && $0.hasLeft })
    }

    // MARK: 6. The owner and everyone's keys

    func test6_TheOwnerComesFromTheInvite() throws {
        XCTAssertEqual(ben.owner, ana.me.id)
        XCTAssertEqual(ben.ownerPublicKey, ana.me.publicKey, "from her own record")
        let change = try SharedKeyChange(keys: ben.change!.keys.changed(), members: [ana.me.id, ben.me.id, cara.me.id])
        let forged = try change.sealed(for: ben.me.id, publicKey: ben.me.publicKey, in: ana.collection, by: cara.me)
        XCTAssertEqual(try give([], keyNumber: 2, keys: forged), [.keys(.unreadable)], "keys from someone who isn't the owner")
        XCTAssertEqual(ben.change?.keys.number, 1)
    }

    func test6_AKeyNeverChanges() throws {
        for (person, installation) in [(ana!, anaPhone), (cara!, caraPhone)] {
            let other = try sealed(.member(name: "New", publicKey: SharedIdentity().publicKey), person, installation, 2)
            XCTAssertEqual(try give([other]), [.changedKey])
            XCTAssertEqual(phone.members(for: ben).first { $0.id == person.me.id }?.publicKey, person.me.publicKey)
        }
        XCTAssertEqual(ben.ownerPublicKey, ana.me.publicKey)
        XCTAssertEqual(try give([sealed(.member(name: "Annie", publicKey: ana.me.publicKey), ana, anaPhone, 3)]), [], "a new name is fine")
        // Also on a phone that has its keys back but nothing else.
        phone = SharedCollection(ben, device: SharedID())
        number = 0
        XCTAssertEqual(try give([sealed(.member(name: "Ana", publicKey: SharedIdentity().publicKey), ana, anaPhone, 4)]), [.changedKey])
    }

    // MARK: 7. Secrets together, and no writing with a doubtful key

    func test7_SecretsStayTogetherAndOutOfTheFile() throws {
        XCTAssertEqual(try SharedAccess(data: ben.data()), ben)
        try phone.write(.save(save, content("Mine")), as: ben)
        let later = try sealed(.save(SharedID(), content("Later")), ana, anaPhone, 2, keys: ana.change!.keys.changed())
        XCTAssertEqual(try give([later], keyNumber: 2), [])
        XCTAssertEqual(phone.waiting.count, 1)
        let file = String(decoding: try JSONEncoder().encode(phone), as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(file.contains("Mine"))
        for secret in [ben.me.secret, Data(ben.me.secret.prefix(32)), Data(ben.me.secret.suffix(32)), ben.change!.keys.data] {
            XCTAssertFalse(file.contains(secret.base64EncodedString()))
            XCTAssertFalse(file.contains(secret.base64URL))
            XCTAssertFalse(file.contains(secret.map(String.init).joined(separator: ",")))
        }
    }

    func test7_AnOlderKeyMessageIsRefused() throws {
        let one = try removeCara(lastCount: 1)
        XCTAssertEqual(try give([], keyNumber: 2, keys: one.message), [])
        let two = try removeCara(lastCount: 1)
        XCTAssertEqual(try give([], keyNumber: 3, keys: two.message), [])
        XCTAssertEqual(try give([], keyNumber: 3, keys: one.message), [.keys(.outdatedKeys)])
        XCTAssertEqual(ben.change, two.change)
    }

    func test7_NothingIsSentWithAKeyTheServerHasMovedPast() throws {
        try phone.write(.save(save, content("Mine")), as: ben)
        XCTAssertEqual(try phone.outgoing(ben).count, 1)
        XCTAssertEqual(try give([], keyNumber: 2), [])
        XCTAssertTrue(try phone.outgoing(ben).isEmpty)
    }

    func test7_AfterLosingTheKeysNothingIsSentUntilTheyAreTheLatest() throws {
        let one = try removeCara(lastCount: 1), two = try removeCara(lastCount: 1)
        ben.change = nil
        phone = SharedCollection(ben, device: SharedID())
        number = 0
        try phone.write(.save(save, content("Mine")), as: ben)
        XCTAssertTrue(try phone.outgoing(ben).isEmpty)
        // The server replays the first message, but there is a record under a later key.
        let latest = try sealed(.save(SharedID(), content("Latest")), ana, anaPhone, 2, keys: two.change.keys)
        XCTAssertEqual(try give([latest], keyNumber: 2, keys: one.message, hasMore: true), [])
        XCTAssertEqual(ben.change?.keys.number, 2)
        phone.isBehind = false
        XCTAssertTrue(try phone.outgoing(ben).isEmpty, "it would be readable for whoever was removed since")
        XCTAssertEqual(try give([], keyNumber: 3), [])
        XCTAssertTrue(try phone.outgoing(ben).isEmpty, "the server says there's a later one")
        XCTAssertEqual(try give([], keyNumber: 3, keys: two.message), [])
        XCTAssertEqual(try phone.outgoing(ben).map(\.keyNumber), [3])
        XCTAssertEqual(titles, ["Latest", "Mine"])
    }

    // MARK: 8 to 10. Removing people

    private func anasPhone(_ records: [SealedRecord] = []) throws -> SharedCollection {
        var collection = SharedCollection(ana, device: SharedID())
        number = 0
        let all = try [introduction(ana, anaPhone, "Ana"), introduction(ben, benPhone, "Ben"), introduction(cara, caraPhone, "Cara")] + records
        _ = collection.apply(try page(numbered(all), after: 0, last: number), access: &ana)
        return collection
    }

    func test8_TheOwnerSeesWhoStaysAndStrangersGetNoKeys() throws {
        var collection = try anasPhone([sealed(.save(save, content("Cara")), cara, caraPhone, 6)])
        let stranger = SharedID(), everyone = Set([ana, ben, cara].map { $0!.me.id })
        try collection.write(.info(name: "New name"), as: ana)
        let removal = try collection.keyChange(removing: [cara.me.id], serverMembers: everyone.union([stranger]), access: &ana)
        XCTAssertEqual(Set(removal.stays.map(\.name)), ["Ana", "Ben"])
        XCTAssertEqual(removal.leaves, [cara.me.id])
        XCTAssertEqual(removal.strangers, [stranger])
        XCTAssertEqual(Set(removal.messages.keys), [ana.me.id, ben.me.id])
        XCTAssertEqual(removal.change.departed, [cara.me.id: [caraPhone: 6], stranger: [:]])

        XCTAssertEqual(ana.change?.keys.number, 1, "not before the server has accepted it")
        XCTAssertEqual(try collection.outgoing(ana).map(\.keyNumber), [1])
        try collection.accept(removal, access: &ana)
        XCTAssertEqual(try collection.outgoing(ana).map(\.keyNumber), [2], "never with an old key again")
        XCTAssertThrowsError(try collection.keyChange(removing: [ana.me.id], serverMembers: everyone, access: &ana), "the owner can't remove themselves")
        XCTAssertThrowsError(try phone.keyChange(removing: [cara.me.id], serverMembers: everyone, access: &ben), "only the owner")
    }

    func test8_SomeoneWhoLeftIsLeftOutToo() throws {
        let removal = try anasPhone().keyChange(removing: [], serverMembers: [ana.me.id, ben.me.id], access: &ana)
        XCTAssertEqual(removal.leaves, [cara.me.id])
    }

    func test8_ALostReplyLeadsToTheSameKeys() throws {
        let collection = try anasPhone(), everyone = Set([ana, ben, cara].map { $0!.me.id })
        let first = try collection.keyChange(removing: [cara.me.id], serverMembers: everyone, access: &ana)
        ana = try SharedAccess(data: ana.data())
        let again = try collection.keyChange(removing: [], serverMembers: everyone, access: &ana)
        XCTAssertEqual(again.change.keys, first.change.keys, "someone may have them already")
        XCTAssertEqual(again.change.departed, first.change.departed)
        XCTAssertGreaterThan(again.change.attempt, first.change.attempt)
        let more = try collection.keyChange(removing: [ben.me.id], serverMembers: everyone, access: &ana)
        XCTAssertNotEqual(more.change.keys, first.change.keys, "Ben may have those")
    }

    func test9_AfterARestoreRemovalsComeFirst() throws {
        var collection = try anasPhone()
        let removal = try removeCara(lastCount: 1)
        try phone.write(.save(save, content("Mine")), as: ben)
        XCTAssertEqual(try give([], keyNumber: 2, keys: removal.message), [])
        XCTAssertFalse(try phone.outgoing(ben).isEmpty)
        // The server is back at the first key, and Cara with it.
        let before = phone.saves(for: ben)
        let wipe = try sealed(.removed(save), cara, caraPhone, 9)
        let restored = try page(numbered([wipe]), run: "2", keyNumber: 1, after: 0, last: number)
        XCTAssertEqual(phone.apply(restored, access: &ben).next, .waitForOwner)
        XCTAssertEqual(phone.saves(for: ben), before, "nothing is taken")
        XCTAssertTrue(try phone.outgoing(ben).isEmpty, "and nothing is sent")

        XCTAssertEqual(collection.apply(restored, access: &ana).next, .repeatKeyChange)
        let repeated = try collection.repeatedKeyChange(ana)
        XCTAssertEqual(repeated.change, removal.change)
        XCTAssertEqual(Set(repeated.messages.keys), [ana.me.id, ben.me.id])
        let after = phone.apply(try page(numbered([wipe]), run: "2", keyNumber: 2, keys: repeated.messages[ben.me.id], after: 0, last: number), access: &ben)
        XCTAssertEqual(after.refused.map(\.reason), [.notMember])
        XCTAssertEqual(titles, ["Mine"])
        XCTAssertEqual(try phone.outgoing(ben).count, 1)
    }

    func test9_ALateReplyIsntARestore() throws {
        let removal = try removeCara(lastCount: 1), late = try page([], keyNumber: 1, after: 3, last: 3)
        try phone.write(.save(save, content("Mine")), as: ben)
        XCTAssertEqual(try give([], keyNumber: 2, keys: removal.message), [])
        XCTAssertEqual(phone.apply(late, access: &ben).next, .fetch)
        XCTAssertEqual(try phone.outgoing(ben).count, 1)
    }

    /// Cara's later version is gone from the server and she can't send it again, so everyone goes back to the earlier one.
    func test9_WhatSomeoneWhoLeftCantSendAgain() throws {
        let first = try sealed(.save(save, content("First")), cara, caraPhone, 2), second = try sealed(.save(save, content("Second")), cara, caraPhone, 3)
        XCTAssertEqual(try give([first, second]), [])
        let restored = try page(numbered([first]), run: "2", after: 0, last: number)
        XCTAssertEqual(phone.apply(restored, access: &ben).refused.map(\.reason), [.old])
        XCTAssertEqual(titles, ["Second"], "she may still send it")
        let removal = try removeCara(lastCount: 3)
        _ = phone.apply(try page([], run: "2", keyNumber: 2, keys: removal.message, after: number, last: number), access: &ben)
        XCTAssertEqual(titles, ["First"])
    }

    func test10_WithTheMostKeysOnlyANewCollectionWillDo() throws {
        var keys = ana.change!.keys
        while keys.number < SharedLimit.keys { keys = try keys.changed() }
        let everyone = Set([ana, ben, cara].map { $0!.me.id })
        ana.change = try SharedKeyChange(keys: keys, members: everyone)
        var collection = SharedCollection(ana, device: SharedID())
        number = 0
        _ = collection.apply(try page([], keyNumber: SharedLimit.keys, after: 0, last: 0), access: &ana)
        XCTAssertThrowsError(try collection.keyChange(removing: [cara.me.id], serverMembers: everyone, access: &ana)) { XCTAssertEqual($0 as? SharedError, .tooLarge) }
        XCTAssertEqual(ana.change?.keys.number, SharedLimit.keys)
    }

    func test10_NobodyCanMakeThemselvesTooBigToRemove() throws {
        let many = try (0..<200).map { try sealed(.save(SharedID(), content("\($0)")), cara, SharedID(), 1) }
        let removal = try anasPhone(many).keyChange(removing: [cara.me.id], serverMembers: [ana.me.id, ben.me.id, cara.me.id], access: &ana)
        XCTAssertEqual(removal.change.departed[cara.me.id]?.count, 20)
    }

    // MARK: 11. Nothing in logs

    func test11_SecretsNeverPrint() throws {
        let invite = SharedInvite()
        let welcome = SharedWelcome(collection: ana.collection, owner: ana.owner, change: ana.change!)
        let secrets: [Any] = [ana!, ana.me, ana.change!, ana.change!.keys, invite, welcome, ["inside": invite], Optional(ana.change!.keys) as Any]
        for secret in secrets {
            var dumped = ""
            dump(secret, to: &dumped)
            for text in ["\(secret)", String(reflecting: secret), dumped] {
                XCTAssertTrue(text.contains("(hidden)"), text)
                XCTAssertFalse(text.contains(invite.id.text) || text.contains("bytes"), text)
            }
        }
    }

    /// Reading the clipboard belongs to the Paste button, and a log line would be one slip away from a code.
    func test11_NothingHereLogsOrReadsTheClipboard() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/ShareMeKit/Shared").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertGreaterThan(files.count, 5)
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8)
            for word in ["print(", "dump(", "NSLog", "os_log", "Logger", "UIPasteboard"] { XCTAssertFalse(code.contains(word), "\(file.lastPathComponent): \(word)") }
        }
    }
}
