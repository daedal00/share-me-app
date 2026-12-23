import Foundation

/// One shared collection as this phone knows it: what the server has accepted, and the person's own changes on top.
/// It is kept in one file, so its parts can't disagree after a crash. Nothing secret is in it; see `SharedAccess`.
///
/// Every phone takes accepted records in the server's order, so they all end up the same.
public struct SharedCollection: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case active, left, removed, ended }

    static let format = 1
    var format = SharedCollection.format
    public let id: SharedID
    /// Names its file. Not the collection's ID, which nobody else needs to see.
    let file: UUID
    public internal(set) var status = Status.active
    /// `ItemCollection.id`, on the owner's phone only.
    public var startedFrom: UUID?
    /// Which library item each of my saves came from. Never sent.
    public internal(set) var sources: [SharedID: UUID] = [:]

    // What the server has accepted
    var entries: [String: Entry] = [:]
    /// Saves that are gone, kept for a while for "Add Back".
    var trash: [Trashed] = []
    var cursor = 0
    var serverRun: String?
    var serverKeyNumber = 0
    var recordVersion = SharedRecord.version
    /// The last change taken from each person's phones since the last start from zero. Per person, because everyone
    /// can see, and so could use, another phone's ID.
    var counts: [SharedID: [SharedID: Int]] = [:]
    /// Records whose key or author this phone doesn't know yet.
    var waiting: [SharedNumbered] = []
    /// There is more to fetch, so it's too early to send.
    var isBehind = true
    var isCopying = false
    /// What the server had forgotten when this phone last began at zero.
    public internal(set) var forgotten = 0
    /// The last page had older keys than this phone.
    var hasSeenOlderKeys = false
    /// The server was restored, and takes nothing until the owner's phone has confirmed the keys.
    var isServerWaiting = false
    /// The server's latest keys were refused, so others may be using some that this phone doesn't have.
    var hasRefusedKeys = false
    /// The server doesn't know this collection, or doesn't say why it has nothing. That may pass, so everything stays, unchanged.
    public internal(set) var isMissing = false
    /// The person wants to see pictures from links that others added. Loading one tells its site that they're looking.
    public var showsPictures = false
    /// How many times in a row. It may pass, so the person hears of it only when it lasts.
    var timesRefused = 0
    /// Too much came before the keys did. Fetch it all again once they're here.
    var hasSkipped = false

    // What this phone has written
    var device: SharedID
    var installation = SharedID()
    var lastCount = 0
    var outbox: [SharedChange] = []
    /// Accepted lately. Sent again if the server loses it.
    var journal: [SharedChange] = []

    /// The latest record about something, and how far each phone that wrote about it had got.
    struct Entry: Codable, Equatable, Sendable {
        var record: SharedRecord
        var author: SharedID
        var installation: SharedID
        var count: Int
        var keyNumber: Int
        /// Zero if the server hasn't mentioned it since the last start from zero.
        var number: Int
        var first: Int
        var seen: [SharedID: [SharedID: Int]]
        /// What a restored server has, if that's older. It counts if whoever wrote the later one can't send it again.
        /// At most one; it's a list because a struct can't hold itself.
        var behind: [Entry] = []
    }

    struct Trashed: Codable, Equatable, Sendable {
        let id: SharedID
        var entry: Entry
        let removedBy: SharedID?
        let at: Date
    }

    public init(_ access: SharedAccess, device: SharedID, startedFrom: UUID? = nil, file: UUID = UUID()) {
        id = access.collection
        self.file = file
        self.device = device
        self.startedFrom = startedFrom
    }

    /// Written by a newer version of the app. Shown, but not changed.
    public var isReadOnly: Bool { format > Self.format }

    static func key(_ kind: SharedRecord.Kind, _ subject: SharedID) -> String { kind.rawValue + "/" + subject.text }

    // MARK: Opening

    /// Call after reading it from its file. `device` is kept outside backups, so on a restored phone it's another one, and
    /// that phone must not go on counting where the backup left off.
    public mutating func wake(device: SharedID) {
        guard !isReadOnly else { return }
        if device != self.device {
            self.device = device
            // What was waiting to be sent keeps its old count: if the server already has it, it ignores the repeat.
            installation = SharedID()
            lastCount = 0
        }
        if recordVersion < SharedRecord.version {
            recordVersion = SharedRecord.version
            startOver(sendAgain: false)
        }
    }

    public mutating func stop(_ status: Status) {
        if !isReadOnly { self.status = status }
    }

    /// Fetches everything from the beginning. What's here stays until the server says otherwise.
    mutating func startOver(sendAgain: Bool) {
        for index in journal.indices where journal[index].number ?? 0 <= cursor { journal[index].number = 0 }
        if sendAgain {
            outbox = journal.map { SharedChange(record: $0.record, installation: $0.installation, count: $0.count) } + outbox
            journal = []
        }
        for key in entries.keys { entries[key]?.number = 0; entries[key]?.first = 0; entries[key]?.behind = [] }
        cursor = 0
        counts = [:]
        waiting = []
        isBehind = true
        isCopying = false
    }
}

