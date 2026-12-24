import Foundation

/// A shared collection as the screens show it. Plain values, so sample data can make one up.
public struct SharedDisplay: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case working
        /// The server hasn't heard of it yet.
        case starting
        case problem(SharedEntry.Problem)
        case left, removed, ended
        /// It came with a backup from another phone, and the keys never leave the phone they were made on.
        case withoutKeys
        /// A newer version of the app wrote it.
        case needsUpdate
    }

    public struct Person: Identifiable, Equatable, Sendable {
        public let id: SharedID
        public let name: String
        public let isMe, isOwner: Bool

        public init(id: SharedID = SharedID(), name: String, isMe: Bool = false, isOwner: Bool = false) {
            (self.id, self.name, self.isMe, self.isOwner) = (id, name, isMe, isOwner)
        }
    }

    /// One post, even if two people added it.
    public struct Post: Identifiable, Equatable, Sendable {
        public enum Status: Equatable, Sendable { case shared, waiting, refused }

        /// All of them, the first one first.
        public let ids: [SharedID]
        public let content: SharedContent
        public let addedBy: [Person]
        public var doneBy: Person?
        public var isDone: Bool
        public var status: Status
        /// Only what this phone may load.
        public var picture: URL?
        /// What it was made from in this phone's library.
        public let source: UUID?

        public var id: SharedID { ids[0] }

        public init(ids: [SharedID] = [SharedID()], content: SharedContent, addedBy: [Person], doneBy: Person? = nil, isDone: Bool = false,
                    status: Status = .shared, picture: URL? = nil, source: UUID? = nil) {
            (self.ids, self.content, self.addedBy, self.doneBy) = (ids, content, addedBy, doneBy)
            (self.isDone, self.status, self.picture, self.source) = (isDone, status, picture, source)
        }
    }

    public let id: UUID
    public var name: String
    public var style: CollectionStyle
    public var state: State
    /// Who's in it now, with this person first.
    public var people: [Person]
    public var posts: [Post]
    /// They're in, but their phones haven't said who they are. Only the owner's phone knows.
    public var strangers: Set<SharedID>
    /// Those who have had a day to do so. Removing them can be offered.
    public var lateStrangers: Set<SharedID>
    public var isMine: Bool
    /// What the server won't take. It's only on this phone.
    public var refused: Int
    public var unsent: Int
    public var showsPictures: Bool
    /// Others added pictures, which stay hidden until this person says so.
    public var hidesPictures: Bool
    public var startedFrom: UUID?
    public var hasInvites: Bool
    /// Sharing is switched off for now. What's on this phone can still be read.
    public var isPaused = false {
        didSet {
            // Nor are others' pictures loaded.
            if isPaused { for index in posts.indices where !posts[index].addedBy.allSatisfy(\.isMe) { posts[index].picture = nil } }
        }
    }
    /// What the server calls it. It says nothing about what's inside.
    public var reference: String?

    public init(id: UUID = UUID(), name: String, style: CollectionStyle, state: State = .working, people: [Person], posts: [Post], strangers: Set<SharedID> = [], lateStrangers: Set<SharedID> = [],
                isMine: Bool = true, refused: Int = 0, unsent: Int = 0, showsPictures: Bool = false, hidesPictures: Bool = false, startedFrom: UUID? = nil, hasInvites: Bool = false) {
        (self.id, self.name, self.style, self.state, self.people, self.posts, self.strangers) = (id, name, style, state, people, posts, strangers)
        (self.isMine, self.refused, self.unsent, self.showsPictures, self.hidesPictures) = (isMine, refused, unsent, showsPictures, hidesPictures)
        (self.startedFrom, self.hasInvites, self.lateStrangers) = (startedFrom, hasInvites, lateStrangers)
    }
}

extension SharedDisplay {
    public init(_ entry: SharedEntry) {
        let collection = entry.collection, state: State
        switch collection.status {
        case .left: state = .left
        case .removed: state = .removed
        case .ended: state = .ended
        case .active:
            state = collection.isReadOnly ? .needsUpdate : entry.problem.map(State.problem) ?? (entry.isStarted ? .working : .starting)
        }
        self.init(collection, entry.access, id: entry.id, state: state, strangers: entry.strangers, hasInvites: entry.hasInvites)
        lateStrangers = entry.lateStrangers
    }

