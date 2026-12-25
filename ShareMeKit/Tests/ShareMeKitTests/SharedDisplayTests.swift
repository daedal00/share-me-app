import XCTest
@testable import ShareMeKit

/// What the screens show, from a real client against pretend routes.
final class SharedDisplayTests: XCTestCase {
    private let clock = PretendClock()
    private let routes = PretendRoutes()

    private func display(_ phone: ClientPhone, _ id: UUID) async throws -> SharedDisplay { SharedDisplay(try await phone.entry(id)) }

    private func anaAndBen() async throws -> (ana: ClientPhone, id: UUID, ben: ClientPhone, his: UUID) {
        let ana = ClientPhone(routes, clock), ben = ClientPhone(routes, clock)
        let id = try await ana.client.start(name: "Highway 1", view: "map", doneWord: "been", myName: "Ana", on: site)
        try await ana.client.sync(id)
        let his = try await ben.client.join(ana.client.invite(to: id).invite, myName: "Ben", on: site)
        try await ben.client.sync(his)
        try await ana.syncLater(id)
        try await ben.client.sync(his)
        clock.pass(4600)
        return (ana, id, ben, his)
    }

    func testWhoAddedWhat() async throws {
        let (ana, id, ben, his) = try await anaAndBen()
        try await ana.add("Big Sur", to: id, url: "https://www.instagram.com/p/ABC/")
        try await ana.client.sync(id)
        try await ben.client.sync(his)
        try await ben.add("Big Sur!", to: his, url: "https://www.instagram.com/p/ABC/?igsh=1")
        try await ben.add("Motel", to: his)
        let before = try await display(ben, his)
        XCTAssertEqual(before.posts.map(\.status), [.waiting, .waiting])
        XCTAssertEqual(before.unsent, 2)
        let save = before.posts[0].ids[0]
        try await ben.client.write(.done(save, true, at: nil), to: his)
        try await ben.syncLater(his)
        try await ana.client.sync(id)

        let shown = try await display(ana, id)
        XCTAssertEqual(shown.name, "Highway 1")
        XCTAssertEqual(shown.style, CollectionStyle(.map, .been))
        XCTAssertEqual(shown.people.map(\.name), ["Ana", "Ben"])
        XCTAssertEqual(shown.people.map(\.isMe), [true, false])
        XCTAssertTrue(shown.isMine)
        XCTAssertEqual(shown.posts.map(\.content.title), ["Big Sur", "Motel"])
        XCTAssertEqual(shown.posts.map { SharedWords.addedBy($0.addedBy) }, ["Added by you and Ben", "Added by Ben"])
        XCTAssertEqual(shown.posts[0].ids.count, 2)
        XCTAssertEqual(SharedWords.done(shown.style.doneWord, by: shown.posts[0].doneBy), "Been there, Ben")
        XCTAssertEqual(shown.posts.map(\.isDone), [true, false])
        XCTAssertEqual(shown.summary, "2 stops, 1 visited")
        XCTAssertEqual(SharedWords.with(shown), "With Ben")
        XCTAssertNil(shown.notice(isOnline: true))
        let his2 = try await display(ben, his)
        XCTAssertEqual(his2.people.map(\.name), ["Ben", "Ana"])
        XCTAssertFalse(his2.isMine || his2.canInvite)
    }

    func testNewPicturesComeFirstButASetKeepsItsOrder() async throws {
        let ana = ClientPhone(routes, clock)
        for (view, expected) in [("looks", ["Two", "One"]), ("list", ["Two", "One"]), ("haveWant", ["One", "Two"]), ("something newer", ["Two", "One"])] {
            let id = try await ana.client.start(name: "Nails", view: view, myName: "Ana", on: site)
            try await ana.add("One", to: id)
            try await ana.add("Two", to: id)
            let titles = try await display(ana, id).posts.map(\.content.title)
            XCTAssertEqual(titles, expected, view)
        }
    }

    func testOthersPicturesStayHiddenUntilAskedFor() async throws {
        let (ana, id, ben, his) = try await anaAndBen()
        let picture = "https://scontent.cdninstagram.com/a.jpg"
        try await ana.add("Red", to: id, picture: picture)
        try await ana.client.sync(id)
        try await ben.client.sync(his)
        var shown = try await display(ben, his)
        XCTAssertNil(shown.posts[0].picture)
        XCTAssertTrue(shown.hidesPictures)
        try await ben.client.showPictures(true, in: his)
        shown = try await display(ben, his)
        XCTAssertEqual(shown.posts[0].picture?.absoluteString, picture)
        XCTAssertFalse(shown.hidesPictures)
        shown.isPaused = true
        XCTAssertNil(shown.posts[0].picture, "not while sharing is paused")
        var own = try await display(ana, id)
        own.isPaused = true
        XCTAssertNotNil(own.posts[0].picture)
        XCTAssertFalse(own.hidesPictures)
    }

