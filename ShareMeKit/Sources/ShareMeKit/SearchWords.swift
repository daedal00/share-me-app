import Foundation

/// Words the way search compares them.
enum SearchWords {
    /// An emoji is a word too: people do search for 🍋.
    static func split(_ text: String) -> [String] {
        let words = folded(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard text.utf8.contains(where: { $0 >= 0xE2 }) else { return words }
        return words + text.unicodeScalars.filter { $0.properties.isEmoji && $0.value > 0x238C && $0.value != 0xFE0F }.map(String.init)
    }

    /// Lowercase, without accents, Korean in whole letters. Captions are mostly plain letters, which need far less work.
    static func folded(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text.lowercased() }
        // Without its tilde, a nail (uña) is the word for "a". Its plural is hardly used for anything else.
        return Words.folded(text.replacingOccurrences(of: #"\buñas?\b"#, with: "unas", options: [.regularExpression, .caseInsensitive]))
    }

    /// What's left of a word without its ending, so "baking", "bakes" and "bake" meet, and so do "roja" and "rojos".
    /// Crude, but both sides are cut the same way, and an exact match always counts for more.
    static func stem(_ word: String) -> String {
        if Words.isKorean(word) { return Words.withoutParticle(word) }
        guard word != "unas", word.utf8.count >= 4, word.utf8.allSatisfy({ (97...122).contains($0) }) else { return word }
        var stem = word
        func cut(_ ending: String, leaving: Int) -> Bool {
            guard stem.hasSuffix(ending), stem.utf8.count - ending.utf8.count >= leaving else { return false }
            stem.removeLast(ending.utf8.count)
            return true
        }
        if cut("ies", leaving: 3) { return stem + "i" }
        if !stem.hasSuffix("ss") { _ = cut("s", leaving: 3) }
        if cut("ing", leaving: 3) || cut("ed", leaving: 3) {
            // Knitted, running.
            let end = stem.suffix(2)
            if stem.utf8.count > 3, end.first == end.last, let last = end.last, !"aeiosl".contains(last) { stem.removeLast() }
        }
        if stem.hasSuffix("y") { return stem.dropLast() + "i" }
        if stem.utf8.count >= 4, let last = stem.last, "aeo".contains(last) { stem.removeLast() }
        return stem
    }

    /// Korean letter blocks taken apart, so a typo in one part of a block is one mistake: 떡복이 is nearly 떡볶이.
    static func letters(_ word: String) -> [UInt16] {
        var letters: [UInt16] = []
        letters.reserveCapacity(word.utf16.count)
        for unit in word.utf16 {
            guard (0xAC00...0xD7A3).contains(unit) else { letters.append(unit); continue }
            let number = unit - 0xAC00
            letters.append(0x1100 + number / 588)
            letters.append(0x1161 + number % 588 / 28)
            if number % 28 > 0 { letters.append(0x11A7 + number % 28) }
        }
        return letters
    }

    /// Which letters a word has. Comparing these first rules out nearly every word without looking at it.
    static func mask(_ letters: [UInt16]) -> UInt64 { letters.reduce(0) { $0 | 1 << UInt64($1 & 63) } }

    /// How many mistakes a word of this length can have and still be that word.
    static func allowedTypos(_ letters: [UInt16]) -> Int { letters.count < 4 ? 0 : letters.count < 8 ? 1 : 2 }

    /// Letters added, left out, swapped or changed between two words. Nil if more than `limit`.
    static func typos(_ a: [UInt16], _ b: [UInt16], atMost limit: Int) -> Int? {
        guard abs(a.count - b.count) <= limit, !a.isEmpty, !b.isEmpty else { return nil }
        var beforeLast = [Int](repeating: 0, count: b.count + 1), last = Array(0...b.count), row = beforeLast
        for i in 1...a.count {
            row[0] = i
            var best = i
            for j in 1...b.count {
                var cost = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { cost = min(cost, beforeLast[j - 2] + 1) }
                row[j] = cost
                best = min(best, cost)
            }
            guard best <= limit else { return nil }
            (beforeLast, last, row) = (last, row, beforeLast)
        }
        return last[b.count] <= limit ? last[b.count] : nil
    }

    /// Words that say nothing about what's being looked for.
    static let empty: Set<String> = Set("""
    a an the this that those these some any of from in on at to for with by and or is was were are be been it its i me my we our you your he she they who which what where when how
    about like something somewhere thing things one ones post posts saved save video reel find show had have did do there near want
    recommended recommend recommends friend friends sent showed told get got rid need
    el la los las un una unos de del al en con por para que y o es era mi mis tu su sus lo esa ese eso esta este esto aquel aquella donde cual como algo cosa guarde
    그 저 이 거 것 그거 저거 있는 하는 했던 봤던 본 어디 뭐 좀 저장한 저장했던 관련
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

extension Words {
    private static let particles = ["으로", "에서", "까지", "부터", "이랑", "을", "를", "이", "가", "은", "는", "에", "의", "도", "로", "와", "과", "랑", "만"]

    static func withoutParticle(_ word: String) -> String {
        guard let particle = particles.first(where: { word.hasSuffix($0) }), word.count > particle.count else { return word }
        return String(word.dropLast(particle.count))
    }
}
