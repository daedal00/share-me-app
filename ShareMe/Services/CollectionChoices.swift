import Foundation
import SwiftData
import ShareMeKit

extension [ItemCollection] {
    /// The ones used last first, else the newest.
    func usedLastFirst(_ used: [String: Date]) -> [ItemCollection] {
        sorted { used[$0.id.uuidString] ?? $0.createdAt > used[$1.id.uuidString] ?? $1.createdAt }
    }
}

extension CollectionChoice {
    /// The ones a share may be filed in.
    @MainActor
    static func mayBeChosen(_ all: [ItemCollection], shared: [SharedDisplay], deleting: UUID?) -> [ItemCollection] {
        let others = Set(shared.filter { !$0.isOver }.flatMap { [$0.id, $0.startedFrom].compactMap { $0 } })
        return !Features.isOn(.collections) ? [] : all.filter { $0.id != deleting && !others.contains($0.id) }
    }

    /// Leaves the share sheet the collections used last. Never one that's shared: what's put in it there mustn't go to others.
    /// - Parameter deleting: one that's been deleted and can still be brought back.
    @MainActor
    static func write(to inbox: SharedInbox, from context: ModelContext, shared: [SharedDisplay], deleting: UUID?) {
        guard let all = try? context.fetch(FetchDescriptor<ItemCollection>()) else { return }
        let offered = mayBeChosen(all, shared: shared, deleting: deleting).usedLastFirst(CollectionUse.last)
        inbox.saveCollectionChoices(offered.prefix(most).map { CollectionChoice(id: $0.id, name: $0.name) })
    }
}

/// What the offer above and a later merge of the same post go by. It's kept with the app's settings, not in the library.
enum CollectionUse {
    private static let usedKey = "collectionsUsed", arrivedKey = "filedOnArrival"

    /// When the person last put something in each.
    static var last: [String: Date] { AppConfig.perInstall.dictionary(forKey: usedKey) as? [String: Date] ?? [:] }

    static func used(_ collection: UUID) {
        AppConfig.perInstall.set(last.merging([collection.uuidString: .now]) { _, new in new }, forKey: usedKey)
    }

    private static var arrivals: [String] { AppConfig.perInstall.stringArray(forKey: arrivedKey) ?? [] }
    private static func pair(_ item: UUID, _ collection: UUID) -> String { "\(item.uuidString) \(collection.uuidString)" }

    /// A save was put in a collection chosen as it was shared. Only the latest matter: a link is followed soon.
    static func arrived(_ item: UUID, in collection: UUID) {
        let new = pair(item, collection)
        AppConfig.perInstall.set(Array((arrivals.filter { $0 != new } + [new]).suffix(100)), forKey: arrivedKey)
    }

    static func didArrive(_ item: UUID, in collection: UUID) -> Bool { arrivals.contains(pair(item, collection)) }
}
