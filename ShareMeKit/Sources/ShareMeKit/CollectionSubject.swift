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
        return found.isWeak ? [] : Array(found.sure.prefix(Self.mostOffered))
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