/// Something this person did, as it was sent or will be.
public struct SharedChange: Codable, Equatable, Sendable {
    var record: SharedRecord
    var installation: SharedID
    var count: Int
    /// The server's latest number when it was accepted: once the cursor is there, the entries tell the outcome.
    var number: Int?
    var acceptedAt: Date?
    var isRefused = false
    /// The owner's phone repeats it for someone who left. Anything newer from someone else goes first.
    var isCopy = false
}

// MARK: Receiving

/// What came of a page, and what to do next.
public struct SharedOutcome: Equatable, Sendable {
    public enum Next: Sendable {
        case nothing
        /// Fetch again, after `position`.
        case fetch
        /// The server was restored from before someone was removed. Send `repeatedKeyChange` before anything else.
        case repeatKeyChange
        /// The owner began to remove someone and never heard whether it worked. Do `keyChange` again, with nobody new.
        case finishKeyChange
        /// The server was restored, and nothing seems to be missing. Tell it so with `confirm`, in a request of its own.
        case confirmKeys
        /// The server was restored, and only the owner's phone can say what's missing.
        case waitForOwner
        /// The server was restored from before I left, or before I stopped sharing. Do that again.
        case leaveAgain, stopAgain
        /// The server's keys don't follow the ones here, and if that lasts, nothing more can be shared from this phone. After a
        /// restore, another of the owner's phones may have made others. Say so. The way out is a new collection, once the
        /// owner has had the server end the access of anyone who had been removed.
        case keysRefused
        /// The server says there's more and doesn't send it. Wait a while.
        case tryLater
    }

    public var refused: [SharedRefusal] = []
    public var next = Next.nothing
}

extension SharedCollection {
    /// Ask the server for what came after this. Send `run` and `forgotten` along, so it can tell what this phone has missed.
    public var position: Int { cursor }
    public var run: String? { serverRun }

