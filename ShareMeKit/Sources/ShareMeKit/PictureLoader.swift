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

    /// How much memory there is for a picture that can only be opened whole.
    public enum Room: Sendable {
        case app
        /// The system closes a share sheet at around 120 MB, and the sheet and the smaller copy need some of that.
        case shareSheet

        public static let current: Room = Bundle.main.bundlePath.hasSuffix(".appex") ? .shareSheet : .app

        var bytes: Double { self == .app ? 200_000_000 : 64_000_000 }
    }

    /// - Parameter opensSmaller: the format can be read at a reduced size, so the whole picture is never in memory.
    ///   Phones take their photos in one that can: 48 megapixels are fine, though they'd be 190 MB if opened whole.
    static func fits(width: Double, height: Double, bytesPerPixel: Double, opensSmaller: Bool, in room: Room) -> Bool {
        let area = width * height
        guard width > 0, height > 0, area <= maximumArea else { return false }
        return opensSmaller || area * bytesPerPixel <= room.bytes
    }

    /// Whether a JPEG is stored line by line, so it can be read at a reduced size. A progressive one is all in memory before
    /// any of it can be shown. The file says so in its frame header, always; the JFIF block beside it is optional.
    static func isJPEGInOnePass(_ data: Data) -> Bool {
        func byte(_ index: Int) -> Int? { index < data.count ? Int(data[data.startIndex + index]) : nil }
        guard byte(0) == 0xFF, byte(1) == 0xD8 else { return false }
        var index = 2
        while byte(index) == 0xFF, let marker = byte(index + 1) {
            switch marker {
            case 0xFF: index += 1 // padding
            case 0x01, 0xD0...0xD7: index += 2 // nothing follows these
            case 0xC0, 0xC1: return true
            // Every other kind of frame, or the picture itself before there was one.
            case 0xC2, 0xC3, 0xC5...0xC7, 0xC9...0xCB, 0xCD...0xCF, 0xD8...0xDA: return false
            default:
                guard let high = byte(index + 2), let low = byte(index + 3), high << 8 | low >= 2 else { return false }
                index += 2 + (high << 8 | low)
            }
        }
        return false
    }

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
    public static let ownPixels = 1600
    static let maximumOwnBytes = 60_000_000

    /// A new, smaller picture with nothing from the original but what it shows: where and when it was taken, and with
    /// what, are left behind. Nil if it isn't a picture, or too large to open with the little memory a share sheet has.
    public static func ownCopy(of data: Data, in room: Room = .current) -> Data? {
        guard let small = thumbnail(of: data, maximumPixels: ownPixels, in: room) else { return nil }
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

    /// The only way a picture from outside is opened: at a reduced size, and not at all if it's too large. Nil then too.
    public static func thumbnail(of data: Data, maximumPixels: Int, in room: Room = .current) -> CGImage? {
        guard data.count <= maximumOwnBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = details[kCGImagePropertyPixelWidth] as? Double, let height = details[kCGImagePropertyPixelHeight] as? Double,
              fits(width: width, height: height, bytesPerPixel: 4 * max((details[kCGImagePropertyDepth] as? Double ?? 8) / 8, 1),
                   opensSmaller: opensSmaller(source, data), in: room) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
        ] as CFDictionary)
    }

    private static func opensSmaller(_ source: CGImageSource, _ data: Data) -> Bool {
        switch CGImageSourceGetType(source) as String? {
        case "public.heic", "public.heif": return true
        case "public.jpeg": return isJPEGInOnePass(data)
        default: return false
        }
    }
}
#endif
