import Foundation

public struct SharedMember: Equatable, Identifiable, Sendable {
    public let id: SharedID
    public var name: String
    let publicKey: Data?
    public let isOwner: Bool
    public let hasLeft: Bool
}

public struct SharedSave: Equatable, Identifiable, Sendable {
    public let id: SharedID
    public let addedBy: SharedID
    public var content: SharedContent
    public var isDone = false
    public var doneBy: SharedID?
    public var doneAt: Date?
    /// Where it comes in the list. Changes that haven't been sent come last, in the order they were made.
    var number: Int
}

public struct SharedRemovedSave: Equatable, Identifiable, Sendable {
    public let id: SharedID
    public let addedBy: SharedID
    /// Nil if the server no longer says.
    public let removedBy: SharedID?
    public let removedAt: Date
    public let content: SharedContent
}

/// What to show: what the server accepted, with this person's own later changes on top.
extension SharedCollection {
    struct Contents {
        var name, view, doneWord: String?
        var saves: [SharedID: SharedSave] = [:]
        var removed: Set<SharedID> = []
        var myName: String?
    }

    func contents(for access: SharedAccess) -> Contents {
        var contents = Contents()
        var done: [(SharedID, Bool, SharedID, Date?)] = []
        for entry in entries.values {
            switch entry.record {
            case .info(let name, let view, let doneWord): (contents.name, contents.view, contents.doneWord) = (name, view, doneWord)
            case .member: break
            case .save(let id, let content): contents.saves[id] = SharedSave(id: id, addedBy: entry.author, content: content, number: entry.number)
            case .done(let id, let isDone, let at): done.append((id, isDone, entry.author, at))
            case .removed(let id): contents.removed.insert(id)
            }
        }
        func mark(_ id: SharedID, _ isDone: Bool, _ person: SharedID, _ at: Date?) {
            contents.saves[id]?.isDone = isDone
            contents.saves[id]?.doneBy = isDone ? person : nil
            contents.saves[id]?.doneAt = isDone ? at : nil
        }
        for (id, isDone, person, at) in done { mark(id, isDone, person, at) }

        let me = access.me.id
        for (index, change) in (journal.filter { $0.number ?? 0 > cursor } + outbox).enumerated() {
            switch change.record {
            case .info(let name, let view, let doneWord): (contents.name, contents.view, contents.doneWord) = (name, view, doneWord)
            case .member(let name, _): contents.myName = name
            case .save(let id, let content):
                guard !contents.removed.contains(id) else { continue }
                if let save = contents.saves[id], save.addedBy != me { continue }
                contents.saves[id, default: SharedSave(id: id, addedBy: me, content: content, number: .max / 2 + index)].content = content
            case .done(let id, let isDone, let at): mark(id, isDone, me, at)
            case .removed(let id):
                contents.saves[id] = nil
                contents.removed.insert(id)
            }
        }
        return contents
    }

    public func name(for access: SharedAccess) -> String { contents(for: access).name ?? SharedLimit.collectionName("") }

    /// The name of a view that this version may not have.
    public func view(for access: SharedAccess) -> String? { contents(for: access).view }
    public func doneWord(for access: SharedAccess) -> String? { contents(for: access).doneWord }

    /// For a new name, view or word. Whatever isn't given stays as it is, also when this version doesn't know it.
    public func info(for access: SharedAccess, name: String? = nil, view: String? = nil, doneWord: String? = nil) -> SharedRecord {
        let now = contents(for: access)
        return .info(name: name ?? now.name ?? "", view: view ?? now.view, doneWord: doneWord ?? now.doneWord)
    }

    /// In the server's order, which is the same on every phone.
    public func saves(for access: SharedAccess) -> [SharedSave] {
        contents(for: access).saves.values.sorted { ($0.number, $0.id.text) < ($1.number, $1.id.text) }
    }

    /// The picture to load for a save, if any. Its address comes from whoever added it.
    public func picture(for save: SharedSave, _ access: SharedAccess) -> URL? {
        save.addedBy == access.me.id || showsPictures ? save.content.imageURL : nil
    }

    /// Saves of the same post together, because two people may both have added it. Removing one means removing them all.
    public func posts(for access: SharedAccess) -> [[SharedSave]] {
        var posts: [[SharedSave]] = [], places: [String: Int] = [:]
        for save in saves(for: access) {
            guard let key = PostIdentity.key(for: save.content.url) else { posts.append([save]); continue }
            if let place = places[key] { posts[place].append(save) } else {
                places[key] = posts.count
                posts.append([save])
            }
        }
        return posts
    }

    /// Everyone who is or was here. Someone who hasn't said their name yet is "Someone".
    public func members(for access: SharedAccess) -> [SharedMember] {
        let change = access.change
        let myName = contents(for: access).myName
        var people = change?.members.union(change?.departed.keys.map { $0 } ?? []) ?? []
        people.insert(access.me.id)
        for entry in entries.values where entry.record.kind == .member { people.insert(entry.author) }
        return people.map { id in
            var name: String?, publicKey: Data?
            if case .member(let itsName, let key)? = entries[Self.key(.member, id)]?.record { (name, publicKey) = (itsName, key) }
            if id == access.me.id, let myName { name = myName }
            let isHere = id == access.me.id || change.map { $0.members.contains(id) || isNewcomer(id, $0) } == true
            return SharedMember(id: id, name: name ?? SharedLimit.personName(""), publicKey: publicKey, isOwner: id == access.owner, hasLeft: !isHere)
        }.sorted { $0.id.text < $1.id.text }
    }

    /// Newest first. To add one back, write its contents under a new ID.
    public var recentlyRemoved: [SharedRemovedSave] {
        trash.reversed().compactMap { gone in
            guard case .save(let id, let content) = gone.entry.record else { return nil }
            return SharedRemovedSave(id: id, addedBy: gone.entry.author, removedBy: gone.removedBy, removedAt: gone.at, content: content)
        }
    }
}
