import Foundation
import SwiftData

/// Counts what takes longer the more is saved, so tests can say how often it's done. Times would differ from one Mac to
/// the next.
struct LibraryWork: Equatable {
    /// How often the details of a save were decoded.
    var detailsRead = 0
    /// How many saves were fetched, all fetches together.
    var savesFetched = 0
    /// How often something was worked out from the whole library. See `Kept`.
    var timesWorkedOut = 0
    /// How many saves were read to find what they're about.
    var savesSorted = 0
    /// How many times the words kept beside a picture were looked for.
    var wordFilesRead = 0
    /// How many times a picture was looked at for what's in it, the slowest thing Olmi does.
    var picturesLookedAt = 0
    /// How many times what fits a collection's name was worked out.
    var fitsWorkedOut = 0

    #if DEBUG
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _soFar = LibraryWork()
    static var soFar: LibraryWork { lock.withLock { _soFar } }
    #endif

    static func count(_ what: WritableKeyPath<LibraryWork, Int>, _ times: Int = 1) {
        #if DEBUG
        lock.withLock { _soFar[keyPath: what] += times }
        #endif
    }
}

extension ModelContext {
    /// All saves, unless `descriptor` asks for less.
    func saves(_ descriptor: FetchDescriptor<Item> = FetchDescriptor()) throws -> [Item] {
        let found = try fetch(descriptor)
        LibraryWork.count(\.savesFetched, found.count)
        return found
    }
}
