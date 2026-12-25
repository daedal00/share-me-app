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
        return Self.sentences(parts + others)
    }

    /// What there is to say once every added picture has been read. Words are something to search for, which is no
    /// promise that a search finds it. The numbers are of the saves that are still there, and `toName` of those without
    /// words that have no name either.
    public func receipt(withWords: Int, without: Int, toName: Int) -> String {
        let came = withWords + without
        guard came > 0 else { return message }
        var parts = ["\(came) added"]
        if withWords > 0 {
            parts.append(came == 1 ? "You can search its words" : "You can search the words in \(without == 0 ? "all of them" : "\(withWords) of them")")
        }
        if toName > 0 {
            let them = toName == 1 ? "it" : "them"
            if toName < without {
                parts.append("Name \(toName) more to find \(them) more easily")
            } else if withWords > 0 {
                parts.append("Name the other \(toName == 1 ? "one" : "\(toName)") to find \(them) more easily")
            } else {
                parts.append("Name \(them) to find \(them) more easily")
            }
        }
        return Self.sentences(parts + others)
    }

    /// The pictures that weren't added.
    private var others: [String] {
        var parts: [String] = []
        if repeated > 0 { parts.append(repeated == 1 ? "1 was already here" : "\(repeated) were already here") }
        if unopened > 0 { parts.append("\(unopened) couldn’t be opened") }
        if unstored > 0 { parts.append("\(unstored) couldn’t be stored: your iPhone may be full") }
        // Nobody can tell which ones from a number, and with repeats skipped they don't need to.
        if !isComplete { parts.append("Choose them all again to retry. The ones already here are skipped") }
        return parts
    }

    private static func sentences(_ parts: [String]) -> String {
        parts.joined(separator: ". ") + (parts.count > 1 ? "." : "")
    }
}

/// Why a long batch of pictures is waiting.
public enum AddingPause: Equatable, Sendable {
    case hot, savingPower, lowBattery, lowStorage

    /// Less free space than this is left for the person.
    static let roomLeftAlone: Int64 = 500_000_000

    /// Nil to go on. `battery` is from 0 to 1, or less than 0 if unknown.
    ///
    /// Copying pictures in costs little, and only what's in is safe if the app is closed, so saving power doesn't hold
    /// that up. Reading them does, but some leave Low Power Mode on all day, so it alone doesn't hold up someone who has
    /// the app on the screen.
    public static func now(isReading: Bool, isOnScreen: Bool, isHot: Bool, isSavingPower: Bool, isCharging: Bool, battery: Double, freeBytes: Int64?) -> AddingPause? {
        if let freeBytes, freeBytes < roomLeftAlone { return .lowStorage }
        if isHot { return .hot }
        guard isReading else { return nil }
        if isSavingPower && !isOnScreen { return .savingPower }
        return !isCharging && battery >= 0 && battery < 0.2 ? .lowBattery : nil
    }

    /// Once every picture is in, what's left waiting.
    public var readingWaits: String {
        let until: String
        switch self {
        case .hot: until = "your iPhone cools down"
        case .savingPower: until = "Low Power Mode is off"
        case .lowBattery: until = "your iPhone is charging"
        case .lowStorage: until = "your iPhone has more room"
        }
        return "Reading their words waits until \(until)."
    }

    public var message: String {
        switch self {
        case .hot: return "Paused while your iPhone cools down."
        case .savingPower: return "Paused while Low Power Mode is on."
        case .lowBattery: return "Paused until your iPhone is charging."
        case .lowStorage: return "Paused: your iPhone is almost full."
        }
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
