import Foundation

/// What will happen if the owner says yes. Show all of it first.
public struct SharedRemovalPlan: Equatable, Sendable {
    public let people: Set<SharedID>
    public let stays: Set<SharedID>
    /// The people to be removed, and anyone who left by themselves.
    public let leaves: Set<SharedID>
    /// The server lets them in, but they never said who they are. They go too.
    public let strangers: Set<SharedID>
    /// Too many key changes for another. Saying yes ends the access of whoever goes, and then the owner needs a new collection.
    public let needsNewCollection: Bool

    public init(people: Set<SharedID>, stays: Set<SharedID>, leaves: Set<SharedID>, strangers: Set<SharedID> = [], needsNewCollection: Bool = false) {
        (self.people, self.stays, self.leaves, self.strangers, self.needsNewCollection) = (people, stays, leaves, strangers, needsNewCollection)
    }
}

/// What only the owner's phone does.
extension SharedClient {
    // MARK: Removing people

    /// Changes nothing yet, except that those people can't write for a few minutes. Otherwise they could hold this up.
    public func planRemoval(of people: Set<SharedID>, from id: UUID) async throws -> SharedRemovalPlan {
        try await ready()
        return try await alone(id) {
            try await self.catchUpToRemove(id)
            for person in people where await self.isIn(person, id) { try await self.pause(id, person) }
            try await self.catchUpToRemove(id)
            return try await self.plan(people, id)
        }
    }

    /// Throws `changed` when it's no longer what the owner has seen. Then plan and show it again.
    public func remove(_ plan: SharedRemovalPlan, from id: UUID) async throws {
        try await ready()
        try await alone(id) {
            var tries = 0
            while true {
                try await self.catchUpToRemove(id)
                guard try await self.plan(plan.people, id) == plan else { throw SharedFailure.changed }
                do {
                    try await self.changeKeys(id, removing: plan.people, byHand: true)
                    break
                } catch SharedFailure.changed where tries < 2 {
                    tries += 1 // somebody wrote something in between
                }
            }
            if plan.needsNewCollection { throw SharedFailure.needsNewCollection }
        }
    }

    private func isIn(_ person: SharedID, _ id: UUID) -> Bool { entries[id]?.members.contains(person) == true }

    private func catchUpToRemove(_ id: UUID) async throws {
        guard let entry = entries[id], entry.pass.access.isOwner, entry.pass.isStarted, entry.collection?.status == .active else { throw SharedError.notAllowed }
        guard [.nothing, .finishKeyChange].contains(try await catchUp(id, byHand: true)) else { throw SharedFailure.waiting }
    }

    private func plan(_ people: Set<SharedID>, _ id: UUID) throws -> SharedRemovalPlan {
        guard let entry = entries[id], let collection = entry.collection else { throw SharedError.notAllowed }
        // On a copy: a stored one would be sent by the next sync, without a yes.
        var access = entry.pass.access
        do {
            let removal = try collection.keyChange(removing: people, serverMembers: entry.members, access: &access)
            return SharedRemovalPlan(people: people, stays: removal.change.members, leaves: removal.leaves, strangers: removal.strangers, needsNewCollection: false)
        } catch SharedError.tooLarge {
            let present = collection.present(access), goes = goes(people, entry)
            return SharedRemovalPlan(people: people, stays: present.intersection(entry.members).subtracting(goes), leaves: present.intersection(goes),
                                     strangers: goes.subtracting(present), needsNewCollection: true)
        }
    }

    /// Everyone who shouldn't have access any more.
    private func goes(_ people: Set<SharedID>, _ entry: Entry) -> Set<SharedID> {
        let access = entry.pass.access
        let present = entry.collection?.present(access) ?? []
        return people.union(access.pending?.departed.keys.map { $0 } ?? []).union(present.symmetricDifference(entry.members)).subtracting([access.me.id])
    }

    func pause(_ id: UUID, _ person: SharedID) async throws {
        do { try await ask(id, byHand: true) { .pause($0, person) } } catch SharedFailure.badRequest {} // gone already
    }

