import XCTest
@testable import ShareMeKit

final class PictureLoaderTests: XCTestCase {
    func testAnEndlessPictureStopsAtTheLimit() async {
        let endless = AsyncStream<UInt8> { 0 }
        let data = await PictureLoader.received(endless, atMost: 1_000)
        XCTAssertNil(data)
    }

    func testASmallPictureArrivesWhole() async {
        let small = AsyncStream<UInt8> { stream in
            for byte in 0..<10 { stream.yield(UInt8(byte)) }
            stream.finish()
        }
        let data = await PictureLoader.received(small, atMost: 10)
        XCTAssertEqual(data, Data(0..<10))
    }

    func testWhatFits() {
        func fits(_ width: Double, _ height: Double, bytes: Double = 4, opensSmaller: Bool = false, _ room: PictureLoader.Room) -> Bool {
            PictureLoader.fits(width: width, height: height, bytesPerPixel: bytes, opensSmaller: opensSmaller, in: room)
        }
        for room in [PictureLoader.Room.app, .shareSheet] {
            XCTAssertTrue(fits(8_064, 6_048, opensSmaller: true, room), "a 48-megapixel photo")
            XCTAssertTrue(fits(2_064, 2_752, room), "a tablet's screenshot")
            XCTAssertTrue(fits(1_320, 12_000, room), "a long one")
            XCTAssertFalse(fits(30_000, 30_000, room))
            XCTAssertFalse(fits(30_000, 30_000, opensSmaller: true, room))
            XCTAssertFalse(fits(0, 100, room))
            XCTAssertFalse(fits(-8_000, -8_000, room))
        }
        XCTAssertTrue(fits(8_064, 6_048, .app))
        XCTAssertFalse(fits(8_064, 6_048, .shareSheet))
        XCTAssertFalse(fits(8_064, 6_048, bytes: 8, .app))
        XCTAssertFalse(fits(4_000, 3_000, bytes: 8, .shareSheet))
    }

    func testAnEntryCanLoseItsPicture() throws {
        let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: inbox.directory) }
        var entry = InboxEntry(input: ShareInput(), hasPicture: true)
        try inbox.save(entry, picture: Data("picture".utf8))
        (entry.input, entry.hasPicture) = (ShareInput(text: "Lemon bars"), false)
        try inbox.save(entry)
        inbox.removePicture(of: entry.id)
        XCTAssertEqual(inbox.entries(), [entry])
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.pictureURL(for: entry.id).path))
    }

    func testTestsAreNotAShareSheet() { XCTAssertEqual(PictureLoader.Room.current, .app) }

    #if canImport(ImageIO)
    func testOnlySecureAddresses() async {
        let picture = await PictureLoader.load(URL(string: "http://127.0.0.1/x.png")!, maximumPixels: 10)
        XCTAssertNil(picture)
    }
    #endif
}