    func testRefusedChangesAreMarked() async throws {
        let (_, _, ben, his) = try await anaAndBen()
        try await ben.add("Motel", to: his)
        _ = try await ben.client.change(his) { collection, _ in for index in collection.outbox.indices { collection.outbox[index].isRefused = true } }
        let shown = try await display(ben, his)
        XCTAssertEqual(shown.posts.map(\.status), [.refused])
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "1 change wasn’t shared")
        XCTAssertEqual(shown.notice(isOnline: false)?.way, .tryAgain)
        try await ben.client.tryAgain(his)
        let again = try await display(ben, his)
        XCTAssertEqual(again.posts.map(\.status), [.waiting])
    }

    func testAStrangerHasJustJoined() async throws {
        let (ana, id, _, _) = try await anaAndBen()
        let cara = ClientPhone(routes, clock)
        _ = try await cara.client.join(ana.client.invite(to: id).invite, myName: "Cara", on: site) // and closes the app
        try await ana.syncLater(id)
        let shown = try await display(ana, id)
        XCTAssertEqual(shown.strangers.count, 1)
        XCTAssertEqual(shown.people.count, 2)
        XCTAssertEqual(SharedWords.with(shown), "With Ben and someone new")
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "Someone just joined")
        XCTAssertNil(shown.notice(isOnline: true)?.way, "no word of removing them yet")

        // Removing Ben would take Cara with him, so waiting comes first.
        let ben = shown.others[0].id
        let plan = try await ana.client.planRemoval(of: [ben], from: id)
        let words = SharedWords.removal(plan, from: shown)
        XCTAssertEqual(words.title, "Remove Ben?")
        XCTAssertTrue(words.shouldWait)
        XCTAssertTrue(words.text.hasPrefix("Someone just joined"), words.text)
        XCTAssertEqual(words.button, "Remove All 2")
    }

    func testAfterItIsOver() async throws {
        let (ana, id, ben, his) = try await anaAndBen()
        try await ana.add("Big Sur", to: id)
        try await ana.client.sync(id)
        try await ben.client.sync(his)
        try await ana.client.leave(id)
        try? await ben.syncLater(his)
        let shown = try await display(ben, his)
        XCTAssertEqual(shown.state, .ended)
        XCTAssertTrue(shown.isOver)
        XCTAssertFalse(shown.canChange)
        XCTAssertEqual(shown.posts.map(\.content.title), ["Big Sur"])
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "Ana stopped sharing")
        let hers = try await display(ana, id)
        XCTAssertEqual(hers.notice(isOnline: true)?.title, "You stopped sharing")
        XCTAssertTrue(hers.isMine)
        XCTAssertFalse(hers.canInvite)
    }

    func testWithoutKeys() async throws {
        let (ana, id, _, _) = try await anaAndBen()
        try await ana.add("Big Sur", to: id)
        try ana.secrets.set(nil, for: id.uuidString)
        ana.reopen()
        _ = try await ana.client.all()
        let kept = await ana.client.withoutKeys
        let shown = try SharedDisplay(withoutKeys: XCTUnwrap(kept.first))
        XCTAssertEqual(shown.state, .withoutKeys)
        XCTAssertEqual(shown.name, "Highway 1")
        XCTAssertFalse(shown.isMine || shown.canChange || shown.canInvite)
        XCTAssertFalse(shown.people.contains(where: \.isMe))
        XCTAssertEqual(shown.id, try SharedDisplay(withoutKeys: XCTUnwrap(kept.first)).id, "the same page each time")

        try await ana.client.forget(withoutKeys: XCTUnwrap(kept.first).id)
        let left = await ana.client.withoutKeys
        XCTAssertTrue(left.isEmpty)
        XCTAssertTrue(ana.files.isEmpty)
        do { try await ana.client.forget(withoutKeys: SharedID()); XCTFail("it worked") } catch {}
    }

    func testCancellingInvites() async throws {
        let (ana, id, _, _) = try await anaAndBen()
        let invite = try await ana.client.invite(to: id).invite
        let before = try await display(ana, id)
        XCTAssertTrue(before.hasInvites)
        try await ana.client.cancelInvites(in: id)
        let after = try await display(ana, id)
        XCTAssertFalse(after.hasInvites)
        let cara = ClientPhone(routes, clock)
        await assertFails(.notFound) { try await cara.client.look(invite, on: site) }
    }

    func testSharingFromTheLibrary() async throws {
        let ana = ClientPhone(routes, clock), source = UUID(), from = UUID()
        func save(_ title: String, isDone: Bool = false) -> SharedOffer.Save {
            SharedOffer.Save(id: source, item: ParsedItem(category: .idea, title: title, platform: .web), hasOwnName: true, hasOwnPicture: false, isDone: isDone)
        }
        let offer = SharedOffer([save("Red", isDone: true), save("Blue")])
        let id = try await ana.client.share(offer, withDone: false, name: "Nails", style: CollectionStyle(.haveWant, .tried), myName: "Ana", on: site, startedFrom: from)
        var shown = try await display(ana, id)
        XCTAssertEqual(shown.posts.map(\.content.title), ["Red", "Blue"])
        XCTAssertEqual(shown.style, CollectionStyle(.haveWant, .tried))
        XCTAssertEqual(shown.startedFrom, from)
        XCTAssertEqual(shown.posts.map(\.source), [source, source])
        XCTAssertFalse(shown.posts.contains(where: \.isDone), "nobody said yes to that")

        try await ana.client.add(offer, withDone: true, to: id)
        shown = try await display(ana, id)
        XCTAssertEqual(shown.posts.map(\.isDone), [false, false, true, false])
        let entry = try await ana.entry(id)
        XCTAssertTrue(entry.collection.saves(for: entry.access).allSatisfy { $0.doneAt == nil }, "when stays private")

        try await ana.client.mark(shown.posts[2], done: false, in: id)
        try await ana.client.mark(shown.posts[0], done: true, in: id)
        try await ana.client.remove(shown.posts[1], from: id)
        shown = try await display(ana, id)
        XCTAssertEqual(shown.posts.map(\.isDone), [true, false, false])
        XCTAssertEqual(shown.posts[0].doneBy?.isMe, true)
    }

    func testAllOfThemOrNone() async throws {
        let ana = ClientPhone(routes, clock)
        let many = SharedOffer((0..<150).map { SharedOffer.Save(id: UUID(), item: ParsedItem(category: .idea, title: "\($0)", platform: .web), hasOwnName: true, hasOwnPicture: false, isDone: false) })
        let style = CollectionStyle(.list, .done)
        let id = try await ana.client.share(many, withDone: false, name: "Many", style: style, myName: "Ana", on: site, startedFrom: nil)
        do { try await ana.client.add(many, withDone: false, to: id); XCTFail("it worked") } catch { XCTAssertEqual(error as? SharedError, .full) }
        let shown = try await display(ana, id)
        XCTAssertEqual(shown.posts.count, 150)
        let files = ana.files.count
        let tooMany = SharedOffer((0...SharedLimit.saves).map { SharedOffer.Save(id: UUID(), item: ParsedItem(category: .idea, title: "\($0)", platform: .web), hasOwnName: true, hasOwnPicture: false, isDone: false) }, room: .max)
        do { _ = try await ana.client.share(tooMany, withDone: false, name: "Many", style: style, myName: "Ana", on: site, startedFrom: nil); XCTFail("it worked") } catch { XCTAssertEqual(error as? SharedError, .full) }
        let all = try await ana.client.all()
        XCTAssertEqual(all.map(\.id), [id], "no half of one stays behind")
        XCTAssertEqual(ana.files.count, files)
        ana.secrets.isLocked = true
        do { _ = try await ana.client.share(many, withDone: false, name: "Many", style: style, myName: "Ana", on: site, startedFrom: nil); XCTFail("it worked") } catch {}
        XCTAssertEqual(ana.files.count, files)
    }

    func testPausedCanBeReadAndLeft() async throws {
        let (ana, id, ben, his) = try await anaAndBen()
        try await ana.add("Big Sur", to: id)
        try await ana.client.sync(id)
        try await ben.client.sync(his)
        await routes.forgetAsked()
        ben.feature.isOn = false
        ben.reopen()
        var shown = try await display(ben, his)
        shown.isPaused = true
        XCTAssertEqual(shown.posts.map(\.content.title), ["Big Sur"])
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "Sharing is paused")
        XCTAssertFalse(shown.canChange)
        XCTAssertFalse(shown.isOver)
        do { try await ben.client.mark(shown.posts[0], done: true, in: his); XCTFail("it worked") } catch { XCTAssertEqual(error as? SharedFailure, .off) }

        // Leaving can't wait. The server hears of it afterwards.
        try await ben.client.leave(his)
        try await ben.client.forget(his)
        let left = try await ben.client.all()
        XCTAssertEqual(left.count, 0)
        var asked = await routes.asked.count
        XCTAssertEqual(asked, 0)
        ben.feature.isOn = true
        ben.reopen()
        clock.pass(120)
        await ben.client.syncAll()
        asked = await routes.asked.count
        XCTAssertEqual(asked, 1)
        try await ana.syncLater(id)
        let hers = try await display(ana, id)
        XCTAssertEqual(hers.others, [])
    }

    func testPausedOwner() async throws {
        let ana = ClientPhone(routes, clock)
        let id = try await ana.client.start(name: "Nails", myName: "Ana", on: site)
        try await ana.client.sync(id)
        var shown = try await display(ana, id)
        XCTAssertTrue(shown.canInvite)
        shown.isPaused = true
        XCTAssertFalse(shown.canInvite)
        shown.state = .problem(.needsNewCollection)
        XCTAssertFalse(shown.canStartAgain)
        XCTAssertEqual(shown.notice(isOnline: false)?.title, "Sharing is paused")
        shown.state = .ended
        XCTAssertEqual(shown.notice(isOnline: false)?.title, "You stopped sharing", "it's over either way")
    }

    /// Nearly everyone, for as long as it's off.
    func testNothingIsReadOnAPhoneThatNeverShared() async throws {
        let ana = ClientPhone(routes, clock)
        ana.feature.isOn = false
        ana.secrets.isLocked = true
        let all = try await ana.client.all()
        XCTAssertEqual(all.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ana.directory.path))
    }

    func testSharingWaitsForAConnection() async throws {
        let ana = ClientPhone(routes, clock)
        let id = try await ana.client.start(name: "Nails", myName: "Ana", on: site)
        let shown = try await display(ana, id)
        XCTAssertEqual(shown.state, .starting)
        XCTAssertEqual(shown.notice(isOnline: false)?.title, "Not shared yet")
        XCTAssertEqual(shown.notice(isOnline: true)?.title, "Setting it up")
        XCTAssertTrue(shown.canChange)
    }
}

/// Sharing from the library and back.
final class SharedOfferTests: XCTestCase {
    private func save(_ title: String, url: String? = nil, picture: String? = nil, raw: String = "", summary: String? = nil, hasOwnName: Bool = true, isDone: Bool = false, details: ItemDetails = .empty, origin: WordsOrigin? = .page) -> SharedOffer.Save {
        SharedOffer.Save(id: UUID(), item: ParsedItem(category: .idea, title: title, summary: summary, imageURL: picture.flatMap(URL.init(string:)), platform: .instagram,
                                                      sourceURL: url.flatMap(URL.init(string:)), rawText: raw, details: details, origin: origin),
                         hasOwnName: hasOwnName, hasOwnPicture: picture == "own:picture", isDone: isDone)
    }

    func testWhatIsSent() throws {
        let offer = SharedOffer([save("Chrome tips", url: "https://www.instagram.com/p/ABC/?igsh=who", picture: "https://scontent.cdninstagram.com/a.jpg", raw: "SECRET caption", isDone: true),
                                 save("Mine", picture: "own:picture")])
        XCTAssertEqual(offer.parts.map(\.content.title), ["Chrome tips", "Mine"])
        XCTAssertEqual(offer.done, 1)
        XCTAssertNil(offer.parts[1].content.imageURL)
        XCTAssertEqual(offer.parts[0].content.url?.absoluteString, "https://www.instagram.com/p/ABC/")
        let sent = String(decoding: try JSONEncoder().encode(offer.parts.map(\.content)), as: UTF8.self)
        XCTAssertFalse(sent.contains("SECRET") || sent.contains("igsh") || sent.contains("own:"), sent)
        // Everything there is in it. Something new here has to be shown to the person first.
        XCTAssertEqual(Set(Mirror(reflecting: offer.parts[0].content).children.compactMap(\.label)),
                       ["title", "summary", "category", "platform", "author", "url", "imageURL", "details"])
    }

    func testAPhotoAloneStaysHere() {
        let offer = SharedOffer([save("Photo", picture: "own:picture", hasOwnName: false), save("Photo", url: "https://example.com/a", hasOwnName: false),
                                 save("Photo", picture: "own:picture", hasOwnName: false, details: ItemDetails(place: PlaceDetails(name: "Pier"))),
                                 save("Yuna", picture: "own:picture")])
        XCTAssertEqual(offer.parts.map(\.content.title), ["Photo", "A picture", "Yuna"])
        XCTAssertEqual(offer.onlyPhotos, 1)
        XCTAssertEqual(offer.leftOut, 0)
    }

    /// However it came by its words, a picture with some isn't a photo alone.
    func testAPictureWithOnlyASummaryIsOffered() throws {
        let daisies = save("Daisies", picture: "own:picture", summary: "Ask for Mia", hasOwnName: false)
        let offer = SharedOffer([daisies]), part = try XCTUnwrap(offer.parts.first)
        XCTAssertEqual(offer.onlyPhotos, 0)
        XCTAssertEqual(part.content.title, "A picture")
        XCTAssertTrue(part.hasMore)
        XCTAssertNil(part.content.summary)
        XCTAssertEqual(SharedOffer([daisies], whole: [daisies.id]).parts.first?.content.summary, "Ask for Mia")
    }

