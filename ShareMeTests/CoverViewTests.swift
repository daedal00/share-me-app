import SwiftUI
import XCTest
@testable import ShareMe

/// What of a picture a cover shows. The picture is drawn here: three bands, red over green over blue.
@MainActor
final class CoverViewTests: XCTestCase {
    private let item = Item(title: "Tall")

    override func setUp() async throws { try await keepPicture(height: 900) }

    /// 300 wide, in three bands of equal height.
    private func keepPicture(height: CGFloat) async throws {
        await ImageStore.shared.remove(item.id)
        let size = CGSize(width: 300, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { renderer in
            for (index, color) in [UIColor.red, .green, .blue].enumerated() {
                color.setFill()
                renderer.fill(CGRect(x: 0, y: CGFloat(index) * height / 3, width: 300, height: height / 3))
            }
        }
        try ImageStore.shared.keep(picture, for: item.id)
        _ = await ImageStore.shared.picture(for: item.id, from: nil)
    }

    override func tearDown() async throws { await ImageStore.shared.remove(item.id) }

    /// Which of red, green and blue is strongest at a point of a 200 by 200 cover.
    private func color(of cover: CoverView, x: Int, y: Int) throws -> String {
        let renderer = ImageRenderer(content: cover.frame(width: 200))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        let channels = [("red", pixel[0]), ("green", pixel[1]), ("blue", pixel[2])]
        return channels.max { $0.1 < $1.1 }!.0
    }

    /// The top of a tall picture is what it's known by: a screenshot's title, the tips of nails.
    func testATallPictureKeepsItsTop() throws {
        let cover = CoverView(item: item, height: 200)
        XCTAssertEqual(try color(of: cover, x: 100, y: 20), "red")
        XCTAssertEqual(try color(of: cover, x: 100, y: 180), "red")
    }

    /// A photo's subject is near the middle, a little above it: less is cut from the top than from the bottom.
    func testAPhotoLosesLessFromTheTopThanFromTheBottom() async throws {
        // Shown 200 by 300, so 100 is cut: 30 from the top.
        try await keepPicture(height: 450)
        let cover = CoverView(item: item, height: 200)
        XCTAssertEqual(try color(of: cover, x: 100, y: 65), "red")
        XCTAssertEqual(try color(of: cover, x: 100, y: 75), "green")
        XCTAssertEqual(try color(of: cover, x: 100, y: 165), "green")
        XCTAssertEqual(try color(of: cover, x: 100, y: 175), "blue")
    }

    /// From 1.6 times as high as it's wide, it's a screenshot.
    func testOnlyAVeryTallPictureKeepsAllOfItsTop() async throws {
        try await keepPicture(height: 480)
        XCTAssertEqual(try color(of: CoverView(item: item, height: 200), x: 100, y: 90), "red")
        try await keepPicture(height: 470)
        XCTAssertEqual(try color(of: CoverView(item: item, height: 200), x: 100, y: 90), "green")
    }

    /// Asked what a picture is, someone has to see all of it.
    func testAWholePictureIsNotCut() throws {
        let cover = CoverView(item: item, height: 200, isWhole: true)
        XCTAssertEqual(try color(of: cover, x: 100, y: 20), "red")
        XCTAssertEqual(try color(of: cover, x: 100, y: 100), "green")
        XCTAssertEqual(try color(of: cover, x: 100, y: 180), "blue")
    }
}
