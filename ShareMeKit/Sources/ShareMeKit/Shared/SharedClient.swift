import Foundation

/// A shared collection, for a screen.
public struct SharedEntry: Identifiable, Sendable {
    public enum Problem: Equatable, Sendable {
        /// The server has nothing for this phone and doesn't say why. What's here can be read, not changed.
        case notFound
        /// The server was restored, and the owner's phone has to say who is in it.
        case waitingForOwner
        /// Sharing has stopped working on this phone, and waiting didn't help. Say so. The owner can `startAgain`.
        case keysRefused
        /// Nobody can be removed the usual way any more. The owner can `startAgain`.
        case needsNewCollection
        /// Only for the owner. Someone has left, but whoever is in `strangers` holds up the new keys, and nobody can be invited until
        /// then. That passes once they say who they are. If they don't, the owner can remove them: `planRemoval(of: strangers, from:)`.
        case strangersHoldUpKeys
        /// Only for the owner. Someone has left, and changing the keys keeps being put off. Nobody can be invited until it works, and
        /// it's tried again by itself.
        case newKeysLate
        /// It isn't shared, because the person has started too many this month. Waiting until the next is all there is.
        case tooManyStarted
    }

    public let id: UUID
    public let collection: SharedCollection
    public let access: SharedAccess
    /// False until the server has heard of it.
    public let isStarted: Bool
    public let problem: Problem?
    /// People the server lets in who haven't said who they are, to be shown to the owner.
    public let strangers: Set<SharedID>
    /// Those who have had a day to do so.
    public let lateStrangers: Set<SharedID>
    public let server: URL
    /// Some of the invites sent from here may still work. The phone isn't told when one is used.
    public let hasInvites: Bool
}