    /// What someone photographed or typed goes only if they say so, and its name isn't made from it.
    func testWordsOfOnesOwnStayHereUntilOneSaysSo() throws {
        let words = "SECRET words", details = ItemDetails(recipe: RecipeDetails(ingredients: [words]), facts: [words])
        let saves = [
            save(words, picture: "own:picture", raw: words, summary: words, hasOwnName: false, details: details),
            save(words, raw: words, summary: words, hasOwnName: false, details: details),
            save("Named", raw: words, summary: words, details: details),
            // The link was among the words in the picture.
            save(words, url: "https://example.com/SECRET", picture: "own:picture", raw: words, summary: words, hasOwnName: false),
            save("From a post", url: "https://example.com/a", summary: "Its caption", hasOwnName: false),
        ]
        func sent(_ offer: SharedOffer) throws -> String { String(decoding: try JSONEncoder().encode(offer.parts.map(\.content)), as: UTF8.self) }
        let offer = SharedOffer(saves)
        let json = try sent(offer)
        XCTAssertFalse(json.contains("SECRET"), json)
        XCTAssertEqual(offer.parts.map(\.content.title), ["A picture", "A note", "Named", "A picture", "From a post"])
        XCTAssertEqual(offer.parts.map(\.hasMore), [true, true, true, true, false])
        XCTAssertEqual(offer.onlyNames, 4)
        XCTAssertEqual(offer.parts[0].content, SharedContent(ParsedItem(category: .idea, title: "A picture", platform: .text)), "and nothing else")
        XCTAssertEqual(offer.parts[4].content.summary, "Its caption")

        let whole = SharedOffer(saves, whole: [saves[1].id])
        XCTAssertEqual(whole.parts.map(\.isWhole), [false, true, false, false, true])
        XCTAssertEqual(whole.parts[1].content.summary, words)
        XCTAssertEqual(whole.parts[1].content.details.facts, [words])
        XCTAssertEqual(whole.parts.filter { $0.id != saves[1].id }, offer.parts.filter { $0.id != saves[1].id })
        XCTAssertEqual(SharedWords.sent(whole), ["The name, link, picture and details of 1 save, with a short text from the caption.", "Only the name of 3 saves from your own pictures or texts.",
                                                 "Everything on 1 save with your own words, as you chose.", "And that you added them."])
        XCTAssertEqual(SharedWords.sent(SharedOffer([])), [])
    }

