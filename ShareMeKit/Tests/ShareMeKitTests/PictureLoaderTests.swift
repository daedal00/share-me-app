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

    #if canImport(ImageIO)
    func testOnlySecureAddresses() async {
        let picture = await PictureLoader.load(URL(string: "http://127.0.0.1/x.png")!, maximumPixels: 10)
        XCTAssertNil(picture)
    }
    #endif
}
