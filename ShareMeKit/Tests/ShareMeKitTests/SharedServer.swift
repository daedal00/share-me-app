import Foundation
@testable import ShareMeKit

/// What the real server is meant to do, in memory: it orders records and enforces who may write, without reading them.
final class SharedServer {
    struct State {
        var run = "1"
        var keyNumber = 1
        var last = 0
        var slots: [String: SharedNumbered] = [:]
        var counts: [SharedID: [SharedID: Int]] = [:]
        var members: Set<SharedID>
        /// In, but left out of the list.
        var unlisted: Set<SharedID> = []
        var keys: [SharedID: Data] = [:]
        /// After a restore nobody writes until the owner's phone has said which keys are the latest.
        var isWaiting = false
        var paused: Set<SharedID> = []
        var needsKeys = false
    }

    enum Answer {
        case accepted([SealedRecord], refused: SealedRecord?, number: Int), conflict, gone, notAllowed
        var isYes: Bool { if case .accepted = self { true } else { false } }
    }

    let collection: SharedID, owner: SharedID
    var state: State
    var pageSize = 5

    init(collection: SharedID, owner: SharedID) {
        self.collection = collection
        self.owner = owner
        state = State(members: [owner])
    }

    convenience init(_ access: SharedAccess) { self.init(collection: access.collection, owner: access.owner) }

    func restore(_ backup: State) {
        let run = state.run + "1"
        state = backup
        state.run = run
        state.isWaiting = true
    }

    struct Reply: Encodable {
        var run: String, keyNumber: Int, keys: Data?, after: Int, last: Int, hasMore: Bool, isFull: Bool, isWaiting: Bool, needsKeys: Bool? = nil, members: [SharedID]
        var changes: [SharedNumbered]
    }

    func page(for member: SharedID, after: Int, isFull: Bool = false, shuffled: Bool = false) throws -> SharedPage? {
        try reply(for: member, after: after, isFull: isFull, shuffled: shuffled).map { try JSONDecoder().decode(SharedPage.self, from: JSONEncoder().encode($0)) }
    }

    func reply(for member: SharedID, after: Int, isFull: Bool = false, shuffled: Bool = false) -> Reply? {
        guard state.members.contains(member) else { return nil }
        let rest = state.slots.values.filter { $0.number > after }.sorted { $0.number < $1.number }
        var changes = Array(rest.prefix(pageSize))
        let hasMore = rest.count > changes.count
        let last = hasMore ? changes.last?.number ?? after : max(state.last, after)
        if shuffled { changes.shuffle() }
        return Reply(run: state.run, keyNumber: state.keyNumber, keys: state.keys[member], after: after, last: last, hasMore: hasMore, isFull: isFull,
                     isWaiting: state.isWaiting, needsKeys: state.needsKeys && member == owner ? true : nil, members: Array(state.members.subtracting(state.unlisted)), changes: changes)
    }

    /// Stops at the first record it won't take, so nothing later hides that it's missing. With a wrong key it takes none.
    func send(_ records: [SealedRecord], from member: SharedID) -> Answer {
        guard state.members.contains(member) else { return .gone }
        guard !state.isWaiting, !state.paused.contains(member) else { return .conflict }
        var state = state, accepted: [SealedRecord] = [], refused: SealedRecord?
        for record in records {
            guard record.keyNumber == state.keyNumber else { return .conflict }
            guard isAllowed(record, from: member) else { refused = record; break }
            if record.count > state.counts[member]?[record.installation] ?? 0 {
                let key = SharedCollection.key(record.kind, record.subject)
                if record.kind == .save, let other = state.slots[key], other.record.author != member { refused = record; break }
                state.counts[member, default: [:]][record.installation] = record.count
                if ![.save, .done].contains(record.kind) || state.slots[SharedCollection.key(.removed, record.subject)] == nil {
                    state.last += 1
                    state.slots[key] = SharedNumbered(number: state.last, record: record)
                    if record.kind == .removed {
                        state.slots[SharedCollection.key(.save, record.subject)] = nil
                        state.slots[SharedCollection.key(.done, record.subject)] = nil
                    }
                }
            }
            accepted.append(record)
        }
        self.state = state
        return .accepted(accepted, refused: refused, number: state.last)
    }

    private func isAllowed(_ record: SealedRecord, from member: SharedID) -> Bool {
        guard record.author == member else { return false }
        switch record.kind {
        case .info: return member == owner && record.subject == collection
        case .member: return record.subject == member
        case .save, .done, .removed: return true
        }
    }

    private func ownerOnly(_ member: SharedID) -> Answer? {
        state.members.contains(member) ? (member == owner ? nil : .notAllowed) : .gone
    }

    private var yes: Answer { .accepted([], refused: nil, number: state.last) }

    /// After a restore the owner's phone says that these are the latest keys.
    func confirm(_ keyNumber: Int, by member: SharedID) -> Answer {
        if let no = ownerOnly(member) { return no }
        guard keyNumber == state.keyNumber else { return .conflict }
        state.isWaiting = false
        state.needsKeys = true
        return yes
    }