    /// One of `SharedClient.withoutKeys`. Who this person was in it went with the keys.
    public init(withoutKeys collection: SharedCollection) throws {
        self.init(collection, try SharedAccess(), id: collection.id.uuid, state: .withoutKeys, strangers: [], hasInvites: false)
    }

    private init(_ collection: SharedCollection, _ access: SharedAccess, id: UUID, state: State, strangers: Set<SharedID>, hasInvites: Bool) {
        let isKnown = state != .withoutKeys, me = access.me.id
        let members = collection.members(for: access).filter { isKnown || $0.id != me }
        func person(_ id: SharedID) -> Person {
            let member = members.first { $0.id == id }
            return Person(id: id, name: member?.name ?? SharedLimit.personName(""), isMe: isKnown && id == me, isOwner: isKnown && member?.isOwner == true)
        }
        let style = CollectionStyle(collection.view(for: access).flatMap(CollectionView.init(rawValue:)) ?? .list,
                                    collection.doneWord(for: access).flatMap(DoneWord.init(rawValue:)) ?? .done)
        let waiting = Set(collection.outbox.filter { !$0.isRefused }.map(\.save)), refused = Set(collection.notShared.map(\.save))
        var posts = collection.posts(for: access).map { saves in
            let ids = saves.map(\.id), done = saves.first(where: \.isDone)
            var people: [Person] = []
            for save in saves where !people.contains(where: { $0.id == save.addedBy }) { people.append(person(save.addedBy)) }
            return Post(ids: ids, content: saves[0].content, addedBy: people, doneBy: done?.doneBy.map(person), isDone: done != nil,
                        status: ids.contains(where: refused.contains) ? .refused : ids.contains(where: waiting.contains) ? .waiting : .shared,
                        picture: saves.lazy.compactMap { collection.picture(for: $0, access) }.first, source: ids.lazy.compactMap { collection.sources[$0] }.first)
        }
        // New ones come first, but a set and a route keep their order.
        if style.view == .looks || style.view == .list { posts.reverse() }
        let here = members.filter { !$0.hasLeft }.map { person($0.id) }
        self.init(id: id, name: collection.name(for: access), style: style, state: state,
                  people: here.filter(\.isMe) + here.filter { !$0.isMe }.sorted { ($0.isOwner ? 0 : 1, $0.name, $0.id.text) < ($1.isOwner ? 0 : 1, $1.name, $1.id.text) },
                  posts: posts, strangers: strangers, isMine: isKnown && access.isOwner, refused: collection.notShared.count, unsent: collection.outbox.count,
                  showsPictures: collection.showsPictures,
                  hidesPictures: !collection.showsPictures && collection.saves(for: access).contains { $0.content.imageURL != nil && $0.addedBy != me },
                  startedFrom: collection.startedFrom, hasInvites: hasInvites)
        reference = collection.id.text
    }

    public var others: [Person] { people.filter { !$0.isMe } }
    public var owner: Person? { people.first(where: \.isOwner) }
    public var isOver: Bool { [.left, .removed, .ended, .withoutKeys].contains(state) }

    /// Whether adding, ticking off and removing work. What can't be sent yet waits, so most problems don't stop it.
    public var canChange: Bool {
        if isPaused { return false }
        if case .problem(let problem) = state { return ![.notFound, .keysRefused].contains(problem) }
        return !isOver && state != .needsUpdate
    }

    /// Whether an invite could work now. `SharedClient` has the last word.
    public var canInvite: Bool { isMine && !isPaused && (state == .working || state == .starting) }

    /// The way out is another collection.
    public var canStartAgain: Bool { isMine && !isPaused && (state == .problem(.keysRefused) || state == .problem(.needsNewCollection)) }

    public var summary: String { CollectionText.summary(style, count: posts.count, done: posts.filter(\.isDone).count) }
}

private extension SharedChange {
    /// The save it's about, or something that isn't one.
    var save: SharedID? {
        switch record {
        case .save(let id, _), .done(let id, _, _), .removed(let id): return id
        case .info, .member: return nil
        }
    }
}
