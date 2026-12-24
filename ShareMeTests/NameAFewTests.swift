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
    }
}
