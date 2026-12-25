import SwiftData
import UIKit
import XCTest
import ShareMeKit
@testable import ShareMe

/// Eight seconds is too few for someone who reads slowly or listens to the screen.
@MainActor
final class UndoStaysTests: XCTestCase {
    private var library: TestLibrary!

    override func setUp() async throws { library = try TestLibrary() }

    private func saved(_ title: String) throws -> Item {
        let item = Item(category: .idea, title: title)
        library.context.insert(item)
        try library.context.save()
        return item
    }

    private func titles() throws -> [String] { try ModelContext(library.container).fetch(FetchDescriptor<Item>()).map(\.title).sorted() }

    private func undo(needsTime: Bool) -> UndoableDelete { UndoableDelete(saver: library.saver, wait: .milliseconds(50), needsTime: { needsTime }) }

    func testItGoesAfterTheWait() async throws {
        let undo = undo(needsTime: false)
        undo.delete(try saved("Bread"), in: library.context)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(undo.text)
        XCTAssertFalse(undo.isWaiting, "no Close button on one that goes by itself")
        XCTAssertEqual(try titles(), [])
    }

    func testForSomeoneWhoNeedsTimeItStaysUntilTheNextAction() async throws {
        let undo = undo(needsTime: true)
        let bread = try saved("Bread"), soup = try saved("Soup")
        undo.delete(bread, in: library.context)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(undo.pending?.id, bread.id)
        XCTAssertTrue(undo.isWaiting)
        XCTAssertEqual(try titles(), ["Bread", "Soup"])

        // The next one ends it.
        undo.delete(soup, in: library.context)
        XCTAssertEqual(try titles(), ["Soup"])
        undo.undo()
        XCTAssertNil(undo.text)
        XCTAssertEqual(try titles(), ["Soup"])
    }

    /// As leaving the app does.
    func testCommittingStillEndsIt() throws {
        let undo = undo(needsTime: true)
        undo.delete(try saved("Bread"), in: library.context)
        undo.commit(in: library.context)
        XCTAssertNil(undo.text)
        XCTAssertEqual(try titles(), [])
    }

    func testWhoNeedsTime() {
        XCTAssertFalse(UndoableDelete.needsTime(textSize: .extraExtraExtraLarge, isVoiceOverOn: false))
        XCTAssertTrue(UndoableDelete.needsTime(textSize: .accessibilityMedium, isVoiceOverOn: false))
        XCTAssertTrue(UndoableDelete.needsTime(textSize: .medium, isVoiceOverOn: true))
    }
}
