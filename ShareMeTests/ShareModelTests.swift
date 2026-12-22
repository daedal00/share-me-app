import XCTest
import ShareMeKit
@testable import ShareMe

@MainActor
final class ShareModelTests: XCTestCase {
    private let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let web = TestLibrary.Web()
    private var model: ShareModel { ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) }
    private let input = ShareInput(url: Sample.link)

    /// Starts a save and waits until the sheet shows it, while the page is still on its way.
    private func startSaving(_ model: ShareModel) async -> Task<Void, Never> {
        web.page = Sample.recipePage
        web.delay = .milliseconds(200)
        let task = Task { await model.save(input) }
        for _ in 0..<200 where model.phase == .reading { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.phase, .saved)
        return task
    }

    func testCancelledShareDoesNotComeBack() async {
        let model = model
        let saving = await startSaving(model)
        model.cancel()
        await saving.value
        XCTAssertTrue(inbox.isEmpty)
    }

    func testDoneBeforeThePageArrivesKeepsNoteAndCategory() async {
        let model = model
        let saving = await startSaving(model)
        model.note = "for Ana"
        model.select(.trip)
        model.done()
        await saving.value
        let entry = inbox.entries().first
        XCTAssertEqual(entry?.note, "for Ana")
        XCTAssertEqual(entry?.categoryOverride, .trip)
        XCTAssertNil(entry?.parsed, "the app reads it")
    }

    func testUnreachedPageIsLeftForTheApp() async {
        let model = model
        await model.save(input)
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertNil(inbox.entries().first?.parsed)
        XCTAssertNotNil(model.preview)
    }

    func testChoosingACategoryReadsItsDetails() async {
        web.page = Sample.recipePage
        let model = model
        await model.save(input)
        XCTAssertEqual(model.category, .recipe)
        model.select(.idea)
        model.select(.recipe)
        model.done()
        XCTAssertEqual(inbox.entries().first?.parsed?.details.recipe?.ingredients.count, 2)
    }
}