    func pause(_ person: SharedID, by member: SharedID) -> Answer {
        if let no = ownerOnly(member) { return no }
        state.paused.insert(person)
        return yes
    }

    func change(_ removal: SharedRemoval) -> Bool {
        change(by: owner, to: removal.change.keys.number, at: removal.position, isRepeat: removal.isRepeat, removing: removal.leaves.union(removal.strangers),
               messages: removal.messages).isYes
    }

    func change(by member: SharedID, to number: Int, at position: Int, isRepeat: Bool, removing: Set<SharedID>, messages: [SharedID: Data]) -> Answer {
        if let no = ownerOnly(member) { return no }
        let stays = Set(messages.keys)
        guard number > state.keyNumber else { return .conflict }
        if !isRepeat {
            guard !state.isWaiting, position == state.last, stays.isSubset(of: state.members), state.members.isSubset(of: stays.union(removing)) else { return .conflict }
        }
        state.keyNumber = number
        state.members.formIntersection(stays)
        state.keys = messages.filter { state.members.contains($0.key) }
        state.isWaiting = false
        state.needsKeys = isRepeat
        return yes
    }
}

/// A phone, with what it has stored apart from what it has in memory.
final class SharedPhone {
    let name: String
    var access: SharedAccess
    var collection: SharedCollection
    var stored: (access: SharedAccess, collection: SharedCollection)
    var refusals: [SharedRefusal] = []
    var pages: [SharedPage] = []

    init(_ name: String, _ access: SharedAccess) {
        self.name = name
        self.access = access
        collection = SharedCollection(access, device: SharedID())
        stored = (access, collection)
    }

    var id: SharedID { access.me.id }

    func store() { stored = (access, collection) }

    /// Starts again from what was stored, through the same JSON as the real files.
    func crash() throws {
        access = try SharedAccess(data: stored.access.data())
        collection = try JSONDecoder().decode(SharedCollection.self, from: JSONEncoder().encode(stored.collection))
    }

    func write(_ record: SharedRecord) throws {
        try collection.write(record, as: access)
        store()
    }

    enum Trouble: CaseIterable { case none, lostRequest, lostReply, repeatedPage, latePage, shuffled, crashBeforeStoring, crashHalfway, lostAnswer, crashAfterSending }

    @discardableResult
    func receive(_ page: SharedPage) -> SharedOutcome {
        let outcome = collection.apply(page, access: &access)
        refusals += outcome.refused
        return outcome
    }

    /// One round with the server. False when it can't get any further.
    @discardableResult
    func sync(_ server: SharedServer, _ trouble: Trouble = .none) throws -> Bool {
        var next = SharedOutcome.Next.fetch, rounds = 0
        while next == .fetch {
            rounds += 1
            precondition(rounds < 200, "\(name) fetches for ever")
            if trouble == .lostRequest { return true }
            guard let page = try server.page(for: id, after: collection.position, shuffled: trouble == .shuffled) else { return false }
            if trouble == .lostReply { return true }
            if trouble == .latePage, let old = pages.randomElement() { receive(old) }
            pages.append(page)
            next = receive(page).next
            if trouble == .repeatedPage { receive(page) }
            if trouble == .crashBeforeStoring { try crash(); return true }
            if trouble == .crashHalfway { stored.access = access; try crash(); return true }
            store()
            if trouble == .latePage || trouble == .repeatedPage { return true }
        }
        if next == .confirmKeys {
            guard server.confirm(access.keyNumber, by: id).isYes else { return false }
            return try sync(server)
        }
        if next == .repeatKeyChange {
            let removal = try collection.repeatedKeyChange(access)
            return server.change(removal) ? try sync(server) : false
        }
        if next == .finishKeyChange {
            for person in server.state.members where access.pending?.departed[person] != nil { _ = server.pause(person, by: id) }
            let removal = try collection.keyChange(removing: [], serverMembers: server.state.members, access: &access)
            store()
            guard server.change(removal) else { return false }
            try collection.accept(removal, access: &access)
            store()
        }
        guard next == .nothing || next == .finishKeyChange else { return false }
        while true {
            rounds += 1
            precondition(rounds < 200, "\(name) sends for ever")
            let batch = try collection.outgoing(access)
            guard !batch.isEmpty else { return true }
            let answer = server.send(batch, from: id)
            if trouble == .lostAnswer { return true }
            if trouble == .crashAfterSending { try crash(); return true }
            guard case .accepted(let records, let refused, let number) = answer else { return false }
            collection.accepted(records, number: number)
            if let refused { collection.refused(refused) }
            store()
        }
    }

    /// What the person sees, in a form that can be compared between phones.
    var view: [String] {
        let people = collection.members(for: access)
        func who(_ id: SharedID?) -> String { people.first { $0.id == id }?.name ?? "-" }
        return [collection.name(for: access)] + people.map { "\($0.name) \($0.hasLeft)" }.sorted()
            + collection.saves(for: access).map { "\($0.id.text) \($0.content.title) by \(who($0.addedBy)) done \($0.isDone) \(who($0.doneBy))" }
    }
}
