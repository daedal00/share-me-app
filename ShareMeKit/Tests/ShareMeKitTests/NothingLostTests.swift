import XCTest
@testable import ShareMeKit

private struct Page: MetadataFetching {
    var metadata: LinkMetadata?
    func fetchMetadata(for url: URL) async throws -> LinkMetadata {
        guard let metadata else { throw URLError(.notConnectedToInternet) }
        return metadata
    }
}

final class InboxSafetyTests: XCTestCase {
    private let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    override func tearDown() { try? FileManager.default.removeItem(at: inbox.directory) }

    private func write(_ text: String, name: String = UUID().uuidString) throws {
        try FileManager.default.createDirectory(at: inbox.directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: inbox.directory.appendingPathComponent("\(name).json"))
    }

    func testDamagedFileNeitherBlocksOthersNorDisappears() throws {
        try write("{ not json", name: "damaged")
        let entry = InboxEntry(input: ShareInput(text: "Lemon orzo"))
        try inbox.save(entry)
        XCTAssertEqual(inbox.entries(), [entry])
        XCTAssertEqual(inbox.unreadable().map(\.lastPathComponent), ["damaged.json"])
    }

    func testPartsFromAnotherVersionDontLoseTheShare() throws {
        let id = UUID()
        try write("""
        {"id":"\(id)","createdAt":0,"input":{"url":"https://example.com/a"},"note":"friday",
         "categoryOverride":"podcast","parsed":{"category":"podcast"}}
        """, name: id.uuidString)
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url?.absoluteString, "https://example.com/a")
        XCTAssertEqual(entry.note, "friday")
        XCTAssertNil(entry.categoryOverride)
        XCTAssertNil(entry.parsed)
    }

    func testChangedEntryIsNotRemoved() throws {
        var entry = InboxEntry(input: ShareInput(text: "Lemon orzo"))
        try inbox.save(entry)
        let imported = try XCTUnwrap(inbox.entries().first)
        entry.note = "friday"
        try inbox.save(entry)
        inbox.removeIfUnchanged(imported)
        XCTAssertEqual(inbox.entries(), [entry])
        inbox.removeIfUnchanged(entry)
        XCTAssertTrue(inbox.isEmpty)
    }

    func testOneBadRemotePostDoesntBlockTheRest() throws {
        let remote = try RemoteInbox.decode(Data("""
        {"username":"olmisaves","connected":true,"entries":[
          {"id":"0F4C2B1A-0000-5000-8000-000000000001","createdAt":"someday","text":"Bad date"},
          {"id":"0F4C2B1A-0000-5000-8000-000000000002","createdAt":"2026-12-22T09:00:01Z","text":"Miso noodles"}
        ]}
        """.utf8))
        XCTAssertEqual(remote.entries.map(\.input.text), ["Miso noodles"])
    }
}

final class RereadTests: XCTestCase {
    private let url = URL(string: "https://example.com/lemon-bars")!
    private var page: LinkMetadata {
        LinkMetadata(url: url, title: "Lemon Bars", description: "Our best lemon bars.", imageURL: URL(string: "https://example.com/a.jpg"),
                     author: "Ana", structured: StructuredData(recipe: RecipeDetails(ingredients: ["1 cup flour", "2 lemons"], steps: ["Bake."]),
                                                               recipeName: "Lemon Bars"))
    }

    private func read(_ metadata: LinkMetadata?, text: String? = nil, as category: ItemCategory? = nil) async -> Reading {
        await ExtractionPipeline(fetcher: Page(metadata: metadata)).read(ShareInput(url: url, text: text, origin: text.map { _ in .page }), categoryOverride: category)
    }

    func testReadingSaysWhetherTheLinkWasReached() async {
        let offline = await read(nil), online = await read(page)
        XCTAssertFalse(offline.reachedLink)
        XCTAssertTrue(online.reachedLink)
        let note = await ExtractionPipeline(fetcher: Page()).read(ShareInput(text: "Call the plumber"))
        XCTAssertTrue(note.reachedLink, "nothing to reach")
    }

    func testReadingAgainOfflineChangesNothing() async {
        let before = await read(page).item
        let after = await read(nil, text: before.rawText, as: .recipe).item
        XCTAssertEqual(after.details.recipe?.ingredients, [], "the caption alone doesn't have them")
        XCTAssertEqual(before.updated(with: after, reachedLink: false), before)
    }

    func testPageThatNowWantsALoginChangesNothing() async {
        let before = await read(page).item
        let after = await read(LinkMetadata(url: url, title: "Log in"), text: before.rawText, as: .recipe).item
        XCTAssertEqual(before.updated(with: after, reachedLink: true), before)
    }

