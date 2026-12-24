import XCTest
@testable import ShareMeKit

final class SharedCryptoTests: XCTestCase {
    private let collection = SharedID(), save = SharedID(), installation = SharedID()
    private let keys = SharedKeys()
    private let ana = SharedIdentity(), ben = SharedIdentity()
    private let orzo = SharedContent(ParsedItem(category: .recipe, title: "Lemon orzo", platform: .instagram))

    private func sealed(_ record: SharedRecord, by author: SharedIdentity? = nil, keys: SharedKeys? = nil) throws -> SealedRecord {
        try SealedRecord(record, in: collection, keys: keys ?? self.keys, by: author ?? ana, installation: installation, count: 7)
    }

    /// The record as the server could send it back, with parts changed.
    private func altered(_ record: SealedRecord, _ changes: [String: Any]) throws -> SealedRecord {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json.merge(changes) { $1 }
        return try JSONDecoder().decode(SealedRecord.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func assertFails<T>(_ error: SharedError, _ message: String = "", line: UInt = #line, _ work: () throws -> T) {
        XCTAssertThrowsError(try work(), message, line: line) { XCTAssertEqual($0 as? SharedError, error, message, line: line) }
    }

    // MARK: Records

    func testEveryRecordComesBack() throws {
        let records: [SharedRecord] = [.info(name: "Dinners"), .member(name: "Ana", publicKey: ana.publicKey), .save(save, orzo),
                                       .done(save, true, at: Date(timeIntervalSince1970: 1_800_000_000)), .done(save, false, at: nil), .removed(save)]
        for record in records {
            let sent = try JSONDecoder().decode(SealedRecord.self, from: JSONEncoder().encode(sealed(record)))
            XCTAssertEqual(try sent.open(in: collection, keys: keys), record)
            XCTAssertEqual(sent.sealed.count % 1_024, 28, "its size says too much")
        }
    }

    func testWrongKeyOrCollection() throws {
        let record = try sealed(.save(save, orzo))
        assertFails(.unreadable) { try record.open(in: self.collection, keys: SharedKeys()) }
        assertFails(.unreadable, "moved to another collection") { try record.open(in: SharedID(), keys: self.keys) }
    }

    func testNothingTheServerSeesCanBeChanged() throws {
        let record = try sealed(.save(save, orzo), keys: keys.changed())
        let both = try keys.changed()
        let changes: [[String: Any]] = [["kind": "removed"], ["kind": "info"], ["kind": "done"], ["subject": SharedID().text], ["author": ben.id.text],
                                        ["installation": SharedID().text], ["count": 8], ["keyNumber": 1]]
        for change in changes { assertFails(.unreadable, "\(change)") { try self.altered(record, change).open(in: self.collection, keys: both) } }
        assertFails(.missingKey) { try self.altered(record, ["keyNumber": 3]).open(in: self.collection, keys: both) }
        assertFails(.missingKey) { try self.altered(record, ["keyNumber": Int.max]).open(in: self.collection, keys: both) }
    }

    func testAnyChangedByteFails() throws {
        let record = try sealed(.removed(save))
        for index in stride(from: 0, to: record.sealed.count, by: 13) {
            var data = record.sealed
            data[index] ^= 1
            assertFails(.unreadable, "byte \(index)") { try self.altered(record, ["sealed": data.base64EncodedString()]).open(in: self.collection, keys: self.keys) }
        }
        for size in [0, 1, 11, 12, 27, 28, 100, record.sealed.count - 1] {
            let data = record.sealed.prefix(size).base64EncodedString()
            assertFails(.unreadable, "\(size) bytes") { try self.altered(record, ["sealed": data]).open(in: self.collection, keys: self.keys) }
        }
    }

    /// Ben has the collection's key, so only the signature stops him from writing as Ana.
    func testMembersCantWriteAsEachOther() throws {
        let record = try sealed(.removed(save), by: ben)
        func context(_ label: String, _ more: [Data] = []) -> Data {
            SharedCrypto.context(label, [collection.bytes, Data("removed".utf8), save.bytes, ana.id.bytes, SharedCrypto.number(1),
                                         installation.bytes, SharedCrypto.number(7)] + more)
        }
        let json = try SharedCrypto.padded(Data("{}".utf8), after: 96)
        func forged(signer: Data, signedBy: SharedIdentity) throws -> SealedRecord {
            let signature = try signedBy.signature(for: context("shared/signature/1", [json]))
            let data = try SharedCrypto.seal(signature + signer + json, key: XCTUnwrap(keys[1]), context: context("shared/record/1"))
            return try altered(record, ["author": ana.id.text, "sealed": data.base64EncodedString()])
        }
        XCTAssertEqual(try forged(signer: ana.signingPublicKey, signedBy: ana).open(in: collection, keys: keys), .removed(save), "the forgery is made right")
        assertFails(.unreadable, "Ben's signature with Ana's key") { try forged(signer: self.ana.signingPublicKey, signedBy: self.ben).open(in: self.collection, keys: self.keys) }
        assertFails(.unreadable, "Ben's signature and key") { try forged(signer: self.ben.signingPublicKey, signedBy: self.ben).open(in: self.collection, keys: self.keys) }
    }

    func testSameRecordNeverLooksTheSame() throws {
        XCTAssertNotEqual(try sealed(.removed(save)).sealed, try sealed(.removed(save)).sealed)
    }

    func testNewerAndBrokenRecords() throws {
        let record = try sealed(.removed(save))
        assertFails(.needsUpdate) { try self.altered(record, ["format": 2]) }
        assertFails(.needsUpdate) { try self.altered(record, ["kind": "comment"]) }
        XCTAssertEqual(try altered(record, ["later": ["a": 1]]), record, "a field we don't know changes nothing")
        let broken: [[String: Any]] = [["count": 0], ["count": -1], ["keyNumber": 0], ["keyNumber": -1], ["subject": "../../etc/passwd"],
                                       ["author": ""], ["sealed": "not base64!"]]
        for change in broken { assertFails(.unreadable, "\(change)") { try self.altered(record, change) } }
        for change in [["count": 1.5], ["count": "7"], ["sealed": 1], ["subject": NSNull()]] as [[String: Any]] {
            XCTAssertThrowsError(try altered(record, change), "\(change)")
        }
        assertFails(.tooLarge) { try self.altered(record, ["sealed": String(repeating: "A", count: 21_888)]) }
    }

    func testBiggestSave() throws {
        var content = orzo
        content.details.recipe = RecipeDetails(steps: Array(repeating: String(repeating: "a", count: 3_900), count: 4))
        let record = try sealed(.save(save, content))
        XCTAssertEqual(record.sealed.count, 16_384 + 28)
        XCTAssertEqual(try JSONDecoder().decode(SealedRecord.self, from: JSONEncoder().encode(record)).open(in: collection, keys: keys), .save(save, content))
        content.details.recipe?.steps.append(String(repeating: "a", count: 1_000))
        assertFails(.tooLarge) { try self.sealed(.save(self.save, content)) }
    }

    /// The text others have to be able to read. New fields are fine; changed ones aren't.
    func testWhatIsWritten() throws {
        func text(_ record: SharedRecord) throws -> String { String(decoding: try record.encoded(), as: UTF8.self) }
        XCTAssertEqual(try text(.info(name: "A")), #"{"name":"A"}"#)
        XCTAssertEqual(try text(.member(name: "A", publicKey: Data([1]))), #"{"name":"A","publicKey":"AQ=="}"#)
        XCTAssertEqual(try text(.done(save, true, at: Date(timeIntervalSince1970: 5))), #"{"at":5,"done":true}"#)
        XCTAssertEqual(try text(.removed(save)), "{}")
        let item = ParsedItem(category: .trip, title: "T", imageURL: URL(string: "https://i.ytimg.com/b"), platform: .web, details: ItemDetails(trip: TripDetails(stops: ["X"], durationDays: 2)))
        XCTAssertEqual(try text(.save(save, SharedContent(item))),
                       #"{"category":"trip","details":{"trip":{"durationDays":2,"stops":["X"]}},"imageURL":"https://i.ytimg.com/b","platform":"text","title":"T"}"#)
    }

    // MARK: Contents

    func testPrivatePartsStayHome() throws {
        let item = ParsedItem(category: .idea, title: "Orzo", platform: .instagram, sourceURL: URL(string: "https://www.instagram.com/reel/abc/?igsh=whoami"), rawText: "my own words")
        let text = String(decoding: try SharedRecord.save(save, SharedContent(item)).encoded(), as: UTF8.self)
        XCTAssertFalse(text.contains("own words"))
        XCTAssertFalse(text.contains("whoami"), "says who shared it")
    }

    func testHostileContent() throws {
        let rows = Array(repeating: "\"\"", count: 5_000).joined(separator: ",")
        let json = #"{"title":"T","category":"spaceship","platform":7,"url":"javascript:alert(1)","imageURL":"file:///etc/passwd","author":{},"note":"x","#
            + #""details":{"place":{"latitude":999,"longitude":0},"recipe":{"ingredients":[\#(rows)],"steps":[]},"trip":{"stops":[],"durationDays":9223372036854775807}}}"#
        guard case .save(_, let content) = try SharedRecord(.save, subject: save, json: Data(json.utf8)) else { return XCTFail("not a save") }
        XCTAssertEqual(content.category, .idea)
        XCTAssertEqual(content.platform, .text)
        XCTAssertNil(content.url)
        XCTAssertNil(content.imageURL)
        XCTAssertNil(content.author)
        XCTAssertNil(content.details.place?.latitude)
        XCTAssertNil(content.details.trip?.durationDays)
        XCTAssertEqual(content.details.recipe?.ingredients.count, 200)

        for text in ["", "{}", "[]", "null", #"{"title":1}"#, String(repeating: "[", count: 16_000), "{\"title\":\"\\ud800\"", "\u{0}"] {
            XCTAssertThrowsError(try SharedCrypto.reading { try SharedRecord(.save, subject: save, json: Data(text.utf8)) }, text)
        }
        XCTAssertThrowsError(try SharedRecord(.member, subject: save, json: Data(#"{"name":"A","publicKey":"AQ=="}"#.utf8)))
        XCTAssertThrowsError(try SharedRecord(.member, subject: save, json: Data(#"{"name":"A","publicKey":"\#(Data(count: 32).base64EncodedString())"}"#.utf8)), "a key anyone can read with")
        for at in ["-1", "9223372036854775807"] {
            XCTAssertEqual(try SharedRecord(.done, subject: save, json: Data(#"{"done":true,"at":\#(at)}"#.utf8)), .done(save, true, at: nil))
        }
        XCTAssertNoThrow(try SharedRecord.done(save, true, at: Date(timeIntervalSince1970: .nan)).encoded())
    }

    func testTextIsCutAndCleaned() throws {
        let wall = "\u{202E}" + String(repeating: "wörd\u{7}\n", count: 4_000)
        let content = SharedContent(ParsedItem(category: .recipe, title: wall, summary: wall, author: wall, platform: .web, details: ItemDetails(
            recipe: RecipeDetails(servings: wall, totalTime: wall, ingredients: [wall], steps: [wall]), place: PlaceDetails(name: wall, address: wall, city: wall, kind: wall),
            product: ProductDetails(price: wall, store: wall, brand: wall), trip: TripDetails(stops: [wall]))))
        let recipe = try XCTUnwrap(content.details.recipe), place = try XCTUnwrap(content.details.place), product = try XCTUnwrap(content.details.product)
        let lines = [content.title, content.author, recipe.servings, recipe.totalTime, recipe.ingredients[0], place.name, place.address, place.city, place.kind,
                     product.price, product.store, product.brand, content.details.trip?.stops[0]].compactMap { $0 }
        XCTAssertEqual(lines.count, 13)
        for line in lines {
            XCTAssertTrue(line.hasPrefix("wörd"))
            XCTAssertLessThanOrEqual(line.utf8.count, 1_000)
            XCTAssertFalse(line.contains("\n") || line.contains("\u{7}"))
        }
        XCTAssertLessThanOrEqual(content.title.utf8.count, 300)
        for text in [content.summary ?? "", recipe.steps[0]] {
            XCTAssertLessThanOrEqual(text.utf8.count, 4_000)
            XCTAssertTrue(text.contains("\n") && !text.contains("\u{7}"), "steps keep their lines")
        }
        XCTAssertEqual(content.limited(), content, "the same after receiving")
    }

    func testOnlyKnownPictureHosts() {
        func picture(_ text: String) -> URL? { SharedContent(ParsedItem(category: .idea, title: "T", imageURL: URL(string: text), platform: .web)).imageURL }
        for good in ["https://scontent-lax3-1.cdninstagram.com/v/a.jpg?x=1", "https://p16-sign.tiktokcdn-us.com/a", "https://i.ytimg.com/vi/a/hq.jpg", "https://i.pinimg.com/a", "https://pbs.twimg.com/a"] {
            XCTAssertNotNil(picture(good), good)
        }
        for bad in ["https://example.com/a.jpg", "http://i.ytimg.com/a", "https://ytimg.com.evil.com/a", "https://evilytimg.com/a", "https://i.ytimg.com:8443/a",
                    "https://i.ytimg.com@evil.com/a", "https://me@i.ytimg.com/a", "https://evil.com/i.ytimg.com", "https://10.0.0.1/a"] {
            XCTAssertNil(picture(bad), bad)
        }
    }

    func testNames() throws {
        func name(_ text: String) throws -> String {
            guard case .info(let name, _, _) = try sealed(.info(name: text)).open(in: collection, keys: keys) else { return "" }
            return name
        }
        XCTAssertEqual(try name("  Dinners\nfor us "), "Dinners for us")
        XCTAssertEqual(try name("Ana\u{202E}neB"), "AnaneB", "text can't run backwards")
        XCTAssertEqual(try name("가족 👩‍👩‍👧"), "가족 👩‍👩‍👧")
        XCTAssertEqual(try name(String(repeating: "👩‍👩‍👧", count: 100)).count <= 60, true)
        XCTAssertEqual(try name("A\u{200B}n\u{00AD}a\u{3164}"), "Ana")
        XCTAssertEqual(try name("🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"), "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}")
        for nothing in ["", " \n", "\u{200B}", "\u{200D}\u{FE0F}", "\u{2800}", "\u{3164}", "\u{202E}"] {
            XCTAssertEqual(try name(nothing), "Shared Collection")
            XCTAssertEqual(SharedLimit.personName(nothing), "Someone")
        }
        XCTAssertLessThanOrEqual(try name("e" + String(repeating: "\u{301}", count: 5_000)).utf8.count, 960)
    }

    // MARK: Keys and invites

    func testKeyChange() throws {
        let newer = try keys.changed()
        let change = try SharedKeyChange(keys: newer, members: [ana.id, ben.id])
        let message = try change.sealed(for: ben.id, publicKey: ben.publicKey, in: collection, by: ana)
        func read(_ message: Data, for me: SharedIdentity, in collection: SharedID? = nil, from owner: SharedIdentity? = nil, known: SharedKeys?) throws -> SharedKeyChange {
            let owner = owner ?? ana
            return try SharedKeyChange(message, for: me, in: collection ?? self.collection, from: owner.id, ownerPublicKey: owner.publicKey, known: known)
        }
        XCTAssertEqual(try read(message, for: ben, known: keys), change)
        XCTAssertEqual(try read(message, for: ben, known: nil), change, "a new phone")
        XCTAssertEqual(try read(message, for: ben, known: newer), change, "asked twice")
        assertFails(.unreadable, "someone else") { try read(message, for: SharedIdentity(), known: self.keys) }
        assertFails(.unreadable, "another collection") { try read(message, for: self.ben, in: SharedID(), known: self.keys) }
        assertFails(.unreadable, "not from the owner") { try read(message, for: self.ben, from: SharedIdentity(), known: self.keys) }
        assertFails(.outdatedKeys, "an old message") { try read(message, for: self.ben, known: newer.changed()) }
        assertFails(.outdatedKeys, "other keys") { try read(message, for: self.ben, known: SharedKeys()) }
        assertFails(.needsUpdate) { try read(Data([2]) + message.dropFirst(), for: self.ben, known: self.keys) }
        assertFails(.tooLarge) { try read(message + Data(count: 20_000), for: self.ben, known: self.keys) }
        for size in [0, 1, 20, 33, 40, message.count - 1] { assertFails(.unreadable, "\(size)") { try read(message.prefix(size), for: self.ben, known: self.keys) } }

        // Ben makes keys for Ana and says they're from the owner, Cara.
        let cara = SharedIdentity()
        let forged = try SharedKeyChange(keys: newer, members: [ana.id, ben.id]).sealed(for: ana.id, publicKey: ana.publicKey, in: collection, by: ben)
        assertFails(.unreadable) { try read(forged, for: self.ana, from: cara, known: self.keys) }

        // Someone removed is not among the members, and can't be sent the keys by mistake.
        assertFails(.unreadable) { try change.sealed(for: cara.id, publicKey: cara.publicKey, in: self.collection, by: self.ana) }
        // Keys that would let anyone read the message.
        let order8 = Data(base64Encoded: "4Ot6fDtBuK4WVuP68Z/EatoJjeucMrH9hmIFFl9JuAA=")!
        for weak in [Data(count: 32), Data([1]) + Data(count: 31), order8, Data()] {
            assertFails(.unreadable) { try change.sealed(for: self.ben.id, publicKey: weak, in: self.collection, by: self.ana) }
        }
    }

    func testOldRecordsStayReadable() throws {
        let old = try sealed(.removed(save)), newer = try keys.changed()
        XCTAssertEqual(try old.open(in: collection, keys: newer), .removed(save))
        assertFails(.missingKey) { try self.sealed(.removed(self.save), keys: newer).open(in: self.collection, keys: self.keys) }
    }

    func testMostKeys() throws {
        var many = keys
        while many.number < SharedLimit.keys { many = try many.changed() }
        assertFails(.tooLarge) { try many.changed() }
        let everyone = Set((0..<4).map { _ in SharedID() } + [ana.id, ben.id])
        var departed = Dictionary(uniqueKeysWithValues: (0..<75).map { _ in (SharedID(), [SharedID(): Int.max]) })
        let change = try SharedKeyChange(keys: many, members: everyone, departed: departed)
        XCTAssertNoThrow(try change.sealed(for: ben.id, publicKey: ben.publicKey, in: collection, by: ana))
        XCTAssertNoThrow(try SharedInvite().seal(SharedWelcome(collection: collection, owner: ana.id, change: change)))
        departed[SharedID()] = [:]
        assertFails(.tooLarge) { try SharedKeyChange(keys: many, members: everyone, departed: departed) }
        assertFails(.unreadable, "gone and still here") { try SharedKeyChange(keys: many, members: everyone, departed: [self.ana.id: [:]]) }
        assertFails(.unreadable) { try SharedKeyChange(keys: many, members: everyone, departed: [SharedID(): [SharedID(): -1]]) }
        for size in [0, 31, 33, 32 * 101] { assertFails(.unreadable) { try SharedKeys(data: Data(count: size)) } }
    }

    func testInvite() throws {
        let invite = SharedInvite()
        let greeting = SharedGreeting(name: "Dinners", ownerName: "Ana")
        let welcome = SharedWelcome(collection: collection, owner: ana.id, change: try SharedKeyChange(keys: keys, members: [ana.id]))
        let look = try invite.seal(greeting), join = try invite.seal(welcome)
        let pasted = try XCTUnwrap(SharedInvite(code: " \(invite.code)\n"))
        XCTAssertEqual(try pasted.openGreeting(look), greeting)
        XCTAssertEqual(try pasted.openWelcome(join), welcome)
        let sameSecret = try XCTUnwrap(SharedInvite(code: SharedID().text + "." + invite.code.split(separator: ".")[1]))
        for other in [SharedInvite(), sameSecret] {
            assertFails(.unreadable, "another invite") { try other.openGreeting(look) }
            assertFails(.unreadable, "another invite") { try other.openWelcome(join) }
        }
        assertFails(.unreadable, "looking isn't joining") { try invite.openWelcome(look) }
        assertFails(.needsUpdate) { try invite.openWelcome(Data([9]) + join.dropFirst()) }
        assertFails(.unreadable) { try invite.openWelcome(Data()) }
        assertFails(.tooLarge) { try invite.openGreeting(look + Data(count: 20_000)) }
        XCTAssertNotEqual(invite.joinToken, invite.secret)
    }

    /// The server shows the greeting to anyone who has the link and asks.
    func testLookingGivesNoKeys() throws {
        let text = String(decoding: try SharedCrypto.json(SharedGreeting(name: "Dinners", ownerName: "Ana")), as: UTF8.self)
        XCTAssertEqual(text, #"{"name":"Dinners","ownerName":"Ana"}"#)
    }

    func testWhoCountsAfterAKeyChange() throws {
        let cara = SharedID(), phone = SharedID()
        let change = try SharedKeyChange(keys: keys.changed(), members: [ana.id], departed: [cara: [phone: 8]])
        XCTAssertTrue(change.allows(.save, ana.id, installation: phone, count: 99))
        XCTAssertTrue(change.allows(.save, cara, installation: phone, count: 8))
        XCTAssertTrue(change.allows(.member, cara, installation: phone, count: 8))
        for kind in [SharedRecord.Kind.done, .removed, .info] { XCTAssertFalse(change.allows(kind, cara, installation: phone, count: 1), "the owner's phone repeats those") }
        XCTAssertFalse(change.allows(.save, cara, installation: phone, count: 9), "written after leaving")
        XCTAssertFalse(change.allows(.save, cara, installation: SharedID(), count: 1), "from a phone nobody had heard of")
        XCTAssertFalse(change.allows(.save, ben.id, installation: phone, count: 1), "never here")
    }

    func testBadCodes() {
        let code = SharedInvite().code
        for bad in ["", ".", code + ".", "." + code, code + "a", String(code.dropLast()), code.replacingOccurrences(of: ".", with: ""),
                    code.replacingOccurrences(of: ".", with: "=."), String(repeating: "a", count: 100_000)] {
            XCTAssertNil(SharedInvite(code: bad), String(bad.prefix(80)))
        }
        XCTAssertNil(SharedID("AAAAAAAAAAAAAAAAAAAAAB"), "a second way to write the same ID")
        XCTAssertNotNil(SharedID("AAAAAAAAAAAAAAAAAAAAAA"))
    }

    func testIdentityComesBackFromTheKeychain() throws {
        let again = try SharedIdentity(secret: ana.secret)
        XCTAssertEqual(again.id, ana.id)
        XCTAssertEqual(again.publicKey, ana.publicKey)
        assertFails(.unreadable) { try SharedIdentity(secret: Data(count: 63)) }
    }
}
