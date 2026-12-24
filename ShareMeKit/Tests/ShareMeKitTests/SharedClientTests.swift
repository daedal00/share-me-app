import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ShareMeKit

/// The app's side of shared collections, against pretend routes.
final class SharedClientTests: XCTestCase {
    private let clock = PretendClock()
    private let routes = PretendRoutes()

    private func phone() -> ClientPhone { ClientPhone(routes, clock) }

    /// Ana's collection, with everyone else in it.
    private func shared(_ names: String...) async throws -> (ana: ClientPhone, id: UUID, others: [(phone: ClientPhone, id: UUID)]) {
        let ana = phone()
        let id = try await ana.client.start(name: "Dinners", myName: "Ana", on: site)
        try await ana.client.sync(id)
        var others: [(phone: ClientPhone, id: UUID)] = []
        for name in names {
            let guest = phone()
            others.append((guest, try await join(guest, name, ana, id)))
        }
        try await ana.syncLater(id)
        for (guest, its) in others { try await guest.client.sync(its) }
        clock.pass(4600)
        return (ana, id, others)
    }

    @discardableResult
    private func join(_ guest: ClientPhone, _ name: String, _ ana: ClientPhone, _ id: UUID) async throws -> UUID {
        clock.pass(4600)
        let invite = try await ana.client.invite(to: id).invite
        let its = try await guest.client.join(invite, myName: name, on: site)
        try await guest.client.sync(its)
        return its
    }

    private func collection(_ phone: ClientPhone, _ id: UUID) async throws -> SharedID { try await phone.entry(id).collection.id }
    private func person(_ phone: ClientPhone, _ id: UUID) async throws -> SharedID { try await phone.entry(id).access.me.id }
    private func members(_ collection: SharedID) async -> Set<SharedID> { await routes.with(collection) { $0.state.members } }

    // MARK: The usual

    func testTwoPeopleShare() async throws {
        let (ana, id, others) = try await shared("Ben")
        let (ben, his) = others[0]
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        try await ben.add("Tacos", to: his)
        try await ben.client.sync(his)
        try await ana.syncLater(id)
        try await ben.client.sync(his)
        let hers = try await ana.titles(id), bens = try await ben.titles(his)
        XCTAssertEqual(hers, ["Lemon orzo", "Tacos"])
        XCTAssertEqual(bens, hers)
        let entry = try await ben.entry(his)
        XCTAssertEqual(entry.collection.name(for: entry.access), "Dinners")
        XCTAssertEqual(Set(entry.collection.members(for: entry.access).map(\.name)), ["Ana", "Ben"])
        XCTAssertNil(entry.problem)

        ben.reopen()
        let again = try await ben.titles(his)
        XCTAssertEqual(again, hers)
    }

