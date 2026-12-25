import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Going from a shared collection to the library, and back.
@MainActor
final class SharedCopiesTests: XCTestCase {
    private let me = SharedDisplay.Person(name: "Ana", isMe: true), ben = SharedDisplay.Person(name: "Ben", isOwner: true)

    private func post(_ title: String, url: String? = nil, doneBy: SharedDisplay.Person? = nil, source: UUID? = nil) -> SharedDisplay.Post {
        let item = ParsedItem(category: .idea, title: title, author: "someone", platform: .instagram, sourceURL: url.flatMap(URL.init(string:)), details: ItemDetails(facts: ["Shape: almond"]))
        return SharedDisplay.Post(content: SharedContent(item), addedBy: [ben], doneBy: doneBy, isDone: doneBy != nil, source: source)
    }

    private func shared(_ posts: [SharedDisplay.Post], from: UUID? = nil) -> SharedDisplay {
        SharedDisplay(name: "Nails", style: CollectionStyle(.looks, .tried), people: [me, ben], posts: posts, isMine: false, startedFrom: from)
    }

    func testACopyIsMadeOnce() throws {
        let library = try TestLibrary()
        let there = Item(title: "My own name for it", sourceURL: URL(string: "https://www.instagram.com/p/ABC/"), status: .parsed, note: "For May")
        library.context.insert(there)
        let shared = shared([post("Red", doneBy: ben), post("Blue", doneBy: me), post("Chrome", url: "https://www.instagram.com/reel/ABC/", doneBy: me)])
        for _ in 0..<2 {
            let copy = try XCTUnwrap(SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete))
            XCTAssertEqual(copy.name, "Nails")
            XCTAssertEqual(copy.style, shared.style)
            XCTAssertEqual(Set((copy.items ?? []).map(\.title)), ["Red", "Blue", "My own name for it"])
        }
        let items = try library.items()
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(try library.context.fetchCount(FetchDescriptor<ItemCollection>()), 1)
        XCTAssertEqual(there.note, "For May")
        XCTAssertFalse(there.isDone, "what's there already is left alone")
        XCTAssertEqual(items.filter(\.isDone).map(\.title), ["Blue"], "someone else's mark isn't mine")
        XCTAssertEqual(items.first { $0.title == "Red" }?.details.facts, ["Shape: almond"])
        XCTAssertGreaterThan(try XCTUnwrap(items.first { $0.title == "Red" }).createdAt, try XCTUnwrap(items.first { $0.title == "Blue" }).createdAt)
    }

    func testAFullPhoneSavesNothingAndSaysSo() throws {
        let library = try TestLibrary(), shared = shared([post("Red")])
        library.disk.isFull = true
        XCTAssertNil(SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete))
        library.disk.isFull = false
        XCTAssertNotNil(SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete))
        XCTAssertEqual(try library.items().count, 1)
    }

    /// What others added goes to the collection it was shared from.
    func testBackToWhereItCameFrom() throws {
        let library = try TestLibrary(), mine = ItemCollection(name: "My nails"), item = Item(title: "Red", status: .parsed)
        library.context.insert(mine)
        library.context.insert(item)
        item.file(in: mine)
        let copy = SharedCopies.save(shared([post("Red", source: item.id), post("Blue")], from: mine.id), into: library.context, saver: library.saver, undoing: library.undoableDelete)
        XCTAssertEqual(copy?.id, mine.id)
        XCTAssertEqual(mine.name, "My nails")
        XCTAssertEqual(Set((mine.items ?? []).map(\.title)), ["Red", "Blue"])
    }

    /// The same card can be in two collections, and be had in only one.
    func testTicksAreThoseOfTheCollection() throws {
        let library = try TestLibrary(), card = Item(title: "Yuna", status: .parsed)
        let have = ItemCollection(name: "Mine", style: CollectionStyle(.haveWant, .have)), want = ItemCollection(name: "Wanted", style: CollectionStyle(.haveWant, .have))
        for collection in [have, want] { library.context.insert(collection) }
        library.context.insert(card)
        for collection in [have, want] { card.file(in: collection) }
        card.markDone(true, in: have)
        XCTAssertEqual(SharedOffer(SharedCopies.saves([card], from: have)).done, 1)
        XCTAssertEqual(SharedOffer(SharedCopies.saves([card], from: want)).done, 0)
        XCTAssertEqual(SharedOffer(SharedCopies.saves([card])).done, 0)
        // Ticked off everywhere, and then not in one of them.
        card.markDone(true)
        card.markDone(false, in: want)
        XCTAssertEqual(SharedOffer(SharedCopies.saves([card], from: want)).done, 0)
    }

    func testMyTicksComeBackInTheCopy() throws {
        let library = try TestLibrary()
        let shared = SharedDisplay(name: "Cards", style: CollectionStyle(.haveWant, .have), people: [me, ben], posts: [post("Yuna", doneBy: me), post("Sion", doneBy: ben)], isMine: false)
        let copy = try XCTUnwrap(SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete))
        XCTAssertEqual((copy.items ?? []).filter { $0.isDone(in: copy) }.map(\.title), ["Yuna"])
        XCTAssertTrue((copy.items ?? []).allSatisfy { !$0.isDone }, "having it says nothing about other collections")
    }

    /// Deleting one's own leaves the shared one alone, and a copy isn't put into something that's about to go.
    func testCopyingIntoACollectionThatWasJustDeleted() throws {
        let library = try TestLibrary(), mine = ItemCollection(name: "My nails")
        library.context.insert(mine)
        library.undoableDelete.delete(mine, isShared: true, in: library.context)
        XCTAssertEqual(library.undoableDelete.text, "Deleted “My nails”. The shared version goes on.")
        let shared = shared([post("Red")], from: mine.id)
        XCTAssertEqual(SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete)?.id, mine.id)
        XCTAssertNil(library.undoableDelete.pendingCollection)

        library.undoableDelete.delete(mine, isShared: true, in: library.context)
        library.undoableDelete.commit(in: library.context)
        let copy = SharedCopies.save(shared, into: library.context, saver: library.saver, undoing: library.undoableDelete)
        XCTAssertEqual(copy?.id, shared.id, "a new one, once the first is gone")
        XCTAssertEqual(try library.items().count, 1)
    }

    func testWhatIsPrivateIsNotOffered() throws {
        let item = Item(category: .idea, platform: .instagram, title: "Red", sourceURL: URL(string: "https://www.instagram.com/p/ABC/"), status: .parsed, note: "SECRET note")
        item.rawText = "SECRET caption"
        item.isFavorite = true
        item.markDone(true)
        let photo = Item(title: InboxEntry.pictureTitle, status: .parsed)
        photo.imageURLString = Item.ownPicture
        item.origin = .page
        let offer = SharedOffer(SharedCopies.saves([item, photo]))
        XCTAssertEqual(offer.parts.map(\.content.title), ["Red"])
        XCTAssertEqual(offer.onlyPhotos, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(offer.parts.map(\.content)), as: UTF8.self).contains("SECRET"))
    }

    /// Only a name that someone typed goes with a picture or a text of their own.
    func testWhatWasReadFromOnesOwnIsNotOffered() throws {
        let screenshot = Item(title: "SECRET", status: .parsed), text = Item(title: "SECRET", status: .parsed), named = Item(title: "SECRET", status: .parsed)
        for item in [screenshot, text, named] { (item.rawText, item.summary) = ("SECRET words", "SECRET words") }
        screenshot.imageURLString = Item.ownPicture
        named.rename(to: "Yarn")
        let saves = SharedCopies.saves([screenshot, text, named]), offer = SharedOffer(saves)
        XCTAssertEqual(offer.parts.map(\.content.title), ["A picture", "A note", "Yarn"])
        XCTAssertTrue(offer.parts.allSatisfy(\.hasMore))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(offer.parts.map(\.content)), as: UTF8.self).contains("SECRET"))
        XCTAssertEqual(SharedOffer(saves, whole: [text.id]).parts.map(\.content.title), ["A picture", "SECRET", "Yarn"])
    }

    /// Whose words they are is known from when they're saved, whatever happens to them later.
    func testWordsOfOnesOwnStayPrivateBesideALink() async throws {
        let library = try TestLibrary(), link = try XCTUnwrap(URL(string: "https://example.com/soup"))
        library.web.page = LinkMetadata(title: "Tomato soup", description: "A soup for cold days")
        func sent(_ item: Item) throws -> String { String(decoding: try JSONEncoder().encode(SharedOffer(SharedCopies.saves([item])).parts.map(\.content)), as: UTF8.self) }
        try library.inbox.save(InboxEntry(input: ShareInput(url: link)))
        try library.inbox.save(InboxEntry(input: ShareInput(url: URL(string: "https://example.com/bread"), text: "SECRET for Tom")))
        try library.inbox.save(InboxEntry(input: ShareInput(url: URL(string: "https://example.com/booking"), text: "SECRET code", origin: .picture)))
        library.processor.drain(into: library.context)
        await library.settle()
        let items = try library.items()
        let page = try XCTUnwrap(items.first { $0.sourceURL == link }), own = try XCTUnwrap(items.first { $0.sourceURLString?.hasSuffix("bread") == true })
        let read = try XCTUnwrap(items.first { $0.origin == .picture })
        XCTAssertEqual(page.origin, .page)
        XCTAssertTrue(try sent(page).contains("A soup for cold days"))
        XCTAssertNil(own.origin)
        for item in [own, read] { XCTAssertFalse(try sent(item).contains("SECRET")) }
        XCTAssertTrue(try sent(own).contains("Tomato soup"))
        XCTAssertFalse(try sent(read).contains("example.com"), "the link was in the picture too")
        // Read again, the words are the same ones.
        library.processor.reparse(own, in: library.context)
        await library.settle()
        XCTAssertNil(own.origin)
        XCTAssertFalse(try sent(own).contains("SECRET"))
        // Words of their own, added later.
        library.processor.addCaption("SECRET gate code", to: page, in: library.context)
        await library.settle()
        XCTAssertNil(page.origin)
        XCTAssertFalse(try sent(page).contains("SECRET"))
    }

    func testDetailsOneTypedMakeItOnesOwn() {
        let item = Item(title: "Soup", sourceURL: URL(string: "https://example.com/soup"), status: .parsed)
        let page = ParsedItem(category: .recipe, title: "Soup", platform: .web, sourceURL: item.sourceURL, rawText: "Soup", origin: .page)
        item.apply(page)
        XCTAssertEqual(item.origin, .page)
        item.saveRecipe(RecipeDetails(ingredients: ["SECRET spice"]))
        XCTAssertNil(item.origin)
        item.apply(page)
        XCTAssertNil(item.origin)
        item.saveRecipe(RecipeDetails())
        XCTAssertNil(item.origin)
    }

    /// The words in a picture are only a hint when it's given a name.
    func testRenamingStartsEmptyForWordsFromAPicture() {
        let picture = Item(title: "The door code is 4471"), post = Item(title: "Soup"), link = Item(title: "Booking")
        picture.imageURLString = Item.ownPicture
        post.origin = .page
        link.origin = .picture
        XCTAssertEqual([picture, post, link].map { $0.nameToEdit(sharingOn: true) }, ["", "Soup", ""])
        picture.rename(to: "Door")
        XCTAssertEqual(picture.nameToEdit(sharingOn: true), "Door")
    }

    /// Changing one letter would make them a name, which others get.
    func testRenamingStartsEmptyForWordsThatMayBeTheirOwn() {
        let message = Item(title: "The gate code is 4471", sourceURL: URL(string: "https://a.example/x"))
        XCTAssertEqual(message.nameToEdit(sharingOn: true), "", "words beside a link")
        let booking = Item(title: "Room 412 for Dana", sourceURL: URL(string: "https://hotel.example/stay?token=KEY1"))
        let soup = Item(title: "Soup", sourceURL: URL(string: "https://a.example/soup?utm_source=x"))
        (booking.origin, soup.origin) = (.page, .page)
        XCTAssertEqual([booking, soup].map { $0.nameToEdit(sharingOn: true) }, ["", "Soup"])
        message.rename(to: "Gate")
        XCTAssertEqual(message.nameToEdit(sharingOn: true), "Gate")
    }

    /// A post that came without words, then a screenshot with its link: the screenshot's words may be private.
    func testRenamingStartsEmptyForAScreenshotsWordsOnAPostThatHadNone() async throws {
        let library = try TestLibrary()
        library.web.refuses = true
        let link = try XCTUnwrap(URL(string: "https://a.example/x"))
        library.processor.add(ShareInput(url: link), into: library.context)
        await library.settle()
        library.processor.add(ShareInput(url: link, text: "The door code is 4471", origin: .picture), into: library.context)
        await library.settle()
        let item = try library.onlyItem()
        XCTAssertTrue(item.rawText.contains("4471"))
        XCTAssertEqual(item.nameToEdit(sharingOn: true), "")
    }

    /// Nothing can be sent, and fixing a typo is an everyday thing.
    func testWithSharingOffRenamingStartsWithTheName() {
        let message = Item(title: "The gate code is 4471", sourceURL: URL(string: "https://a.example/x"))
        let booking = Item(title: "Room 412", sourceURL: URL(string: "https://hotel.example/stay?token=KEY1"))
        let picture = Item(title: "The door code is 4471"), words = Item(title: "Booking")
        booking.origin = .page
        picture.imageURLString = Item.ownPicture
        words.origin = .picture
        XCTAssertEqual([message, booking, picture, words].map { $0.nameToEdit(sharingOn: false) }, ["The gate code is 4471", "Room 412", "", ""])
    }

    func testACollectionsNameKeepsNoInviteSecret() throws {
        let link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example")))), secret = try XCTUnwrap(link.fragment)
        let made = ItemCollection(name: "Ours \(link.absoluteString)"), renamed = ItemCollection(name: "Nails")
        renamed.rename(to: "Ours \(link.absoluteString)")
        for collection in [made, renamed] {
            XCTAssertTrue(collection.name.hasPrefix("Ours "), collection.name)
            XCTAssertFalse(collection.name.contains(secret), collection.name)
        }
    }

    func testRenamingWithAnInviteKeepsNoSecret() throws {
        let link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example")))), secret = try XCTUnwrap(link.fragment)
        let item = Item(title: "Soup")
        item.rename(to: "Ours \(link.absoluteString)")
        XCTAssertTrue(item.title.hasPrefix("Ours "), item.title)
        XCTAssertFalse(item.title.contains(secret), item.title)
    }

    /// A post or a message with an invite in it is still something they wanted to keep.
    func testAShareWithAnInviteAndMoreInItIsSaved() throws {
        let library = try TestLibrary()
        let link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example")))), secret = try XCTUnwrap(link.fragment)
        let another = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://share.example"))))
        let ours = SharedWords.message(name: "Highway 1 with friends and everyone we know", link: link, opensApp: true)
        for input in [ShareInput(text: ours), ShareInput(url: link, text: "Join us! \(link.absoluteString)"),
                      ShareInput(text: "\(ours)\nThe motel is booked from Friday, and check in is after three in the afternoon."),
                      ShareInput(url: URL(string: "https://a.example/big-sur"), text: "Join us too: \(link.absoluteString)"),
                      ShareInput(text: "\(another.absoluteString) https://a.example/motel")] {
            try library.inbox.save(InboxEntry(input: input.normalized()))
        }
        var taken = 0
        library.processor.takesInvite = { _ in taken += 1; return true }
        library.processor.drain(into: library.context)
        let kept = try library.items().map { [$0.title, $0.rawText, $0.sourceURLString ?? ""].joined(separator: "\n") }
        XCTAssertEqual(taken, 5, "each is still offered as an invite")
        XCTAssertEqual(kept.count, 3, "\(kept)")
        XCTAssertFalse(kept.contains { $0.contains(secret) }, "\(kept)")
        XCTAssertTrue(library.inbox.entries().isEmpty)
    }

    #if DEBUG
    /// The screens are tried with these, so one has to have words that wait for a yes.
    func testTheSampleHasOneToDecideAbout() throws {
        let library = try TestLibrary()
        SampleData.insertCollections(into: library.context)
        let nails = try XCTUnwrap(library.context.fetch(FetchDescriptor<ItemCollection>()).first { $0.name == "Nails" })
        let saves = SharedCopies.saves(nails.items ?? []), offer = SharedOffer(saves)
        XCTAssertEqual(offer.parts.count, 10)
        XCTAssertEqual(offer.inOrderOfCare.filter(\.hasMore).map(\.content.title), ["A picture"])
        XCTAssertEqual(SharedOffer(saves, whole: Set(saves.map(\.id))).inOrderOfCare.first?.content.summary, "Daisies on a sheer base. Ask for Mia, Friday at 3.")
    }
    #endif

    /// Someone shares the invite they got with this app. It's a key, so it isn't kept.
    func testAnInviteIsNotSaved() throws {
        let library = try TestLibrary()
        let invite = "Join “Nails” https://share.example/j/abc#def"
        try library.inbox.save(InboxEntry(input: ShareInput(text: invite)))
        try library.inbox.save(InboxEntry(input: ShareInput(text: "Buy yarn")))
        var taken: [String] = []
        library.processor.takesInvite = { text in
            guard text.contains("/j/") else { return false }
            taken.append(text)
            return true
        }
        library.processor.drain(into: library.context)
        library.processor.drain(into: library.context)
        XCTAssertEqual(taken, [invite])
        XCTAssertEqual(try library.items().map(\.rawText), ["Buy yarn"])
        XCTAssertTrue(library.inbox.entries().isEmpty)
    }

    /// Switched off or not, it's an invite and never a save.
    func testAnInviteIsKnownWhileSharingIsOff() throws {
        let sharing = Sharing(service: SampleSharing()), site = try XCTUnwrap(sharing.service.site)
        XCTAssertFalse(sharing.isOn)
        let link = try XCTUnwrap(SharedInvite().link(on: site))
        XCTAssertTrue(sharing.open("Join: \(link.absoluteString)."))
        XCTAssertTrue(sharing.isComing)
        XCTAssertFalse(sharing.open("Buy yarn"))
    }

    /// One to somewhere else can't be opened here, but it's still someone's key.
    func testTheSecretOfAnInviteIsNotKept() throws {
        let library = try TestLibrary()
        let link = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://elsewhere.example")))), secret = try XCTUnwrap(link.fragment)
        let another = try XCTUnwrap(SharedInvite().link(on: XCTUnwrap(URL(string: "https://third.example"))))
        try library.inbox.save(InboxEntry(input: ShareInput(url: link, text: "See \(link.absoluteString)"), note: link.absoluteString))
        library.processor.drain(into: library.context)
        library.processor.add(ShareInput(text: "Join \(another.absoluteString)"), into: library.context)
        let items = try library.items()
        XCTAssertEqual(items.count, 2)
        for item in items {
            for kept in [item.title, item.rawText, item.note ?? "", item.sourceURLString ?? ""] {
                XCTAssertFalse(kept.contains(secret), kept)
                XCTAssertFalse(SharedInvite.isIn(kept), kept)
            }
        }
        library.processor.addCaption(link.absoluteString, to: items[0], in: library.context)
        XCTAssertFalse(items[0].rawText.contains(secret))
    }
}
