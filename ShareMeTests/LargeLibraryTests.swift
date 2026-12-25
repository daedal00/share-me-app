import Observation
import SwiftData
import SwiftUI
import XCTest
import ShareMeKit
@testable import ShareMe

/// Nothing may take longer each time it's done because much is saved. These count the work, which is the same on every
/// Mac. See `LibraryWork`.
@MainActor
final class LargeLibraryTests: XCTestCase {
    private static let size = 3_000
    private var library: TestLibrary!
    private let kept = Kept<HomeContents.Key, HomeContents>()
    private let keptSections = Kept<HomeContents.SectionsKey, [LibraryLayout.Section<Item>]>()

    /// A Wednesday morning.
    private let morning = DateComponents(calendar: .current, year: 2026, month: 12, day: 16, hour: 9).date!

    override func setUp() async throws {
        library = try TestLibrary()
        (AppConfig.interests, AppConfig.dailyPick, AppConfig.dailyOffers) = ([], false, [])
    }

    override func tearDown() async throws {
        (AppConfig.interests, AppConfig.dailyPick, AppConfig.dailyOffers) = ([], false, [])
        library = nil
    }

    /// It goes over the whole library, so not at every tick, and not on every redraw either.
    func testTheSavePickerWorksOutWhatFitsOncePerOpening() async throws {
        try fill(50)
        let items = try library.items()
        for item in items.prefix(3) { item.title = "Lisbon tram \(item.title)" }
        let before = LibraryWork.soFar.fitsWorkedOut
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: SavePicker(inside: [], library: items, name: "Lisbon") { _ in }.modelContainer(library.container))
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(LibraryWork.soFar.fitsWorkedOut - before, 1)