    /// Beside a link too, wherever that came from.
    func testWordsBesideALinkStayHere() throws {
        func offer(_ input: ShareInput, page: LinkMetadata? = nil, hasOwnName: Bool = false, whole: Bool = false) throws -> (part: SharedOffer.Part, json: String, item: ParsedItem) {
            let item = ExtractionPipeline.parse(input: input, metadata: page), id = UUID()
            let offer = SharedOffer([SharedOffer.Save(id: id, item: item, hasOwnName: hasOwnName, hasOwnPicture: false, isDone: false)], whole: whole ? [id] : [])
            let part = try XCTUnwrap(offer.parts.first)
            return (part, String(decoding: try JSONEncoder().encode(part.content), as: UTF8.self), item)
        }
        let post = URL(string: "https://www.instagram.com/p/ABC/"), caption = LinkMetadata(title: "Lena on Instagram", description: #"5 likes, 2 comments - lena on May 2, 2024: "Chrome nails on a pink base""#)
        for text in ["love this for Tom's surprise party, dont tell him! CANARY", "gate code 4471 CANARY", "Soup CANARY\nIngredients:\n- 2 eggs\n- 1 cup flour\nSteps:\n1. Mix\n2. Call Dana CANARY"] {
            for page in [nil, caption] {
                let (part, json, item) = try offer(ShareInput(url: post, text: text), page: page)
                XCTAssertNil(item.origin)
                XCTAssertFalse(json.contains("CANARY") || json.contains("eggs"), json)
                XCTAssertTrue(part.hasMore && !part.isWhole)
                XCTAssertEqual(part.content.url, post)
                XCTAssertEqual(part.content.title, page == nil ? "Post from Instagram" : "Chrome nails on a pink base")
                XCTAssertTrue(try offer(ShareInput(url: post, text: text), page: page, whole: true).json.contains("CANARY"), "once they say so")
                // Read again from what was kept.
                let again = ShareInput(url: post, text: item.rawText, origin: item.origin)
                XCTAssertFalse(try offer(again, page: caption).json.contains("CANARY"))
                XCTAssertNil(item.updated(with: ExtractionPipeline.parse(input: ShareInput(url: post), metadata: caption), reachedLink: true).origin)
            }
        }
        // A link in the words of a picture is as private as the rest.
        for lines in [["Mum", "The door code is 4471 CANARY, key is under the pot", "Dr Lee said the results are back CANARY2", "https://maps.example.com/CANARY"],
                      ["Your booking is confirmed", "Confirmation code QX7-CANARY, passport P1234CANARY", "Manage: https://hotel.example/CANARY"]] {
            let (part, json, item) = try offer(ShareInput(text: ScreenshotText.caption(from: lines), origin: .picture), page: LinkMetadata(title: "CANARY page"))
            XCTAssertNotNil(item.sourceURL)
            XCTAssertEqual(item.origin, .picture)
            XCTAssertFalse(json.contains("CANARY"), json)
            XCTAssertEqual(part.content.title, "A picture")
        }
        // What the page says itself is a caption, also when it was shared along with the link.
        for text in [nil, "Chrome nails on a pink base"] {
            let (part, _, item) = try offer(ShareInput(url: post, text: text), page: caption)
            XCTAssertEqual(item.origin, .page)
            XCTAssertTrue(part.isWhole && !part.hasMore)
        }
        // A shop's page as its owner sees it, and the same page as anyone does.
        let shop = try offer(ShareInput(url: URL(string: "https://shop.example/a"), text: "Order 1187 for Dana Example CANARY"), page: LinkMetadata(title: "Sign in to the shop"))
        XCTAssertEqual(shop.part.content.title, "Sign in to the shop")
        XCTAssertFalse(shop.json.contains("CANARY"))
        XCTAssertEqual(try offer(ShareInput(url: post, text: "CANARY"), hasOwnName: true).part.content.title, "CANARY", "the name they typed")
        // Saved before anyone kept track.
        let old = SharedOffer([save("CANARY", url: "https://example.com/a", raw: "CANARY", summary: "CANARY", hasOwnName: false, origin: nil)])
        XCTAssertEqual(old.parts.map(\.content.title), ["example.com"])
        XCTAssertNil(old.parts[0].content.summary)
        XCTAssertEqual(SharedWords.sent(old), ["Only the name, link and picture of 1 save, because the text may be your own.", "And that you added it."])
    }

    /// The share sheet's name field is one more place where an invite can be pasted.
    func testAnInvitePastedAsAName() throws {
        let link = try XCTUnwrap(SharedInvite().link(on: site)), secret = try XCTUnwrap(link.fragment)
        let name = try XCTUnwrap(InboxEntry(input: ShareInput(text: "Yarn"), name: "Ours \(link.absoluteString)").withoutInviteSecret.name)
        XCTAssertTrue(name.hasPrefix("Ours "), name)
        XCTAssertFalse(name.contains(secret), name)
    }

    /// The inbox keeps where words come from, and older files don't say.
    func testTheInboxKeepsWhereWordsComeFrom() throws {
        let entry = InboxEntry(input: ShareInput(text: "Words https://example.com/a", origin: .picture).normalized().withoutInviteSecret,
                               parsed: ParsedItem(category: .idea, title: "A", platform: .web, origin: .page, pageTitle: "B"))
        let read = try JSONDecoder().decode(InboxEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual([read.input.origin, read.parsed?.origin], [.picture, .page])
        XCTAssertEqual(read.parsed?.pageTitle, "B")
        let old = try JSONDecoder().decode(ParsedItem.self, from: Data(#"{"category":"idea","title":"A","platform":"web","rawText":"","details":{}}"#.utf8))
        XCTAssertNil(old.origin)
    }

    /// A link that opened the page as this person makes what the page says theirs: neither its title nor its picture goes unasked.
    func testAPageOpenedWithAPrivateLinkKeepsItsWordsHere() throws {
        func part(_ link: String, hasOwnName: Bool = false, whole: Bool = false) throws -> (part: SharedOffer.Part, json: String) {
            let item = ExtractionPipeline.parse(input: ShareInput(url: try XCTUnwrap(URL(string: link), link)),
                                                metadata: LinkMetadata(title: "Room 412 for Dana", imageURL: URL(string: "https://i.ytimg.com/CANARY.jpg")))
            let id = UUID(), offer = SharedOffer([SharedOffer.Save(id: id, item: item, hasOwnName: hasOwnName, hasOwnPicture: false, isDone: false)], whole: whole ? [id] : [])
            let part = try XCTUnwrap(offer.parts.first)
            return (part, String(decoding: try JSONEncoder().encode(part.content), as: UTF8.self))
        }
        for link in ["https://hotel.example/stay?token=KEY1", "https://dana:KEY1@hotel.example/stay", "https://hotel.example/stay#access_token=KEY1",
                     "https://hotel.example/stay;jsessionid=KEY1", "https://hotel.example/stay?a=1;session=KEY1", "https://l.example/?u=https%3A%2F%2Fhotel.example%2Fstay%3Ftoken%3DKEY1",
                     "https://hotel.example/orders/1", "https://hotel.example/reset/abc"] {
            let (part, json) = try part(link)
            XCTAssertFalse(json.contains("Dana") || json.contains("CANARY") || json.contains("KEY1"), "\(link): \(json)")
            XCTAssertEqual(part.content.title, "\(part.content.url?.host ?? "")".replacingOccurrences(of: "www.", with: ""), link)
            XCTAssertTrue(part.hasMore && !part.isWhole, link)
        }
        let order = try part("https://hotel.example/orders/1")
        XCTAssertTrue(order.part.hasDoubtfulLink)
        XCTAssertTrue(try part("https://hotel.example/orders/1", whole: true).json.contains("Dana"), "once they say so")
        XCTAssertEqual(try part("https://hotel.example/stay?token=KEY1", hasOwnName: true).part.content.title, "Room 412 for Dana", "the name they typed")
        // Who shared it, or which advert it came from, lets nobody in.
        for link in ["https://hotel.example/stay", "https://hotel.example/stay?utm_source=x&page=2",
                     "https://hotel.example/stay?gclid=Cj0KCQiAhc7yBRDnARIsAGdIPzXyZ8fGq1&fbclid=IwAR0q9XyZabcDEF123456ghiJKL7890",
                     "https://hotel.example/stay#utm_source=Cj0KCQiAhc7yBRDnARIsAGdIPzXyZ8fGq1"] {
            let (part, json) = try part(link)
            XCTAssertTrue(json.contains("Dana") && json.contains("CANARY"), "\(link): \(json)")
            XCTAssertTrue(part.isWhole && !part.hasMore, link)
        }
    }

    /// A place on a public map, or a post on Reddit, is the same for anyone who opens it.
    func testPublicMapAndRedditLinksSendThePagesWords() throws {
        func part(_ link: String) throws -> SharedOffer.Part {
            let item = ExtractionPipeline.parse(input: ShareInput(url: try XCTUnwrap(URL(string: link), link)),
                                                metadata: LinkMetadata(title: "Blue Door Bakery", imageURL: URL(string: "https://i.ytimg.com/a.jpg")))
            let offer = SharedOffer([SharedOffer.Save(id: UUID(), item: item, hasOwnName: false, hasOwnPicture: false, isDone: false)])
            return try XCTUnwrap(offer.parts.first, link)
        }
        let place = "maps/place/Blue+Door+Bakery/@37.7763,-122.4233,17z/data=!3m1!4b1!4m6!3m5!1s0x808580a1b2c3d4e5:0x1a2b3c4d5e6f7a8b!8m2!3d37.77!4d-122.42!16s%2Fg%2F11abcdefgh"
        let reddit = "r/food/comments/1abc2de/title_of_post/?share_id=AbCdEf123456789ghij"
        for link in ["https://www.google.com/\(place)", "https://google.com/\(place)", "https://maps.google.com/\(place)",
                     "https://www.google.com/\(place)?entry=ttu&g_ep=EgoyMDI2MTIxMC4wIKXMDSoASAFQAw%3D%3D", "https://maps.app.goo.gl/AbCdEf123456789xY?g_st=ic",
                     "https://maps.apple.com/place?place-id=I7C250D2CDC364A9BQ7xPm2&q=Blue%20Door%20Bakery", "https://maps.apple.com/?auid=1234567890&ll=37.77,-122.42&q=Blue%20Door%20Bakery",
                     "https://maps.apple/p/AbCdEf123456789xY", "https://www.reddit.com/\(reddit)", "https://reddit.com/\(reddit)", "https://old.reddit.com/\(reddit)"] {
            let part = try part(link)
            XCTAssertFalse(part.hasDoubtfulLink, link)
            XCTAssertTrue(part.isWhole && !part.hasMore, link)
            XCTAssertEqual(part.content.title, "Blue Door Bakery", link)
            XCTAssertNotNil(part.content.imageURL, link)
        }
        // Where someone lives or is, what else is in the link, and hosts that only look like these.
        for link in ["https://www.google.com/maps/place/Home/@37.7,-122.4,17z", "https://maps.google.com/?q=home", "https://maps.apple.com/?q=Home&ll=37.7,-122.4",
                     "https://maps.apple.com/?ll=37.7,-122.4&q=My%20Location", "https://maps.google.com/?saddr=1+Elm+St&daddr=Pier+39", "https://maps.apple.com/?saddr=1+Elm+St&daddr=Pier+39",
                     "https://www.google.com/maps/dir/1+Elm+St/Pier+39/@37.7,-122.4,14z", "https://maps.apple.com/directions?source=1+Elm+St&destination=Pier+39",
                     "https://www.google.com/maps/location-sharing/live", "https://www.google.com/\(place)?token=KEY1", "https://www.google.com/\(place)?email=dana@mail.example",
                     "https://maps.app.goo.gl/AbCdEf123456789xY?pin=4471", "https://maps.app.goo.gl/reset/AbCdEf123456789xY",
                     "https://www.google.com.evil.example/\(place)", "https://evilgoogle.com/\(place)", "https://maps.app.goo.gl.evil.example/AbCdEf123456789xY",
                     "https://maps.apple.com.evil.example/p/AbCdEf123456789xY", "https://www.reddit.com.evil.example/\(reddit)", "https://notreddit.com/\(reddit)",
                     "https://www.reddit.com/\(reddit)&token=KEY1", "https://www.reddit.com/reset/abc?share_id=AbCdEf123456789ghij"] {
            let part = try part(link)
            XCTAssertTrue(part.hasDoubtfulLink && !part.isWhole, link)
            XCTAssertNotEqual(part.content.title, "Blue Door Bakery", link)
            XCTAssertNil(part.content.imageURL, link)
        }
    }

    /// What lets someone in never goes, and what a page needs stays.
    func testLinksAreCleaned() throws {
        func sent(_ link: String) throws -> URL? { SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: try XCTUnwrap(URL(string: link), link))).url }
        for (link, expected) in [
            ("https://shop.example/orders/1187?key=TOKENCANARY&utm_source=x#auth=FRAGCANARY", "https://shop.example/orders/1187"),
            ("https://user:PASSCANARY@host.example/a", "https://host.example/a"), ("https://user@host.example/a", "https://host.example/a"),
            ("https://docs.example/d/1/edit?usp=sharing&authkey=TOKENCANARY", "https://docs.example/d/1/edit"),
            ("https://a.example/?id=7&accessToken=CANARY&X-Amz-Signature=CANARY&PHPSESSID=CANARY&user%5Bpassword%5D=CANARY", "https://a.example/?id=7"),
            ("https://a.example/#/cart?session=CANARY&tab=2", "https://a.example/#/cart?tab=2"), ("https://a.example/cart;jsessionid=CANARY/b?x=1", "https://a.example/cart/b?x=1"),
            ("https://l.example/?u=https%3A%2F%2Fme%3ACANARY%40a.example%2Fb%3Ftoken%3DCANARY%26c%3D1&n=2", "https://l.example/?u=https%3A%2F%2Fa.example%2Fb%3Fc%3D1&n=2"),
            ("https://a.example/?gclid=1&UTM_Whatever=2&page=3", "https://a.example/?page=3"),
        ] {
            let url = try XCTUnwrap(sent(link))
            XCTAssertEqual(url.absoluteString, expected)
            XCTAssertEqual(try sent(expected), url, "nothing more to take out")
        }
        for link in ["https://www.youtube.com/watch?v=jNQXAC9IVRw&t=30s", "https://shop.example/p/linen-jacket?variant=4021&sku=AB-12&color=dark%20red&q=a+b", "https://a.example/?author=1&keyword=b&monkey=c&keys",
                     "https://maps.example.com/?q=Cafe&ll=40.1,-73.9", "https://a.example/news/2024/05/01/best-ramen-in-town?id=12#comments", "https://example.com/a%2Fb?c=%26&d"] {
            XCTAssertEqual(try sent(link)?.absoluteString, link)
        }
    }

    /// Other ways of writing the same things.
    func testMoreWaysOfWritingAKeyInALink() throws {
        func sent(_ link: String) throws -> String? { SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: try XCTUnwrap(URL(string: link), link))).url?.absoluteString }
        for (link, expected) in [
            ("https://a.example/#token=CANARY?x=1", "https://a.example/#?x=1"), ("https://a.example/#/p?tab=2", "https://a.example/#/p?tab=2"),
            ("https://a.example/?a=1;token=CANARY", "https://a.example/?a=1"), ("https://a.example/?a=1;session=CANARY;b=2", "https://a.example/?a=1;b=2"),
            ("https://a.example/cart;sid=CANARY/b", "https://a.example/cart/b"),
            ("https://a.example/cart%3Bjsessionid=CANARY", "https://a.example/cart"),
            // Nothing follows `token`, but it's named as a key, so the whole of it goes.
            ("https://a.example/?token;x=1", "https://a.example/"), ("https://a.example/?token=CANARY;x=CANARY&c=3", "https://a.example/?c=3"),
        ] {
            XCTAssertEqual(try sent(link), expected, link)
        }
        for link in ["https://a.example/?q=a;b&c=1", "https://a.example/shoes;color=red?x=1"] {
            XCTAssertEqual(try sent(link), link)
        }
    }

