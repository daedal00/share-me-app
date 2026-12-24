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

    func testProgressivePicturesAreToldApart() {
        func segment(_ marker: UInt8, _ content: [UInt8]) -> [UInt8] { [0xFF, marker, UInt8((content.count + 2) >> 8), UInt8((content.count + 2) & 0xFF)] + content }
        func picture(_ frame: UInt8, after segments: [[UInt8]] = []) -> Data {
            Data([0xFF, 0xD8] + segments.flatMap { $0 } + segment(frame, [8, 0, 1, 0, 1, 1, 1, 0x11, 0]) + segment(0xDA, [1, 1, 0, 0, 63, 0]) + [0, 0xFF, 0xD9])
        }
        let jfif = segment(0xE0, Array("JFIF\0".utf8) + [1, 1, 0, 0, 1, 0, 1, 0, 0])
        // A small preview is a whole picture of its own, and may be stored another way.
        func exif(_ preview: UInt8) -> [UInt8] { segment(0xE1, Array("Exif\0\0".utf8) + Array(picture(preview))) }
        let large = segment(0xE2, [UInt8](repeating: 0xFF, count: 60_000))
        for before in [[], [jfif], [exif(0xC2)], [jfif, exif(0xC2), large, segment(0xDB, [0]), segment(0xC4, [0])], [[0xFF, 0xFF, 0xFF], jfif]] {
            XCTAssertTrue(PictureLoader.isJPEGInOnePass(picture(0xC0, after: before)))
            XCTAssertTrue(PictureLoader.isJPEGInOnePass(picture(0xC1, after: before)))
        }
        for before in [[], [jfif], [exif(0xC0)], [exif(0xC0), large, segment(0xC4, [0])]] {
            XCTAssertFalse(PictureLoader.isJPEGInOnePass(picture(0xC2, after: before)))
        }
        // Part of something larger, where counting doesn't start at zero.
        XCTAssertTrue(PictureLoader.isJPEGInOnePass((Data([1, 2, 3]) + picture(0xC0)).dropFirst(3)))
        // Cut off or made up: never past the end, and never trusted.
        let whole = picture(0xC0, after: [jfif])
        for length in 0..<(whole.count - 30) { XCTAssertFalse(PictureLoader.isJPEGInOnePass(whole.prefix(length))) }
        for bytes: [UInt8] in [[0xFF, 0xD8, 0xFF, 0xE0, 0, 0], [0xFF, 0xD8, 0xFF, 0xE0, 0xFF, 0xFF], [0xFF, 0xD8, 0, 0xC0], [0xFF, 0xD8, 0xFF, 0xD9], [0x89, 0x50]] {
            XCTAssertFalse(PictureLoader.isJPEGInOnePass(Data(bytes)))
        }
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