    /// Store `access` before the collection. If only the first is stored, the next page completes the second. However
    /// often `fetch` comes back, leave some time in between once `position` stops moving.
    public mutating func apply(_ page: SharedPage, access: inout SharedAccess, now: Date = Date()) -> SharedOutcome {
        guard !isReadOnly, access.collection == id else { return SharedOutcome() }
        if status == .left { return SharedOutcome(next: .leaveAgain) }
        if status == .ended, access.isOwner { return SharedOutcome(next: .stopAgain) }
        guard status == .active else { return SharedOutcome() }
        isMissing = false
        var outcome = SharedOutcome(refused: page.broken)

        if page.keyNumber < access.keyNumber {
            // A late reply, unless the server has started again from a backup. Then someone who was removed may be back in.
            // Twice in a row isn't late: this phone may have got its newer keys from another one, after the restore. If they
            // weren't needed, the server refuses them.
            guard page.run != serverRun || hasSeenOlderKeys else { hasSeenOlderKeys = true; outcome.next = .fetch; return outcome }
            serverKeyNumber = page.keyNumber
            isBehind = true
            outcome.next = access.isOwner ? .repeatKeyChange : .waitForOwner
            return outcome
        }
        hasSeenOlderKeys = false
        if page.run != serverRun {
            if serverRun != nil { startOver(sendAgain: true) }
            serverRun = page.run
        } else if page.isFull, page.after == 0 {
            startOver(sendAgain: false)
        }
        if page.isFull, page.after == 0 { isCopying = true }
        guard page.after <= cursor, page.last >= cursor else {
            isBehind = true
            outcome.next = .fetch
            return outcome
        }

        if cursor == 0 { forgotten = page.forgotten }
        serverKeyNumber = page.keyNumber
        isServerWaiting = page.isWaiting
        let before = cursor
        var keyProblem = takeKeys(page, &access)
        for change in page.changes.sorted(by: { $0.number < $1.number }) where change.number > cursor {
            guard change.number <= page.last else { outcome.refused.append(refusal(change, .notAllowed)); continue }
            if let reason = take(change, &access, now: now) { outcome.refused.append(refusal(change, reason)) }
        }
        // The owner's key, which opens the message with the new ones, may only just have arrived.
        if keyProblem != nil || access.keyNumber < page.keyNumber { keyProblem = takeKeys(page, &access) }
        hasRefusedKeys = keyProblem != nil
        if let keyProblem { outcome.refused.append(SharedRefusal(number: nil, author: access.owner, reason: .keys(keyProblem))) }
        outcome.refused += takeWaiting(&access, now: now)

        cursor = page.last
        isBehind = page.hasMore
        if !page.hasMore, access.keyNumber == page.keyNumber {
            // Everything is here, so nobody is going to vouch for these.
            outcome.refused += waiting.map { refusal($0, .notMember) }
            waiting = []
            if hasSkipped {
                hasSkipped = false
                startOver(sendAgain: false)
                outcome.next = .fetch
                return outcome
            }
        }
        copyMarks(access)
        dropUnknown(access, now: now)
        if isCopying, !page.hasMore {
            isCopying = false
            for (key, entry) in entries where entry.number == 0 {
                if case .save(let id, _) = entry.record { discard(key, id, by: nil, now: now) }
            }
        }
        settleOutbox(access.me.id, now: now)
        trash.removeAll { now.timeIntervalSince($0.at) > 30 * 86_400 }
        journal.removeAll { now.timeIntervalSince($0.acceptedAt ?? now) > 7 * 86_400 && $0.number ?? 0 <= cursor }
        outcome.next = next(page, access, moved: cursor > before)
        return outcome
    }

    private func next(_ page: SharedPage, _ access: SharedAccess, moved: Bool) -> SharedOutcome.Next {
        if page.hasMore { return moved ? .fetch : .tryLater }
        if hasRefusedKeys { return .keysRefused }
        if access.pending != nil { return .finishKeyChange }
        guard isServerWaiting else { return .nothing }
        return access.isOwner && isUpToDate(access) ? .confirmKeys : .waitForOwner
    }

    private func refusal(_ change: SharedNumbered, _ reason: SharedRefusal.Reason) -> SharedRefusal {
        SharedRefusal(number: change.number, author: change.record.author, reason: reason)
    }

    private mutating func takeKeys(_ page: SharedPage, _ access: inout SharedAccess) -> SharedError? {
        guard let sealed = page.keys, let ownerPublicKey = access.ownerPublicKey else { return nil }
        do {
            let change = try SharedKeyChange(sealed, for: access.me, in: id, from: access.owner, ownerPublicKey: ownerPublicKey, known: access.change?.keys)
            guard access.change.map(change.follows) ?? true else { throw SharedError.outdatedKeys }
            access.change = change
            access.forgetWhoLeft()
            // It may be an earlier one, which leaves someone in who has to go.
            if let pending = access.pending, Set(pending.departed.keys).isSubset(of: change.departed.keys) { access.pending = nil }
            return nil
        } catch { return error as? SharedError ?? .unreadable }
    }