    /// The person is asked to look at the links that may be theirs alone.
    func testLinksThatMayBePersonalAreSaidSo() throws {
        func isDoubtful(_ link: String) throws -> Bool { try XCTUnwrap(SharedOffer([save("A", url: link)]).parts.first).hasDoubtfulLink }
        for link in ["https://x.example/reset/TOKENCANARY", "https://shop.example/orders/1187", "https://a.example/?email=dana@mail.example", "https://a.example/?code=1234", "https://a.example/d/1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms",
                     "https://a.example/v/3f2504e0-4f89-11d3-9a0c-0305e82c3301", "https://a.example/#Zm9vYmFyMTIzNDU2Nzg5", "https://hotel.example/manage/QX7", "https://drive.example/?resourcekey=0-abc", "https://l.example/?u=https%3A%2F%2Fa.example%2Freset%2Fabc",
                     "https://a.example/?b7Qx9kLmP2sVt8Yz", "https://a.example/#/reset/abc", "https://a.example/#/v/3f2504e0-4f89-11d3-9a0c-0305e82c3301", "https://a.example/u/dana@mail.example/list",
                     "https://a.example/?a=1;sid=QX7&c=3"] {
            XCTAssertTrue(try isDoubtful(link), link)
        }
        for link in ["https://www.youtube.com/watch?v=jNQXAC9IVRw", "https://www.instagram.com/p/C4abcDEFghijKLMNOP/", "https://a.example/recipes/best-lemon-orzo-dinner-in-25-minutes", "https://shop.example/p/jacket?variant=40211234567&sku=AB-12",
                     "https://a.example/news/2024/05/01/ramen#comments", "https://example.com",
                     "https://a.example/@dana/best-ramen", "https://a.example/#/recipes/soup", "https://a.example/?includeInactiveListings=true"] {
            XCTAssertFalse(try isDoubtful(link), link)
        }
        let order = SharedOffer([save("B", url: "https://x.example/b"), save("Own", summary: "words"), save("A", url: "https://x.example/reset/abc")]).inOrderOfCare
        XCTAssertEqual(order.map(\.content.title), ["A", "Own", "B"])
        let offer = SharedOffer([save("A", url: "https://x.example/reset/abc"), save("B", url: "https://x.example/b")])
        XCTAssertEqual(SharedWords.doubtfulLinks(offer), "One link may be meant only for you. Check it first.")
        XCTAssertNil(SharedWords.doubtfulLinks(SharedOffer([save("B", url: "https://x.example/b")])))
        XCTAssertTrue(offer.parts[0].content.shown.contains(SharedContent.Shown(title: "Link", lines: ["https://x.example/reset/abc"])), "the whole of it")
    }

    /// Links to a booking, a meeting, a chat or a file that whoever has the link can get into.
    func testLinksThatLetSomeoneInAreLeftOutOfAMessage() throws {
        for link in ["https://secure.booking.com/confirmation.html?bn=1&pincode=4411", "https://secure.booking.com/help", "https://hotel.example/stay?pincode=4411",
                     "https://files.example/f/a?rlkey=QX7", "https://a.example/?access=QX7", "https://post.example/find?trknbr=1234", "https://post.example/find?tracknum=1234",
                     "https://a.example/join/QX7", "https://a.example/rsvp/QX7", "https://a.example/trips/QX7", "https://l.example/?u=https%3A%2F%2Fsecure.booking.com%2Fa",
                     "https://meet.google.com/abc-defg-hij", "https://zoom.us/j/99", "https://us02web.zoom.us/j/99", "https://discord.gg/QX7", "https://we.tl/t-QX7", "https://1drv.ms/u/QX7",
                     "https://wa.me/15550100", "https://partiful.com/e/QX7", "https://www.partiful.com/e/QX7", "https://www.evite.com/event/QX7", "https://www.dropbox.com/s/QX7/a.pdf"] {
            XCTAssertTrue(SharedOffer.isOwnLink(try XCTUnwrap(URL(string: link), link)), link)
            XCTAssertEqual(SharedOffer.message(name: "Trip", saves: [save("A", url: link)]), "Trip\n\nA (link left out)", link)
        }
        for link in ["https://zoom.us.example/j/99", "https://www.dropbox.com/features", "https://notdiscord.gg.example/a"] {
            XCTAssertFalse(SharedOffer.isOwnLink(try XCTUnwrap(URL(string: link), link)), link)
        }
    }

    /// A shop's marks written in code are taken out like any other.
    func testAShopLinkWithItsMarksWrittenInCodeComesToAnEnd() throws {
        let link = "https://shop.example/products/shoe?%5Fpos=1&%5Fsid=abcdef123&%5Fss=r", clean = "https://shop.example/products/shoe"
        XCTAssertEqual(SharedOffer.message(name: "A", saves: [save("B", url: link)]), "A\n\nB\n" + clean)
        var content = SharedContent(ParsedItem(category: .idea, title: "B", platform: .web))
        content.url = URL(string: link)
        XCTAssertEqual(content.limited().url?.absoluteString, clean)
    }

    func testMoreLinksThatBelongToOnePersonAreLeftOut() throws {
        for link in ["https://www.booking.com/confirmation.en-gb.html?bn=1", "https://www.booking.com/mytrips.html?bn=1", "https://t.me/joinchat/QX7",
                     "https://www.icloud.com/sharedalbum/#B0aQX7", "https://photos.app.goo.gl/QX7", "https://www.instagram.com/direct/t/123/",
                     "https://www.amazon.com/hz/wishlist/ls/QX7", "https://zoom.us./j/99", "https://secure.booking.com./help", "https://www.instagram.com./direct/t/123/"] {
            XCTAssertEqual(SharedOffer.message(name: "Trip", saves: [save("A", url: link)]), "Trip\n\nA (link left out)", link)
            XCTAssertTrue(SharedOffer.isOwnLink(try XCTUnwrap(URL(string: link), link)), link)
        }
        for link in ["https://a.example/direct/sale", "https://icloud.com.example/sharedalbum/", "https://www.amazon.com/hz/mobile"] {
            XCTAssertFalse(SharedOffer.isOwnLink(try XCTUnwrap(URL(string: link), link)), link)
        }
        // The dot goes, and the rest of the rules apply as they do without it.
        XCTAssertEqual(SharedOffer.message(name: "A", saves: [save("B", url: "https://www.booking.com./hotel/pt/casa-azul.html?sid=CANARY")]),
                       "A\n\nB\nhttps://www.booking.com/hotel/pt/casa-azul.html")
    }

    /// A post goes by its own address, so nothing says who shared it.
    func testAPostIsSentByItsOwnAddress() throws {
        for (link, expected) in [
            ("https://www.pinterest.com/pin/123/sent/?invite_code=CANARY&sender=CANARY", "https://www.pinterest.com/pin/123/"),
            ("https://www.tiktok.com/@a/video/12?u_code=CANARY&sec_user_id=CANARY", "https://www.tiktok.com/@a/video/12"),
            ("https://x.com/a/status/12?t=CANARY&s=46", "https://x.com/a/status/12"),
            ("https://www.instagram.com/reels/C4x/?email=dana@mail.example", "https://www.instagram.com/reel/C4x/"),
            ("https://www.youtube.com/watch?v=abc&list=CANARY&t=30s", "https://www.youtube.com/watch?v=abc&t=30s"),
            ("https://youtu.be/abc?si=CANARY&list=CANARY", "https://youtu.be/abc"), ("https://youtu.be/abc?t=42&pp=CANARY", "https://youtu.be/abc?t=42"),
            ("https://www.youtube.com/shorts/abc?t=CANARY", "https://www.youtube.com/shorts/abc"),
        ] {
            XCTAssertEqual(SharedOffer.message(name: "A", saves: [save("B", url: link)]), "A\n\nB\n" + expected, link)
        }
    }

    /// Pages anyone can open, on sites where the whole address says so, go written afresh.
    func testCommonPublicPagesGoWrittenAfresh() throws {
        let track = "1A2b3C4d5E6f7G8h9I0jKl", album = "OLAK5uy_kAbCdEfGhIjKlMnOpQrStUvWxYz012345"
        for (link, expected) in [
            ("https://open.spotify.com/track/\(track)?si=CANARY&pt=CANARY", "https://open.spotify.com/track/\(track)"),
            ("https://open.spotify.com/intl-de/episode/\(track)", "https://open.spotify.com/episode/\(track)"),
            ("https://music.youtube.com/playlist?list=\(album)&si=CANARY", "https://music.youtube.com/playlist?list=\(album)"),
            ("https://www.ebay.com/itm/Old-Lamp/123456789012?hash=CANARY&var=4021&_trksid=CANARY#a", "https://www.ebay.com/itm/123456789012?var=4021"),
            ("https://www.ebay.co.uk/itm/123456789?mkcid=CANARY", "https://www.ebay.co.uk/itm/123456789"),
            ("https://shop.example/en-us/products/linen-jacket?_pos=2&_sid=0a1b2c3d4&_ss=r&_psq=jacket&_fid=1&_v=1.0&variant=4021", "https://shop.example/en-us/products/linen-jacket?variant=4021"),
            ("https://www.uniqlo.com/us/en/products/E123456-000/00?colorDisplayCode=09&sizeDisplayCode=003&x=CANARY", "https://www.uniqlo.com/us/en/products/E123456-000/00?colorDisplayCode=09&sizeDisplayCode=003"),
            ("https://www.booking.com/hotel/pt/casa-azul.en-gb.html?sid=CANARY&checkin=2027-01-02#map", "https://www.booking.com/hotel/pt/casa-azul.en-gb.html"),
            ("https://www.amazon.com/Linen-Jacket/dp/B0ABCD1234/ref=sr_1_3?keywords=CANARY&sid=CANARY", "https://www.amazon.com/dp/B0ABCD1234"),
            ("https://m.amazon.com/gp/product/B0ABCD1234?psc=1", "https://m.amazon.com/dp/B0ABCD1234"),
        ] {
            let url = try XCTUnwrap(URL(string: link), link)
            XCTAssertFalse(SharedOffer.isOwnLink(url), link)
            XCTAssertEqual(SharedOffer.message(name: "A", saves: [save("B", url: link)]), "A\n\nB\n" + expected, link)
            XCTAssertEqual(try XCTUnwrap(SharedOffer([save("B", url: link)]).parts.first).content.url?.absoluteString, expected, link)
        }
        // Anything that doesn't match to the letter is judged as any link.
        for link in ["https://open.spotify.com.example/track/\(track)?sid=QX7", "https://open.spotify.com/track/\(track)/more?sid=QX7", "https://open.spotify.com:8443/track/\(track)?sid=QX7",
                     "http://www.ebay.com/itm/123456789012?hash=QX7", "https://www.ebay.com/ord/itm/123456789012?order=QX7", "https://www.booking.com/myreservations.html?sid=QX7",
                     "https://shop.example/products/linen-jacket?_sid=QX7&_pos=2&_ss=r", "https://shop.example/products/linen-jacket?_pos=2&_sid=0a1b2c3d4&_ss=r&email=dana@mail.example",
                     "https://www.amazon.com/gp/your-account/order-details?orderID=QX7", "https://smile.amazon.example/dp/B0ABCD1234?sid=QX7"] {
            XCTAssertTrue(SharedOffer.isOwnLink(try XCTUnwrap(URL(string: link), link)), link)
        }
        for link in ["https://open.spotify.com/playlist/\(track)?si=CANARY&pt=QX7", "https://www.youtube.com/playlist?list=PLmine"] {
            XCTAssertEqual(try XCTUnwrap(SharedOffer([save("B", url: link)]).parts.first).content.url?.absoluteString.contains("list"), true, link)
        }
    }

