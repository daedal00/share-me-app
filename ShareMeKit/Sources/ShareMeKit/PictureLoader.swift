import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// Downloads a post's picture at a small size. Its address comes from a web page, so nothing about it is trusted:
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