    /// Joined since the keys last changed: the owner's list doesn't have them, but they had to have the current key.
    func isNewcomer(_ person: SharedID, _ change: SharedKeyChange) -> Bool {
        change.departed[person] == nil && entries[Self.key(.member, person)]?.keyNumber == change.keys.number
    }

    /// People first, because they vouch for the rest.
    private mutating func takeWaiting(_ access: inout SharedAccess, now: Date) -> [SharedRefusal] {
        let list = waiting.sorted { ($0.record.kind == .member ? 0 : 1, $0.number) < ($1.record.kind == .member ? 0 : 1, $1.number) }
        waiting = []
        return list.compactMap { change in take(change, &access, isWaiting: true, now: now).map { refusal(change, $0) } }
    }

    /// Nil when it was taken, is waiting, or no longer matters.
    private mutating func take(_ change: SharedNumbered, _ access: inout SharedAccess, isWaiting: Bool = false, now: Date) -> SharedRefusal.Reason? {
        let sealed = change.record, author = sealed.author
        if !isWaiting, sealed.count <= counts[author]?[sealed.installation] ?? 0 { return .old }
        func wait() -> SharedRefusal.Reason? {
            guard waiting.count < SharedLimit.waiting else {
                if access.change == nil { hasSkipped = true }
                return .tooMany
            }
            waiting.append(change)
            return nil
        }

        guard let known = access.change else { return wait() }
        let record: SharedRecord
        do { record = try sealed.open(in: id, keys: known.keys) } catch SharedError.missingKey { return wait() } catch {
            return .broken(error as? SharedError ?? .unreadable)
        }
        if !known.allows(sealed.kind, author, installation: sealed.installation, count: sealed.count), !isNewcomer(author, known) {
            if known.departed[author] != nil { return .notMember }
            guard record.kind == .member, sealed.keyNumber == known.keys.number else { return wait() }
        }
        counts[author, default: [:]][sealed.installation] = max(sealed.count, counts[author]?[sealed.installation] ?? 0)

        let key = Self.key(sealed.kind, sealed.subject)
        let before = entries[key]
        switch record {
        case .info:
            guard author == access.owner else { return .notAllowed }
        case .member(_, let publicKey):
            if case .member(_, let old)? = before?.record, old != publicKey { return .changedKey }
            guard access.memberKeys[author] ?? publicKey == publicKey else { return .changedKey }
            if known.departed[author] == nil, access.memberKeys.count < SharedLimit.memberKeys { access.memberKeys[author] = publicKey }
            if author == access.owner {
                guard access.ownerPublicKey ?? publicKey == publicKey else { return .changedKey }
                access.ownerPublicKey = publicKey
            }
        case .save(let id, _):
            if entries[Self.key(.removed, id)] != nil {
                if let index = trash.firstIndex(where: { $0.id == id && $0.entry.author == author }) { trash[index].entry.number = change.number }
                return nil
            }
            if let before, before.author != author {
                guard change.number < before.first else { return .notAllowed }
                entries[key] = nil // it was theirs first, and only waited for its author
            }
        case .done(let id, _, _):
            if entries[Self.key(.removed, id)] != nil { return nil }
        case .removed(let id):
            discard(Self.key(.save, id), id, by: author, now: now)
            entries[Self.key(.done, id)] = nil
        }

        var entry = entries[key] ?? Entry(record: record, author: author, installation: sealed.installation, count: sealed.count,
                                          keyNumber: sealed.keyNumber, number: 0, first: change.number, seen: [:])
        // The counts start again after a backup is restored. These don't, so nothing goes back to an earlier version.
        guard sealed.count >= entry.seen[author]?[sealed.installation] ?? 0 else {
            entries[key]?.behind = [Entry(record: record, author: author, installation: sealed.installation, count: sealed.count,
                                          keyNumber: sealed.keyNumber, number: change.number, first: entry.first, seen: entry.seen)]
            return .old
        }
        entry.seen[author, default: [:]][sealed.installation] = sealed.count
        if change.number >= entry.number {
            entry.behind = []
            entry.record = record
            entry.author = author
            entry.installation = sealed.installation
            entry.count = sealed.count
            entry.keyNumber = sealed.keyNumber
            entry.number = change.number
        }
        entries[key] = entry
        if author != access.me.id {
            let collection = id
            outbox.removeAll { $0.isCopy && Self.key($0.record.kind, $0.record.subject(collection: collection, author: author)) == key }
        }
        return nil
    }