    /// Whatever is sent can be read on screen first.
    func testEverythingSentIsShown() throws {
        let place = PlaceDetails(name: "Pier", address: "1 Main St", city: "Lisbon", kind: "Café", latitude: 38.25, longitude: -9.5)
        let other = PlaceDetails(name: "Tower", address: "2 Side St", city: "Porto", kind: "Sight", latitude: 41.25, longitude: -8.5)
        let details = ItemDetails(recipe: RecipeDetails(servings: "4", totalTime: "25 min", ingredients: ["1 lemon"], steps: ["Stir"]), place: place,
                                  product: ProductDetails(price: "$12", store: "Shop", brand: "Brand"), trip: TripDetails(stops: ["Big Sur"], durationDays: 3),
                                  places: [other], facts: ["Shape: almond"], list: ["Yarn"], steps: ["Knit"])
        let item = ParsedItem(category: .place, title: "A title", summary: "A summary", imageURL: URL(string: "https://i.ytimg.com/a.jpg"), author: "@someone",
                              platform: .youtube, sourceURL: URL(string: "https://youtu.be/abc"), details: details)
        let content = SharedContent(item), shown = content.shown.flatMap(\.lines).joined(separator: "\n")
        func leaves(_ value: Any) -> [String] {
            if let values = value as? [String: Any] { return values.values.flatMap(leaves) }
            if let values = value as? [Any] { return values.flatMap(leaves) }
            return ["\(value)"]
        }
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(content))
        let hidden = leaves(json).filter { !shown.contains($0) }
        XCTAssertEqual(leaves(json).count, 31)
        XCTAssertEqual(Set(hidden), ["place", "youtube", "https://i.ytimg.com/a.jpg"], "said in words")
        XCTAssertTrue(content.shown.contains(SharedContent.Shown(title: "Kind", lines: ["Place"])))
        XCTAssertTrue(content.shown.contains(SharedContent.Shown(title: "From", lines: ["@someone", "YouTube"])))
        XCTAssertTrue(content.shown.contains { $0.title == "Picture" })
        XCTAssertEqual(SharedContent(ParsedItem(category: .idea, title: "A note", platform: .text)).shown.map(\.title), ["Name"])
        let name = SharedContent(ParsedItem(category: .idea, title: "A note", platform: .text)), sent = try JSONEncoder().encode(name)
        XCTAssertFalse(String(decoding: sent, as: UTF8.self).contains("idea"), "nor sent")
        XCTAssertEqual(try JSONDecoder().decode(SharedContent.self, from: sent), name)
    }

    /// The name of a site goes by the link, whatever the sender says.
    func testThePlatformComesFromTheLink() throws {
        for (url, says, expected) in [("https://example.com/p/ABC/", "instagram", SourcePlatform.web), ("https://instagram.com.example.com/p/ABC/", "instagram", .web),
                                      ("https://www.instagram.com/p/ABC/", "web", .instagram), ("", "tiktok", .text)] {
            let json = #"{"title":"A","platform":"\#(says)","category":"idea","url":"\#(url)"}"#
            guard case .save(_, let content) = try SharedRecord(.save, subject: SharedID(), json: Data(json.utf8)) else { return XCTFail() }
            XCTAssertEqual(content.platform, expected, url)
        }
    }

    func testNoMoreThanFits() {
        let saves = (0..<210).map { save("Save \($0)") }
        XCTAssertEqual(SharedOffer(saves).parts.count, 200)
        XCTAssertEqual(SharedOffer(saves).leftOut, 10)
        XCTAssertEqual(SharedOffer(saves, room: 3).leftOut, 207)
        XCTAssertEqual(SharedOffer(saves, room: -1).parts.count, 0)
    }

    func testACopyUsesWhatIsThere() {
        func post(_ url: String?, source: UUID? = nil) -> SharedDisplay.Post {
            SharedDisplay.Post(content: SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: url.flatMap(URL.init(string:)))), addedBy: [], source: source)
        }
        let mine = UUID(), same = UUID()
        let posts = [post(nil, source: mine), post("https://www.instagram.com/reel/ABC/"), post(nil), post("https://example.com/x", source: UUID())]
        let library: [(id: UUID, url: URL?)] = [(mine, nil), (same, URL(string: "https://www.instagram.com/p/ABC/?igsh=2"))]
        let places = SharedCopy.places(for: posts, library: library)
        XCTAssertEqual(places, [.existing(mine), .existing(same), .new(posts[2].id.uuid), .new(posts[3].id.uuid)])
        // A second time.
        let again = SharedCopy.places(for: posts, library: library + [(posts[2].id.uuid, nil), (posts[3].id.uuid, nil)])
        XCTAssertEqual(again, [.existing(mine), .existing(same), .existing(posts[2].id.uuid), .existing(posts[3].id.uuid)])
    }

    func testAnInviteInAWholeMessage() throws {
        let invite = SharedInvite(), link = try XCTUnwrap(invite.link(on: site))
        XCTAssertEqual(SharedInvite.find(in: SharedWords.message(name: "Nails", link: link), on: [site]), invite)
        XCTAssertEqual(SharedInvite.find(in: "here: \(invite.code)\nsee you", on: [site]), invite)
        let links = try XCTUnwrap(SharedInvite.site(domain: "share.example.com")), onDomain = try XCTUnwrap(invite.link(on: links))
        XCTAssertEqual(onDomain.host, "share.example.com")
        XCTAssertEqual(SharedInvite.find(in: SharedWords.message(name: "Nails", link: onDomain, opensApp: true), on: [links, site]), invite)
        XCTAssertEqual(SharedInvite.find(in: link.absoluteString, on: [links, site]), invite, "from before there was a domain")
        XCTAssertNil(SharedInvite.find(in: onDomain.absoluteString, on: [site]))
        for wrong in [nil, "", "example", "https://example.com", "example.com/a", "example.com:80", "a@example.com", "example.com#a", " example.com"] {
            XCTAssertNil(SharedInvite.site(domain: wrong), wrong ?? "nil")
        }
        for around in ["(%)", "“%”", "%.", "<%>,"] {
            XCTAssertEqual(SharedInvite.find(in: "Look: " + around.replacingOccurrences(of: "%", with: link.absoluteString), on: [site]), invite, around)
        }
        XCTAssertNil(SharedInvite.find(in: "https://example.com/j/abc#def", on: [site]))
        XCTAssertNil(SharedInvite.find(in: SharedWords.message(name: "Nails", link: link), on: [URL(string: "https://other.example")!]))
        XCTAssertNil(SharedInvite.find(in: String(repeating: "a ", count: 5_000) + invite.code, on: [site]))
    }

    /// Nothing that's kept or read has the secret of an invite in it.
    func testTheSecretOfAnInviteIsLeftOut() async throws {
        let invite = SharedInvite(), link = try XCTUnwrap(invite.link(on: site)), secret = try XCTUnwrap(link.fragment)
        let other = try XCTUnwrap(invite.link(on: URL(string: "https://elsewhere.example")!))
        func broken(_ part: String, _ change: String) -> String { "Join: " + link.absoluteString.replacingOccurrences(of: part, with: change) + " See you" }
        func plain(_ text: String) -> String { text.removingPercentEncoding?.removingPercentEncoding ?? text }
        func inside(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        for text in [link.absoluteString, "Join (\(link.absoluteString)). See you", invite.code, "code: \(invite.code)!", other.absoluteString,
                     link.absoluteString.replacingOccurrences(of: "#", with: "%23"), String(repeating: "a ", count: 5_000) + link.absoluteString,
                     // Broken by a space or a line, or inside another link.
                     broken("#", " #"), broken("#", "\n#"), broken("#", "# "), broken("#", "#\n"), broken("#", " \u{200B}# "), broken("/j/", "/j/ "),
                     broken(secret, secret.prefix(20) + "\n" + secret.dropFirst(20)), invite.code.replacingOccurrences(of: ".", with: ". "),
                     "https://l.example/l.php?u=\(inside(link.absoluteString))&h=1", "https://l.example/l.php?u=\(inside(inside(link.absoluteString)))&h=1",
                     "https://l.example/?u=\(inside(invite.code))&h=1", inside(link.absoluteString + "?a=b").replacingOccurrences(of: "%2D", with: "-")] {
            XCTAssertTrue(SharedInvite.isIn(text), text)
            let safe = SharedInvite.withoutSecrets(text)
            for part in [secret.prefix(20), secret.suffix(20)] { XCTAssertFalse(plain(safe).contains(part), safe) }
            XCTAssertTrue(plain(safe).contains(invite.id.text), "the rest stays")
            for input in [ShareInput(text: text), ShareInput(url: link, text: text)] {
                XCTAssertTrue(input.holdsInvite)
                let read = await ExtractionPipeline(fetcher: nil).read(input).item
                for kept in [read, ExtractionPipeline.parse(input: input, metadata: nil)] {
                    XCTAssertFalse(String(decoding: try JSONEncoder().encode(kept), as: UTF8.self).contains(secret.suffix(20)), text)
                }
                XCTAssertFalse(input.withoutInviteSecret.holdsInvite)
            }
        }
        struct Looking: MetadataFetching {
            let onLook: @Sendable (URL) -> Void
            func fetchMetadata(for url: URL) async throws -> LinkMetadata { onLook(url); throw LinkRefused() }
        }
        let looked = expectation(description: "looked")
        _ = await ExtractionPipeline(fetcher: Looking { XCTAssertNil($0.fragment); looked.fulfill() }).read(ShareInput(url: link))
        await fulfillment(of: [looked], timeout: 1)
        XCTAssertEqual(SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: link)).url?.fragment, nil)
        for text in ["https://example.com/a#part", "Buy yarn. Then knit", "https://www.instagram.com/p/ABC/", "https://example.com/j/#part", "100% wool #knit",
                     "https://example.com/j/abc #knitting for a long weekend", "https://l.example/?u=https%3A%2F%2Fexample.com%2Fa%23part"] { XCTAssertEqual(SharedInvite.withoutSecrets(text), text) }
        XCTAssertEqual(SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: URL(string: "https://example.com/a#part"))).url?.fragment, "part")
    }

    /// Text may be anything, and as long as anyone likes.
    func testLongTextIsSearchedQuickly() throws {
        let invite = SharedInvite(), link = try XCTUnwrap(invite.link(on: site)), id = invite.id.text, half = invite.code.suffix(30)
        let parts = ["/j/a?", "/j/", "/j/a", "/j/a#", "/j/a?#", "%2Fj%2F", "%2Fj%2Fa%3F", "%25", "%2523", "#", "# ", "/j/a # b ", "a.", "\(id).", "\(id) ", "/j/\(id) # \(half) ", "a", " ", "\u{200B}", "é", link.absoluteString]
        for part in parts {
            let text = String(repeating: part, count: 1_000_000 / part.utf8.count)
            let started = Date()
            XCTAssertEqual(InviteSecrets(in: text).found.isEmpty, !["/j/a#", "/j/a?#", link.absoluteString].contains(part), "all of it: \(part)")
            let input = ShareInput(url: URL(string: "https://example.com/" + String(text.prefix(200_000)).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!), text: text)
            XCTAssertFalse(input.withoutInviteSecret.holdsInvite, part)
            XCTAssertLessThanOrEqual(SharedInvite.withoutSecrets(text).utf8.count, 60_000, part)
            _ = SharedContent(ParsedItem(category: .idea, title: "A", platform: .web, sourceURL: input.url))
            XCTAssertLessThan(Date().timeIntervalSince(started), 20, part)
        }
    }

    /// Long text is cut, and a secret isn't cut in two.
    func testNoPartOfASecretIsLeftAtTheCut() throws {
        let invite = SharedInvite(), secret = try XCTUnwrap(invite.link(on: site)?.fragment)
        for start in [59_920, 59_950, 59_990] {
            let text = String(repeating: "a ", count: start / 2) + invite.code + " and more"
            let safe = SharedInvite.withoutSecrets(text)
            XCTAssertFalse(safe.contains(secret.prefix(8)))
            XCTAssertGreaterThan(safe.count, 59_000)
        }
    }

    /// The link and the text are kept apart, so the secret can end up in the text.
    func testASecretBesideItsLink() throws {
        let invite = SharedInvite(), link = try XCTUnwrap(invite.link(on: site)), secret = try XCTUnwrap(link.fragment)
        for gap in [" #", "\n#", "# "] {
            let input = ShareInput(text: "Join " + link.absoluteString.replacingOccurrences(of: "#", with: gap) + " soon").normalized()
            XCTAssertNotNil(input.url)
            XCTAssertTrue(input.holdsInvite, gap)
            let safe = input.withoutInviteSecret
            XCTAssertFalse(safe.text?.contains(secret) ?? true, gap)
            XCTAssertTrue(safe.text?.contains("soon") ?? false)
            XCTAssertFalse(safe.holdsInvite)
        }
    }
}

