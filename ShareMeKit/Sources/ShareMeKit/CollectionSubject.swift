import Foundation

/// What a collection's name is about, so what was saved before it can be offered to it.
extension SearchIndex {
    private static let mostOffered = 30

    /// Saves that look like they belong in a collection with this name, best first. None unless something really fits.
    public func belonging(to name: String, among: Set<UUID>? = nil, now: Date = Date(), calendar: Calendar = .current) -> [UUID] {
        guard !PrivateSubjects.isIn(Words(name)) else { return [] }
        let subject = Self.subject(of: name)
        guard !subject.isEmpty else { return [] }
        let found = ranked(subject, among: among, now: now, calendar: calendar)
        guard !found.isWeak else { return [] }
        let says = Self.saying(subject)
        return Array(found.sure.lazy.filter { document($0).map { !Self.isAboutPrivateSubject($0) && says($0) } ?? false }.prefix(Self.mostOffered))
    }

    /// Whether a save is about something that mustn't be shown unasked. See `PrivateSubjects`. Every field search reads
    /// is looked at by itself, so a long one can't push another out. One too long to look through counts as private.
    public static func isAboutPrivateSubject(_ save: SearchDocument) -> Bool {
        fields(of: save).contains { !$0.text.isEmpty && PrivateSubjects.isIn(field: $0.text, category: save.category) }
            // Names run together: an account's, and a website's among the details.
            || PrivateSubjects.isInName(save.author) || save.details.contains { $0.contains(".") && !$0.contains(" ") && PrivateSubjects.isInName($0) }
    }

    /// Whether a save has every word itself: the word, a form of it, or the same thing said otherwise. What search finds
    /// by what's merely close, a kind of it or a piece of a word isn't enough to offer it.
    private static func saying(_ subject: String) -> (SearchDocument) -> Bool {
        let concepts = SearchConcepts.sameThing
        let asked = SearchWords.split(subject).filter { !SearchWords.empty.contains($0) }.flatMap { concepts.halves(of: $0) ?? [$0] }
        let stems = asked.map(SearchWords.stem)
        let things = concepts.meanings(of: asked, stems: stems)
        return { save in
            var saidStems: Set<String> = [], saidThings: Set<Int> = []
            for field in fields(of: save) where !field.text.isEmpty {
                let words = SearchWords.split(String(field.text.prefix(8_000))), stemmed = words.map(SearchWords.stem)
                // "Sun screen" for sunscreen.
                saidStems.formUnion(stemmed + zip(words, words.dropFirst()).map { SearchWords.stem($0 + $1) })
                saidThings.formUnion(concepts.meanings(of: words, stems: stemmed).joined())
            }
            return asked.indices.allSatisfy { index in
                saidStems.contains(stems[index]) || !saidThings.isDisjoint(with: things[index])
                    // And the other way around.
                    || [index - 1, index + 1].contains { asked.indices.contains($0) && saidStems.contains(SearchWords.stem(asked[min($0, index)] + asked[max($0, index)])) }
            }
        }
    }

    /// The name without when it's for and what's meant to be done with it: "Lisbon in June" is about Lisbon.
    static func subject(of name: String) -> String {
        var words = SearchWords.split(String(name.prefix(200)))
        // "To buy", "to go": the word after says nothing either.
        for index in words.indices.reversed() where words[index] == "to" && words.indices.contains(index + 1) && toDo.contains(words[index + 1]) {
            words.removeSubrange(index...index + 1)
        }
        return words.filter { !saysNothing.contains($0) && !$0.contains(where: \.isNumber) }.joined(separator: " ")
    }

    private static let toDo: Set<String> = ["buy", "try", "make", "cook", "bake", "eat", "read", "watch", "see", "visit", "go", "do", "get", "wear"]

    private static let saysNothing: Set<String> = Set("""
    my our your the a an of in on at to for with and or this that next last some new under over
    idea ideas inspo inspiration trip trips plan plans planning list lists wishlist want wants things stuff places spots favorites favourites faves
    someday later soon goals board collection
    january february march april may june july august september october november december jan feb mar apr jun jul aug sep sept oct nov dec
    spring summer autumn fall winter weekend tonight today tomorrow year month week
    mi mis de del el la los las en para y ideas viaje enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre
    primavera verano otono invierno
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
