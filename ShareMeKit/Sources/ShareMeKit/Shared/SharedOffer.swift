import Foundation

/// What would leave this phone if someone shares these saves. The screen shows this, and this is what's sent.
public struct SharedOffer: Equatable, Sendable {
    /// One save in the library.
    public struct Save: Sendable {
        let id: UUID
        let item: ParsedItem
        let hasName, isDone: Bool

        /// - Parameter hasName: false for a picture that nobody has named.
        public init(id: UUID, item: ParsedItem, hasName: Bool, isDone: Bool) {
            (self.id, self.item, self.hasName, self.isDone) = (id, item, hasName, isDone)
        }
    }

    public struct Part: Identifiable, Equatable, Sendable {
        /// The save it comes from.
        public let id: UUID
        public let content: SharedContent
        public let isDone: Bool
    }

    public let parts: [Part]
    /// Photos without a name or a link. Without the photo, which stays here, there's nothing to send.
    public let onlyPhotos: Int
    /// More than fit in one collection, or too long.
    public let leftOut: Int

    /// - Parameter room: how many more the collection can hold.
    public init(_ saves: [Save], room: Int = SharedOffer.most) {
        let named = saves.filter { $0.hasName || ShareInput.isWebLink($0.item.sourceURL) || $0.item.details != .empty }
        let fitting = named.compactMap { save in
            (try? SharedContent(save.item).fitted().content).map { Part(id: save.id, content: $0, isDone: save.isDone) }
        }
        parts = Array(fitting.prefix(max(room, 0)))
        onlyPhotos = saves.count - named.count
        leftOut = named.count - parts.count
    }

    public static var most: Int { SharedLimit.saves }

    public var done: Int { parts.filter(\.isDone).count }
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