    /// Not while there's someone new who hasn't had time to say who they are: they would have to go.
    func shouldChangeKeys(_ id: UUID) throws -> Bool {
        guard let entry = entries[id], !entry.needsNewCollection, entry.needsKeys, entry.strangers.isEmpty else { return false }
        guard !entry.misses else { return true }
        guard entry.pass.access.keyNumber < SharedLimit.keys else {
            entries[id]?.needsNewCollection = true
            return false
        }
        // Someone may have come and gone unseen. Only the server knows that, so it's believed a few times a day.
        guard entry.askedToChange != entry.pass.access.keyNumber else { return true }
        let time = now(), lately = (entry.pass.askedKeyChanges ?? []).filter { abs(time.timeIntervalSince($0)) < Self.day }
        guard lately.count < Self.askedKeyChangesPerDay else {
            entries[id]?.timesPutOff += 1
            return false
        }
        try changePass(id) { $0.askedKeyChanges = lately + [time] }
        entries[id]?.askedToChange = entry.pass.access.keyNumber
        return true
    }

    /// Someone is in who isn't in the change that was begun, and who hasn't said who they are yet.
    func hasNewcomer(_ id: UUID) -> Bool {
        guard let entry = entries[id], entry.collection?.isServerWaiting == false else { return false }
        return !entry.strangers.isEmpty
    }

    /// Of whoever the owner has decided to remove, without new keys.
    func endAccess(_ id: UUID) async throws {
        for person in Set((entries[id]?.pass.access.pending?.departed ?? [:]).keys) where isIn(person, id) {
            try await ask(id) { .remove($0, person) }
            entries[id]?.members.remove(person)
        }
    }

    /// New keys for whoever stays. They're stored before they're sent, because the others may get them even when this phone
    /// never hears that it worked.
    func changeKeys(_ id: UUID, removing people: Set<SharedID>, byHand: Bool = false) async throws {
        guard let entry = entries[id] else { return }
        do {
            let removal = try change(id) { collection, pass in
                try collection.keyChange(removing: people, serverMembers: entry.members, access: &pass.access)
            }
            try await ask(id, byHand: byHand) { try .keys($0, removal) }
            let time = now()
            try change(id) { collection, pass in try collection.accept(removal, access: &pass.access, now: time) }
            entries[id]?.members = entry.members.intersection(removal.change.members)
            entries[id]?.serverNeedsKeys = false
        } catch SharedError.tooLarge {
            for person in goes(people, entry).intersection(entry.members) { try await ask(id, byHand: byHand) { .remove($0, person) } }
            entries[id]?.members = entry.members.subtracting(goes(people, entry))
            entries[id]?.needsNewCollection = true
        }
    }

    /// A new collection with the same saves, when this one can't go on: `keysRefused` or `needsNewCollection`. The old one stays
    /// until the owner stops it. Everyone has to be invited again.
    /// - Parameter withDone: whether what's ticked off goes along. Some of it may be someone else's.
    public func startAgain(_ id: UUID, withDone: Bool) async throws -> UUID {
        try await ready()
        return try await alone(id) {
            guard try await self.pass(id).access.isOwner else { throw SharedError.notAllowed }
            _ = try await self.catchUp(id, byHand: true)
            // They may be back in, and with the keys refused there's no other way to get them out.
            let access = try await self.pass(id).access
            let gone = Set((access.change?.departed ?? [:]).keys).union((access.pending?.departed ?? [:]).keys)
            for person in gone where await self.isIn(person, id) { try await self.ask(id, byHand: true) { .remove($0, person) } }
            let (old, pass) = try await self.readable(id)
            return try await self.copy(old, pass.access, withDone: withDone, myName: pass.myName, on: pass.server)
        }
    }

    /// Anyone's own collection with what this phone has of a shared one, also when that's over or its owner has lost their phone.
    /// They become its owner, with a new identity and keys, and invite people themselves. Nothing happens to the old one.
    public func startOwn(from id: UUID, withDone: Bool, on server: URL) async throws -> UUID {
        try await ready()
        return try await alone(id) {
            let (old, pass) = try await self.readable(id)
            return try await self.copy(old, pass.access, withDone: withDone, myName: pass.myName, on: server)
        }
    }

