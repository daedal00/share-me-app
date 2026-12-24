import Foundation

/// Finds the secrets of invites in any text. It goes through the text once and only ever looks a little ahead, so long
/// text takes no more than its length.
struct InviteSecrets {
    /// `id.secret`, both in base64url.
    private static let idSize = 22, secretSize = 43
    /// How far a secret may be from the link it belongs to, when something came between them.
    private static let reach = 200
    private static let longestGap = 24

    private enum Place { case elsewhere, slash, letter, start, id, afterID, query }
    /// One character, and how many bytes it takes: `%23` is `#`, and so is `%2523`, from a link inside a link.
    private struct Character { let byte: UInt8, size: Int }

    private let bytes: [UInt8]
    /// The link was taken out of this text, so its secret may be anywhere in it.
    private let hasLostLink: Bool
    private(set) var found: [Range<Int>] = []

    init(in text: String, hasLostLink: Bool = false) {
        bytes = Array(text.utf8)
        self.hasLostLink = hasLostLink
        search()
    }

    /// The text without them.
    var rest: String {
        var result: [UInt8] = [], start = 0
        for range in found {
            result += bytes[start..<range.lowerBound]
            start = range.upperBound
        }
        return String(decoding: result + bytes[start...], as: UTF8.self)
    }

    private mutating func search() {
        var index = 0, place = Place.elsewhere, link: Int?, word = 0
        while let next = character(at: index) {
            let after = index + next.size
            var end: Int?
            if next.byte == Self.hash {
                if [.id, .afterID, .query].contains(place) {
                    end = max(secret(at: after, mayBeBroken: true) ?? after, wordsEnd(after))
                } else if hasLostLink || link.map({ index - $0 <= Self.reach }) == true {
                    end = secret(at: after, mayBeBroken: true)
                }
            } else if word == Self.idSize, next.byte == Self.dot || Self.isGap(next.byte) {
                let dot = skipGap(index)
                if let character = character(at: dot), character.byte == Self.dot { end = secret(at: skipGap(dot + character.size)) }
            } else if hasLostLink, word == 0, Self.isWord(next.byte) {
                end = secret(at: index)
            }
            if let end {
                found.append(index..<end)
                index = end
                continue
            }
            place = Self.place(after: next, from: place)
            if place == .start { link = index }
            word = Self.isWord(next.byte) ? word + 1 : 0
            index = after
        }
    }

    /// Where in a link like `/j/id/?query` the next character is.
    private static func place(after next: Character, from place: Place) -> Place {
        switch (place, next.byte) {
        case (.query, _): return next.size == 1 && isSpace(next.byte) ? .elsewhere : .query
        case (.id, slash): return .afterID
        case (.id, question), (.afterID, question): return .query
        case (.letter, slash): return .start
        case (.slash, letter), (.slash, capital), (.afterID, letter), (.afterID, capital): return .letter
        case (.start, _) where isWord(next.byte), (.id, _) where isWord(next.byte): return .id
        default: return next.byte == slash ? .slash : .elsewhere
        }
    }

    /// Where the secret that begins here ends. Nil if it isn't exactly as long as one.
    private func secret(at start: Int, mayBeBroken: Bool = false) -> Int? {
        var index = mayBeBroken ? skipGap(start) : start, count = 0, gaps = 0
        while let next = character(at: index), Self.isWord(next.byte) {
            count += 1
            index += next.size
            if count == Self.secretSize {
                return character(at: index).map { Self.isWord($0.byte) } == true ? nil : index
            }
            if mayBeBroken, gaps < 3 {
                let end = skipGap(index)
                if end > index { (index, gaps) = (end, gaps + 1) }
            }
        }
        return nil
    }

    /// Past everything right after `#` that could be part of a secret, also when some of it is missing.
    private func wordsEnd(_ start: Int) -> Int {
        var index = start
        while let next = character(at: index), Self.isWord(next.byte) || [Self.dot, Self.percent, Self.equals, Self.tilde].contains(next.byte) { index += next.size }
        return index
    }

    private func skipGap(_ start: Int) -> Int {
        var index = start
        while index - start < Self.longestGap, let next = character(at: index), Self.isGap(next.byte) { index += next.size }
        return index
    }

    private func character(at index: Int) -> Character? {
        guard index < bytes.count else { return nil }
        guard bytes[index] == Self.percent else { return Character(byte: bytes[index], size: 1) }
        // Each link around another one writes % as %25 once more.
        var start = index + 1
        for _ in 0..<3 where start + 3 < bytes.count && bytes[start] == 0x32 && bytes[start + 1] == 0x35 && Self.hex(bytes[start + 2]) != nil && Self.hex(bytes[start + 3]) != nil { start += 2 }
        guard start + 1 < bytes.count, let high = Self.hex(bytes[start]), let low = Self.hex(bytes[start + 1]) else { return Character(byte: Self.percent, size: 1) }
        return Character(byte: high << 4 | low, size: start + 2 - index)
    }

    private static let hash = UInt8(ascii: "#"), slash = UInt8(ascii: "/"), question = UInt8(ascii: "?"), dot = UInt8(ascii: "."), percent = UInt8(ascii: "%")
    private static let equals = UInt8(ascii: "="), tilde = UInt8(ascii: "~"), letter = UInt8(ascii: "j"), capital = UInt8(ascii: "J")

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: return byte - 48
        case 65...70: return byte - 55
        case 97...102: return byte - 87
        default: return nil
        }
    }

    private static func isWord(_ byte: UInt8) -> Bool { (97...122).contains(byte) || (65...90).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95 }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
    /// A plus stands for a space in links. Spaces beyond ASCII, and those nobody can see, count too.
    private static func isGap(_ byte: UInt8) -> Bool { isSpace(byte) || byte == 43 || byte >= 128 }
}