    func testMovingOfflineKeepsWhatWasReadAndMovingBackRestoresIt() async {
        let before = await read(page).item
        let moved = before.updated(with: await read(nil, text: before.rawText, as: .place).item, reachedLink: false)
        XCTAssertEqual(moved.category, .place)
        XCTAssertEqual(moved.title, "Lemon Bars")
        XCTAssertEqual(moved.details.recipe, before.details.recipe)
        let back = moved.updated(with: await read(nil, text: before.rawText, as: .recipe).item, reachedLink: false)
        XCTAssertEqual(back.details.recipe, before.details.recipe)
    }

    /// The captions the app's own tests rely on, checked here because those run only on a Mac.
    func testCaptionsUsedByTheAppTests() {
        let input = ShareInput(text: "Weekend getaway from Seattle: 2 days\n📍 Leavenworth\n📍 Lake Wenatchee\n📍 Snoqualmie Falls")
        let guess = ExtractionPipeline.parse(input: input, metadata: nil, categoryOverride: .place)
        let trip = ExtractionPipeline.parse(input: ShareInput(text: guess.rawText), metadata: nil, categoryOverride: .trip)
        XCTAssertEqual(trip.details.trip?.stops.count, 3)
        let link = URL(string: "https://example.com/lemon-bars")!
        let added = ExtractionPipeline.parse(input: ShareInput(url: link, text: "Lemon bars\nIngredients\n1 cup flour\n2 lemons\nMethod\nBake for 20 minutes."), metadata: nil)
        XCTAssertEqual(added.category, .recipe)
        XCTAssertEqual(added.title, "Lemon bars")
        XCTAssertEqual(added.details.recipe?.ingredients.count, 2)
        let post = URL(string: "https://www.tiktok.com/@ana/video/123")!
        let followed = ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://vm.tiktok.com/ZTabc/")!, text: "Try this with limes"),
                                                metadata: LinkMetadata(url: post, description: "Lemon bars. Ingredients: 1 cup flour, 2 lemons, 1 egg"))
        XCTAssertEqual(followed.sourceURL, post)
        XCTAssertEqual(ExtractionPipeline.parse(input: ShareInput(url: link), metadata: page).category, .recipe)
    }

    func testCaptionAddedOfflineFillsInAPartialRecipe() {
        func item(_ ingredients: [String], _ title: String) -> ParsedItem {
            ParsedItem(category: .recipe, title: title, platform: .web, details: ItemDetails(recipe: RecipeDetails(ingredients: ingredients)))
        }
        let partial = item(["1 cup flour"], "Reel"), full = item(["1 cup flour", "2 lemons"], "Lemon bars")
        XCTAssertEqual(partial.updated(with: full, reachedLink: false), full)
        XCTAssertEqual(full.updated(with: partial, reachedLink: false), full)
    }

    func testCorrectedPostReplacesTheOldOne() async {
        let before = await read(page).item
        var corrected = page
        corrected.structured?.recipe?.ingredients = ["2 cups flour", "3 lemons", "1 egg"]
        corrected.structured?.recipeName = "Better Lemon Bars"
        let after = before.updated(with: await read(corrected).item, reachedLink: true)
        XCTAssertEqual(after.title, "Better Lemon Bars")
        XCTAssertEqual(after.details.recipe?.ingredients.count, 3)
    }

    func testPinSurvivesReadingAgain() {
        let old = ItemDetails(place: PlaceDetails(name: "Joe’s", address: "1 Main St", city: "Austin", latitude: 1, longitude: 2))
        let same = old.updated(with: ItemDetails(place: PlaceDetails(name: "Joe’s")), for: .place, keepsOld: false)
        XCTAssertEqual(same, old)
        let other = ItemDetails(place: PlaceDetails(name: "Ana’s"))
        XCTAssertEqual(old.updated(with: other, for: .place, keepsOld: false), other)
    }
}

final class ReadRetryTests: XCTestCase {
    func testWaitsGrowThenStop() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ReadRetry.isDue(failures: 0, lastTried: now, now: now), "only failed offline")
        XCTAssertFalse(ReadRetry.isDue(failures: 1, lastTried: now, now: now.addingTimeInterval(59)))
        XCTAssertTrue(ReadRetry.isDue(failures: 1, lastTried: now, now: now.addingTimeInterval(60)))
        XCTAssertFalse(ReadRetry.isDue(failures: 4, lastTried: now, now: now.addingTimeInterval(3600)))
        XCTAssertTrue(ReadRetry.isDue(failures: 2, lastTried: now, now: now.addingTimeInterval(-5)), "the clock was set back")
        let last = ReadRetry.waits.count
        XCTAssertFalse(ReadRetry.hasGivenUp(failures: last))
        XCTAssertFalse(ReadRetry.isDue(failures: last + 1, lastTried: now, now: now.addingTimeInterval(1e9)))
    }
}