    /// The same for one in `withoutKeys`.
    public func startOwn(fromWithoutKeys id: SharedID, withDone: Bool, myName: String, on server: URL) async throws -> UUID {
        try await ready()
        guard let old = withoutKeys.first(where: { $0.id == id }) else { throw SharedError.notAllowed }
        // Who they were went with the keys. It's only for reading, and it's never stored.
        return try await copy(old, SharedAccess(), withDone: withDone, myName: myName, on: server)
    }

    private func readable(_ id: UUID) throws -> (SharedCollection, SharedPass) {
        guard let entry = entries[id], let collection = entry.collection else { throw SharedError.notAllowed }
        return (collection, entry.pass)
    }

    private func copy(_ old: SharedCollection, _ access: SharedAccess, withDone: Bool, myName: String, on server: URL) async throws -> UUID {
        guard !old.isReadOnly else { throw SharedError.needsUpdate }
        let new = try await start(name: old.name(for: access), view: old.view(for: access), doneWord: old.doneWord(for: access),
                                  myName: myName, on: server, startedFrom: old.startedFrom)
        do {
            try change(new) { collection, pass in
                for save in old.saves(for: access) {
                    let copy = SharedID()
                    try collection.write(.save(copy, save.content), as: pass.access, source: old.sources[save.id])
                    if withDone, save.isDone { try collection.write(.done(copy, true, at: nil), as: pass.access) }
                }
            }
        } catch {
            try? discard(new) // not an empty one
            throw error
        }
        return new
    }

    // MARK: Inviting

    /// One invite for one person. It works once, and until `expires`.
    public func invite(to id: UUID) async throws -> (invite: SharedInvite, expires: Date) {
        try await sync(id) // the server has to know the collection, and its name
        guard try pass(id).isStarted else { throw SharedFailure.later }
        return try await alone(id) {
            var tries = 0
            while true {
                do { return try await self.inviteNow(id) } catch SharedFailure.oldKey where tries < 1 { tries += 1 }
            }
        }
    }

    private func inviteNow(_ id: UUID) async throws -> (invite: SharedInvite, expires: Date) {
        guard let entry = entries[id], entry.pass.access.isOwner, entry.pass.isStarted, entry.collection?.status == .active else { throw SharedError.notAllowed }
        guard !entry.needsNewCollection else { throw SharedFailure.needsNewCollection }
        // While someone still has to go, a newcomer would get keys that they have too.
        guard try await catchUp(id, byHand: true) == .nothing, entries[id]?.needsKeys == false else { throw SharedFailure.waiting }
        guard let entry = entries[id], let collection = entry.collection, let keys = entry.pass.access.change else { throw SharedError.notReady }
        let invite = SharedInvite(), time = now()
        // Kept first, so it can be cancelled even if the reply gets lost. The server ends it after a week.
        try change(id) { _, pass in
            pass.invites = pass.invites.filter { $0.value > time }
            pass.invites[invite.id] = time.addingTimeInterval(8 * 86_400)
        }
        let greeting = SharedGreeting(name: collection.name(for: entry.pass.access), ownerName: entry.pass.myName)
        struct Answer: Decodable { let expires: String }
        do {
            let answer = try reply(Answer.self, await ask(id, byHand: true) { try .invite($0, invite, greeting: greeting, change: keys) })
            guard let expires = ISO8601DateFormatter().date(from: answer.expires) else { throw SharedFailure.failed }
            try change(id) { _, pass in pass.invites[invite.id] = expires }
            return (invite, expires)
        } catch let failure as SharedFailure where [.tooMany, .oldKey, .waiting].contains(failure) {
            try change(id) { _, pass in pass.invites[invite.id] = nil }
            throw failure
        }
    }

    /// Every link that nobody has used yet stops working.
    public func cancelInvites(in id: UUID) async throws {
        try await ready()
        for invite in try pass(id).invites.filter({ $0.value > now() }).keys { try await cancel(invite, in: id) }
    }

    public func cancel(_ invite: SharedID, in id: UUID) async throws {
        try await ready()
        try await alone(id) {
            try await self.ask(id, byHand: true) { .cancel($0, invite) }
            try await self.change(id) { _, pass in pass.invites[invite] = nil }
        }
    }
}