final class SharedReportTests: XCTestCase {
    private let me = SharedDisplay.Person(name: "Ana", isMe: true), ben = SharedDisplay.Person(name: "Ben & Co\nCollection: Other", isOwner: true)

    private func shared() -> SharedDisplay {
        var shared = SharedDisplay(name: "Nails", style: CollectionStyle(.looks, .tried), people: [me, ben], posts: [], isMine: false)
        shared.reference = "abc"
        return shared
    }

    private func post(_ people: [SharedDisplay.Person]) -> SharedDisplay.Post {
        SharedDisplay.Post(content: SharedContent(ParsedItem(category: .idea, title: "Red?&body=x", platform: .web, sourceURL: URL(string: "https://example.com/a?b=c&d=e"))), addedBy: people)
    }

    func testAReportSaysWhatItIsAbout() throws {
        let report = try XCTUnwrap(SharedReport(.post(post([me, ben])), in: shared()))
        XCTAssertEqual(report.details, ["Save: Red?&body=x", "Link: https://example.com/a?b=c&d=e", "Added by: Ben & Co Collection: Other (\(ben.id.text))", "Collection: Nails (abc)"])
        let mail = try XCTUnwrap(report.mail(to: "help@example.com"))
        XCTAssertTrue(mail.absoluteString.hasPrefix("mailto:help@example.com?subject="))
        let items = try XCTUnwrap(URLComponents(url: mail, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.map(\.name), ["subject", "body"])
        XCTAssertEqual(items[1].value?.hasSuffix(report.details.joined(separator: "\n")), true)
        XCTAssertNil(report.mail(to: ""))

        let person = try XCTUnwrap(SharedReport(.person(ben), in: shared()))
        XCTAssertEqual(person.details, ["Person: Ben & Co Collection: Other (\(ben.id.text))", "Collection: Nails (abc)"])
    }

    func testAWholeCollectionCanBeReported() throws {
        let report = try XCTUnwrap(SharedReport(.collection, in: shared()))
        XCTAssertEqual(report.name, "Nails")
        XCTAssertEqual(report.details, ["Collection: Nails (abc)"])
        var alone = shared()
        alone.people = [me]
        XCTAssertNil(SharedReport(.collection, in: alone), "there's nobody else")
    }

    func testWhatCanBeDoneAboutItNow() throws {
        var mine = SharedDisplay(name: "Nails", style: CollectionStyle(.looks, .tried), people: [me, ben], posts: [], isMine: true)
        XCTAssertEqual(try XCTUnwrap(SharedReport(.person(ben), in: mine)).whatToDoNow(in: mine),
                       "You can remove a person under People. They see nothing new, and can’t add anything. They keep what they’ve already seen.")
        mine.state = .ended
        XCTAssertNil(try XCTUnwrap(SharedReport(.person(ben), in: mine)).whatToDoNow(in: mine))
    }

    func testNobodyReportsThemselves() {
        XCTAssertNil(SharedReport(.person(me), in: shared()))
        XCTAssertNil(SharedReport(.post(post([me])), in: shared()))
    }
}

final class SharedWordsTests: XCTestCase {
    /// What a row says before it's opened.
    func testARowSaysWhetherOwnWordsGo() throws {
        func hint(_ url: String? = nil, picture: Bool = false, summary: String? = nil, whole: Bool = false) throws -> String {
            let id = UUID(), item = ParsedItem(category: .idea, title: "A", summary: summary, platform: .web, sourceURL: url.flatMap(URL.init(string:)), origin: url == nil ? nil : .page)
            let save = SharedOffer.Save(id: id, item: item, hasOwnName: true, hasOwnPicture: picture, isDone: false)
            return SharedWords.hint(try XCTUnwrap(SharedOffer([save], whole: whole ? [id] : []).parts.first), hasOwnPicture: save.hasOwnPicture)
        }
        XCTAssertEqual(try hint(picture: true), "Only the name goes, not the picture")
        XCTAssertEqual(try hint(picture: true, summary: "Ask for Mia"), "Only the name goes, not the picture · Tap to choose")
        XCTAssertEqual(try hint(picture: true, summary: "Ask for Mia", whole: true), "With your own words")
        XCTAssertEqual(try hint(summary: "Words"), "Only the name goes · Tap to choose")
        XCTAssertEqual(try hint(), "Only the name goes")
        XCTAssertEqual(try hint("https://a.example/x"), "See what goes")
        XCTAssertEqual(try hint("https://a.example/reset/abc"), "Check the link")
    }

    func testACollectionsNameKeepsNoInviteSecret() throws {
        let link = try XCTUnwrap(SharedInvite().link(on: site)), secret = try XCTUnwrap(link.fragment)
        let name = SharedLimit.collectionName("Ours \(link.absoluteString)")
        XCTAssertTrue(name.hasPrefix("Ours "), name)
        XCTAssertFalse(name.contains(secret.prefix(12)), name)
    }

    func testLeavingSaysWhatGoesFromThisPhone() {
        var mine = display(.working)
        XCTAssertEqual(SharedWords.leaving(mine), "It ends for everyone and goes from this iPhone, with what others added. Save a copy to keep it. Others keep what they’ve already seen.")
        XCTAssertEqual(SharedWords.leaving(display(.working, isMine: false)), "It goes from this iPhone. Save a copy to keep it. What you added stays with the others.")
        mine.isPaused = true
        XCTAssertTrue(SharedWords.leaving(mine).hasSuffix(" The others hear of it when sharing is back."))
    }

