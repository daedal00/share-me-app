import Foundation

/// What would leave this phone if someone shares these saves. The screen shows this, and this is what's sent.
public struct SharedOffer: Equatable, Sendable {
    /// One save in the library.
    public struct Save: Identifiable, Sendable {
        public let id: UUID
        let item: ParsedItem
        let hasOwnName, hasOwnPicture, isDone: Bool

        /// - Parameters:
        ///   - hasOwnName: the person named it. Any other name may have been read from their picture or their text.
        ///   - hasOwnPicture: it's a picture of theirs, not one from a post.
        public init(id: UUID, item: ParsedItem, hasOwnName: Bool, hasOwnPicture: Bool, isDone: Bool) {
            (self.id, self.item, self.hasOwnName, self.hasOwnPicture, self.isDone) = (id, item, hasOwnName, hasOwnPicture, isDone)
        }

        /// Made from a picture or a text of theirs, and not from a post that others can open too.
        var isPrivate: Bool { hasOwnPicture || !ShareInput.isWebLink(item.sourceURL) }

        /// There's no name and nothing was read from it, so without the photo there's nothing to send.
        var isOnlyPhoto: Bool {
            hasOwnPicture && !hasOwnName && !ShareInput.isWebLink(item.sourceURL) && item.details == .empty && TextTools.trimmed(item.rawText).isEmpty
        }

        /// The name they gave it, or one that says nothing.
        var onlyName: SharedContent {
            SharedContent(ParsedItem(category: .idea, title: hasOwnName ? item.title : hasOwnPicture ? "A picture" : "A note", platform: .text))
        }
    }

    public struct Part: Identifiable, Equatable, Sendable {
        /// The save it comes from.
        public let id: UUID
        public let content: SharedContent
        public let isDone: Bool
        /// It comes from a picture or a text of theirs, and more was read from that than its name. The person decides whether that goes too.
        public let hasMore: Bool
        /// They said yes to that.
        public let isWhole: Bool
        public var hasLink: Bool { content.url != nil }
        /// The link may open something that's only for this person, so they should look at it first.
        public var hasDoubtfulLink: Bool { content.url.map { SharedLink.isDoubtful($0) } ?? false }
    }

    public let parts: [Part]
    /// Photos without a name or a link. Without the photo, which stays here, there's nothing to send.
    public let onlyPhotos: Int
    /// More than fit in one collection, or too long.
    public let leftOut: Int

    /// - Parameters:
    ///   - whole: the pictures and texts of their own whose details go too. Of the others, only the name does.
    ///   - room: how many more the collection can hold.
    public init(_ saves: [Save], whole: Set<UUID> = [], room: Int = SharedOffer.most) {
        let named = saves.filter { !$0.isOnlyPhoto }
        let fitting = named.compactMap { save -> Part? in
            let all = try? SharedContent(save.item).fitted().content
            guard save.isPrivate else { return all.map { Part(id: save.id, content: $0, isDone: save.isDone, hasMore: false, isWhole: true) } }
            let isWhole = all != nil && whole.contains(save.id), name = save.onlyName
            return Part(id: save.id, content: isWhole ? all ?? name : name, isDone: save.isDone, hasMore: all != nil && all != name, isWhole: isWhole)
        }
        parts = Array(fitting.prefix(max(room, 0)))
        onlyPhotos = saves.count - named.count
        leftOut = named.count - parts.count
    }

    /// The links to check first, then those with something to decide.
    public var inOrderOfCare: [Part] {
        let links = parts.filter(\.hasDoubtfulLink), others = parts.filter { !$0.hasDoubtfulLink }
        return links + others.filter(\.hasMore) + others.filter { !$0.hasMore }
    }

    public static var most: Int { SharedLimit.saves }

    public var done: Int { parts.filter(\.isDone).count }

    /// Those that only send their name, so the person can look at them first.
    public var onlyNames: Int { parts.filter { !$0.isWhole }.count }
}

extension SharedContent {
    /// Some of what others get.
    public struct Shown: Equatable, Sendable {
        public let title: String
        public let lines: [String]
    }

    /// Everything others get, in words. Nothing is sent that isn't in here.
    public var shown: [Shown] {
        func shown(_ title: String, _ lines: [String?]) -> Shown? {
            let lines = lines.compactMap { $0 }.filter { !$0.isEmpty }
            return lines.isEmpty ? nil : Shown(title: title, lines: lines)
        }
        func pin(_ place: PlaceDetails) -> String? {
            guard let latitude = place.latitude, let longitude = place.longitude else { return nil }
            return "On the map at \(latitude), \(longitude)"
        }
        let recipe = details.recipe, place = details.place, product = details.product, trip = details.trip
        return [
            shown("Name", [title]),
            shown("Kind", [category.displayName]),
            shown("From", [author, platform == .text ? nil : platform.displayName]),
            shown("Link", [url?.absoluteString]),
            shown("Picture", [imageURL.map { _ in "The one from the post" }]),
            shown("Text", [summary]),
            shown("Place", place.map { [$0.name, $0.kind, $0.address, $0.city, pin($0)] } ?? []),
            shown("Recipe", [recipe?.totalTime, recipe?.servings.map { "Serves \($0)" }]),
            shown("Ingredients", recipe?.ingredients ?? []),
            shown("Steps", (recipe?.steps ?? []) + details.steps),
            shown("Shopping", [product?.price, product?.store, product?.brand]),
            shown("Trip", [trip?.durationDays.map { $0 == 1 ? "1 day" : "\($0) days" }] + (trip?.stops ?? [])),
            shown("Good to know", details.facts),
            shown("Places", details.places.map { SharedWords.commas([$0.name, $0.kind, $0.address, $0.city, pin($0)]) }),
            shown("What’s in it", details.list),
        ].compactMap { $0 }
    }
}

private extension ShareInput {
    static func isWebLink(_ url: URL?) -> Bool { url.map { isWebLink($0) } ?? false }
}

/// Where the posts of a shared collection go when someone keeps a copy. What they already have isn't saved twice.
public enum SharedCopy {
    public enum Place: Equatable, Sendable {
        case existing(UUID)
        /// The same each time, so copying again adds nothing.
        case new(UUID)
    }

    public static func places(for posts: [SharedDisplay.Post], library: [(id: UUID, url: URL?)]) -> [Place] {
        let ids = Set(library.map(\.id))
        let byPost = Dictionary(library.compactMap { save in PostIdentity.key(for: save.url).map { ($0, save.id) } }, uniquingKeysWith: { first, _ in first })
        return posts.map { post in
            let known = ([post.source] + post.ids.map(\.uuid)).compactMap { $0 }.first(where: ids.contains)
            return (known ?? PostIdentity.key(for: post.content.url).flatMap { byPost[$0] }).map(Place.existing) ?? .new(post.id.uuid)
        }
    }
}
