import Foundation

extension SharedCollection {
    /// Makes a change here at once and leaves it to be sent. Use through `SharedStore.update`, which stores it, with its
    /// count, before anyone can send it.
    public mutating func write(_ record: SharedRecord, as access: SharedAccess, source: UUID? = nil) throws {
        guard status == .active, !isReadOnly, !isMissing, access.collection == id else { throw SharedError.notAllowed }
        var record = try record.cleaned()
        if case .save(let id, let content) = record { record = .save(id, try content.fitted().content) }
        let now = contents(for: access)
        switch record {
        case .info: guard access.isOwner else { throw SharedError.notAllowed }
        case .member(_, let publicKey): guard publicKey == access.me.publicKey else { throw SharedError.notAllowed }
        case .save(let id, _):
            if let save = now.saves[id] {
                guard save.addedBy == access.me.id else { throw SharedError.notAllowed }
            } else {
                guard !now.removed.contains(id) else { throw SharedError.notAllowed }
                guard now.saves.count < SharedLimit.saves else { throw SharedError.full }
            }
        case .done(let id, _, _), .removed(let id): guard now.saves[id] != nil else { throw SharedError.notAllowed }
        }
        _ = try SharedCrypto.padded(record.encoded(), after: SealedRecord.proofSize)
        lastCount += 1
        outbox.append(SharedChange(record: record, installation: installation, count: lastCount))
        if let source, case .save(let id, _) = record { sources[id] = source }
    }

    /// Only with the key that the server and every record seen so far agree is the latest, and only once up to date.
    func canSend(_ access: SharedAccess) -> Bool { isUpToDate(access) && !isServerWaiting }

    func isUpToDate(_ access: SharedAccess) -> Bool {
        status == .active && !isReadOnly && access.collection == id && !isBehind && access.keyNumber > 0 && access.keyNumber == serverKeyNumber && !hasRefusedKeys
            && !waiting.contains { $0.record.keyNumber > access.keyNumber }
    }

    /// What to send now, oldest first, as much as fits in one request. Empty when it isn't time to send.
    public func outgoing(_ access: SharedAccess) throws -> [SealedRecord] {
        guard canSend(access), let keys = access.change?.keys else { return [] }
        var batch: [SealedRecord] = [], size = 0
        for change in outbox where !change.isRefused {
            let sealed = try SealedRecord(change.record, in: id, keys: keys, by: access.me, installation: change.installation, count: change.count)
            size += try JSONEncoder().encode(sealed).count + 1
            guard size <= SharedLimit.batch else { break }
            batch.append(sealed)
        }
        return batch
    }

    /// The server has these. `number` is its latest number after taking them.
    public mutating func accepted(_ records: [SealedRecord], number: Int, now: Date = Date()) {
        for record in records {
            guard let index = index(of: record) else { continue }
            var change = outbox.remove(at: index)
            change.number = number
            change.acceptedAt = now
            journal.append(change)
        }
    }

    /// The server won't take this one, now or later. It stays, marked, until the person decides.
    public mutating func refused(_ record: SealedRecord) {
        if let index = index(of: record) { outbox[index].isRefused = true }
    }

    public var notShared: [SharedChange] { outbox.filter(\.isRefused) }

    /// As a new change, because the server has moved past its old count.
    public mutating func tryAgain() {
        let again = notShared
        outbox.removeAll(where: \.isRefused)
        for change in again {
            lastCount += 1
            outbox.append(SharedChange(record: change.record, installation: installation, count: lastCount))
        }
    }

    private func index(of record: SealedRecord) -> Int? {
        outbox.firstIndex { !$0.isRefused && $0.installation == record.installation && $0.count == record.count }
    }
}

// MARK: Removing people

/// New keys for everyone who stays. Show the owner who that is before sending it.
public struct SharedRemoval: Sendable {
    public let stays: [SharedMember]
    public let leaves: Set<SharedID>
    /// People the server lets in who never introduced themselves here. They get no keys.
    public let strangers: Set<SharedID>
    public let change: SharedKeyChange
    /// One for each member who stays, the owner included, so the owner's phone recovers if the reply gets lost.
    public let messages: [SharedID: Data]
    /// The server must refuse this if it has accepted anything later: the cut-offs wouldn't cover it.
    public let position: Int
    /// The server had this, or may have had it, before it was restored. Then its position means nothing, and everyone who
    /// isn't in it goes.
    public let isRepeat: Bool
}

