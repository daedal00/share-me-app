import Foundation
import ShareMeKit
import SwiftData

/// Between the library and a shared collection. Neither changes the other afterwards.
@MainActor
enum SharedCopies {
    /// What can be offered to others. `SharedOffer` decides what goes, and a note or a photo never does.
    /// - Parameter collection: whose ticks they are, because the same save can be ticked off in one collection and not in another.
    ///   Without it, nothing counts as ticked off.
    static func saves(_ items: [Item], from collection: ItemCollection? = nil) -> [SharedOffer.Save] {
        items.map { item in
            // A picture without a post is one's own.
            SharedOffer.Save(id: item.id, item: item.parsed, hasOwnName: item.titleIsEdited, hasOwnPicture: item.hasOwnPicture || (item.imageURL != nil && item.sourceURL == nil),
                             isDone: collection.map(item.isDone(in:)) ?? false)
        }
    }

    /// Those in the library that are among what's shared there: put there from here, or the same post from someone else.
    static func inside(_ shared: SharedDisplay, of library: [Item]) -> Set<UUID> {
        let posts = Set(shared.posts.compactMap { PostIdentity.key(for: $0.content.url) }), sources = Set(shared.posts.compactMap(\.source))
        return Set(library.filter { item in sources.contains(item.id) || PostIdentity.key(for: item.sourceURL).map(posts.contains) == true }.map(\.id))
    }

    /// Whether this one is in a shared collection that still goes on.
    static func isShared(_ item: Item, in shared: [SharedDisplay]) -> Bool {
        shared.contains { shared in
            !shared.isOver && (item.collections?.contains { $0.id == shared.id || $0.id == shared.startedFrom } == true || !inside(shared, of: [item]).isEmpty)
        }
    }

    /// The person's own collection of what's in a shared one: the one it was shared from, or else one just for this.
    static func collection(for shared: SharedDisplay, in collections: [ItemCollection]) -> ItemCollection? {
        collections.first { $0.id == shared.startedFrom } ?? collections.first { $0.id == shared.id }
    }

    /// Puts everything in the library. What's there already is only added to the collection, and doing it again adds only what's new.
    /// - Returns: nil if it couldn't be stored. Then nothing shared may be taken away.
    static func save(_ shared: SharedDisplay, into context: ModelContext, saver: LibrarySaver, undoing undoableDelete: UndoableDelete) -> ItemCollection? {
        guard let library = try? context.fetch(FetchDescriptor<Item>()), let collections = try? context.fetch(FetchDescriptor<ItemCollection>()) else { return nil }
        let known = collection(for: shared, in: collections)
        // The same goes for the collection as for a save below.
        if let known, undoableDelete.pendingCollection?.id == known.id { undoableDelete.undo() }
        let collection = known ?? ItemCollection(name: shared.name, style: shared.style)
        if known == nil {
            collection.id = shared.id
            context.insert(collection)
        }
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let places = SharedCopy.places(for: shared.posts, library: library.map { ($0.id, $0.sourceURL) })
        let isNewestFirst = shared.style.view == .looks || shared.style.view == .list
        for (index, (post, place)) in zip(shared.posts, places).enumerated() {
            switch place {
            case .existing(let id):
                // Just deleted, and wanted after all.
                if undoableDelete.pending?.id == id { undoableDelete.undo() }
                byID[id]?.file(in: collection)
            case .new(let id):
                let age = isNewestFirst ? index : shared.posts.count - index
                let item = item(post, id: id, createdAt: Date.now.addingTimeInterval(-Double(age)))
                context.insert(item)
                item.file(in: collection)
                // Someone else's mark isn't this person's.
                if post.isDone, post.doneBy?.isMe == true { item.setDone(true, in: collection) }
            }
        }
        CollectionUse.used(collection.id)
        return saver.save(context) ? collection : nil
    }

    private static func item(_ post: SharedDisplay.Post, id: UUID, createdAt: Date) -> Item {
        let content = post.content
        let item = Item(id: id, createdAt: createdAt, category: content.category, platform: content.platform, title: content.title, sourceURL: content.url, status: .parsed)
        item.summary = content.summary
        item.author = content.author
        item.details = content.details
        item.imageURLString = post.picture?.absoluteString
        return item
    }
}
