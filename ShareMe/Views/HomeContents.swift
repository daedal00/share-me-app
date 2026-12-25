import SwiftUI
import SwiftData
import ShareMeKit

/// Everything Home shows that takes going through the whole library. Worked out once when something changes, not each time
/// Home is drawn: see `Kept`.
@MainActor
struct HomeContents {
    struct Tab: Identifiable {
        let filter: LibraryFilter
        let title: String
        var symbol: String?
        let count: Int
        var id: LibraryFilter { filter }
    }

    /// Everything except what was just deleted and can still be brought back. Newest first.
    let items: [Item]
    let today: Today
    let tabs: [Tab]
    let hasRecipes: Bool
    /// Goes up when something is planned or done.
    let used: Int
    /// Different whenever something changed that the coming daily picks depend on. Always 0 while there are none.
    let changes: Int

    init(all: [Item], without deleted: UUID?, collections: [ItemCollection], now: Date) {
        let items = all.filter { $0.id != deleted }
        self.items = items
        today = Features.isOn(.picks) ? Today(items: items, now: now) : Today()

        var kinds: [ItemCategory: Int] = [:], filed: [UUID: Int] = [:], favorites = 0, unnamed = 0, used = 0
        for item in items {
            kinds[item.category, default: 0] += 1
            if item.isFavorite { favorites += 1 }
            if item.needsName { unnamed += 1 }
            if item.isDoneAnywhere { used += 1 }
            if item.plannedFor != nil { used += 1 }
            if !collections.isEmpty { for collection in item.collections ?? [] { filed[collection.id, default: 0] += 1 } }
        }
        var tabs = [Tab(filter: .all, title: "All", count: items.count)]
        if favorites > 0 { tabs.append(Tab(filter: .favorites, title: "Favorites", symbol: "star.fill", count: favorites)) }
        // Near the front, where it's seen: search can't find these.
        if unnamed > 0 { tabs.append(Tab(filter: .unnamed, title: "No name yet", count: unnamed)) }
        // What people name themselves comes before what was sorted for them.
        tabs += collections.map { Tab(filter: .collection($0.id), title: $0.name, count: filed[$0.id] ?? 0) }
        for category in AppConfig.categoryOrder {
            if let count = kinds[category] { tabs.append(Tab(filter: .category(category), title: category.pluralName, count: count)) }
        }
        self.tabs = tabs
        hasRecipes = kinds[.recipe] != nil
        self.used = used
        changes = DailyAlerts.isOn ? Self.fingerprint(of: items) : 0
    }

    private static func fingerprint(of items: [Item]) -> Int {
        var hasher = Hasher()
        for item in items {
            hasher.combine(item.id)
            hasher.combine(item.title)
            hasher.combine(item.categoryRaw)
            hasher.combine(item.statusRaw)
            hasher.combine(item.note)
            hasher.combine(item.imageURLString)
            hasher.combine(item.isDoneAnywhere)
            hasher.combine(item.plannedFor)
            hasher.combine(item.restingUntil)
            hasher.combine(item.lastOpenedAt)
            hasher.combine(item.isFavorite)
        }
        return hasher.finalize()
    }

    static func sections(_ items: [Item], in filter: LibraryFilter, columns: Int, now: Date) -> [LibraryLayout.Section<Item>] {
        var shown: [Item], aside: [Item] = []
        switch filter {
        case .all: shown = items
        case .favorites: shown = items.filter(\.isFavorite)
        case .unnamed: shown = items.filter(\.needsName)
        case .category(let category): shown = items.filter { $0.category == category }
        case .collection(let id): shown = items.filter { $0.collections?.contains { $0.id == id } == true }
        }
        switch filter {
        case .all, .category:
            // Hundreds brought in at once come after what was saved here. Alone, they are the library.
            let others = shown.filter { !$0.isSetAside }
            if !others.isEmpty, others.count < shown.count { (shown, aside) = (others, shown.filter { $0.isSetAside }) }
        case .favorites, .unnamed, .collection: break
        }
        let sections = LibraryLayout.sections(shown, columns: columns, now: now, date: { $0.createdAt }, leads: { $0.imageURLString != nil })
        return aside.isEmpty ? sections : sections + [LibraryLayout.aside(aside, titled: "From Instagram", columns: columns)]
    }

    // MARK: When to work it out again, besides when a save changes

    /// Everything that isn't a save and still matters.
    struct Key: Equatable {
        private let saves: [ObjectIdentifier]
        private let deleted: UUID?
        private let collections: [UUID]
        private let interests: [ItemCategory]
        private let picksDaily: Bool
        private let moment: Moment

        @MainActor
        init(all: [Item], without deleted: UUID?, collections: [ItemCollection], now: Date) {
            saves = all.map { ObjectIdentifier($0) }
            self.deleted = deleted
            self.collections = collections.map(\.id)
            interests = AppConfig.interests
            picksDaily = DailyAlerts.isOn
            moment = Moment(now)
        }
    }

    struct SectionsKey: Equatable {
        private let saves: [ObjectIdentifier]
        private let filter: LibraryFilter
        private let columns: Int
        private let moment: Moment

        init(_ items: [Item], in filter: LibraryFilter, columns: Int, now: Date) {
            saves = items.map { ObjectIdentifier($0) }
            self.filter = filter
            self.columns = columns
            moment = Moment(now)
        }
    }

    /// The same for a quarter of an hour. Days, dinner time and the weekend all begin on one, wherever someone is.
    private struct Moment: Equatable {
        private let quarter: Int
        private let zone: String

        init(_ now: Date) {
            quarter = Int((now.timeIntervalSinceReferenceDate / 900).rounded(.down))
            zone = TimeZone.current.identifier
        }
    }
}

/// What the top of Home looks like, and whether it has scrolled away. Apart from Home itself, so that only the bar is drawn
/// again when it does, and not everything below.
@MainActor
@Observable
final class HomeTopState {
    var look: HeroLook?
    var isPast = false
}

/// The bar over Home, with Settings in it.
struct HomeTopBar: ViewModifier {
    let top: HomeTopState
    /// Nil for the empty library, which has a bar of its own that this only adds the button to.
    let title: String?
    let hasHero: Bool
    let onSettings: () -> Void

    func body(content: Content) -> some View {
        let look: HeroLook? = !hasHero || top.isPast ? nil : title == nil ? .brand : top.look
        if let title {
            content.barOverHero(title: title, look: look, showsLine: hasHero).toolbar { settings(look) }
        } else {
            content.toolbar { settings(look) }
        }
    }

    private func settings(_ look: HeroLook?) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: onSettings) { BarIcon(symbol: "gearshape", look: look) }
                .accessibilityLabel("Settings")
        }
        .withoutGlass()
    }
}