/// Keeps shared collections in step with the server. This is the only way to its shared routes, and nothing is sent or read
/// while the feature is off.
public actor SharedClient {
    struct Entry {
        var pass: SharedPass
        /// Nil when the person no longer sees it, but the server may have to be told again that they left.
        var collection: SharedCollection?
        /// Who the server lets in, from its last page.
        var members: Set<SharedID> = []
        /// From the same page.
        var serverNeedsKeys = false
        var next = SharedOutcome.Next.nothing
        var needsNewCollection = false
        /// How many syncs in a row couldn't change the keys.
        var timesPutOff = 0
        /// The key that was to be changed when the server last asked. Trying that one again isn't another change.
        var askedToChange: Int?
    }

    /// Whose turn it is to wait. Looking, joining and starting have limits of their own.
    enum Place: Hashable { case entry(UUID), look, join, start }

    struct Pace {
        var asked: [Date] = []
        /// The server said how long.
        var closedUntil = Date.distantPast
        var failures = 0
        var retryAt = Date.distantPast
        var isOffline = false
    }

    /// Requests a minute for one collection. The server allows 60 to all of a person's phones together.
    static let perMinute = 20
    /// For something the person has just asked for.
    static let perMinuteByHand = 35
    static let interval = 20.0
    /// Key changes a day for no reason that this phone can see. There are only so many in a collection's life, and a server that
    /// goes on asking mustn't use them up.
    static let askedKeyChangesPerDay = 3
    static let day = 86_400.0

    let store: SharedStore
    let secrets: any SharedSecrets
    let transport: any SharedTransport
    let isOn: @Sendable () async -> Bool
    let now: @Sendable () -> Date

    var entries: [UUID: Entry] = [:]
    var joins: [UUID: SharedJoin] = [:]
    var paces: [Place: Pace] = [:]
    private var isLoaded = false
    private var latest: [UUID: Task<Void, Never>] = [:]
    private var syncs: [UUID: Task<Void, Error>] = [:]
    /// Their keys aren't on this phone, because it was restored from another one. Kept, but there's nothing to fetch them with.
    public private(set) var withoutKeys: [SharedCollection] = []

    public init(directory: URL, secrets: any SharedSecrets, connection: SharedConnection, isOn: @escaping @Sendable () async -> Bool) {
        self.init(store: SharedStore(directory: directory), secrets: secrets, transport: connection, isOn: isOn, now: { Date() })
    }

    init(store: SharedStore, secrets: any SharedSecrets, transport: any SharedTransport, isOn: @escaping @Sendable () async -> Bool, now: @escaping @Sendable () -> Date) {
        self.store = store
        self.secrets = secrets
        self.transport = transport
        self.isOn = isOn
        self.now = now
    }

    // MARK: What's here

    func ready() async throws {
        guard await isOn() else { throw SharedFailure.off }
        try load()
    }

    /// Reads everything once. Throws while the phone is locked, and then nothing has been decided about what's there.
    /// Without `ready`, only for what stays possible while sharing is switched off: reading, leaving and tidying up.
    private func load() throws {
        guard !isLoaded else { return }
        let items = try secrets.all().values.compactMap { try? JSONDecoder().decode(SharedKeychainItem.self, from: $0) }
        let contents = try store.load()
        guard contents.locked.isEmpty else { throw SharedError.notReady }
        let newer = Set(contents.newer.map { $0.deletingPathExtension().lastPathComponent })
        var files = Dictionary(contents.collections.map { ($0.file, $0) }, uniquingKeysWith: { first, _ in first })
        for item in items {
            switch item {
            case .join(let join): joins[join.file] = join
            case .pass(var pass):
                guard !newer.contains(pass.file.uuidString) else { continue }
                var collection = files.removeValue(forKey: pass.file).flatMap { $0.id == pass.access.collection ? $0 : nil }
                if collection == nil, pass.goodbye == nil {
                    if pass.isStarted {
                        // The file is lost or damaged. The server still has what was in it.
                        collection = SharedCollection(pass.access, device: try store.device(), file: pass.file)
                    } else {
                        // Starting it was never finished. The server may have heard of it all the same.
                        pass.goodbye = SharedGoodbye(since: now())
                        try keep(pass)
                    }
                }
                if pass.goodbye != nil, collection?.status == .active { collection?.stop(pass.access.isOwner ? .ended : .left) }
                entries[pass.file] = Entry(pass: pass, collection: collection)
            }
        }
        withoutKeys = Array(files.values)
        isLoaded = true
    }

    /// Those the person sees. Also while sharing is switched off, but then nothing is looked for on a phone that never shared.
    public func all() async throws -> [SharedEntry] {
        if !isLoaded, !store.exists, await !isOn() { return [] }
        try load()
        return entries.compactMap { id, entry in
            guard let collection = entry.collection else { return nil }
            let access = entry.pass.access
            return SharedEntry(id: id, collection: collection, access: access, isStarted: entry.pass.isStarted, problem: entry.problem, strangers: entry.strangers,
                               lateStrangers: entry.lateStrangers(now()),
                               server: entry.pass.server, hasInvites: entry.pass.invites.values.contains { $0 > now() })
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    // MARK: Changing and storing

    private func keep(_ pass: SharedPass) throws { try secrets.set(JSONEncoder().encode(SharedKeychainItem.pass(pass)), for: pass.file.uuidString) }

    /// Stores the secrets first and then the collection. If the Keychain refuses, nothing has changed and nothing may be sent.
    @discardableResult
    func change<T>(_ id: UUID, _ work: (inout SharedCollection, inout SharedPass) throws -> T) throws -> T {
        guard let entry = entries[id], let before = entry.collection, !before.isReadOnly else { throw SharedError.needsUpdate }
        var collection = before, pass = entry.pass
        let result = try work(&collection, &pass)
        if pass != entry.pass {
            try keep(pass)
            entries[id]?.pass = pass
        }
        if collection != before {
            try store.save(collection)
            entries[id]?.collection = collection
        }
        return result
    }

    func changePass(_ id: UUID, _ work: (inout SharedPass) -> Void) throws {
        guard var pass = entries[id]?.pass else { return }
        work(&pass)
        try keep(pass)
        entries[id]?.pass = pass
    }

    func pass(_ id: UUID) throws -> SharedPass {
        guard let pass = entries[id]?.pass else { throw SharedError.notAllowed }
        return pass
    }

    /// Changes something here. It's sent with the next `sync`.
    public func write(_ record: SharedRecord, to id: UUID, source: UUID? = nil) async throws {
        try await ready()
        try change(id) { collection, pass in
            try collection.write(record, as: pass.access, source: source)
            if case .member(let name, _) = record { pass.myName = name }
        }
    }

    /// The owner's choices for everyone. Whatever isn't given stays as it is.
    public func setInfo(_ id: UUID, name: String? = nil, view: String? = nil, doneWord: String? = nil) async throws {
        try await ready()
        try change(id) { collection, pass in
            try collection.write(collection.info(for: pass.access, name: name, view: view, doneWord: doneWord), as: pass.access)
        }
    }

    /// Sends again what the server refused, after the person asks.
    public func tryAgain(_ id: UUID) async throws {
        try await ready()
        try change(id) { collection, _ in collection.tryAgain() }
    }

    public func showPictures(_ isOn: Bool, in id: UUID) async throws {
        try await ready()
        try change(id) { collection, _ in collection.showsPictures = isOn }
    }

    /// Takes it off this phone, once it's over. A goodbye goes on being repeated without it.
    public func forget(_ id: UUID) async throws {
        try load()
        guard let entry = entries[id], let collection = entry.collection, collection.status != .active else { throw SharedError.notAllowed }
        try store.remove(collection)
        entries[id]?.collection = nil
        if entry.pass.goodbye?.isOver ?? true { try drop(id) }
    }

    /// The same for one in `withoutKeys`. Nobody else hears of it.
    public func forget(withoutKeys id: SharedID) async throws {
        try load()
        guard let collection = withoutKeys.first(where: { $0.id == id }) else { throw SharedError.notAllowed }
        try store.remove(collection)
        withoutKeys.removeAll { $0.file == collection.file }
    }

    /// One the server hasn't heard of.
    func discard(_ id: UUID) throws {
        if let collection = entries[id]?.collection { try store.remove(collection) }
        try drop(id)
    }

    private func drop(_ id: UUID) throws {
        try secrets.set(nil, for: id.uuidString)
        entries[id] = nil
        joins[id] = nil
        paces[.entry(id)] = nil
    }

    // MARK: Asking

    /// Every request goes through here.
    func ask(_ request: SharedRequest, _ server: URL, _ place: Place, byHand: Bool = true) async throws -> Data {
        guard await isOn() else { throw SharedFailure.off }
        let time = now()
        var pace = paces[place] ?? Pace()
        pace.asked.removeAll { time.timeIntervalSince($0) >= 60 }
        guard time >= pace.closedUntil else { throw SharedFailure.later }
        if pace.asked.count >= (byHand ? Self.perMinuteByHand : Self.perMinute) {
            pace.retryAt = pace.asked[0].addingTimeInterval(60)
            paces[place] = pace
            throw SharedFailure.later
        }
        pace.asked.append(time)
        paces[place] = pace

        let reply = try await transport.send(request, to: server)
        if let wait = reply.wait(now()), [429, 503].contains(reply.status) { paces[place, default: Pace()].closedUntil = now().addingTimeInterval(wait) }
        guard reply.status == 200 || reply.status == 204 else { throw SharedFailure(reply) }
        return reply.body
    }

    /// As a member. What the answer says about the membership itself is kept.
    @discardableResult
    func ask(_ id: UUID, byHand: Bool = false, _ request: (SharedPass) throws -> SharedRequest) async throws -> Data {
        let pass = try pass(id)
        do { return try await ask(request(pass), pass.server, .entry(id), byHand: byHand) } catch let failure as SharedFailure {
            // While saying goodbye these are the answers hoped for.
            guard entries[id]?.pass.goodbye == nil else { throw failure }
            switch failure {
            case .removed: try change(id) { collection, _ in collection.stop(.removed) }
            case .left: try change(id) { collection, _ in collection.stop(.left) }
            case .ended: try change(id) { collection, _ in collection.stop(.ended) }
            case .notFound: try change(id) { collection, _ in collection.isMissing = true }
            default: break
            }
            throw failure
        }
    }

    func reply<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw SharedFailure.failed }
        return value
    }

    /// One thing at a time for each collection. It runs to its end, also when whoever asked has gone.
    func alone<T: Sendable>(_ id: UUID, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let before = latest[id]
        let task = Task {
            await before?.value
            return try await work()
        }
        latest[id] = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: Syncing

    /// Everything: when the app opens and when the connection returns.
    public func syncAll() async {
        guard (try? await ready()) != nil else { return }
        for id in joins.keys.sorted(by: { $0.uuidString < $1.uuidString }) where isDue(id) { _ = try? await alone(id) { try await self.finishJoin(id) } }
        for id in entries.keys.sorted(by: { $0.uuidString < $1.uuidString }) { try? await sync(id) }
    }

    /// The phone was offline, so waiting any longer has no use. Waits that the server asked for stay.
    public func connectionReturned() async {
        for (place, pace) in paces where pace.isOffline {
            paces[place]?.failures = 0
            paces[place]?.retryAt = .distantPast
            paces[place]?.isOffline = false
        }
        await syncAll()
    }

    /// For as long as it's on screen.
    public func watch(_ id: UUID) async {
        while !Task.isCancelled {
            try? await sync(id)
            try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
        }
    }

    /// Fetches, then sends. Does nothing when it's too early. Asking twice at once is the same as asking once.
    public func sync(_ id: UUID) async throws {
        try await ready()
        if let running = syncs[id] { return try await running.value }
        guard entries[id] != nil, isDue(id) else { return }
        let task = Task { try await alone(id) { try await self.pacing(id) { try await self.syncNow(id) } } }
        syncs[id] = task
        defer { syncs[id] = nil }
        try await task.value
    }

    private func isDue(_ id: UUID) -> Bool {
        guard let pace = paces[.entry(id)] else { return true }
        return now() >= max(pace.retryAt, pace.closedUntil)
    }

    /// Waits longer after each failure.
    private func pacing(_ id: UUID, _ work: () async throws -> Void) async throws {
        let place = Place.entry(id)
        do {
            try await work()
            paces[place]?.failures = 0
        } catch {
            // Too soon isn't a failure.
            if error as? SharedFailure == .later { throw error }
            var pace = paces[place] ?? Pace()
            pace.failures += 1
            pace.isOffline = [.offline, .unreachable].contains(error as? SharedFailure)
            // Not all phones at the same moment, after the server has been away.
            let wait = min(Self.interval * pow(2, Double(min(pace.failures, 10))), 3600) * Double.random(in: 1...1.25)
            pace.retryAt = max(now().addingTimeInterval(wait), pace.closedUntil)
            paces[place] = pace
            throw error
        }
    }

    private func syncNow(_ id: UUID) async throws {
        guard let entry = entries[id] else { return }
        if entry.pass.goodbye != nil { return try await sayGoodbye(id) }
        guard let collection = entry.collection, collection.status == .active, !collection.isReadOnly else { return }
        if !entry.pass.isStarted { try await tellServer(id) }

        var hasPaused = false, retries = 0, keyTries = 0
        while true {
            switch try await catchUp(id) {
            case .finishKeyChange:
                if !hasPaused {
                    hasPaused = true
                    let access = try pass(id).access
                    for person in entries[id]?.members ?? [] where access.pending?.departed[person] != nil { try await pause(id, person) }
                    continue // whatever they wrote before that still counts
                }
                // The owner hasn't seen the new person, who has only just joined. New keys can wait; the removal can't.
                if hasNewcomer(id) { try await endAccess(id) } else if try await !changeKeysOrRetry(id, &keyTries) { continue }
            case .nothing where try shouldChangeKeys(id): if try await !changeKeysOrRetry(id, &keyTries) { continue }
            case .nothing: break
            case .leaveAgain, .stopAgain:
                try startGoodbye(id)
                return try await sayGoodbye(id)
            case .keysRefused: throw SharedFailure.waiting // it may pass, so again after a while
            default: return
            }
            do { return try await sendAll(id) } catch SharedFailure.oldKey where retries < 2 {
                retries += 1 // someone left meanwhile: the new key comes with the next page
            }
        }
    }

    /// False when somebody wrote something in between, and it's worth fetching that and trying again at once.
    private func changeKeysOrRetry(_ id: UUID, _ tries: inout Int) async throws -> Bool {
        do {
            try await changeKeys(id, removing: [])
            entries[id]?.timesPutOff = 0
            return true
        } catch SharedFailure.changed {
            tries += 1
            if tries < 4 { return false }
            entries[id]?.timesPutOff += 1
            throw SharedFailure.changed
        }
    }

    /// The same ID and token each time, because the server may have started it when the answer got lost.
    private func tellServer(_ id: UUID) async throws {
        let time = now(), before = try pass(id)
        guard time >= before.startAfter ?? .distantPast else { throw SharedFailure.later }
        // Ten minutes, then four times as long each time, up to a day. Stored first, so opening the app often doesn't use them up.
        try changePass(id) { pass in
            pass.startsAsked += 1
            pass.startAfter = time.addingTimeInterval(min(600 * pow(4, Double(min(before.startsAsked, 5))), 86_400))
            pass.hadTooMany = false
        }
        do { _ = try await ask(SharedRequest.start(before), before.server, .start) } catch let failure as SharedFailure {
            switch failure {
            case .offline, .off, .later: try changePass(id) { ($0.startsAsked, $0.startAfter) = (before.startsAsked, before.startAfter) }
            case .notFound: try change(id) { collection, _ in collection.isMissing = true }
            case .tooManyStarted: try changePass(id) { ($0.hadTooMany, $0.startAfter) = (true, Self.nextMonth(time)) }
            default: break
            }
            throw failure
        }
        try change(id) { collection, pass in
            collection.isMissing = false
            pass.isStarted = true
        }
    }

    /// As the server counts them.
    private static func nextMonth(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar.dateInterval(of: .month, for: date)?.end ?? date.addingTimeInterval(31 * 86_400)
    }

    /// Fetches to the end, and settles what can be settled without the person.
    func catchUp(_ id: UUID, byHand: Bool = false) async throws -> SharedOutcome.Next {
        var stuck = 0, repeats = 0
        while true {
            let position = entries[id]?.collection?.position
            let page = try reply(SharedPage.self, await ask(id, byHand: byHand) { [collection = entries[id]?.collection] pass in
                guard let collection else { throw SharedError.notAllowed }
                return .fetch(pass, collection)
            })
            let time = now()
            let next = try change(id) { collection, pass in
                let next = collection.apply(page, access: &pass.access, now: time).next
                collection.timesRefused = next == .keysRefused ? collection.timesRefused + 1 : 0
                return next
            }
            entries[id]?.members = page.members
            entries[id]?.serverNeedsKeys = page.needsKeys
            entries[id]?.next = next
            try noteStrangers(id)
            if next != .repeatKeyChange { repeats = min(repeats, 1) }
            switch next {
            case .fetch:
                stuck = entries[id]?.collection?.position == position ? stuck + 1 : 0
                if stuck > 2 { throw SharedFailure.busy }
            case .tryLater: throw SharedFailure.busy
            case .confirmKeys:
                guard try pass(id).access.pending == nil else { return .finishKeyChange }
                try await ask(id, byHand: byHand) { try .confirm($0) }
            case .repeatKeyChange:
                // Only after fetching once more: a late reply looks the same.
                repeats += 1
                guard repeats > 1 else { continue }
                guard repeats < 4, let entry = entries[id], let removal = try entry.collection?.repeatedKeyChange(entry.pass.access) else { throw SharedFailure.busy }
                // An old key only means that a late reply asked for this. The next page has the latest.
                do { try await ask(id, byHand: byHand) { try .keys($0, removal) } } catch SharedFailure.oldKey {}
            default: return next
            }
        }
    }

    /// So the owner is told to wait first, also after closing the app.
    private func noteStrangers(_ id: UUID) throws {
        guard let entry = entries[id] else { return }
        let known = entry.pass.strangersSince ?? [:], time = now()
        let since = Dictionary(uniqueKeysWithValues: entry.strangers.map { ($0, known[$0] ?? time) })
        if since != known { try changePass(id) { $0.strangersSince = since } }
    }

    private func sendAll(_ id: UUID) async throws {
        try introduce(id)
        while let entry = entries[id], let batch = try entry.collection?.outgoing(entry.pass.access), !batch.isEmpty {
            struct Answer: Decodable { let accepted: Int; let refused: String?; let number: Int }
            let answer = try reply(Answer.self, await ask(id) { try .send($0, batch) })
            guard (0...batch.count).contains(answer.accepted), answer.refused == nil || answer.accepted < batch.count else { throw SharedFailure.failed }
            let time = now()
            try change(id) { collection, _ in
                collection.accepted(Array(batch.prefix(answer.accepted)), number: answer.number, now: time)
                if answer.refused != nil { collection.refused(batch[answer.accepted]) }
            }
            // No room there for the rest.
            if answer.refused == nil, answer.accepted < batch.count { throw SharedFailure.busy }
        }
    }

    /// Everyone's phone writes who they are, once it knows that the server doesn't have that yet.
    private func introduce(_ id: UUID) throws {
        guard let entry = entries[id], let collection = entry.collection, !collection.hasIntroduced(entry.pass.access.me.id) else { return }
        try change(id) { collection, pass in try collection.write(.member(name: pass.myName, publicKey: pass.access.me.publicKey), as: pass.access) }
    }

    // MARK: Starting, leaving and stopping

    /// Starts a collection here, with a new identity and token. `sync` tells the server.
    public func start(name: String, view: String? = nil, doneWord: String? = nil, myName: String, on server: URL, startedFrom: UUID? = nil) async throws -> UUID {
        try await ready()
        let access = try SharedAccess(startedBy: SharedIdentity())
        var collection = SharedCollection(access, device: try store.device(), startedFrom: startedFrom)
        try collection.write(.info(name: name, view: view, doneWord: doneWord), as: access)
        try collection.write(.member(name: myName, publicKey: access.me.publicKey), as: access)
        let pass = SharedPass(file: collection.file, server: server, token: SharedToken(), access: access, myName: myName, isStarted: false)
        try keep(pass)
        do { try store.save(collection) } catch {
            try? secrets.set(nil, for: pass.file.uuidString)
            throw error
        }
        entries[pass.file] = Entry(pass: pass, collection: collection)
        return pass.file
    }

    /// The same with saves in it, or not at all.
    /// - Parameter withDone: whether everyone also sees what's done. Only if the person chose that.
    public func share(_ offer: SharedOffer, withDone: Bool, name: String, style: CollectionStyle, myName: String, on server: URL, startedFrom: UUID?) async throws -> UUID {
        let id = try await start(name: name, view: style.view.rawValue, doneWord: style.doneWord.rawValue, myName: myName, on: server, startedFrom: startedFrom)
        do { try await add(offer, withDone: withDone, to: id) } catch {
            try? discard(id)
            throw error
        }
        return id
    }

    /// All of them, or none. When something was done stays private.
    public func add(_ offer: SharedOffer, withDone: Bool, to id: UUID) async throws {
        try await ready()
        try change(id) { collection, pass in
            for part in offer.parts {
                let save = SharedID()
                try collection.write(.save(save, part.content), as: pass.access, source: part.id)
                if withDone, part.isDone { try collection.write(.done(save, true, at: nil), as: pass.access) }
            }
        }
    }

    /// Everyone sees it, and who it was.
    public func mark(_ post: SharedDisplay.Post, done: Bool, in id: UUID) async throws {
        try await ready()
        try change(id) { collection, pass in for save in post.ids { try collection.write(.done(save, done, at: nil), as: pass.access) } }
    }

    /// For everyone, and for good.
    public func remove(_ post: SharedDisplay.Post, from id: UUID) async throws {
        try await ready()
        try change(id) { collection, pass in for save in post.ids { try collection.write(.removed(save), as: pass.access) } }
    }

    /// Leaves, or stops sharing for everyone if it's the person's own. That's so on this phone at once; the server hears of it
    /// now or as soon as it can, which is after sharing is switched on again if it's off.
    public func leave(_ id: UUID) async throws {
        try load()
        try await alone(id) {
            try await self.startGoodbye(id)
            try? await self.pacing(id) { try await self.sayGoodbye(id) }
        }
    }

    private func startGoodbye(_ id: UUID) throws {
        guard let entry = entries[id], [.active, .left, .ended].contains(entry.collection?.status) else { throw SharedError.notAllowed }
        if entry.pass.goodbye == nil { try changePass(id) { [time = now()] in $0.goodbye = SharedGoodbye(since: time) } }
        if entry.collection?.isReadOnly == false { try change(id) { collection, pass in collection.stop(pass.access.isOwner ? .ended : .left) } }
    }

    func sayGoodbye(_ id: UUID) async throws {
        guard let goodbye = entries[id]?.pass.goodbye else { return }
        if goodbye.isDue(now()) {
            var isDone = goodbye.isDone, since = goodbye.since
            do {
                try await ask(id) { .goodbye($0) }
                (isDone, since) = (true, now()) // it was still, or again, there
            } catch let failure as SharedFailure where [.removed, .left, .ended].contains(failure) {
                if !isDone { (isDone, since) = (true, now()) }
            } catch SharedFailure.notFound {}
            try changePass(id) { [time = now()] in $0.goodbye = SharedGoodbye(since: since, isDone: isDone, checkedAt: time) }
        }
        if let entry = entries[id], entry.collection == nil, entry.pass.goodbye?.isOver == true { try drop(id) }
    }

    // MARK: Joining

    /// What the invite is for. Shows nothing to anyone and joins nothing.
    public func look(_ invite: SharedInvite, on server: URL) async throws -> SharedGreeting {
        try await ready()
        guard !entries.values.contains(where: { $0.pass.invites[invite.id] != nil }) else { throw SharedFailure.ownInvite }
        struct Answer: Decodable { let greeting: Data }
        return try invite.openGreeting(reply(Answer.self, await ask(.look(invite), server, .look)).greeting)
    }

    /// Only after the person has seen the greeting and tapped Join.
    public func join(_ invite: SharedInvite, myName: String, on server: URL) async throws -> UUID {
        try await ready()
        guard !entries.values.contains(where: { $0.pass.invites[invite.id] != nil }) else { throw SharedFailure.ownInvite }
        let known = joins.values.first { $0.invite == invite && $0.server == server }
        let join = known ?? SharedJoin(file: UUID(), server: server, token: SharedToken(), me: SharedIdentity(), invite: invite, myName: myName, at: now())
        if known == nil {
            try secrets.set(JSONEncoder().encode(SharedKeychainItem.join(join)), for: join.file.uuidString)
            joins[join.file] = join
        }
        return try await alone(join.file) { try await self.finishJoin(join.file) }
    }

    private func finishJoin(_ id: UUID) async throws -> UUID {
        guard let join = joins[id] else {
            guard entries[id]?.collection != nil else { throw SharedFailure.alreadyIn }
            return id // someone tapped twice
        }
        struct Answer: Decodable { let welcome: Data }
        do {
            try await pacing(id) {
                let welcome: SharedWelcome
                do {
                    welcome = try join.invite.openWelcome(self.reply(Answer.self, await self.ask(.accept(join), join.server, .join)).welcome)
                } catch let failure as SharedFailure where [.used, .full, .taken].contains(failure) {
                    try self.drop(id) // a clear no
                    throw failure
                }
                try await self.enter(join, welcome, isIn: self.isStillIn(welcome.collection))
            }
        } catch {
            // Invites last a week, so by now nobody is waiting for this one.
            if joins[id] != nil, now().timeIntervalSince(join.at) > 14 * 86_400 { try drop(id) }
            throw error
        }
        guard entries[id]?.pass.goodbye == nil else {
            try? await sayGoodbye(id)
            throw SharedFailure.alreadyIn
        }
        return id
    }

    /// Whether another membership still works. Only the server knows: the person may have been removed and invited again.
    private func isStillIn(_ collection: SharedID) async -> Bool {
        let others = entries.filter { $0.value.pass.access.collection == collection && $0.value.collection?.status == .active && $0.value.pass.goodbye == nil }
        for id in others.keys {
            let next = try? await alone(id) { try await self.catchUp(id, byHand: true) }
            if let next, next != .keysRefused { return true }
        }
        return false
    }

    private func enter(_ join: SharedJoin, _ welcome: SharedWelcome, isIn: Bool) throws {
        var pass = SharedPass(file: join.file, server: join.server, token: join.token, access: SharedAccess(joining: welcome, as: join.me), myName: join.myName)
        // A second membership would only show everything twice. The first one's keys are never replaced by what an invite says.
        if isIn { pass.goodbye = SharedGoodbye(since: now()) }
        let collection = isIn ? nil : SharedCollection(pass.access, device: try store.device(), file: join.file)
        try keep(pass)
        joins[join.file] = nil
        entries[join.file] = Entry(pass: pass, collection: collection)
        if let collection { try store.save(collection) }
    }
}

extension SharedClient.Entry {
    /// In, but they haven't said who they are, and the owner hasn't decided to remove them. Empty for everyone else.
    var strangers: Set<SharedID> {
        guard let collection, pass.access.isOwner else { return [] }
        return members.subtracting(collection.present(pass.access)).subtracting((pass.access.pending?.departed ?? [:]).keys)
    }

    func lateStrangers(_ now: Date) -> Set<SharedID> {
        strangers.filter { pass.strangersSince?[$0].map { now.timeIntervalSince($0) >= SharedClient.day } ?? false }
    }

    /// Someone has gone who has the latest keys.
    var needsKeys: Bool {
        guard pass.access.isOwner, !members.isEmpty else { return false }
        return serverNeedsKeys || misses
    }

    /// This phone sees for itself that new keys are needed.
    var misses: Bool {
        guard let collection else { return false }
        // This person is always in their own collection, whoever the server lists.
        return pass.access.pending != nil || !collection.present(pass.access).subtracting([pass.access.me.id]).isSubset(of: members)
    }

    var problem: SharedEntry.Problem? {
        guard let collection, collection.status == .active else { return nil }
        if pass.hadTooMany { return .tooManyStarted }
        if collection.isMissing { return .notFound }
        if collection.timesRefused >= 4 { return .keysRefused }
        if needsNewCollection { return .needsNewCollection }
        if needsKeys, !strangers.isEmpty { return .strangersHoldUpKeys }
        if needsKeys, timesPutOff >= 3 { return .newKeysLate }
        return next == .waitForOwner ? .waitingForOwner : nil
    }
}

extension SharedCollection {
    func hasIntroduced(_ me: SharedID) -> Bool {
        entries[Self.key(.member, me)] != nil || (outbox + journal).contains { $0.record.kind == .member }
    }
}
