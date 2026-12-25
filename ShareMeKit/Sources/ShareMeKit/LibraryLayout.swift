import Foundation

/// Arranges the library in rows with no holes in them: small neighboring dates are shown together,
/// and a save left over at the end of a section gets the full width.
public enum LibraryLayout {
    public struct Row<T> {
        public let items: [T]
        /// The first of a section, shown large.
        public let isLead: Bool
    }

    public struct Section<T> {
        /// Nil when there's too little to divide up.
        public let title: String?
        public let count: Int
        public let rows: [Row<T>]
        /// Not one of the dates.
        public var isAside = false
    }

    public static let smallestSection = 4

    /// Expects `items` sorted newest first. `leads` says whether something can be shown large.
    /// Not `grouped`, everything is in one section without a title. When `items` is the rest of a list, one left over
    /// is no larger than the others.
    public static func sections<T>(_ items: [T], columns: Int, grouped: Bool = true, isRest: Bool = false, now: Date = Date(), calendar: Calendar = .current,
                                   date: (T) -> Date, leads: (T) -> Bool) -> [Section<T>] {
        guard !items.isEmpty else { return [] }
        let alone = items.count == 1 && !isRest
        guard grouped, items.count >= smallestSection else {
            return [Section(title: nil, count: items.count, rows: rows(items, columns: columns, leads: { alone || leads($0) }))]
        }
        var merged: [(sections: [DateSection], items: [T])] = []
        for group in DateSection.group(items, now: now, calendar: calendar, date: date) {
            if let last = merged.last, last.items.count < smallestSection {
                merged[merged.count - 1].sections.append(group.section)
                merged[merged.count - 1].items += group.items
            } else {
                merged.append(([group.section], group.items))
            }
        }
        // What's left at the end joins the section before it.
        if merged.count > 1, let last = merged.last, last.items.count < smallestSection {
            merged.removeLast()
            merged[merged.count - 1].sections += last.sections
            merged[merged.count - 1].items += last.items
        }
        return merged.enumerated().map { index, group in
            let name = group.sections[group.sections.count - 1].title(now: now, calendar: calendar)
            return Section(title: index == 0 && group.sections.count > 1 ? "Recent" : name, count: group.items.count,
                           rows: rows(group.items, columns: columns, leads: leads))
        }
    }

    /// The start of a library, and the rest for after what comes in between: the first section, or its first `limit`
    /// rows if more than one would be left. `isMidSection` when the rest needs a heading.
    public static func cut<T>(_ sections: [Section<T>], after limit: Int = 3) -> (first: [Section<T>], rest: [Section<T>], isMidSection: Bool) {
        guard let top = sections.first else { return ([], [], false) }
        guard top.rows.count > limit + 1 else { return ([top], Array(sections.dropFirst()), false) }
        func part(_ rows: ArraySlice<Row<T>>, _ title: String?) -> Section<T> { Section(title: title, count: top.count, rows: Array(rows), isAside: top.isAside) }
        return ([part(top.rows.prefix(limit), top.title)], [part(top.rows.dropFirst(limit), nil)] + sections.dropFirst(), true)
    }

    /// What's kept apart from the rest, below it.
    public static func aside<T>(_ items: [T], titled title: String, columns: Int) -> Section<T> {
        Section(title: title, count: items.count, rows: rows(items, columns: columns, leads: { _ in false }), isAside: true)
    }

    static func rows<T>(_ items: [T], columns: Int, leads: (T) -> Bool) -> [Row<T>] {
        var rest = items[...]
        var result: [Row<T>] = []
        if let first = rest.first, leads(first) {
            result.append(Row(items: [first], isLead: true))
            rest = rest.dropFirst()
        }
        while !rest.isEmpty {
            result.append(Row(items: Array(rest.prefix(columns)), isLead: false))
            rest = rest.dropFirst(columns)
        }
        return result
    }
}
