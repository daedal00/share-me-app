import XCTest
@testable import ShareMeKit

final class SupportNoteTests: XCTestCase {
    private let note = SupportNote(version: "1.0", build: "7", system: "26.5", saves: 24, unnamed: 3, collections: 2)

    func testTheEmailSaysWhatThePageShowsAndNothingElse() throws {
        XCTAssertEqual(note.details, ["App version: 1.0", "Build: 7", "iOS: 26.5", "Saves: 24", "Saves with no name: 3", "Collections: 2"])
        let mail = try XCTUnwrap(note.mail(to: "help@example.com"))
        let parts = try XCTUnwrap(URLComponents(url: mail, resolvingAgainstBaseURL: false))
        XCTAssertEqual([parts.scheme, parts.path], ["mailto", "help@example.com"])
        XCTAssertEqual(parts.queryItems?.map(\.name), ["subject", "body"])
        XCTAssertEqual(parts.queryItems?.last?.value, "What would you like to tell us?\n\n\n\n" + note.details.joined(separator: "\n"))
    }

    func testWithoutAnAddressThereIsNoEmail() {
        XCTAssertNil(note.mail(to: ""))
    }
}
