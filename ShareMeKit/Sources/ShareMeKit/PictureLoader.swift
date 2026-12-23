import Foundation
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// Downloads a post's picture at a small size, and makes small copies of pictures people share themselves. Its address comes from a web page, so nothing about it is trusted:
/// receiving stops at a limit, and a huge picture is never decoded at full size. The share sheet has little memory.
public enum PictureLoader {
    static let maximumBytes = 15_000_000
    /// A small file can claim to be enormous. This is more than a phone's ordinary photo.
    static let maximumArea = 50_000_000.0

    /// Nil when there's more than `limit`, or the connection drops.
    static func received<Bytes: AsyncSequence>(_ bytes: Bytes, atMost limit: Int) async -> Data? where Bytes.Element == UInt8 {
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
        } catch { return nil }
        return data
    }
}

#if canImport(ImageIO)
extension PictureLoader {
    /// Larger than a downloaded picture, because there's no post to go back to. Text in a screenshot stays readable.
    static let ownPixels = 1600
    static let maximumOwnBytes = 60_000_000

    /// A new, smaller picture with nothing from the original but what it shows: where and when it was taken, and with
    /// what, are left behind. Nil if it isn't a picture, or too large to open with the little memory a share sheet has.
    public static func ownCopy(of data: Data) -> Data? {
        guard data.count <= maximumOwnBytes, let small = thumbnail(of: data, maximumPixels: ownPixels) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: small.width, height: small.height)
        // Drawn on white, since a JPEG has no see-through parts.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(bounds)
        context.draw(small, in: bounds)
        let result = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(result as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? result as Data : nil
    }

    public static func load(_ url: URL, maximumPixels: Int) async -> CGImage? {
        guard url.scheme == "https" else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        // Leaving early, at the limit or because nobody is waiting any more, ends the download too.
        defer { session.invalidateAndCancel() }
        guard let (bytes, response) = try? await session.bytes(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= Int64(maximumBytes),
              let data = await received(bytes, atMost: maximumBytes) else { return nil }
        return thumbnail(of: data, maximumPixels: maximumPixels)
    }

    static func thumbnail(of data: Data, maximumPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = details[kCGImagePropertyPixelWidth] as? Double, let height = details[kCGImagePropertyPixelHeight] as? Double,
              width * height <= maximumArea else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
        ] as CFDictionary)
    }
}
#endif
