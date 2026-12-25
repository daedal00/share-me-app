import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Which saves "Name a Few" goes through, and what Home says about them. All of them are invented.
@MainActor
final class NameAFewTests: XCTestCase {
    private var library: TestLibrary!

    override func setUp() async throws { library = try TestLibrary() }
    override func tearDown() async throws { library = nil }

    /// A link that came by itself, so nothing says what it is.
    @discardableResult
    private func addLink(_ id: String, daysAgo: Double = 1) -> Item {
        let parsed = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/\(id)/")), metadata: nil)
        let item = Item(createdAt: Date.now.addingTimeInterval(-daysAgo * 86_400), title: parsed.title)
        item.apply(parsed)
        library.context.insert(item)
        return item
    }

    func testEverySaveWithoutANameHoweverItArrived() throws {
        let shared = addLink("shared", daysAgo: 1)
        let imported = addLink("imported", daysAgo: 2)
        imported.importID = UUID()
        addLink("named", daysAgo: 3).rename(to: "Chrome nails")
        try library.context.save()

        XCTAssertEqual(NameAFewView.waiting(in: library.context).map(\.id), [shared.id, imported.id])
        XCTAssertEqual(NameAFewView.waiting(in: library.context, without: shared.id).map(\.id), [imported.id], "just deleted")
        XCTAssertEqual(NameAFewView.waiting(in: library.context, only: [imported.id]).map(\.id), [imported.id])
        XCTAssertEqual(NameAFewView.waiting(in: library.context, onlyImported: true).map(\.id), [imported.id], "from Instagram's file")
    }

    private func tab() throws -> HomeContents.Tab? {
        HomeContents(all: try library.items(), without: nil, collections: [], now: .now).tabs.first { $0.title == "No name yet" }
    }

    func testHomeHasATabWithACountWhileThereAreSuchSaves() throws {
        let one = addLink("one"), two = addLink("two")
        addLink("named").rename(to: "Chrome nails")
        XCTAssertEqual(try tab()?.count, 2)
        let shown = HomeContents.sections(try library.items(), in: .unnamed, columns: 2, now: .now).flatMap(\.rows).flatMap(\.items)
        XCTAssertEqual(Set(shown.map(\.id)), [one.id, two.id])
        one.rename(to: "Red nails")
        two.rename(to: "Ramen place")
        XCTAssertNil(try tab())
    }

    /// "Reel by @mina" from Instagram's file has no name on Home, so search puts it after the ones that do.
    func testSearchTakesAnImportedBylineForNoName() async throws {
        let named = Item(createdAt: .now.addingTimeInterval(-10 * 86_400), platform: .instagram, title: "Chrome nails", status: .parsed)
        let byline = Item(platform: .instagram, title: "Reel by @mina", status: .parsed)
        byline.importID = UUID()
        for item in [named, byline] { library.context.insert(item) }
        try library.context.save()
        XCTAssertTrue(byline.needsName)

        let search = LibrarySearch()
        await search.refresh([named, byline])
        XCTAssertEqual(search.results(for: "instagram", in: [named, byline]).map(\.title), ["Chrome nails", "Reel by @mina"])
    }

    /// The search page reads the library again when this changes, so a new name is found by the search already typed.
    func testSearchReadsAgainWhenAnyNameChanges() throws {
        let item = addLink("one")
        var seen = [LibrarySearch.changes(in: try library.items())]
        for name in ["Chrome nails", "Silver nails"] {
            item.rename(to: name)
            let now = LibrarySearch.changes(in: try library.items())
            XCTAssertNotEqual(now, seen.last, name)
            seen.append(now)
        }
    }

    /// A picture read while search is open changes nothing about what's listed, only what it says.
    func testSearchReadsAgainAsPicturesAreRead() throws {
        _ = addLink("one")
        let items = try library.items()
        XCTAssertNotEqual(LibrarySearch.changes(in: items, unread: 1), LibrarySearch.changes(in: items, unread: 0), "the last one")
        XCTAssertNotEqual(LibrarySearch.changes(in: items, unread: 11), LibrarySearch.changes(in: items, unread: 10))
        // Not at every one: each refresh cancels the one before.
        XCTAssertEqual(LibrarySearch.changes(in: items, unread: 10), LibrarySearch.changes(in: items, unread: 9))
    }

    func testASearchWithADateOffersTheOnesFromAroundThen() throws {
        let recent = addLink("recent", daysAgo: 0), old = addLink("old", daysAgo: 200)
        addLink("named", daysAgo: 0).rename(to: "Ramen place")
        let items = try library.items()
        XCTAssertEqual(Set(LibrarySearch().unnamed(in: items, around: "chrome nails").map(\.id)), [recent.id, old.id])
        XCTAssertEqual(LibrarySearch().unnamed(in: items, around: "chrome nails today").map(\.id), [recent.id])
    }
}