    private mutating func discard(_ key: String, _ id: SharedID, by person: SharedID?, now: Date) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        trash.removeAll { $0.id == id }
        trash.append(Trashed(id: id, entry: entry, removedBy: person, at: now))
    }

    /// The owner's phone repeats what people who left had marked or removed, because from them it no longer counts.
    private mutating func copyMarks(_ access: SharedAccess) {
        guard access.isOwner, let change = access.change else { return }
        let mine = Set(outbox.map { Self.key($0.record.kind, $0.record.subject(collection: id, author: access.me.id)) })
        for (key, entry) in entries.sorted(by: { $0.value.number < $1.value.number }) {
            guard [.done, .removed].contains(entry.record.kind), !mine.contains(key), let counts = change.departed[entry.author],
                  entry.count <= counts[entry.installation] ?? 0 else { continue }
            lastCount += 1
            outbox.append(SharedChange(record: entry.record, installation: installation, count: lastCount, isCopy: true))
        }
    }

    /// Takes out what a phone that joins now would never see: anything someone wrote after they had left, and anything of
    /// theirs that a restored server has lost, since they can't send it again. Saves go to "Recently Removed".
    private mutating func dropUnknown(_ access: SharedAccess, now: Date) {
        guard let change = access.change else { return }
        let newcomers = Set(entries.values.map(\.author).filter { isNewcomer($0, change) })
        for (key, entry) in entries where !newcomers.contains(entry.author) {
            let isLost = !isBehind && entry.number == 0 && change.departed[entry.author] != nil && entry.record.kind != .member
            guard isLost || !change.allows(entry.record.kind, entry.author, installation: entry.installation, count: entry.count) else { continue }
            if let behind = entry.behind.first, newcomers.contains(behind.author) || (isLost && behind.record.kind == .save)
                || change.allows(behind.record.kind, behind.author, installation: behind.installation, count: behind.count) {
                entries[key] = behind
                continue
            }
            switch entry.record {
            case .save(let id, _): discard(key, id, by: nil, now: now)
            case .removed(let id):
                entries[key] = nil
                if let index = trash.firstIndex(where: { $0.id == id }) { entries[Self.key(.save, id)] = trash.remove(at: index).entry }
            default: entries[key] = nil
            }
        }
    }

    /// A change of mine that came back was accepted, even if the reply that said so got lost.
    private mutating func settleOutbox(_ me: SharedID, now: Date) {
        let mine = counts[me] ?? [:]
        let accepted = outbox.filter { !$0.isRefused && $0.count <= mine[$0.installation] ?? 0 }
        if let count = mine[installation], count > lastCount {
            // Another copy of this phone is using the same ID, so counts have been used twice. Start a new one, and send again
            // whatever may not have arrived.
            installation = SharedID()
            lastCount = 0
            for index in outbox.indices where !outbox[index].isRefused {
                lastCount += 1
                outbox[index].installation = installation
                outbox[index].count = lastCount
            }
            return
        }
        outbox.removeAll { change in accepted.contains { $0.installation == change.installation && $0.count == change.count } }
        journal += accepted.map { change in
            var change = change
            change.number = cursor
            change.acceptedAt = now
            return change
        }
    }

    /// The owner's phone, once the server has accepted a key change.
    public mutating func accept(_ removal: SharedRemoval, access: inout SharedAccess, now: Date = Date()) throws {
        guard access.collection == id, access.isOwner, let known = access.change, removal.change.follows(known) else { throw SharedError.outdatedKeys }
        access.change = removal.change
        access.pending = nil
        access.forgetWhoLeft()
        serverKeyNumber = removal.change.keys.number
        isServerWaiting = false
        copyMarks(access)
        dropUnknown(access, now: now)
    }
}
