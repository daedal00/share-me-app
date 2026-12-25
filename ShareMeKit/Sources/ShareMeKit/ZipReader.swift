import Foundation
#if canImport(Compression)
import Compression
#endif

/// Takes a few files out of a zip that a stranger may have made. It reads only what's asked for, keeps it in memory and never
/// writes anything, so a name inside the zip can't lead anywhere. Only the usual kind of zip: not split, encrypted or over 4 GB.
struct ZipReader {
    enum Failure: Error { case damaged, tooLarge, unsupported }

    struct Entry: Equatable {
        /// As written in the zip. Only for telling files apart.
        let name: String
        let size: Int
        fileprivate let packedSize: Int
        fileprivate let method: Int
        fileprivate let isEncrypted: Bool
        fileprivate let start: Int
    }

    static let mostEntries = 60_000
    static let largestDirectory = 16_000_000

    let entries: [Entry]
    private let handle: FileHandle
    private let length: Int

    init(_ handle: FileHandle) throws {
        self.handle = handle
        length = Int(try handle.seekToEnd())
        // The directory's place is written at the very end, before a comment of up to 65,535 bytes.
        let tailStart = max(length - 22 - 65_535, 0)
        let tail = try Self.read(handle, at: tailStart, count: length - tailStart)
        guard tail.count >= 22, let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { tail.number(at: $0, bytes: 4) == 0x0605_4b50 }) else {
            throw Failure.damaged
        }
        let count = tail.number(at: end + 10, bytes: 2), size = tail.number(at: end + 12, bytes: 4), start = tail.number(at: end + 16, bytes: 4)
        // A zip too large for these fields has them all set.
        guard count != 0xFFFF, start != 0xFFFF_FFFF, tail.number(at: end + 4, bytes: 2) == 0 else { throw Failure.unsupported }
        guard count <= Self.mostEntries, size <= Self.largestDirectory else { throw Failure.tooLarge }
        guard start + size <= tailStart + end else { throw Failure.damaged }
        entries = try Self.entries(in: try Self.read(handle, at: start, count: size), count: count)
    }

    private static func entries(in directory: Data, count: Int) throws -> [Entry] {
        var result: [Entry] = [], place = 0
        for _ in 0..<count {
            guard place + 46 <= directory.count, directory.number(at: place, bytes: 4) == 0x0201_4b50 else { throw Failure.damaged }
            let nameEnd = place + 46 + directory.number(at: place + 28, bytes: 2)
            guard nameEnd <= directory.count else { throw Failure.damaged }
            let name = String(decoding: directory[directory.startIndex + place + 46..<directory.startIndex + nameEnd], as: UTF8.self)
            result.append(Entry(name: name, size: directory.number(at: place + 24, bytes: 4), packedSize: directory.number(at: place + 20, bytes: 4),
                                method: directory.number(at: place + 10, bytes: 2), isEncrypted: directory.number(at: place + 8, bytes: 2) & 1 == 1,
                                start: directory.number(at: place + 42, bytes: 4)))
            place = nameEnd + directory.number(at: place + 30, bytes: 2) + directory.number(at: place + 32, bytes: 2)
        }
        return result
    }

    /// What's in a file, if it's no larger than `limit`, whatever size the zip says it is.
    func contents(of entry: Entry, limit: Int) throws -> Data {
        guard !entry.isEncrypted, entry.size != 0xFFFF_FFFF else { throw Failure.unsupported }
        guard entry.size <= limit, entry.packedSize <= limit else { throw Failure.tooLarge }
        let head = try Self.read(handle, at: entry.start, count: 30)
        guard head.number(at: 0, bytes: 4) == 0x0403_4b50 else { throw Failure.damaged }
        let start = entry.start + 30 + head.number(at: 26, bytes: 2) + head.number(at: 28, bytes: 2)
        let packed = try Self.read(handle, at: start, count: entry.packedSize)
        let result: Data
        switch entry.method {
        case 0: result = packed
        case 8: result = try Self.inflate(packed, limit: entry.size)
        default: throw Failure.unsupported
        }
        guard result.count == entry.size else { throw Failure.damaged }
        return result
    }

    private static func read(_ handle: FileHandle, at start: Int, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        try handle.seek(toOffset: UInt64(start))
        guard let data = try handle.read(upToCount: count), data.count == count else { throw Failure.damaged }
        return data
    }

    /// Stops as soon as there's more than `limit`: a small file can unpack to any size.
    private static func inflate(_ packed: Data, limit: Int) throws -> Data {
        #if canImport(Compression)
        let step = 65_536
        var place = packed.startIndex, result = Data()
        do {
            let filter = try InputFilter(.decompress, using: .zlib) { (count: Int) -> Data? in
                let end = min(place + count, packed.endIndex)
                defer { place = end }
                return packed.subdata(in: place..<end)
            }
            while let part = try filter.readData(ofLength: step), !part.isEmpty {
                result.append(part)
                guard result.count <= limit else { throw Failure.damaged }
            }
        } catch { throw Failure.damaged }
        return result
        #else
        // Linux only runs the tests, and has nothing to unpack with.
        throw Failure.unsupported
        #endif
    }
}

private extension Data {
    /// A number of up to four bytes, the smallest first. 0 past the end.
    func number(at place: Int, bytes: Int) -> Int {
        guard place >= 0, place + bytes <= count else { return 0 }
        return (0..<bytes).reduce(0) { $0 | Int(self[startIndex + place + $1]) << (8 * $1) }
    }
}
