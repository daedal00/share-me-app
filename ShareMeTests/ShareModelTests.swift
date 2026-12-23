import ImageIO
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

    // MARK: Pictures

    func testPictureWithoutWordsIsSaved() async throws {
        let model = model
        let picture = try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo()))
        await model.save(ShareInput(), picture: picture)
        XCTAssertEqual(model.phase, .saved)
        XCTAssertFalse(model.isLooking)
        XCTAssertEqual(model.preview?.imageURL?.isFileURL, true, "the sheet shows it")
        model.note = "for spring"
        model.done()
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.note, "for spring")
        XCTAssertEqual(entry.parsed?.title, "Picture")
        XCTAssertNil(entry.parsed?.imageURL, "the file is gone once the app has it")
        XCTAssertEqual(try inbox.picture(for: entry), picture)
    }

    func testCancelledPictureIsGone() async throws {
        let model = model
        await model.save(ShareInput(), picture: Data("picture".utf8))
        let entry = try XCTUnwrap(inbox.entries().first)
        model.cancel()
        XCTAssertTrue(inbox.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.pictureURL(for: entry.id).path))
    }

    func testNothingAtAllIsStillNothingToSave() async {
        let model = model
        await model.save(ShareInput())
        XCTAssertEqual(model.phase, .failed)
        XCTAssertTrue(inbox.isEmpty)
    }

    private func photoProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { done in
            done(Sample.photo(), nil)
            return nil
        }
        return provider
    }

    /// Much the way Photos hands one over.
    func testPictureFromAnotherAppIsRead() async throws {
        let item = NSExtensionItem()
        item.attachments = [photoProvider()]
        let shared = await ShareModel.readInput(from: [item])
        XCTAssertNil(shared.input.url)
        XCTAssertNil(shared.input.text)
        XCTAssertNil(Sample.properties(try XCTUnwrap(shared.picture))[kCGImagePropertyGPSDictionary])
    }

    func testPictureNextToALinkIsOnlyAPreview() async {
        let item = NSExtensionItem()
        item.attachments = [photoProvider(), NSItemProvider(item: "Lemon bars https://example.com/lemon-bars" as NSString, typeIdentifier: "public.plain-text")]
        let shared = await ShareModel.readInput(from: [item])
        XCTAssertEqual(shared.input.url, Sample.link)
        XCTAssertNil(shared.picture)
    }
}

final class OwnCopyTests: XCTestCase {
    func testCopyIsSmallUprightAndSaysNothingAboutWhereItWasTaken() throws {
        let photo = Sample.photo()
        XCTAssertNotNil(Sample.properties(photo)[kCGImagePropertyGPSDictionary], "the test needs one that does")
        let copy = Sample.properties(try XCTUnwrap(PictureLoader.ownCopy(of: photo)))
        XCTAssertNil(copy[kCGImagePropertyGPSDictionary])
        XCTAssertNil((copy[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertEqual(copy[kCGImagePropertyPixelHeight] as? Int, 1600, "on its side before")
        XCTAssertLessThan(try XCTUnwrap(copy[kCGImagePropertyPixelWidth] as? Int), 1100)
        XCTAssertEqual(copy[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testWhatIsNotAPictureOrTooLargeIsRefused() {
        XCTAssertNil(PictureLoader.ownCopy(of: Data("not a picture".utf8)))
        XCTAssertNil(PictureLoader.ownCopy(of: Data()))
        XCTAssertNil(PictureLoader.ownCopy(of: Data(count: 60_000_001)))
    }
}