        // Ten ticks, each followed by what a redraw asks.
        let picks = SavePicks()
        await picks.workOut(for: "Lisbon", in: items)
        for item in items.prefix(10) {
            picks.chosen.formSymmetricDifference([item.id])
            XCTAssertEqual(Set(picks.split(items, offering: nil).offered.map(\.id)), Set(items.prefix(3).map(\.id)))
        }
        XCTAssertEqual(LibraryWork.soFar.fitsWorkedOut - before, 2, "one for each of the two openings")
    }

    // MARK: Helpers

    /// Saves of every kind, all with a picture, a link and details. Every other one has been opened.
    private func fill(_ count: Int = size, until end: Date? = nil) throws {
        for number in 0..<count {
            let category = ItemCategory.allCases[number % ItemCategory.allCases.count]
            let item = Item(createdAt: (end ?? morning).addingTimeInterval(Double(-number - 72) * 3600), category: category, platform: .instagram, title: "Save number \(number)",
                            sourceURL: URL(string: "https://www.instagram.com/reel/C\(number)x/"), status: .parsed)
            item.rawText = "What the post says about number \(number)."
            item.imageURLString = "https://example.com/\(number).jpg"
            item.detailsData = Self.details[category]
            if number % 2 == 0 { item.lastOpenedAt = item.createdAt }
            library.context.insert(item)
        }
        try library.context.save()
    }

    private static let details: [ItemCategory: Data] = everyKind.compactMapValues { $0.encoded() }
    private static let everyKind: [ItemCategory: ItemDetails] = [
        .recipe: ItemDetails(recipe: RecipeDetails(servings: "2 servings", totalTime: "15 min", ingredients: ["8 oz orzo", "1 lemon"], steps: ["Boil.", "Toss."])),
        .place: ItemDetails(place: PlaceDetails(name: "Lilia", city: "Brooklyn", kind: "Restaurant")),
        .product: ItemDetails(product: ProductDetails(price: "$40", store: "The Shop")),
        .trip: ItemDetails(trip: TripDetails(stops: ["Kyoto", "Nara"], durationDays: 3)),
    ]

    private func work(_ body: () async throws -> Void) async rethrows -> LibraryWork {
        let before = LibraryWork.soFar
        try await body()
        let after = LibraryWork.soFar
        return LibraryWork(detailsRead: after.detailsRead - before.detailsRead, savesFetched: after.savesFetched - before.savesFetched,
                           timesWorkedOut: after.timesWorkedOut - before.timesWorkedOut)
    }

    /// Newest first, as Home's query has them.
    private func all() throws -> [Item] { try library.items().sorted { $0.createdAt > $1.createdAt } }

    /// What `LibraryView` asks for each time it's drawn.
    private func home(_ all: [Item], collections: [ItemCollection] = [], now: Date) -> HomeContents {
        let deleted = library.undoableDelete.pending?.id
        return kept.value(for: .init(all: all, without: deleted, collections: collections, now: now)) {
            HomeContents(all: all, without: deleted, collections: collections, now: now)
        }
    }

    private func sections(_ home: HomeContents, in filter: LibraryFilter = .all, now: Date) -> [LibraryLayout.Section<Item>] {
        keptSections.value(for: .init(home.items, in: filter, columns: 2, now: now)) { HomeContents.sections(home.items, in: filter, columns: 2, now: now) }
    }

    private func count(_ filter: LibraryFilter, in home: HomeContents) -> Int { home.tabs.first { $0.filter == filter }?.count ?? 0 }

    // MARK: Home

    /// What's right above isn't offered a second time among the reminders, and the row of links is still full.
    func testWhatIsAlreadyShownIsLeftOutBelow() throws {
        SampleData.insert(into: library.context)
        SampleData.insertLinks(into: library.context)
        var today = Today(items: try all(), now: AppConfig.now)
        let others = today.others.map(\.id), unfinished = today.unfinished.map(\.id), hero = today.hero.map(\.id)
        XCTAssertGreaterThan(others.count, 1)
        XCTAssertGreaterThan(unfinished.count, 6, "more than are shown, so it stays full after some are left out")
        today.leaveOut([others[0], unfinished[0]])
        XCTAssertEqual(today.others.map(\.id), Array(others.dropFirst()).filter { $0 != unfinished[0] })
        XCTAssertEqual(today.unfinished.map(\.id), Array(unfinished.dropFirst()).filter { $0 != others[0] })
        XCTAssertEqual(today.hero.map(\.id), hero)
    }

    func testOpeningReadsHardlyAnyDetails() async throws {
        try fill()
        let all = try all(), start = Date.now
        let opening = await work {
            let home = home(all, now: morning)
            XCTAssertEqual(home.items.count, Self.size)
            XCTAssertFalse(home.today.hero.isEmpty)
            XCTAssertGreaterThan(sections(home, now: morning).count, 1)
        }
        // Many times what it takes, for a busy Mac.
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 10)
        XCTAssertEqual(opening, LibraryWork(detailsRead: 0, savesFetched: 0, timesWorkedOut: 2))
    }

    /// Dinner is only a question for people who cook. Then it takes the ingredients of the recipes, once.
    func testOpeningReadsRecipesOnceForPeopleWhoCook() async throws {
        try fill()
        AppConfig.interests = [.recipe]
        let all = try all(), evening = morning.addingTimeInterval(8 * 3600)
        let opening = await work { XCTAssertEqual(home(all, now: evening).today.headline, "Dinner tonight") }
        XCTAssertLessThanOrEqual(opening.detailsRead, Self.size / 5)
        all[1].isFavorite = true
        let change = await work { _ = home(all, now: evening) }
        XCTAssertEqual(change, LibraryWork(detailsRead: 0, savesFetched: 0, timesWorkedOut: 1))
    }

    func testDrawingHomeAgainWorksNothingOut() async throws {
        try fill()
        let all = try all()
        _ = sections(home(all, now: morning), now: morning)
        let redraws = await work {
            for second in 0..<100 {
                let now = morning.addingTimeInterval(Double(second))
                _ = sections(home(all, now: now), now: now)
            }
        }
        XCTAssertEqual(redraws, LibraryWork())

        let filtering = await work { XCTAssertEqual(sections(home(all, now: morning), in: .category(.place), now: morning).map(\.count).reduce(0, +), Self.size / 5) }
        XCTAssertEqual(filtering, LibraryWork(timesWorkedOut: 1), "the rows alone")
    }

    /// A few saves are enough to see that nothing kept is ever out of date.
    func testEveryChangeShowsAtOnce() async throws {
        try fill(20)
        var all = try all()
        XCTAssertEqual(count(.favorites, in: home(all, now: morning)), 0)

        // Home is drawn again by itself.
        let isDrawnAgain = expectation(description: "drawn again")
        withObservationTracking { _ = home(all, now: morning) } onChange: { isDrawnAgain.fulfill() }
        all[3].isFavorite = true
        await fulfillment(of: [isDrawnAgain], timeout: 1)
        XCTAssertEqual(count(.favorites, in: home(all, now: morning)), 1)

        let recipes = count(.category(.recipe), in: home(all, now: morning))
        all[3].category = .recipe
        XCTAssertEqual(count(.category(.recipe), in: home(all, now: morning)), recipes + 1)

        // Planned for today comes first. "Not Now" takes it away.
        all[7].plannedFor = morning.addingTimeInterval(3600)
        XCTAssertEqual(home(all, now: morning).today.hero.first?.id, all[7].id)
        XCTAssertEqual(home(all, now: morning).used, 1)
        all[7].plannedFor = nil
        all[7].restingUntil = morning.addingTimeInterval(14 * 86_400)
        let today = home(all, now: morning).today
        XCTAssertFalse((today.hero + today.others).contains { $0.id == all[7].id })

        // Deleted, undone, and deleted for good.
        let first = all[0]
        library.undoableDelete.delete(first, in: library.context)
        XCTAssertEqual(home(all, now: morning).items.count, 19)
        XCTAssertEqual(sections(home(all, now: morning), now: morning).map(\.count).reduce(0, +), 19)
        library.undoableDelete.undo()
        XCTAssertEqual(home(all, now: morning).items.first?.id, first.id)
        library.undoableDelete.delete(first, in: library.context)
        library.undoableDelete.commit(in: library.context)
        all = try self.all()
        XCTAssertEqual(home(all, now: morning).tabs.first?.count, 19)

        let new = Item(createdAt: morning, title: "Chrome French tips", status: .parsed)
        library.context.insert(new)
        all = try self.all()
        XCTAssertEqual(sections(home(all, now: morning), now: morning).first?.rows.first?.items.first?.id, new.id)
    }

    /// One nobody could tell from others doesn't lead until it has a name.
    func testNamingASaveShowsAtOnce() async throws {
        let item = Item(createdAt: morning.addingTimeInterval(-10 * 86_400), platform: .instagram, title: "Reel from Instagram", status: .parsed)
        item.rawText = "🤍"
        library.context.insert(item)
        XCTAssertEqual(home([item], now: morning).today.hero.count, 0)
        item.rename(to: "Chrome French tips")
        XCTAssertEqual(home([item], now: morning).today.hero.map(\.id), [item.id])
    }

    func testCollectionsCountAtOnce() async throws {
        try fill(10)
        let all = try all(), nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        XCTAssertEqual(count(.collection(nails.id), in: home(all, collections: [nails], now: morning)), 0)
        all[2].file(in: nails)
        XCTAssertEqual(count(.collection(nails.id), in: home(all, collections: [nails], now: morning)), 1)
        nails.name = "Nails for May"
        XCTAssertTrue(home(all, collections: [nails], now: morning).tabs.contains { $0.title == "Nails for May" })
        all[2].takeOut(of: nails)
        XCTAssertEqual(count(.collection(nails.id), in: home(all, collections: [nails], now: morning)), 0)
    }

    func testANewDayShows() async throws {
        try fill(20)
        AppConfig.interests = [.recipe]
        let all = try all(), evening = morning.addingTimeInterval(8 * 3600), tomorrow = morning.addingTimeInterval(86_400)
        all[4].plannedFor = tomorrow.addingTimeInterval(3600)
        all[0].createdAt = morning.addingTimeInterval(-60)
        XCTAssertNotEqual(home(all, now: morning).today.headline, "Dinner tonight")
        XCTAssertEqual(home(all, now: evening).today.headline, "Dinner tonight")
        XCTAssertEqual(home(all, now: tomorrow).today.hero.first?.reason, .plannedToday)
        XCTAssertEqual(sections(home(all, now: morning), now: morning).first?.rows.first?.items.first?.id, all[0].id)
        let counts = [morning, tomorrow].map { now in DateSection.group(home(all, now: now).items, now: now) { $0.createdAt }.first?.section }
        XCTAssertEqual(counts, [.today, .yesterday])
        let again = await work { _ = sections(home(all, now: tomorrow), now: tomorrow) }
        XCTAssertGreaterThan(again.timesWorkedOut, 0)
    }

    // MARK: Search

    /// An unsure search offers the saves without a name. They're looked for once, not again at each letter typed.
    func testTypingDoesNotLookThroughTheLibraryForSavesWithoutAName() async throws {
        try fill()
        let all = try all(), search = LibrarySearch()
        let first = await work { XCTAssertEqual(search.unnamed(in: all, around: "chrome"), []) }
        XCTAssertEqual(first, LibraryWork(timesWorkedOut: 1))
        let typing = await work {
            for letters in 1...100 { _ = search.unnamed(in: all, around: String(repeating: "a", count: letters)) }
            XCTAssertEqual(search.unnamed(in: all, around: "chrome last month"), [])
        }
        XCTAssertEqual(typing, LibraryWork())

        // One that loses its name shows at once, and only if it was saved around the date that's typed.
        (all[0].title, all[0].createdAt) = ("Reel from Instagram", .now.addingTimeInterval(-200 * 86_400))
        all[0].rawText = ""
        XCTAssertEqual(search.unnamed(in: all, around: "chrome").map(\.id), [all[0].id])
        XCTAssertEqual(search.unnamed(in: all, around: "chrome today"), [], "not from around then")
        all[0].rename(to: "Chrome nails")
        XCTAssertEqual(search.unnamed(in: all, around: "chrome"), [])
    }

    // MARK: Adding hundreds

    func testAddingHundredsDoesNotGoThroughTheLibraryEachTime() async throws {
        try fill()
        let hundreds = 300
        let adding = await work {
            for number in 0..<hundreds { library.processor.add(ShareInput(url: URL(string: "https://www.instagram.com/reel/New\(number)y/")), into: library.context) }
            await library.settle(seconds: 120)
        }
        XCTAssertEqual(try library.context.fetchCount(FetchDescriptor<Item>()), Self.size + hundreds)
        // Once more at the end, to see what couldn't be reached.
        XCTAssertLessThanOrEqual(adding.savesFetched, hundreds * 3)
    }

    func testImportingHundredsGoesThroughTheLibraryOnce() async throws {
        try fill()
        let hundreds = 300
        for number in 0..<hundreds { try library.inbox.save(InboxEntry(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/New\(number)y/")))) }
        let importing = await work {
            library.processor.drain(into: library.context)
            await library.settle(seconds: 120)
        }
        XCTAssertEqual(try library.context.fetchCount(FetchDescriptor<Item>()), Self.size + hundreds)
        XCTAssertLessThanOrEqual(importing.savesFetched, Self.size + hundreds * 3)
    }

    /// The store looks for the post, however its address is written.
    func testTheSamePostIsStillFound() async throws {
        try fill(50)
        let page = Item(title: "Lemon bars", sourceURL: URL(string: "https://www.Example.com/caf%C3%A9/Lemon-Bars/"), status: .parsed)
        library.context.insert(page)
        try library.context.save()
        for address in ["https://instagram.com/p/C7x/?igsh=abc", "https://example.com/caf%C3%A9/Lemon-Bars?utm_source=x"] {
            let adding = await work {
                library.processor.add(ShareInput(url: URL(string: address)), into: library.context)
                await library.settle()
            }
            XCTAssertLessThan(adding.savesFetched, 10, address)
        }
        XCTAssertEqual(try library.items().count, 51)
    }

    // MARK: The rest

    func testChoosingDailyPicksFetchesOnce() async throws {
        try fill(until: .now)
        AppConfig.dailyPick = true
        let first = await work { CollectionAlerts.refresh(in: library.context) }
        XCTAssertEqual(first, LibraryWork(detailsRead: 0, savesFetched: Self.size))
        XCTAssertFalse(AppConfig.dailyOffers.isEmpty)
    }

    func testMoreLikeThisLeavesTheLibraryAlone() async throws {
        try fill()
        let all = try all()
        (all[5].title, all[900].title) = ("Chrome French tips with pearls", "Chrome French tips for May")
        let target = MoreLikeThis.Description(all[5])
        var similar: [Item]?
        let looking = await work { similar = await MoreLikeThis.similar(to: target, in: all) }
        XCTAssertEqual(similar?.first?.id, all[900].id)
        XCTAssertEqual(looking, LibraryWork())
    }

    /// Four times as many may take about four times as long, not sixteen.
    func testDeletingALargeCollectionIsQuick() throws {
        func time(_ count: Int) throws -> TimeInterval {
            let library = try TestLibrary(), collection = ItemCollection(name: "Everything")
            library.context.insert(collection)
            for number in 0..<count {
                let item = Item(title: "Save \(number)", status: .parsed)
                library.context.insert(item)
                item.collections = [collection]
            }
            library.saver.save(library.context)
            let deleting = UndoableDelete(saver: library.saver)
            deleting.delete(collection, isShared: false, in: library.context)
            let start = Date()
            deleting.commit(in: library.context)
            let time = Date().timeIntervalSince(start)
            let items = try library.context.fetch(FetchDescriptor<Item>())
            XCTAssertEqual(items.count, count)
            XCTAssertTrue(items.allSatisfy { $0.collections?.isEmpty != false })
            print("SPEED deleting a collection of \(count): \(time) s")
            return time
        }
        let few = try time(750), many = try time(3000)
        XCTAssertLessThan(many, few * 9)
    }

}
