import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// What "Tell Us" counts.
@MainActor
final class TellUsTests: XCTestCase {
    func testCountsTheLibraryAndSaysNothingOfWhatIsInIt() throws {
        let library = try TestLibrary()
        let named = Item(category: .recipe, title: "Banana bread", sourceURL: URL(string: "https://example.com/secret"), note: "For Sunday")
        let reel = Item(title: "Reel from Instagram", sourceURL: URL(string: "https://www.instagram.com/reel/C4x/"), status: .parsed)
        let going = Item(title: "Reel from Instagram", sourceURL: URL(string: "https://www.instagram.com/reel/C5x/"), status: .parsed)
        (reel.platform, going.platform) = (.instagram, .instagram)
        for item in [named, reel, going] { library.context.insert(item) }
        library.context.insert(ItemCollection(name: "Surprise party"))
        try library.context.save()
        library.undoableDelete.delete(going, in: library.context)

        let note = TellUsSheet.note(in: library.context, without: library.undoableDelete)
        XCTAssertEqual([note.saves, note.unnamed, note.collections], [2, 1, 1])
        let body = note.details.joined(separator: "\n")
        for private_ in ["Banana", "secret", "Sunday", "Surprise", "instagram.com"] { XCTAssertFalse(body.contains(private_), private_) }
    }
}