    /// The screen before sharing has to say exactly what goes.
    func testALinkThatMayBeTheirOwnSaysOnlyANameAndTheLinkGo() {
        func offer(_ count: Int) -> SharedOffer {
            SharedOffer((0..<count).map { _ in
                let item = ParsedItem(category: .idea, title: "Room 412", platform: .web, sourceURL: URL(string: "https://a.example/reset/abc"), origin: .page)
                return SharedOffer.Save(id: UUID(), item: item, hasOwnName: false, hasOwnPicture: false, isDone: false)
            })
        }
        XCTAssertEqual(SharedWords.sent(offer(1)), ["Only a name and the link of 1 save, because the page may be only for you.", "And that you added it."])
        XCTAssertEqual(SharedWords.sent(offer(2)).first, "Only a name and the link of 2 saves, because the pages may be only for you.")
    }

    func testALinkToCheckStillSaysWhenOwnWordsGo() throws {
        let id = UUID(), item = ParsedItem(category: .idea, title: "A", summary: "Ask for Mia", platform: .web, sourceURL: URL(string: "https://a.example/reset/abc"), origin: .page)
        let save = SharedOffer.Save(id: id, item: item, hasOwnName: true, hasOwnPicture: false, isDone: false)
        XCTAssertEqual(SharedWords.hint(try XCTUnwrap(SharedOffer([save]).parts.first), hasOwnPicture: false), "Check the link")
        XCTAssertEqual(SharedWords.hint(try XCTUnwrap(SharedOffer([save], whole: [id]).parts.first), hasOwnPicture: false), "With your own words · Check the link")
    }

    func testAnOwnerIsToldHowLongToWaitForSomeoneNew() {
        func text(_ strangers: Int, isMine: Bool = true) -> String? { display(.working, isMine: isMine, strangers: strangers).notice(isOnline: true)?.text }
        XCTAssertEqual(text(1)?.hasSuffix("Then you’ll see their name. If you don’t see it within a day, you can remove them."), true, text(1) ?? "")
        XCTAssertEqual(text(2)?.hasSuffix("Then you’ll see their names. If you don’t see them within a day, you can remove them."), true, text(2) ?? "")
        XCTAssertEqual(text(1, isMine: false)?.contains("within a day"), false, "only an owner can remove anyone")
    }

    func testAnInviteThatCanNeverWorkIsNotTriedAgain() {
        for failure in [SharedFailure.used, .taken, .ended, .notFound, .removed, .left] { XCTAssertTrue(SharedWords.isDeadInvite(failure), failure.rawValue) }
        for failure in [SharedFailure.offline, .busy, .paused, .waiting, .slowDown, .later, .off, .full, .failed, .unreachable] { XCTAssertFalse(SharedWords.isDeadInvite(failure), failure.rawValue) }
        XCTAssertFalse(SharedWords.isDeadInvite(SharedError.notReady))
        XCTAssertFalse(SharedWords.isDeadInvite(SharedError.needsUpdate))
        XCTAssertTrue(SharedWords.isDeadInvite(SharedError.unreadable), "it can’t be read")
        XCTAssertEqual(SharedWords.problem(SharedFailure.tooMany, while: .inviting), "Too many invites are still open. Cancel them, or wait until they run out.")
    }

    private let me = SharedDisplay.Person(name: "Ana", isMe: true, isOwner: true), ben = SharedDisplay.Person(name: "Ben"), cara = SharedDisplay.Person(name: "Cara")

    private func display(_ state: SharedDisplay.State, isMine: Bool = true, strangers: Int = 0) -> SharedDisplay {
        let owner = SharedDisplay.Person(name: "Ana", isMe: isMine, isOwner: true), other = SharedDisplay.Person(name: "Ben", isMe: !isMine)
        return SharedDisplay(name: "Nails", style: CollectionStyle(.looks, .tried), state: state, people: [owner, other], posts: [],
                             strangers: Set((0..<strangers).map { _ in SharedID() }), isMine: isMine)
    }

    func testEveryStateSaysWhatToDo() {
        let problems: [SharedEntry.Problem] = [.notFound, .waitingForOwner, .keysRefused, .needsNewCollection, .strangersHoldUpKeys, .newKeysLate, .tooManyStarted]
        let states = [.starting, .left, .removed, .ended, .withoutKeys, .needsUpdate] + problems.map(SharedDisplay.State.problem)
        for state in states {
            for isMine in [true, false] {
                let shown = display(state, isMine: isMine, strangers: state == .problem(.strangersHoldUpKeys) ? 1 : 0)
                let notice = shown.notice(isOnline: true)
                XCTAssertNotNil(notice, "\(state)")
                XCTAssertEqual(notice?.text.hasSuffix("."), true, "\(state)")
                XCTAssertFalse([notice?.title, notice?.text].compactMap { $0 }.contains { $0.contains("key") || $0.contains("server") || $0.contains("sync") }, "\(state)")
                // Only the owner can start again, and whoever can't write anything any more can keep it.
                if notice?.way == .startAgain { XCTAssertTrue(shown.canStartAgain) }
                if !shown.canChange, !shown.canStartAgain, state != .needsUpdate { XCTAssertEqual(notice?.way, .saveCopy, "\(state)") }
            }
        }
        XCTAssertNil(display(.working).notice(isOnline: true))
        XCTAssertEqual(display(.working).notice(isOnline: false)?.title, "You’re offline")
        XCTAssertEqual(display(.problem(.waitingForOwner), isMine: false).notice(isOnline: true)?.title, "Waiting for Ana")
        XCTAssertEqual(display(.removed, isMine: false).notice(isOnline: true)?.text.hasPrefix("Ana took you off"), true)
        XCTAssertEqual(display(.working, strangers: 2).notice(isOnline: true)?.title, "2 people just joined")
    }

    func testEveryFailureHasWords() {
        let all: [SharedFailure] = [.badRequest, .unauthorized, .notAllowed, .notFound, .oldKey, .changed, .waiting, .paused, .taken, .tooMany, .full, .removed, .left, .ended,
                                    .used, .tooBig, .slowDown, .tooManyStarted, .busy, .failed, .off, .offline, .unreachable, .later, .ownInvite, .alreadyIn, .needsNewCollection]
        for failure in all {
            for task in [SharedWords.Task.looking, .joining, .sharing, .inviting, .removing, .changing] {
                let words = SharedWords.problem(failure, while: task)
                XCTAssertTrue(words.hasSuffix("."), words)
                XCTAssertFalse(words.contains("_") || words.contains("server"), words)
            }
        }
        XCTAssertTrue(SharedWords.problem(SharedFailure.used, while: .joining).contains("already used"))
        XCTAssertTrue(SharedWords.problem(SharedFailure.notFound, while: .looking).contains("Ask for a new one"))
        XCTAssertFalse(SharedWords.problem(SharedFailure.notFound, while: .inviting).contains("Ask for a new one"))
        XCTAssertTrue(SharedWords.problem(SharedError.full, while: .changing).contains("200"))
        XCTAssertTrue(SharedWords.problem(SharedError.unreadable, while: .looking).contains("invite"))
    }

    /// "Added by you" is only ever about the person who reads it.
    func testNobodyIsCalledYou() throws {
        for name in ["you", "You", " YOU ", "y o u", "“you”", "yöu", "ｙｏｕ", "уоu", "Υου", "y\u{200D}ou", "yo\u{301}u", "y0u"] {
            XCTAssertFalse(SharedWords.canBeName(name), name)
            XCTAssertEqual(SharedGreeting(name: "Nails", ownerName: name).limited().ownerName, "Someone", name)
        }
        for name in ["Ana", "Youssef", "Yuna", "Younes", "Юля", "유나", "Ю"] {
            XCTAssertTrue(SharedWords.canBeName(name), name)
            XCTAssertEqual(SharedGreeting(name: "Nails", ownerName: name).limited().ownerName, name)
        }
    }

    func testNames() {
        XCTAssertEqual(SharedWords.addedBy([me]), "Added by you")
        XCTAssertEqual(SharedWords.addedBy([cara, me, ben]), "Added by you, Cara and Ben")
        XCTAssertEqual(SharedWords.done(.been, by: nil), "Been there")
        XCTAssertEqual(SharedWords.done(.tried, by: me), "Tried it, you")
        XCTAssertNil(SharedWords.with(SharedDisplay(name: "A", style: CollectionStyle(.list, .done), people: [me], posts: [])))
    }

    func testRemovingSaysAllOfIt() {
        var shown = SharedDisplay(name: "A", style: CollectionStyle(.list, .done), people: [me, ben, cara], posts: [])
        let one = SharedWords.removal(SharedRemovalPlan(people: [ben.id], stays: [me.id, cara.id], leaves: [ben.id]), from: shown)
        XCTAssertEqual(one, SharedWords.Removal(title: "Remove Ben?", text: "They won’t see anything new. They keep what they’ve already seen, and what they added stays.", button: "Remove", shouldWait: false))
        let more = SharedWords.removal(SharedRemovalPlan(people: [ben.id], stays: [me.id], leaves: [ben.id, cara.id], needsNewCollection: true), from: shown)
        XCTAssertTrue(more.text.contains("Cara already left.") && more.text.contains("start a new one"), more.text)
        // The strangers themselves: nobody else goes, so there's nobody to wait for.
        let stranger = SharedID()
        shown.strangers = [stranger]
        let unknown = SharedWords.removal(SharedRemovalPlan(people: [stranger], stays: [me.id], leaves: [], strangers: [stranger]), from: shown)
        XCTAssertEqual(unknown.title, "Remove this person?")
        XCTAssertFalse(unknown.shouldWait)
        XCTAssertEqual(unknown.button, "Remove")
    }

    func testWhenAnInviteEnds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let text = SharedWords.lasts(until: Date(timeIntervalSince1970: 1_800_000_000), calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(text, "It lets one person in, once, and works until Friday, January 15.")
    }
}