extension SharedCollection {
    /// For removing people, and for when someone has left. First have the server pause whoever is leaving, or they can stop
    /// this for ever by writing, and fetch once more. Store `access` and the collection before sending the result. Throws
    /// `tooLarge` when only a new collection will do; the server can still end someone's access.
    public func keyChange(removing people: Set<SharedID>, serverMembers: Set<SharedID>, access: inout SharedAccess) throws -> SharedRemoval {
        guard access.isOwner, access.collection == id, status == .active, !isReadOnly, !people.contains(access.owner) else { throw SharedError.notAllowed }
        // After a restore, only to finish what was begun before: another of the owner's phones may know of a later change.
        guard isUpToDate(access), !isServerWaiting || access.pending != nil, let known = access.change else { throw SharedError.notReady }
        let present = present(access)
        let people = people.union(access.pending?.departed.keys.map { $0 } ?? [])
        let stays = present.intersection(serverMembers).subtracting(people).union([access.owner])
        let strangers = serverMembers.subtracting(present)

        var departed = known.departed
        for person in present.subtracting(stays).union(strangers) where departed[person] == nil { departed[person] = lastCounts(of: person) }
        // That attempt may have worked, and some may already use its keys. So use the same ones, or if someone who got them
        // is now leaving, others that follow them. Never two different keys with one number.
        var keys = known.keys
        if let pending = access.pending, pending.keys.number > keys.number, pending.keys.continues(keys) { keys = pending.keys }
        if keys.number == known.keys.number || access.pending?.members.isSubset(of: stays) != true { keys = try keys.changed() }
        let change = try SharedKeyChange(keys: keys, members: stays, departed: Self.shortened(departed, keeping: people),
                                         attempt: max(known.attempt, access.pending?.attempt ?? 0) + 1)
        access.pending = change
        return try removal(change, leaves: present.subtracting(stays), strangers: strangers, isRepeat: isServerWaiting, access)
    }

    /// After the server was restored from before the last key change: the same keys and people again.
    public func repeatedKeyChange(_ access: SharedAccess) throws -> SharedRemoval {
        guard access.isOwner, access.collection == id, let known = access.change else { throw SharedError.notAllowed }
        return try removal(known, leaves: Set(known.departed.keys), strangers: [], isRepeat: true, access)
    }

    /// Lets the server's list be compared with the people known here.
    func present(_ access: SharedAccess) -> Set<SharedID> {
        guard let change = access.change else { return [access.me.id] }
        return change.members.union(entries.values.map(\.author).filter { isNewcomer($0, change) })
    }

    private func removal(_ change: SharedKeyChange, leaves: Set<SharedID>, strangers: Set<SharedID>, isRepeat: Bool, _ access: SharedAccess) throws -> SharedRemoval {
        let stays = members(for: access).filter { change.members.contains($0.id) }
        var messages: [SharedID: Data] = [:]
        for id in change.members {
            guard let key = id == access.owner ? access.me.publicKey : access.memberKeys[id] ?? stays.first(where: { $0.id == id })?.publicKey else { throw SharedError.notReady }
            messages[id] = try change.sealed(for: id, publicKey: key, in: self.id, by: access.me)
        }
        return SharedRemoval(stays: stays, leaves: leaves, strangers: strangers, change: change, messages: messages, position: cursor, isRepeat: isRepeat)
    }

    /// Makes room, because a removal must always be possible. First from whoever has the most phones: what the oldest of those
    /// wrote goes to "Recently Removed". Then from people who left nothing here. Without the newer keys they can't write anyway.
    static func shortened(_ departed: [SharedID: [SharedID: Int]], keeping people: Set<SharedID>) -> [SharedID: [SharedID: Int]] {
        var departed = departed, size = departed.values.reduce(departed.count) { $0 + $1.count }
        while size > SharedLimit.departed {
            size -= 1
            let most = departed.max { ($0.value.count, $0.key.text) < ($1.value.count, $1.key.text) }
            if let most, let phone = most.value.min(by: { ($0.value, $0.key.text) < ($1.value, $1.key.text) }) {
                departed[most.key]?[phone.key] = nil
            } else if let person = departed.keys.filter({ !people.contains($0) }).min(by: { $0.text < $1.text }) {
                departed[person] = nil
            }
        }
        return departed
    }

    /// From each phone whose records are still here. With a limit, so nobody can make themselves too big to remove.
    private func lastCounts(of person: SharedID) -> [SharedID: Int] {
        var phones: [SharedID: (number: Int, count: Int)] = [:]
        for entry in entries.values where entry.author == person {
            let known = phones[entry.installation] ?? (0, counts[person]?[entry.installation] ?? 0)
            phones[entry.installation] = (max(known.number, entry.number), max(known.count, entry.count))
        }
        let latest = phones.sorted { ($0.value.number, $0.key.text) > ($1.value.number, $1.key.text) }.prefix(SharedLimit.phonesPerPerson)
        return Dictionary(uniqueKeysWithValues: latest.map { ($0.key, $0.value.count) })
    }
}