    func testRenamingKeepsHowItLooks() async throws {
        let (ana, id, _) = try await shared()
        try await ana.client.setInfo(id, view: "looks", doneWord: "Tried it")
        try await ana.client.setInfo(id, name: "Nails")
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.collection.info(for: entry.access), .info(name: "Nails", view: "looks", doneWord: "Tried it"))
    }

    func testLostFileIsFetchedAgain() async throws {
        let (ana, id, _) = try await shared()
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        for file in ana.files { try Data("{".utf8).write(to: file) }
        ana.reopen()
        try await ana.client.sync(id)
        let titles = try await ana.titles(id)
        XCTAssertEqual(titles, ["Lemon orzo"])
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.collection.members(for: entry.access).map(\.name), ["Ana"])
    }

    func testAskingManyTimesAtOnceSyncsOnce() async throws {
        let (ana, id, _) = try await shared()
        await routes.forgetAsked()
        let gate = Between(routes) { _ in try? await Task.sleep(nanoseconds: 50_000_000) }
        let client = ana.another(gate)
        await withTaskGroup(of: Void.self) { group in for _ in 0..<10 { group.addTask { try? await client.sync(id) } } }
        let asked = await routes.asked.count
        XCTAssertEqual(asked, 1)
    }

    // MARK: 1. The switch

    func testNothingIsAskedWhileTheFeatureIsOff() async throws {
        let (ana, id, _) = try await shared()
        await routes.forgetAsked()
        ana.feature.isOn = false
        let invite = SharedInvite()
        await assertFails(.off) { try await ana.client.sync(id) }
        await assertFails(.off) { try await ana.client.start(name: "A", myName: "B", on: site) }
        await assertFails(.off) { try await ana.client.look(invite, on: site) }
        await assertFails(.off) { try await ana.client.join(invite, myName: "B", on: site) }
        await assertFails(.off) { try await ana.client.invite(to: id) }
        await assertFails(.off) { try await ana.client.planRemoval(of: [], from: id) }
        await assertFails(.off) { try await ana.client.startAgain(id, withDone: false) }
        await ana.client.syncAll()
        await ana.client.connectionReturned()
        var asked = await routes.asked.count
        XCTAssertEqual(asked, 0)

        // Also when it goes off in the middle of something.
        ana.feature.isOn = true
        try await ana.add("Lemon orzo", to: id)
        await routes.watch { [feature = ana.feature] _ in feature.isOn = false }
        await assertFails(.off) { try await ana.client.sync(id) }
        asked = await routes.asked.count
        XCTAssertEqual(asked, 1)
    }

    // MARK: 2. Not found

    func testNotFoundDeletesNothing() async throws {
        let (ana, id, others) = try await shared("Ben")
        let (ben, his) = others[0]
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        for (phone, its) in [(ana, id), (ben, his)] {
            try await phone.syncLater(its)
            await routes.answer("/changes", SharedReply(status: 404, body: Data("404 page not found".utf8)))
            clock.pass(60)
            await assertFails(.notFound) { try await phone.client.sync(its) }
            phone.reopen()
            let entry = try await phone.entry(its)
            XCTAssertEqual(entry.collection.saves(for: entry.access).map(\.content.title), ["Lemon orzo"])
            XCTAssertEqual(entry.problem, .notFound)
            XCTAssertEqual(entry.collection.status, .active)
            XCTAssertEqual(phone.secrets.stored.count, 1)
            do { try await phone.add("Tacos", to: its); XCTFail("it can be changed") } catch { XCTAssertEqual(error as? SharedError, .notAllowed) }

            // Sharing is switched on again.
            try await phone.client.sync(its)
            let back = try await phone.entry(its)
            XCTAssertNil(back.problem)
        }
    }

    func testOnlyAClearAnswerSaysItIsOver() async throws {
        let answers: [(SharedReply, SharedCollection.Status)] = [
            (PretendRoutes.error(410, "removed"), .removed), (PretendRoutes.error(410, "left"), .left), (PretendRoutes.error(410, "ended"), .ended),
            (SharedReply(status: 410), .active), (PretendRoutes.error(500, "ended"), .active), (PretendRoutes.error(401, "removed"), .active),
            (PretendRoutes.error(403, "not_allowed"), .active)]
        for (reply, status) in answers {
            let (_, _, others) = try await shared("Ben")
            await routes.answer("/changes", reply)
            try? await others[0].phone.client.sync(others[0].id)
            let entry = try await others[0].phone.entry(others[0].id)
            XCTAssertEqual(entry.collection.status, status, "\(reply.status)")
        }
    }

    // MARK: 3. Storing before sending

    func testKeysAreStoredBeforeTheyAreSent() async throws {
        let (ana, id, others) = try await shared("Ben")
        let ben = try await person(others[0].phone, others[0].id)
        let plan = try await ana.client.planRemoval(of: [ben], from: id)

        // The Keychain says no.
        await routes.forgetAsked()
        await routes.watch { [secrets = ana.secrets] path in if path.hasSuffix("/changes") { secrets.isLocked = true } }
        do { try await ana.client.remove(plan, from: id); XCTFail("it worked") } catch { XCTAssertTrue(error is PretendSecrets.Locked) }
        var sent = await routes.count("/keys")
        XCTAssertEqual(sent, 0)
        ana.secrets.isLocked = false

        // It says yes.
        let order = Order()
        await routes.watch { [secrets = ana.secrets] path in
            guard path.hasSuffix("/keys") else { return }
            order.add(secrets.stored.contains { if case .pass(let pass) = $0 { pass.access.pending != nil } else { false } } ? "stored" : "too early")
        }
        try await ana.client.remove(plan, from: id)
        XCTAssertEqual(order.list, ["stored"])
        sent = await routes.count("/keys")
        XCTAssertEqual(sent, 1)
    }

    func testSecretsAreStoredBeforeTheCollection() async throws {
        let order = Order(), secrets = PretendSecrets()
        secrets.onSet = { order.add("keychain") }
        var store = SharedStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("shared-" + UUID().uuidString))
        let write = store.write
        store.write = { data, url in
            if url.pathExtension == "json" { order.add("file") }
            try write(data, url)
        }
        let client = SharedClient(store: store, secrets: secrets, transport: routes, isOn: { true }, now: { [clock] in clock.now })
        await routes.watch { _ in order.add("sent") }
        let id = try await client.start(name: "Dinners", myName: "Ana", on: site)
        XCTAssertEqual(order.list, ["keychain", "file"])
        // What the server has said changes both, and the keys go first.
        await routes.answer("/changes", PretendRoutes.error(500, "failed"))
        try? await client.sync(id)
        XCTAssertEqual(order.list, ["keychain", "file", "keychain", "sent", "keychain", "sent"], "before and after the first request")
        try? FileManager.default.removeItem(at: store.directory)
    }

    func testLostAnswerToAKeyChangeIsFinishedLater() async throws {
        for isLate in [false, true] { // the server never got it, or did it and the answer was lost
            let (ana, id, others) = try await shared("Ben", "Cara")
            let ben = try await person(others[0].phone, others[0].id), collection = try await collection(ana, id)
            let plan = try await ana.client.planRemoval(of: [ben], from: id)
            if isLate { await routes.loseAnswer(to: "/keys") } else { await routes.answer("/keys", nil) }
            await assertFails(.unreachable) { try await ana.client.remove(plan, from: id) }
            ana.reopen()
            try await ana.syncLater(id)
            let members = await members(collection)
            XCTAssertFalse(members.contains(ben))
            let entry = try await ana.entry(id)
            XCTAssertNil(entry.access.pending)
            XCTAssertEqual(entry.access.keyNumber, 2)
            try await others[1].phone.client.sync(others[1].id)
            let cara = try await others[1].phone.entry(others[1].id)
            XCTAssertEqual(cara.access.change?.keys, entry.access.change?.keys)
        }
    }

    // MARK: 4. This device only

    /// The rest of this can only be seen on a phone. Here: the app's own Keychain code asks for nothing that would sync.
    func testSecretsStayOnThisDevice() throws {
        let file = root.appendingPathComponent("ShareMe/Services/SharedKeychain.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("ShareMe").path), "only the kit is here")
        let code = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(code.contains("kSecAttrAccessibleWhenUnlockedThisDeviceOnly"))
        for word in ["kSecAttrSynchronizable", "kSecAttrAccessGroup", "AfterFirstUnlock", "UserDefaults"] { XCTAssertFalse(code.contains(word), word) }
    }

    func testLockedPhoneDecidesNothing() async throws {
        let (ana, id, _) = try await shared()
        ana.reopen()
        ana.secrets.isLocked = true
        do { _ = try await ana.client.all(); XCTFail("it worked") } catch {}
        ana.secrets.isLocked = false
        let entries = try await ana.client.all()
        XCTAssertEqual(entries.map(\.id), [id])
    }

    func testRestoredOnAnotherPhoneKeepsTheFileWithoutKeys() async throws {
        let (ana, id, _) = try await shared()
        try ana.secrets.set(nil, for: id.uuidString)
        ana.reopen()
        let entries = try await ana.client.all(), without = await ana.client.withoutKeys
        XCTAssertTrue(entries.isEmpty)
        XCTAssertEqual(without.count, 1)
        XCTAssertEqual(ana.files.count, 1)
    }

    // MARK: 5. After a restore

    func testAfterARestoreTheOwnerConfirms() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id)
        let backup = await routes.with(collection) { $0.state }
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        await routes.with(collection) { $0.restore(backup) }

        try await others[0].phone.syncLater(others[0].id)
        let ben = try await others[0].phone.entry(others[0].id)
        XCTAssertEqual(ben.problem, .waitingForOwner)
        await routes.forgetAsked()
        try await ana.client.sync(id)
        let asked = await routes.asked
        let confirm = try XCTUnwrap(asked.firstIndex { $0.path.hasSuffix("/confirm") }), sent = try XCTUnwrap(asked.firstIndex { $0.method == "POST" && $0.path.hasSuffix("/changes") })
        XCTAssertLessThan(confirm, sent)
        XCTAssertEqual(asked[confirm].body, #"{"keyNumber":1}"#, "in a request of its own")
        try await others[0].phone.syncLater(others[0].id)
        let titles = try await others[0].phone.titles(others[0].id)
        XCTAssertEqual(titles, ["Lemon orzo"])
    }

    func testRemovalIsRepeatedAfterARestoreAndNeverConfirmed() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id), ben = try await person(others[0].phone, others[0].id)
        let backup = await routes.with(collection) { $0.state }
        try await ana.client.remove(ana.client.planRemoval(of: [ben], from: id), from: id)
        await routes.with(collection) { $0.restore(backup) }
        await routes.forgetAsked()
        try await ana.syncLater(id)
        let paths = await routes.paths
        XCTAssertFalse(paths.contains("POST confirm"))
        let sent = try XCTUnwrap(paths.firstIndex(of: "POST keys"))
        XCTAssertEqual(paths.prefix(sent), ["GET changes", "GET changes"], "it looks again right before")
        let members = await members(collection)
        XCTAssertFalse(members.contains(ben))
    }

    func testNeverConfirmsWithAChangePending() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id), ben = try await person(others[0].phone, others[0].id)
        let backup = await routes.with(collection) { $0.state }
        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        await routes.answer("/keys", nil)
        await assertFails(.unreachable) { try await ana.client.remove(plan, from: id) }
        await routes.with(collection) { $0.restore(backup) }
        await routes.forgetAsked()
        try await ana.syncLater(id)
        let confirms = await routes.count("/confirm"), keys = await routes.asked.first { $0.path.hasSuffix("/keys") }
        XCTAssertEqual(confirms, 0)
        XCTAssertTrue(keys?.body.contains(#""isRepeat":true"#) == true)
        let members = await members(collection)
        XCTAssertFalse(members.contains(ben))
    }

    /// Late replies can ask for a repeat that isn't needed.
    func testARefusedRepeatIsNoError() async throws {
        let (ana, id, others) = try await shared("Ben")
        let ben = try await person(others[0].phone, others[0].id)
        let late = try await page(ana, id)
        try await ana.client.remove(ana.client.planRemoval(of: [ben], from: id), from: id)
        await routes.forgetAsked()
        await routes.answer("/changes", late, late, late)
        await routes.answer("/keys", PretendRoutes.error(409, "old_key"))
        try await ana.syncLater(id)
        let keys = await routes.count("/keys"), entry = try await ana.entry(id)
        XCTAssertEqual(keys, 1)
        XCTAssertNil(entry.problem)
        XCTAssertEqual(entry.access.keyNumber, 2)
    }

    func testLeavingAndStoppingAreRepeatedFor14Days() async throws {
        let (ana, id, others) = try await shared("Ben")
        for (phone, its, end) in [(others[0].phone, others[0].id, "/leave"), (ana, id, try await collection(ana, id).text)] {
            await routes.answer(end, nil)
            try await phone.client.leave(its)
            let entry = try await phone.entry(its)
            XCTAssertEqual(entry.collection.status, end == "/leave" ? .left : .ended)
            // Off the phone, and still the server has to hear of it.
            try await phone.client.forget(its)
            phone.reopen()
            let shown = try await phone.client.all()
            XCTAssertTrue(shown.isEmpty)
            XCTAssertTrue(phone.files.isEmpty)
            await routes.forgetAsked()
            for _ in 0..<14 { clock.pass(86_400); await phone.client.syncAll(); await phone.client.syncAll() }
            var asked = await routes.count(end)
            XCTAssertEqual(asked, 14, "once a day")

            // The server is restored from before that: it starts again.
            clock.pass(86_400)
            await routes.answer(end, SharedReply(status: 204))
            await phone.client.syncAll()
            for _ in 0..<14 { clock.pass(86_400); await phone.client.syncAll() }
            XCTAssertEqual(phone.secrets.stored.count, 1)
            clock.pass(86_400)
            await phone.client.syncAll()
            XCTAssertEqual(phone.secrets.stored.count, 0)
            await routes.forgetAsked()
            clock.pass(86_400)
            await phone.client.syncAll()
            asked = await routes.count(end)
            XCTAssertEqual(asked, 0)
        }
    }

    func testNotFoundIsNoAnswerToAGoodbye() async throws {
        let (_, _, others) = try await shared("Ben")
        let (ben, his) = others[0]
        await routes.answer("/leave", PretendRoutes.error(404, "not_found"))
        try await ben.client.leave(his)
        try await ben.client.forget(his)
        for _ in 0..<20 {
            clock.pass(86_400)
            await routes.answer("/leave", PretendRoutes.error(404, "not_found"))
            await ben.client.syncAll()
        }
        XCTAssertEqual(ben.secrets.stored.count, 1, "the server never said that it's over")
    }

    // MARK: 6. Removing

    func testRemovingShowsWhoGoesFirst() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara")
        let collection = try await collection(ana, id), stranger = SharedID()
        let me = try await person(ana, id), ben = try await person(others[0].phone, others[0].id), cara = try await person(others[1].phone, others[1].id)
        await routes.with(collection) { _ = $0.state.members.insert(stranger) }
        await routes.forgetAsked()
        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        XCTAssertEqual(plan, SharedRemovalPlan(people: [ben], stays: [me, cara], leaves: [ben], strangers: [stranger], needsNewCollection: false))
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.strangers, [stranger])
        var paths = await routes.paths
        XCTAssertEqual(paths.suffix(2), ["POST pause", "GET changes"])

        // Without a yes, nothing happens.
        try await ana.syncLater(id)
        var members = await members(collection)
        XCTAssertEqual(members, [me, ben, cara, stranger])

        // Someone else has got in since it was shown.
        await routes.with(collection) { _ = $0.state.members.insert(SharedID()) }
        await assertFails(.changed) { try await ana.client.remove(plan, from: id) }
        paths = await routes.paths
        XCTAssertFalse(paths.contains("POST keys"))

        let next = try await ana.client.planRemoval(of: [ben], from: id)
        XCTAssertEqual(next.strangers.count, 2)
        await routes.answer("/keys", PretendRoutes.error(409, "changed")) // someone wrote something: again, by itself
        try await ana.client.remove(next, from: id)
        members = await self.members(collection)
        XCTAssertEqual(members, [me, cara])
    }

    /// As if every key had been used. The server hands them out, so that both sides agree.
    private func useEveryKey(_ ana: ClientPhone, _ id: UUID, with ben: SharedID) async throws {
        let collection = try await collection(ana, id)
        let access = try await ana.entry(id).access
        let keys = try (access.keyNumber..<SharedLimit.keys).reduce(access.change!.keys) { keys, _ in try keys.changed() }
        let full = try SharedKeyChange(keys: keys, members: [access.me.id, ben], attempt: 500)
        let message = try full.sealed(for: access.me.id, publicKey: access.me.publicKey, in: collection, by: access.me)
        await routes.with(collection) { $0.state.keyNumber = SharedLimit.keys; $0.state.keys[access.me.id] = message }
    }

    func testNoKeysLeftWhileEveryoneStays() async throws {
        let (ana, id, others) = try await shared("Ben"), collection = try await collection(ana, id)
        try await useEveryKey(ana, id, with: try await person(others[0].phone, others[0].id))
        for _ in 0..<5 {
            ana.reopen()
            await routes.with(collection) { $0.state.needsKeys = true }
            try await ana.syncLater(id, 60)
            let entry = try await ana.entry(id)
            XCTAssertEqual(entry.problem, .needsNewCollection)
        }
    }

    func testTooManyKeyChanges() async throws {
        let (ana, id, others) = try await shared("Ben")
        let ben = try await person(others[0].phone, others[0].id), collection = try await collection(ana, id)
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        let access = try await ana.entry(id).access
        try await useEveryKey(ana, id, with: ben)

        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        XCTAssertEqual(plan, SharedRemovalPlan(people: [ben], stays: [access.me.id], leaves: [ben], strangers: [], needsNewCollection: true))
        await assertFails(.needsNewCollection) { try await ana.client.remove(plan, from: id) }
        let members = await members(collection)
        XCTAssertEqual(members, [access.me.id])
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .needsNewCollection)
        // The person is told why, in plain words, each time they look and however often the app is opened.
        await assertFails(.needsNewCollection) { try await ana.client.invite(to: id) }
        for _ in 0..<5 {
            ana.reopen()
            await routes.with(collection) { $0.state.needsKeys = true }
            try await ana.syncLater(id, 60)
            let shown = SharedDisplay(try await ana.entry(id))
            XCTAssertEqual(shown.notice(isOnline: true)?.title, "Time for a new one")
            XCTAssertEqual(shown.notice(isOnline: true)?.way, .startAgain)
            XCTAssertTrue(shown.canChange)
        }

        let new = try await ana.client.startAgain(id, withDone: false)
        try await ana.client.sync(new)
        let titles = try await ana.titles(new)
        XCTAssertEqual(titles, ["Lemon orzo"])
    }

    func testNewKeysWhenSomeoneLeaves() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara")
        try await others[0].phone.client.leave(others[0].id)
        try await ana.syncLater(id)
        try await others[1].phone.client.sync(others[1].id)
        for (phone, its) in [(ana, id), others[1]] {
            let entry = try await phone.entry(its)
            XCTAssertEqual(entry.access.keyNumber, 2)
        }
    }

    /// Someone who has just joined and not said who they are yet must not be put out by that.
    func testNewcomersAreNotPutOutUnseen() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara")
        let collection = try await collection(ana, id), cara = try await person(others[1].phone, others[1].id), newcomer = SharedID()
        await routes.with(collection) { _ = $0.state.members.insert(newcomer) }
        try await others[0].phone.client.leave(others[0].id)
        try await ana.syncLater(id)
        var members = await members(collection)
        XCTAssertTrue(members.contains(newcomer))

        // Nor by finishing a removal. That still ends the other person's access.
        await routes.with(collection) { _ = $0.state.members.remove(newcomer) }
        let plan = try await ana.client.planRemoval(of: [cara], from: id)
        await routes.answer("/keys", nil)
        await assertFails(.unreachable) { try await ana.client.remove(plan, from: id) }
        await routes.with(collection) { _ = $0.state.members.insert(newcomer) }
        try await ana.syncLater(id)
        members = await self.members(collection)
        XCTAssertTrue(members.contains(newcomer))
        XCTAssertFalse(members.contains(cara))
    }

    /// Eve gets the keys and leaves before her phone has said who she is.
    func testNewKeysWhenSomeoneNobodySawLeaves() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id), eve = SharedID()
        await routes.with(collection) { $0.state.members.insert(eve); $0.state.members.remove(eve); $0.state.needsKeys = true }
        // An invite would hand out the keys that Eve has.
        await routes.answer("/keys", nil)
        await assertFails(.unreachable) { try await ana.client.sync(id) }
        await assertFails(.waiting) { try await ana.client.invite(to: id) }
        try await ana.syncLater(id)
        try await others[0].phone.syncLater(others[0].id)
        for (phone, its) in [(ana, id), others[0]] {
            let entry = try await phone.entry(its)
            XCTAssertEqual(entry.access.keyNumber, 2)
            XCTAssertNil(entry.problem)
        }
        // Once is enough.
        try await ana.syncLater(id)
        let number = try await ana.entry(id).access.keyNumber
        XCTAssertEqual(number, 2)
        _ = try await ana.client.invite(to: id)
    }

    /// Someone never says who they are, and that must not keep the keys as they are unnoticed.
    func testStrangersWhoHoldUpNewKeysAreShown() async throws {
        let (ana, id, others) = try await shared("Ben", "Zoe")
        let collection = try await collection(ana, id), stranger = SharedID()
        let me = try await person(ana, id), ben = try await person(others[0].phone, others[0].id)
        await routes.with(collection) { _ = $0.state.members.insert(stranger) }
        try await ana.client.sync(id)
        var entry = try await ana.entry(id)
        XCTAssertNil(entry.problem, "nobody has left yet")
        XCTAssertEqual(entry.strangers, [stranger])

        try await others[1].phone.client.leave(others[1].id)
        try await ana.syncLater(id)
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .strangersHoldUpKeys)
        XCTAssertEqual(entry.access.keyNumber, 1)
        await assertFails(.waiting) { try await ana.client.invite(to: id) }
        let invites = await routes.count("/invites"), bens = try await others[0].phone.entry(others[0].id)
        XCTAssertEqual(invites, 2, "only the first two")
        XCTAssertNil(bens.problem, "only the owner can do something about it")

        let plan = try await ana.client.planRemoval(of: entry.strangers, from: id)
        XCTAssertEqual(plan.strangers, [stranger])
        let paused = await routes.with(collection) { $0.state.paused }
        XCTAssertEqual(paused, [stranger])
        try await ana.client.remove(plan, from: id)
        entry = try await ana.entry(id)
        XCTAssertNil(entry.problem)
        XCTAssertEqual(entry.access.keyNumber, 2)
        let members = await members(collection)
        XCTAssertEqual(members, [me, ben])
    }

    /// If they do say who they are, the keys change by themselves.
    func testNewKeysOnceTheNewcomerIsKnown() async throws {
        let (ana, id, others) = try await shared("Ben")
        let guest = phone(), invite = try await ana.client.invite(to: id).invite
        let its = try await guest.client.join(invite, myName: "Cara", on: site)
        try await others[0].phone.client.leave(others[0].id)
        try await ana.syncLater(id)
        var entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .strangersHoldUpKeys)
        try await guest.client.sync(its)
        try await ana.syncLater(id)
        try await guest.syncLater(its)
        entry = try await ana.entry(id)
        XCTAssertNil(entry.problem)
        for number in [entry.access.keyNumber, try await guest.entry(its).access.keyNumber] { XCTAssertEqual(number, 2) }
    }

    /// There are only so many key changes, and a server that always asks mustn't use them up.
    func testAServerThatKeepsAskingForNewKeys() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id)
        func ask() async { await routes.with(collection) { $0.state.needsKeys = true } }
        for time in 0..<30 {
            await ask()
            if time == 10 { ana.reopen() } // it's remembered
            try await ana.syncLater(id, 60)
        }
        var entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 1 + SharedClient.askedKeyChangesPerDay)
        XCTAssertEqual(entry.problem, .newKeysLate)
        await assertFails(.waiting) { try await ana.client.invite(to: id) }
        try await ana.add("Still works", to: id)
        try await ana.syncLater(id, 60)
        try await others[0].phone.syncLater(others[0].id, 60)
        let titles = try await others[0].phone.titles(others[0].id)
        XCTAssertEqual(titles, ["Still works"])

        // Someone this phone knows is another matter.
        try await others[0].phone.client.leave(others[0].id)
        try await ana.syncLater(id, 60)
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 2 + SharedClient.askedKeyChangesPerDay)
        XCTAssertNil(entry.problem)

        await ask()
        try await ana.syncLater(id, 86_400)
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 3 + SharedClient.askedKeyChangesPerDay, "the next day it's believed again")
        XCTAssertNil(entry.problem)
        _ = try await ana.client.invite(to: id)
    }

    /// Whoever the server lists, the owner is in. Leaving them out is no reason for new keys.
    func testAServerThatLeavesOutTheOwner() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id), owner = try await ana.entry(id).access.me.id, ben = try await person(others[0].phone, others[0].id)
        await routes.with(collection) { $0.state.unlisted = [owner] }
        for _ in 0..<20 { try await ana.syncLater(id, 60) }
        var entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 1)
        for _ in 0..<20 {
            await routes.with(collection) { $0.state.needsKeys = true }
            try await ana.syncLater(id, 60)
        }
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 1 + SharedClient.askedKeyChangesPerDay)
        XCTAssertEqual(entry.problem, .newKeysLate)
        XCTAssertEqual(Set(entry.collection.members(for: entry.access).map(\.id)), [owner, ben], "and everyone is still in")
    }

    /// Somebody writes at just the wrong moment.
    func testNewKeysThatArePutOff() async throws {
        let (ana, id, others) = try await shared("Ben", "Zoe")
        let changed = PretendRoutes.error(409, "changed")
        try await others[1].phone.client.leave(others[1].id)
        await routes.answer("/keys", changed, changed, changed)
        try await ana.syncLater(id)
        var entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 2, "tried again at once")
        XCTAssertNil(entry.problem)

        try await others[0].phone.client.leave(others[0].id)
        await routes.answer("/keys", Array(repeating: changed, count: 12))
        for time in 1...3 {
            await assertFails(.changed) { try await ana.syncLater(id) }
            entry = try await ana.entry(id)
            XCTAssertEqual(entry.problem, time < 3 ? nil : .newKeysLate)
        }
        try await ana.syncLater(id)
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 3)
        XCTAssertNil(entry.problem)

        // It counts from the start the next time, and trying again doesn't use up what's allowed in a day.
        await routes.with(try await collection(ana, id)) { $0.state.needsKeys = true }
        await routes.answer("/keys", changed, changed, changed, changed)
        await assertFails(.changed) { try await ana.syncLater(id) }
        entry = try await ana.entry(id)
        XCTAssertNil(entry.problem)
        XCTAssertEqual(entry.access.keyNumber, 3)
        try await ana.syncLater(id)
        for number in 4...6 {
            entry = try await ana.entry(id)
            XCTAssertEqual(entry.access.keyNumber, number)
            await routes.with(try await collection(ana, id)) { $0.state.needsKeys = true }
            try await ana.syncLater(id, 60)
        }
        entry = try await ana.entry(id)
        XCTAssertEqual(entry.access.keyNumber, 6, "three, and then it waits")
    }

    /// Nearly everyone who hasn't said who they are has only just joined.
    func testStrangersAreLateAfterADay() async throws {
        let (ana, id, _) = try await shared("Ben")
        let collection = try await collection(ana, id), stranger = SharedID()
        await routes.with(collection) { _ = $0.state.members.insert(stranger) }
        try await ana.syncLater(id)
        var shown = SharedDisplay(try await ana.entry(id))
        XCTAssertEqual(shown.strangers, [stranger])
        XCTAssertEqual(shown.lateStrangers, [])
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "Someone just joined")
        XCTAssertNil(shown.notice(isOnline: true)?.way)
        ana.reopen()
        try await ana.syncLater(id, 86_400)
        shown = SharedDisplay(try await ana.entry(id))
        XCTAssertEqual(shown.lateStrangers, [stranger])
        XCTAssertEqual(shown.notice(isOnline: true)?.way, .seePeople)
        await routes.with(collection) { _ = $0.state.members.remove(stranger) }
        try await ana.syncLater(id)
        shown = SharedDisplay(try await ana.entry(id))
        XCTAssertEqual(shown.lateStrangers, [])
        guard case .pass(let pass)? = ana.secrets.stored.first else { return XCTFail("no pass") }
        XCTAssertEqual(pass.strangersSince, [:], "nobody to remember")
    }

    // MARK: Starting one's own

    /// The owner has lost their phone, so nobody can invite or remove any more.
    func testAnyoneCanStartTheirOwn() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara")
        let (ben, his) = others[0]
        try await ana.client.setInfo(id, view: "looks", doneWord: "Cooked")
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        try await ben.client.sync(his)
        let before = try await ben.entry(his), orzo = try XCTUnwrap(before.collection.saves(for: before.access).first)
        try await ben.client.write(.done(orzo.id, true, at: clock.now), to: his)
        try await ben.add("Tacos", to: his) // not sent yet
        let old = try await ben.entry(his)

        await routes.forgetAsked()
        let own = try await ben.client.startOwn(from: his, withDone: false, on: site)
        let asked = await routes.asked.count
        XCTAssertEqual(asked, 0, "it needs no one")
        ben.reopen()
        let entry = try await ben.entry(own)
        XCTAssertTrue(entry.access.isOwner)
        XCTAssertEqual(entry.collection.info(for: entry.access), .info(name: "Dinners", view: "looks", doneWord: "Cooked"))
        XCTAssertEqual(entry.collection.members(for: entry.access).map(\.name), ["Ben"])
        let saves = entry.collection.saves(for: entry.access)
        XCTAssertEqual(Set(saves.map { "\($0.content.title) \($0.isDone)" }), ["Lemon orzo false", "Tacos false"], "what's ticked off stays behind, unless they say so")
        XCTAssertTrue(Set(saves.map(\.id)).isDisjoint(with: old.collection.saves(for: old.access).map(\.id)))
        XCTAssertNotEqual(entry.access.collection, old.access.collection)
        XCTAssertNotEqual(entry.access.me.id, old.access.me.id)
        let tokens = Set(ben.secrets.stored.compactMap { if case .pass(let pass) = $0 { pass.token.text } else { nil } })
        XCTAssertEqual(tokens.count, 2)
        let after = try await ben.entry(his)
        XCTAssertEqual(after.collection, old.collection, "nothing happens to the old one")
        let ticked = try await ben.entry(ben.client.startOwn(from: his, withDone: true, on: site))
        let done = ticked.collection.saves(for: ticked.access).filter(\.isDone)
        XCTAssertEqual(done.map(\.content.title), ["Lemon orzo"])
        XCTAssertEqual(done.map(\.doneAt), [nil], "but not when")

        // Now Ben invites.
        try await ben.client.sync(own)
        let guest = phone(), hers = try await join(guest, "Cara", ben, own), titles = try await guest.titles(hers)
        XCTAssertEqual(Set(titles), ["Lemon orzo", "Tacos"])
    }

    func testStartingOnesOwnWhenTheOldOneIsOver() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara", "Dan", "Eve")
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        for (phone, its) in others { try await phone.client.sync(its) }
        let ben = try await person(others[0].phone, others[0].id)
        try await ana.client.remove(ana.client.planRemoval(of: [ben], from: id), from: id)
        await assertFails(.removed) { try await others[0].phone.syncLater(others[0].id) }
        try await others[1].phone.client.leave(others[1].id)
        await routes.answer("/changes", SharedReply(status: 404))
        await assertFails(.notFound) { try await others[2].phone.syncLater(others[2].id) }
        try await ana.client.leave(id)
        await assertFails(.ended) { try await others[3].phone.syncLater(others[3].id) }
        for (phone, its) in others {
            let own = try await phone.client.startOwn(from: its, withDone: false, on: site), titles = try await phone.titles(own)
            XCTAssertEqual(titles, ["Lemon orzo"])
            try await phone.client.sync(own)
            _ = try await phone.client.invite(to: own)
        }
    }

    /// A backup brings the file to a new phone, but not the keys.
    func testStartingOnesOwnWithoutTheKeys() async throws {
        let (ana, id, _) = try await shared("Ben")
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        let old = try await collection(ana, id)
        try ana.secrets.set(nil, for: id.uuidString)
        ana.reopen()
        let own = try await ana.client.startOwn(fromWithoutKeys: old, withDone: false, myName: "Ana", on: site)
        try await ana.client.sync(own)
        ana.reopen()
        let entry = try await ana.entry(own), without = await ana.client.withoutKeys
        XCTAssertEqual(entry.collection.saves(for: entry.access).map(\.content.title), ["Lemon orzo"])
        XCTAssertTrue(entry.access.isOwner)
        XCTAssertNotEqual(entry.collection.id, old)
        XCTAssertEqual(without.map(\.id), [old])
        do { _ = try await ana.client.startOwn(fromWithoutKeys: SharedID(), withDone: false, myName: "Ana", on: site); XCTFail("it worked") } catch {}
    }

    func testAFailedCopyLeavesNothing() async throws {
        let (_, _, others) = try await shared("Ben")
        let (ben, his) = others[0]
        try await ben.add("Tacos", to: his)
        // The new keys are stored, the new collection too, and then the phone is full.
        let writes = PretendSwitch()
        var store = SharedStore(directory: ben.directory)
        let write = store.write
        let counted = Counter()
        store.write = { data, url in
            if !writes.isOn, counted.next() > 1 { throw SharedFailure.failed }
            try write(data, url)
        }
        let client = SharedClient(store: store, secrets: ben.secrets, transport: routes, isOn: { true }, now: { [clock] in clock.now })
        _ = try await client.all()
        writes.isOn = false
        await assertFails(.failed) { try await client.startOwn(from: his, withDone: false, on: site) }
        let ids = try await client.all().map(\.id)
        XCTAssertEqual(ids, [his])
        XCTAssertEqual(ben.secrets.stored.count, 1)
        XCTAssertEqual(ben.files.count, 1)
    }

    // MARK: 7. Refused keys

    func testRefusedKeysAreShown() async throws {
        let (ana, id, others) = try await shared("Ben")
        let collection = try await collection(ana, id), ben = try await person(others[0].phone, others[0].id)
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        try await ana.client.remove(ana.client.planRemoval(of: [ben], from: id), from: id)
        // The server is restored, and another of the owner's phones makes keys that don't follow the ones here.
        let access = try await ana.entry(id).access
        let other = try SharedKeyChange(keys: SharedKeys().changed().changed(), members: [access.me.id, ben], attempt: 9)
        let message = try other.sealed(for: access.me.id, publicKey: access.me.publicKey, in: collection, by: access.me)
        await routes.with(collection) { $0.state.keyNumber = 3; $0.state.keys = [access.me.id: message]; $0.state.members.insert(ben) }
        try await ana.add("Tacos", to: id)
        var problems: [SharedEntry.Problem?] = []
        for _ in 0..<4 {
            await assertFails(.waiting) { try await ana.syncLater(id) }
            ana.reopen()
            problems.append(try await ana.entry(id).problem)
        }
        XCTAssertEqual(problems, [nil, nil, nil, .keysRefused], "only when it lasts")
        let entry = try await ana.entry(id)
        XCTAssertEqual(entry.collection.saves(for: entry.access).count, 2, "what was written is still here")

        let new = try await ana.client.startAgain(id, withDone: false)
        let titles = try await ana.titles(new), members = await members(collection), newID = try await self.collection(ana, new)
        XCTAssertEqual(Set(titles), ["Lemon orzo", "Tacos"])
        XCTAssertFalse(members.contains(ben), "whoever was removed loses their access first")
        XCTAssertNotEqual(newID, collection)
    }

    // MARK: 8. Waiting

    func testWaitsAsLongAsTheServerSays() async throws {
        let (ana, id, _) = try await shared()
        await routes.answer("/changes", PretendRoutes.error(429, "slow_down", retryAfter: "3600"))
        await assertFails(.slowDown) { try await ana.client.sync(id) }
        await routes.forgetAsked()
        for _ in 0..<59 {
            clock.pass(60)
            try await ana.client.sync(id)
            await ana.client.connectionReturned()
        }
        await assertFails(.later) { try await ana.client.planRemoval(of: [], from: id) }
        var asked = await routes.asked.count
        XCTAssertEqual(asked, 0)
        clock.pass(61)
        try await ana.client.sync(id)
        asked = await routes.asked.count
        XCTAssertGreaterThan(asked, 0)

        let now = Date(timeIntervalSince1970: 784_111_777)
        XCTAssertEqual(SharedReply(status: 503, retryAfter: "Sun, 06 Nov 1994 08:50:37 GMT").wait(now), 60)
        XCTAssertEqual(SharedReply(status: 503, retryAfter: "99999999").wait(now), 86_400)
        XCTAssertEqual(SharedReply(status: 503, retryAfter: "-5").wait(now), 0)
        XCTAssertNil(SharedReply(status: 503, retryAfter: "soon").wait(now))
    }

    func testWaitsLongerAfterEachFailure() async throws {
        let (ana, id, _) = try await shared()
        await routes.answer("/changes", nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)
        await routes.forgetAsked()
        var times: [Date] = []
        while times.count < 10 {
            try? await ana.client.sync(id)
            if await routes.asked.count > times.count { times.append(clock.now) }
            clock.pass(10)
        }
        let waits = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
        XCTAssertGreaterThanOrEqual(waits[0], 40)
        for (next, wait) in zip(waits.dropFirst(), waits.prefix(6)) { XCTAssertGreaterThan(next, wait) }
        XCTAssertGreaterThanOrEqual(waits.last!, 3600)
        XCTAssertLessThanOrEqual(waits.last!, 4510)

        // Being offline wasn't the server's doing.
        await ana.client.connectionReturned()
        let asked = await routes.asked.count
        XCTAssertGreaterThan(asked, 10)
    }

    func testStaysWellUnderTheLimit() async throws {
        let (ana, id, _) = try await shared()
        let collection = try await collection(ana, id)
        for index in 0..<100 { try await ana.add("Save \(index)", to: id) }
        try await ana.client.sync(id)
        await routes.with(collection) { $0.pageSize = 1 }
        clock.pass(60)
        // Everything has to come again, one at a time.
        for file in ana.files { try FileManager.default.removeItem(at: file) }
        ana.reopen()
        var most = 0
        for _ in 0..<8 {
            await routes.forgetAsked()
            for _ in 0..<6 { try? await ana.client.sync(id); clock.pass(10) }
            most = max(most, await routes.asked.count)
        }
        XCTAssertEqual(most, 20)
        let count = try await ana.titles(id).count
        XCTAssertEqual(count, 100, "and it gets there")
    }

    func testAServerThatSendsNothingNew() async throws {
        let (ana, id, _) = try await shared()
        let entry = try await ana.entry(id), last = entry.collection.position
        let page = SharedServer.Reply(run: entry.collection.run!, keyNumber: 1, keys: nil, after: last, last: last, hasMore: true, isFull: false, isWaiting: false,
                                      members: [entry.access.me.id], changes: [])
        await routes.answer("/changes", SharedReply(status: 200, body: try JSONEncoder().encode(page)))
        await routes.forgetAsked()
        await assertFails(.busy) { try await ana.client.sync(id) }
        clock.pass(20)
        try await ana.client.sync(id)
        let asked = await routes.asked.count
        XCTAssertEqual(asked, 1)
    }

    // MARK: 9. Each answer

    func testOldKeyMeansFetchAndEncryptAgain() async throws {
        let (ana, id, others) = try await shared("Ben", "Cara")
        let (cara, hers) = others[1]
        let ben = try await person(others[0].phone, others[0].id), collection = try await collection(ana, id)
        try await cara.add("Tacos", to: hers)
        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        await routes.forgetAsked()
        // Between Cara's fetching and sending, the keys change.
        let removal = Once { try? await ana.client.remove(plan, from: id) }
        let client = cara.another(Between(routes) { request in if request.method == "POST" { await removal.run() } })
        try await client.sync(hers)
        let record = await routes.with(collection) { $0.state.slots.values.first { $0.record.kind == .save }?.record }
        XCTAssertEqual(record?.keyNumber, 2)
        let sent = await routes.asked.filter { $0.method == "POST" && $0.path.hasSuffix("/changes") }.count
        XCTAssertEqual(sent, 2)
    }

    func testWaitingAndPausedMeanLater() async throws {
        for code in ["waiting", "paused"] {
            let (_, _, others) = try await shared("Ben")
            let (ben, his) = others[0]
            try await ben.add("Tacos", to: his)
            await routes.answer("/changes", try await page(ben, his), PretendRoutes.error(409, code))
            await assertFails(SharedFailure(rawValue: code)!) { try await ben.client.sync(his) }
            var entry = try await ben.entry(his)
            XCTAssertTrue(entry.collection.notShared.isEmpty)
            XCTAssertEqual(entry.collection.outbox.count, 1)
            try await ben.syncLater(his)
            entry = try await ben.entry(his)
            XCTAssertEqual(entry.collection.outbox.count, 0)
        }
    }

    func testRefusedChangesStayVisible() async throws {
        for code in ["full", "not_allowed", "bad_record"] {
            let (_, _, others) = try await shared("Ben")
            let (ben, his) = others[0]
            try await ben.add("Tacos", to: his)
            try await ben.add("Soup", to: his)
            await routes.answer("/changes", try await page(ben, his), SharedReply(status: 200, body: Data(#"{"accepted":0,"refused":"\#(code)","number":3}"#.utf8)))
            try await ben.client.sync(his)
            var entry = try await ben.entry(his)
            XCTAssertEqual(entry.collection.notShared.count, 1, code)
            XCTAssertTrue(entry.collection.outbox.allSatisfy(\.isRefused), "the other one went")
            XCTAssertEqual(Set(entry.collection.saves(for: entry.access).map(\.content.title)), ["Tacos", "Soup"])
            try await ben.client.tryAgain(his)
            try await ben.syncLater(his)
            entry = try await ben.entry(his)
            XCTAssertTrue(entry.collection.outbox.isEmpty)
        }
    }

    func testNoRoomMeansTheRestLater() async throws {
        let (_, _, others) = try await shared("Ben")
        let (ben, his) = others[0]
        try await ben.add("Tacos", to: his)
        await routes.answer("/changes", try await page(ben, his), SharedReply(status: 200, body: Data(#"{"accepted":0,"number":3}"#.utf8)))
        await assertFails(.busy) { try await ben.client.sync(his) }
        let entry = try await ben.entry(his)
        XCTAssertTrue(entry.collection.notShared.isEmpty)
        XCTAssertEqual(entry.collection.outbox.count, 1)
    }

    func testEveryCodeNeedsItsOwnStatus() {
        XCTAssertEqual(SharedFailure(PretendRoutes.error(409, "old_key")), .oldKey)
        XCTAssertEqual(SharedFailure(PretendRoutes.error(409, "full")), .full)
        XCTAssertEqual(SharedFailure(PretendRoutes.error(429, "too_many_started")), .tooManyStarted)
        XCTAssertEqual(SharedFailure(SharedReply(status: 429)), .slowDown)
        XCTAssertEqual(SharedFailure(SharedReply(status: 503)), .busy)
        XCTAssertEqual(SharedFailure(SharedReply(status: 302)), .failed)
        XCTAssertEqual(SharedFailure(PretendRoutes.error(404, "removed")), .notFound)
        XCTAssertEqual(SharedFailure(PretendRoutes.error(410, "off")), .failed)
    }

    // MARK: 10. A new identity each time

    func testEveryMembershipHasItsOwnIdentityAndToken() async throws {
        let (ana, id, _) = try await shared()
        let other = try await ana.client.start(name: "Trips", myName: "Ana", on: site)
        let ben = phone()
        let first = try await join(ben, "Ben", ana, id), old = try await person(ben, first)
        try await ana.syncLater(id)
        try await ana.client.remove(ana.client.planRemoval(of: [old], from: id), from: id)
        let second = try await join(ben, "Ben", ana, id), new = try await person(ben, second)
        let one = try await person(ana, id), two = try await person(ana, other)
        XCTAssertEqual(Set([one, two, old, new]).count, 4)
        let passes = (ana.secrets.stored + ben.secrets.stored).compactMap { if case .pass(let pass) = $0 { pass } else { nil } }
        XCTAssertEqual(Set(passes.map(\.token.text)).count, 4)
    }

    func testLostAnswerToAStartIsAskedForWithTheSameIdentityAndNotOften() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Dinners", myName: "Ana", on: site)
        await routes.answer("shared", SharedReply(status: 502), nil, nil, nil, nil, nil, nil)
        for _ in 0..<(24 * 12) {
            ana.reopen() // also when the app is opened all the time
            try? await ana.client.sync(id)
            clock.pass(300)
        }
        let asked = await routes.asked.filter { $0.path == "shared" }.map { (try? JSONSerialization.jsonObject(with: Data($0.body.utf8))) as? [String: String] }
        XCTAssertGreaterThanOrEqual(asked.count, 3)
        XCTAssertLessThanOrEqual(asked.count, 5)
        XCTAssertEqual(Set(asked).count, 1)

        // Without a connection nothing was sent, so nothing has to wait.
        let trips = try await ana.client.start(name: "Trips", myName: "Ana", on: site), feature = ana.feature, clock = clock
        let offline = SharedClient(store: SharedStore(directory: ana.directory), secrets: ana.secrets, transport: Offline(), isOn: { feature.isOn }, now: { clock.now })
        await assertFails(.offline) { try await offline.sync(trips) }
        await routes.stopAnswering()
        ana.reopen()
        try await ana.client.sync(trips)
        let entry = try await ana.entry(trips)
        XCTAssertTrue(entry.isStarted)
    }

    func testTooManyStartedMeansNextMonth() async throws {
        let ana = phone(), id = try await ana.client.start(name: "Dinners", myName: "Ana", on: site)
        await routes.answer("shared", PretendRoutes.error(429, "too_many_started"))
        await assertFails(.tooManyStarted) { try await ana.client.sync(id) }
        ana.reopen()
        var entry = try await ana.entry(id)
        XCTAssertEqual(entry.problem, .tooManyStarted)
        for _ in 0..<16 { clock.pass(86_400); await ana.client.syncAll() } // the clock starts on 15 January 2027
        var asked = await routes.count("shared")
        XCTAssertEqual(asked, 1)
        clock.pass(86_400)
        await ana.client.syncAll()
        asked = await routes.count("shared")
        XCTAssertEqual(asked, 2)
        entry = try await ana.entry(id)
        XCTAssertNil(entry.problem)
        XCTAssertTrue(entry.isStarted)
    }

    func testLostAnswerToAJoinIsAskedForWithTheSameIdentity() async throws {
        let (ana, id, _) = try await shared()
        let invite = try await ana.client.invite(to: id).invite, ben = phone(), order = Order()
        await routes.watch { [secrets = ben.secrets] path in if path.hasSuffix("/accept") { order.add("\(secrets.stored.count) stored") } }
        await routes.loseAnswer(to: "/accept")
        await assertFails(.unreachable) { try await ben.client.join(invite, myName: "Ben", on: site) }
        ben.reopen()
        clock.pass(4600)
        await ben.client.syncAll()
        XCTAssertEqual(order.list, ["1 stored", "1 stored"], "before the server hears of it")
        let entries = try await ben.client.all()
        XCTAssertEqual(entries.count, 1)
        let sent = await routes.asked.filter { $0.path.hasSuffix("/accept") }.map { (try? JSONSerialization.jsonObject(with: Data($0.body.utf8))) as? [String: String] }
        XCTAssertEqual(sent.count, 2)
        XCTAssertNotNil(sent[0])
        XCTAssertEqual(sent[0], sent[1])

        // The same when the person taps Join again, instead of being told that someone used the invite.
        await routes.watch { _ in }
        let other = try await ana.client.invite(to: id).invite, dan = phone()
        await routes.loseAnswer(to: "/accept")
        await assertFails(.unreachable) { try await dan.client.join(other, myName: "Dan", on: site) }
        _ = try await dan.client.join(other, myName: "Dan", on: site)
        let dans = try await dan.client.all()
        XCTAssertEqual(dans.count, 1)

        // If it can't be stored, it isn't sent.
        let next = try await ana.client.invite(to: id).invite, cara = phone()
        _ = try await cara.client.all()
        cara.secrets.isLocked = true
        await routes.forgetAsked()
        do { _ = try await cara.client.join(next, myName: "Cara", on: site); XCTFail("it worked") } catch {}
        let asked = await routes.asked.count
        XCTAssertEqual(asked, 0)
    }

    func testAnInviteCantReplaceWhatIsHere() async throws {
        let (ana, id, _) = try await shared("Ben")
        let own = try await ana.client.invite(to: id).invite
        await assertFails(.ownInvite) { try await ana.client.look(own, on: site) }
        await assertFails(.ownInvite) { try await ana.client.join(own, myName: "Ana", on: site) }

        // Someone who knows the collection's ID makes an invite that says it's for that collection.
        let before = try await ana.entry(id).access, trap = SharedInvite(), me = SharedIdentity()
        let welcome = SharedWelcome(collection: before.collection, owner: me.id, change: try SharedKeyChange(keys: SharedKeys(), members: [me.id]))
        await routes.answer("/accept", SharedReply(status: 200, body: try JSONEncoder().encode(["welcome": trap.seal(welcome)])))
        await assertFails(.alreadyIn) { try await ana.client.join(trap, myName: "Ana", on: site) }
        let after = try await ana.client.all()
        XCTAssertEqual(after.map(\.access.owner), [before.owner])
        XCTAssertEqual(after.map(\.access.change), [before.change])
    }

    // MARK: 11. Invites

    func testTheSecretComesAfterTheHash() throws {
        let invite = SharedInvite(), secret = invite.code.split(separator: ".")[1], id = invite.id.text
        let link = try XCTUnwrap(invite.link(on: site))
        XCTAssertEqual(link.absoluteString, "https://share.example/j/\(id)#\(secret)")
        XCTAssertEqual(link.fragment, String(secret))
        XCTAssertEqual(SharedInvite(link.absoluteString, on: site), invite)
        XCTAssertEqual(SharedInvite(" \(invite.code)\n", on: site), invite)
        for bad in ["https://other.example/j/\(id)#\(secret)", "http://share.example/j/\(id)#\(secret)", "https://share.example/j/\(id)?a=1#\(secret)",
                    "https://share.example/x/\(id)#\(secret)", "https://a@share.example/j/\(id)#\(secret)", "https://share.example/j/\(id)#", "#", ""] {
            XCTAssertNil(SharedInvite(bad, on: site), bad)
        }
        XCTAssertNil(invite.link(on: URL(string: "http://share.example")!))
    }

    func testLookingJoinsNothingAndTheSecretIsNeverSent() async throws {
        let (ana, id, _) = try await shared()
        let collection = try await collection(ana, id), invite = try await ana.client.invite(to: id).invite, ben = phone()
        let greeting = try await ben.client.look(invite, on: site)
        XCTAssertEqual(greeting, SharedGreeting(name: "Dinners", ownerName: "Ana"))
        XCTAssertTrue(ben.secrets.stored.isEmpty)
        var count = await members(collection).count
        XCTAssertEqual(count, 1)
        _ = try await ben.client.join(invite, myName: "Ben", on: site)
        count = await members(collection).count
        XCTAssertEqual(count, 2)

        let secret = String(invite.code.split(separator: ".")[1]), standard = invite.secret.base64EncodedString()
        for asked in await routes.asked {
            XCTAssertFalse((asked.path + asked.body + asked.query.description).contains(secret), asked.method)
            XCTAssertFalse(asked.body.replacingOccurrences(of: "\\/", with: "/").contains(standard))
        }
        await assertFails(.used) { try await self.phone().client.join(invite, myName: "Cara", on: site) }
    }

    // MARK: 12. Nothing in logs, and tokens only where they belong

    func testNothingSecretIsPrinted() async throws {
        let (ana, id, _) = try await shared()
        let invite = try await ana.client.invite(to: id).invite, entry = try await ana.entry(id)
        guard case .pass(let pass)? = ana.secrets.stored.first else { return XCTFail("nothing stored") }
        let join = SharedJoin(file: UUID(), server: site, token: pass.token, me: pass.access.me, invite: invite, myName: "Ana", at: Date())
        let things: [Any] = [pass, pass.token, join, SharedKeychainItem.pass(pass), entry, entry.collection, entry.collection.id, invite,
                             SharedRequest.fetch(pass, entry.collection), try SharedRequest.accept(join)]
        let secrets = [pass.token.text, pass.access.collection.text, pass.access.me.id.text, invite.id.text, invite.code, invite.joinToken.base64URL, "Dinners", "share.example"]
        for thing in things {
            var dumped = ""
            dump(thing, to: &dumped)
            let text = "\(thing) \(String(reflecting: thing)) \(dumped)"
            for secret in secrets { XCTAssertFalse(text.contains(secret), "\(type(of: thing))") }
        }
        // And there's no code that would.
        let folders = [kit.appendingPathComponent("Sources/ShareMeKit/Shared")] + ["ShareMe/Services", "ShareExtension"].map(root.appendingPathComponent)
        for folder in folders where FileManager.default.fileExists(atPath: folder.path) {
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix("Shared") {
                let code = try String(contentsOf: file, encoding: .utf8)
                for word in ["print(", "NSLog", "os_log", "Logger(", "dump("] { XCTAssertFalse(code.contains(word), file.lastPathComponent) }
            }
        }
    }

    func testTokensGoOnlyInTheHeaderToTheirOwnServer() async throws {
        let (ana, id, others) = try await shared("Ben")
        try await ana.add("Lemon orzo", to: id)
        try await ana.client.sync(id)
        try await others[0].phone.client.leave(others[0].id)
        guard case .pass(let pass)? = ana.secrets.stored.first else { return XCTFail("nothing stored") }
        for asked in await routes.asked {
            XCTAssertEqual(asked.server, site)
            let isNew = asked.path == "shared" || asked.path.hasPrefix("join/")
            XCTAssertEqual(asked.token == nil, isNew, asked.method)
            XCTAssertFalse((asked.path + asked.query.description + (isNew ? "" : asked.body)).contains(pass.token.text))
        }

        let request = try SharedRequest.fetch(pass, SharedCollection(pass.access, device: SharedID())).urlRequest(to: site)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + pass.token.text)
        for server in ["http://share.example", "ftp://share.example", "https://a:b@share.example", "http://localhost.example"] {
            XCTAssertThrowsError(try SharedRequest.goodbye(pass).urlRequest(to: URL(string: server)!), server)
        }
        XCTAssertNoThrow(try SharedRequest.goodbye(pass).urlRequest(to: URL(string: "http://127.0.0.1:8080")!))
    }

    // MARK: 13. What others write

    func testLinksAndPicturesFromOthers() async throws {
        let (ana, id, others) = try await shared("Ben")
        let (ben, his) = others[0]
        let picture = "https://i.ytimg.com/vi/abc/hq.jpg"
        // Written by a phone that checks nothing.
        for (index, url) in ["javascript:alert(1)", "tel:123", "file:///etc/passwd", "shareme://x", "https://example.com/recipe"].enumerated() {
            var content = SharedContent(ParsedItem(category: .idea, title: "Save \(index)", platform: .web))
            content.url = URL(string: url)
            content.imageURL = URL(string: picture)
            try await ben.client.pretend(his) { [content] collection in
                collection.lastCount += 1
                collection.outbox.append(SharedChange(record: .save(SharedID(), content), installation: collection.installation, count: collection.lastCount))
            }
        }
        try await ben.client.sync(his)
        try await ana.add("Mine", to: id, picture: picture)
        try await ana.client.sync(id)
        var entry = try await ana.entry(id)
        let saves = entry.collection.saves(for: entry.access)
        XCTAssertEqual(saves.count, 6)
        XCTAssertEqual(saves.compactMap(\.content.url).map(\.absoluteString), ["https://example.com/recipe"])
        XCTAssertEqual(saves.filter { $0.content.imageURL != nil }.count, 6)
        XCTAssertEqual(saves.filter { entry.collection.picture(for: $0, entry.access) != nil }.map(\.content.title), ["Mine"])
        try await ana.client.showPictures(true, in: id)
        ana.reopen()
        entry = try await ana.entry(id)
        XCTAssertEqual(saves.filter { entry.collection.picture(for: $0, entry.access) != nil }.count, 6)
    }

    // MARK: 14. Where this phone is

    func testEveryFetchSaysWhereThisPhoneIs() async throws {
        let (ana, id, _) = try await shared()
        await routes.forgetAsked()
        try await ana.client.pretend(id) { ($0.forgotten, $0.serverRun) = (7, "a+b/c&d=é") }
        let entry = try await ana.entry(id)
        await routes.answer("/changes", PretendRoutes.error(500, "failed"))
        try? await ana.client.sync(id)
        try await ana.syncLater(id)
        let asked = await routes.asked.filter { $0.method == "GET" }
        XCTAssertGreaterThan(asked.count, 1)
        XCTAssertEqual(asked[0].query, ["after": String(entry.collection.position), "run": "a+b/c&d=é", "forgotten": "7"])
        for one in asked { XCTAssertEqual(Set(one.query.keys), ["after", "run", "forgotten"]) }

        guard case .pass(let pass)? = ana.secrets.stored.first else { return XCTFail("nothing stored") }
        let query = try XCTUnwrap(SharedRequest.fetch(pass, entry.collection).urlRequest(to: site).url?.query)
        XCTAssertTrue(query.hasSuffix("&forgotten=7&run=a%2Bb/c%26d%3D%C3%A9"), query)
    }

    // MARK: Helpers

    private var kit: URL { (0..<3).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }
    private var root: URL { kit.deletingLastPathComponent() }

    /// What the server would say now.
    private func page(_ phone: ClientPhone, _ id: UUID) async throws -> SharedReply {
        let entry = try await phone.entry(id), me = entry.access.me.id, after = entry.collection.position
        return SharedReply(status: 200, body: try await routes.with(entry.collection.id) { server in Result { try JSONEncoder().encode(server.reply(for: me, after: after)!) } }.get())
    }
}

final class Order: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var list: [String] { lock.withLock { items } }
    func add(_ item: String) { lock.withLock { items.append(item) } }
}

actor Once {
    private var work: (@Sendable () async -> Void)?
    init(_ work: @escaping @Sendable () async -> Void) { self.work = work }
    func run() async {
        let now = work
        work = nil
        await now?()
    }
}

struct Offline: SharedTransport {
    func send(_ request: SharedRequest, to server: URL) async throws -> SharedReply { throw SharedFailure.offline }
}

/// Does something just before a request arrives.
struct Between: SharedTransport {
    let transport: any SharedTransport
    let work: @Sendable (SharedRequest) async -> Void
    init(_ transport: any SharedTransport, _ work: @escaping @Sendable (SharedRequest) async -> Void) { (self.transport, self.work) = (transport, work) }
    func send(_ request: SharedRequest, to server: URL) async throws -> SharedReply {
        await work(request)
        return try await transport.send(request, to: server)
    }
}

extension SharedClient {
    func pretend(_ id: UUID, _ work: @Sendable (inout SharedCollection) -> Void) throws { try change(id) { collection, _ in work(&collection) } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}
