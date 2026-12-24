import ImageIO
import UIKit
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

    func testAsksWhatItIsOnlyWhenNothingSaysSo() async {
        let reel = ShareInput(url: URL(string: "https://www.instagram.com/reel/C5one/"))
        let nameless = model
        XCTAssertFalse(nameless.asksName)
        await nameless.save(reel)
        XCTAssertTrue(nameless.asksName, "the page couldn’t be reached")
        nameless.name = " Red nails\n"
        nameless.select(.product)
        XCTAssertTrue(nameless.asksName)
        nameless.done()
        XCTAssertEqual(inbox.entries().first?.name, "Red nails")

        let captioned = model
        await captioned.save(ShareInput(url: reel.url, text: "Cherry nails for spring"))
        XCTAssertFalse(captioned.asksName)
        web.page = Sample.recipePage
        let read = model
        await read.save(input)
        XCTAssertFalse(read.asksName)
    }

    /// The question never comes up while the page may still answer it, and Done never waits for an answer.
    func testDoneWithoutAnAnswer() async {
        let waiting = model
        let saving = await startSaving(waiting)
        XCTAssertFalse(waiting.asksName)
        waiting.done()
        await saving.value
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertNil(inbox.entries().first?.name)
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

    func testMissingAppGroupNeverSaysSaved() async {
        let inbox = SharedInbox.forAppGroup(nil)
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web))
        await model.save(input)
        XCTAssertEqual(model.phase, .unsaved(.noInbox))
        inbox.entries().forEach { inbox.remove($0.id) }
    }

    // MARK: A save that fails

    /// The inbox's folder is a file here, so nothing can be written to it until that's gone.
    func testTryAgainReallyTriesAgain() async throws {
        for provider in [NSItemProvider(item: "Lemon bars" as NSString, typeIdentifier: "public.plain-text"), photoProvider()] {
            try Data().write(to: inbox.directory)
            let model = model
            await model.start(with: [item(provider)])
            XCTAssertEqual(model.phase, .unsaved(.other))
            await model.tryAgain()
            XCTAssertEqual(model.phase, .unsaved(.other), "it still can’t be written")
            try FileManager.default.removeItem(at: inbox.directory)
            await model.tryAgain()
            XCTAssertEqual(model.phase, .saved)
            XCTAssertEqual(inbox.entries().count, 1)
            try FileManager.default.removeItem(at: inbox.directory)
        }
    }

    /// The system copies a picture before handing it over, which a full phone can't do. There was something to save.
    func testPictureThatCannotBeHandedOverIsNotNothing() async {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { done in
            done(nil, CocoaError(.fileWriteOutOfSpace))
            return nil
        }
        let model = model
        await model.start(with: [item(provider)])
        XCTAssertEqual(model.phase, .unsaved(.full))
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

    private func item(_ providers: NSItemProvider...) -> NSExtensionItem {
        let item = NSExtensionItem()
        item.attachments = providers
        return item
    }

    /// The system's text reader can stall. Nobody waits for it longer than its limit, and a late answer changes nothing.
    func testReadingThatStallsIsGivenUp() async {
        let late = DispatchSemaphore(value: 0), started = Date()
        var gaveUp = false
        let stalled = await FirstAnswer<String>.within(0.2, orElse: { gaveUp = true }) {
            late.wait()
            return "too late"
        }
        XCTAssertNil(stalled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        late.signal()
        for _ in 0..<50 where !gaveUp { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(gaveUp)

        let quick = await FirstAnswer<String>.within(30, orElse: { XCTFail("it answered") }) { "Lemon bars" }
        XCTAssertEqual(quick, "Lemon bars")
    }

    /// Much the way Photos hands one over.
    func testPictureFromAnotherAppIsRead() async throws {
        let model = model
        await model.start(with: [item(photoProvider())])
        XCTAssertEqual(model.phase, .saved)
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertNil(entry.input.url)
        XCTAssertNil(entry.input.text)
        XCTAssertNil(Sample.properties(try XCTUnwrap(inbox.picture(for: entry)))[kCGImagePropertyGPSDictionary])
    }

    func testPictureNextToALinkIsOnlyAPreview() async throws {
        let link = NSItemProvider(item: "Lemon bars https://example.com/lemon-bars" as NSString, typeIdentifier: "public.plain-text")
        await model.start(with: [item(photoProvider(), link)])
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url, Sample.link)
        XCTAssertFalse(entry.hasPicture)
    }

    func testPictureIsSafeBeforeItsTextIsRead() async throws {
        let inbox = inbox
        var waiting: [InboxEntry] = []
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            waiting += inbox.entries()
            return "Almond, milky pink"
        }
        await model.start(with: [item(photoProvider(), photoProvider())])
        let first = try XCTUnwrap(waiting.first)
        XCTAssertTrue(first.isOnlyPicture)
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertEqual(entry.id, first.id)
        XCTAssertEqual(entry.input.text, "Almond, milky pink")
        XCTAssertNotNil(try inbox.picture(for: entry))
    }

    func testLinkInAPictureTakesItsPlace() async throws {
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in "Lemon bars https://example.com/lemon-bars" }
        await model.start(with: [item(photoProvider())])
        let entry = try XCTUnwrap(inbox.entries().first)
        XCTAssertEqual(entry.input.url, Sample.link)
        XCTAssertFalse(entry.hasPicture)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.pictureURL(for: entry.id).path))
    }

    func testCancelledWhileItsTextIsRead() async {
        var cancel: () -> Void = {}
        let model = ShareModel(inbox: inbox, pipeline: ExtractionPipeline(fetcher: web)) { _ in
            cancel()
            return "Almond, milky pink"
        }
        cancel = { model.cancel() }
        await model.start(with: [item(photoProvider())])
        XCTAssertTrue(inbox.isEmpty)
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

    func testALargePhotoIsReadScaledDown() throws {
        let copy = try XCTUnwrap(PictureLoader.ownCopy(of: Sample.photo(width: 8064, height: 6048), in: .shareSheet))
        XCTAssertEqual(Sample.properties(copy)[kCGImagePropertyPixelHeight] as? Int, 1600)
    }

    func testAProgressivePhotoNeedsRoomWhateverItsBlocksSay() throws {
        let image = try XCTUnwrap(UIImage(data: Sample.photo(width: 5000, height: 4000))?.cgImage)
        let result = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(result as CFMutableData, "public.jpeg" as CFString, 1, nil))
        let progressive = [kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true]] as CFDictionary
        CGImageDestinationAddImage(destination, image, progressive)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var photo = result as Data
        try XCTSkipIf(photo.range(of: Data([0xFF, 0xC2])) == nil, "this system doesn't write them")
        // Without its JFIF block, which is optional.
        if photo[2] == 0xFF, photo[3] == 0xE0 { photo.removeSubrange(2..<(4 + Int(photo[4]) << 8 + Int(photo[5]))) }
        XCTAssertNil(PictureLoader.ownCopy(of: photo, in: .shareSheet))
        XCTAssertNotNil(PictureLoader.ownCopy(of: photo, in: .app))
    }

    func testWhatHasToBeOpenedWholeNeedsRoom() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 5000, height: 4000), format: format).pngData { _ in }
        XCTAssertNil(PictureLoader.ownCopy(of: large, in: .shareSheet))
        XCTAssertNotNil(PictureLoader.ownCopy(of: large, in: .app))
    }

    func testReadingTextHasTheSameLimits() async {
        let text = await ScreenshotReader.text(in: Data(count: 60_000_001))
        XCTAssertNil(text)
    }
}
