import Foundation

/// What became of the pictures someone chose. Each one is counted once, and only as added when it's stored.
public struct AddedPictures: Equatable, Sendable {
    public var added = 0
    /// Already in the collection.
    public var repeated = 0
    /// Not a picture, too large, or still in iCloud with no connection.
    public var unopened = 0
    public var unstored = 0

    public init(added: Int = 0, repeated: Int = 0, unopened: Int = 0, unstored: Int = 0) {
        self.added = added
        self.repeated = repeated
        self.unopened = unopened
        self.unstored = unstored
    }

    public var count: Int { added + repeated + unopened + unstored }
    public var isComplete: Bool { unopened + unstored == 0 }

    public var message: String {
        var parts: [String] = []
        if added > 0 || count == 0 { parts.append(added == 1 ? "1 picture added" : "\(added) pictures added") }
        if repeated > 0 { parts.append(repeated == 1 ? "1 was already here" : "\(repeated) were already here") }
        if unopened > 0 { parts.append("\(unopened) couldn’t be opened") }
        if unstored > 0 { parts.append("\(unstored) couldn’t be stored: your iPhone may be full") }
        // Nobody can tell which ones from a number, and with repeats skipped they don't need to.
        if !isComplete { parts.append("Choose them all again to retry. The ones already here are skipped") }
        return parts.joined(separator: ". ") + (parts.count > 1 ? "." : "")
    }
}

/// The order someone gave to things, by id.
public enum ChosenOrder {
    /// What hasn't been given a place comes last, in the order it already had.
    public static func arranged<T>(_ things: [T], by order: [String], id: (T) -> String) -> [T] {
        guard !order.isEmpty else { return things }
        let places = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return things.enumerated().sorted { a, b in
            (places[id(a.element)] ?? .max, a.offset) < (places[id(b.element)] ?? .max, b.offset)
        }.map(\.element)
    }
}
