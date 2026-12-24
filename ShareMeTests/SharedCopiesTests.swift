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

    func testWhatIsPrivateIsNotOffered() throws {
        let item = Item(category: .idea, platform: .instagram, title: "Red", sourceURL: URL(string: "https://www.instagram.com/p/ABC/"), status: .parsed, note: "SECRET note")
        item.rawText = "SECRET caption"
        item.isFavorite = true
        item.markDone(true)
        let photo = Item(title: InboxEntry.pictureTitle, status: .parsed)
        photo.imageURLString = Item.ownPicture
        let offer = SharedCopies.offer([item, photo])
        XCTAssertEqual(offer.parts.map(\.content.title), ["Red"])
        XCTAssertEqual(offer.onlyPhotos, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(offer.parts.map(\.content)), as: UTF8.self).contains("SECRET"))
    }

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
}
