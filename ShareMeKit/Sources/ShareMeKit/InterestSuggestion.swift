import Foundation

/// One collection that could be made from saves that are in none. Only ever asked about, never made by itself, so a
/// guess has to be surer than one that only helps search.
public struct InterestSuggestion: Equatable, Sendable {
    public let interest: Interest
    /// In the order they were given.
    public let saves: [UUID]

    /// Fewer could be chance, and are quick to put together by hand.
    public static let minimum = 6
    /// How far ahead of the next interest, unless a hashtag names it. One that only just leads is a trail where dogs are
    /// welcome, taken for pets.
    private static let lead = 2.0

    public static func sure(of save: InterestSave) -> Interest? {
        guard !save.isFiled, !PrivateSubjects.isIn(save.words, category: save.category),
              let interest = InterestFinder.interest(in: save.words, category: save.category) else { return nil }
        if InterestFinder.interest(in: save.words, category: save.category, lead: lead) != nil { return interest }
        let tags = Words(save.words.tags.map { "#" + $0 }.joined(separator: " "))
        return InterestFinder.interest(in: tags, category: save.category) == interest ? interest : nil
    }

    /// The interest with the most saves. `declined` are `Interest.id`s the person said no to. Nil if the task was cancelled.
    public static func best(in saves: [InterestSave], declined: Set<String> = []) -> InterestSuggestion? {
        var sorted: [(save: UUID, interest: Interest)] = []
        for save in saves {
            if Task.isCancelled { return nil }
            if let interest = sure(of: save) { sorted.append((save.id, interest)) }
        }
        return best(of: sorted, declined: declined)
    }

    /// The same, for saves that are sorted already.
    public static func best(of sorted: [(save: UUID, interest: Interest)], declined: Set<String> = []) -> InterestSuggestion? {
        var found: [Interest: [UUID]] = [:]
        for (save, interest) in sorted where !declined.contains(interest.id) { found[interest, default: []].append(save) }
        let best = found.max { ($0.value.count, $1.key.id) < ($1.value.count, $0.key.id) }
        guard let best, best.value.count >= minimum else { return nil }
        return InterestSuggestion(interest: best.key, saves: best.value)
    }
}
