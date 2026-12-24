import Foundation
import ShareMeKit

/// Connects shared collections to this app: its Keychain, its server and its switch. `client` does the work.
/// While the switch is off, nothing is sent, and what's here already can only be read or left.
@MainActor
final class SharedCollections: SharingService {
    let client: SharedClient
    private var network: NetworkStatus?
    var onChange: () -> Void = {}
    var isOnline: Bool { network?.isOnline ?? true }
    var site: URL? { Self.server }
    /// Links from before there was a domain go on working.
    var linkSites: [URL] { site.map { [Self.linkSite(for: $0), $0] } ?? [] }

    init(store: ProStore) {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Shared", isDirectory: true)
        let connection = SharedConnection { server in try await Self.proof(for: server, store: store) }
        client = SharedClient(directory: directory, secrets: SharedKeychain(), connection: connection, isOn: {
            await MainActor.run { Features.isOn(.sharedCollections) && !AppConfig.isUITesting }
        })
    }

    /// Where new ones are started. Each stays on the server it was started on.
    static var server: URL? { ServerClient.baseURL }

    /// Our own server's invites are on the domain that opens the app, if there is one.
    private static func linkSite(for server: URL) -> URL { server == AppConfig.hostedURL ? AppConfig.inviteSite ?? server : server }

    /// Only the App Store proof, without the one for Pro, and only to the server it's meant for.
    private static func proof(for server: URL, store: ProStore) async throws -> [String: String] {
        if server == AppConfig.ownServerURL { return AppConfig.ownServerToken.map { ["Authorization": "Bearer \($0)"] } ?? [:] }
        guard server == AppConfig.hostedURL else { throw ServerClient.Failure.notConfigured }
        return ["X-App-Transaction": try await store.proofs().app]
    }

    /// When the app opens.
    func opened() async {
        guard Features.isOn(.sharedCollections) else { return }
        if network == nil {
            network = NetworkStatus()
            network?.onReturn = { [weak self, client] in
                Task {
                    await client.connectionReturned()
                    self?.onChange()
                }
            }
            network?.onChange = { [weak self] in self?.onChange() }
        }
        await client.syncAll()
    }
}

// MARK: - For the screens

extension SharedCollections {
    private func server() throws -> URL {
        guard let server = Self.server else { throw ServerClient.Failure.notConfigured }
        return server
    }

    func all() async throws -> [SharedDisplay] {
        let entries = try await client.all()
        return try await entries.map { SharedDisplay($0) } + client.withoutKeys.map { try SharedDisplay(withoutKeys: $0) }
    }

    func sync(_ id: UUID) async { try? await client.sync(id) }

    // MARK: Contents

    func share(_ offer: SharedOffer, withDone: Bool, name: String, style: CollectionStyle, myName: String, from collection: UUID?) async throws -> UUID {
        try await client.share(offer, withDone: withDone, name: name, style: style, myName: myName, on: server(), startedFrom: collection)
    }

    func add(_ offer: SharedOffer, to id: UUID) async throws { try await client.add(offer, withDone: false, to: id) }
    func mark(_ post: SharedDisplay.Post, done: Bool, in id: UUID) async throws { try await client.mark(post, done: done, in: id) }
    func remove(_ post: SharedDisplay.Post, from id: UUID) async throws { try await client.remove(post, from: id) }
    func tryAgain(_ id: UUID) async throws { try await client.tryAgain(id) }
    func showPictures(_ isOn: Bool, in id: UUID) async throws { try await client.showPictures(isOn, in: id) }
    func rename(_ id: UUID, to name: String) async throws { try await client.setInfo(id, name: name) }
    func show(_ id: UUID, as style: CollectionStyle) async throws { try await client.setInfo(id, view: style.view.rawValue, doneWord: style.doneWord.rawValue) }

    // MARK: People

    func invite(to id: UUID) async throws -> SentInvite {
        let made = try await client.invite(to: id)
        // The collection's own server, which may not be the one that new ones are started on.
        guard let server = try await client.all().first(where: { $0.id == id })?.server else { throw SharedFailure.failed }
        let site = Self.linkSite(for: server)
        guard let link = made.invite.link(on: site) else { throw SharedFailure.failed }
        return SentInvite(link: link, expires: made.expires, opensApp: site != server)
    }

    func cancelInvites(in id: UUID) async throws { try await client.cancelInvites(in: id) }
    func look(_ invite: SharedInvite) async throws -> SharedGreeting { try await client.look(invite, on: server()) }
    func join(_ invite: SharedInvite, myName: String) async throws -> UUID { try await client.join(invite, myName: myName, on: server()) }
    func planRemoval(of person: SharedID, from id: UUID) async throws -> SharedRemovalPlan { try await client.planRemoval(of: [person], from: id) }
    func remove(_ plan: SharedRemovalPlan, from id: UUID) async throws { try await client.remove(plan, from: id) }

    // MARK: The end

    func leave(_ id: UUID) async throws { try await client.leave(id) }

    func forget(_ shared: SharedDisplay) async throws {
        if shared.state == .withoutKeys { try await client.forget(withoutKeys: withoutKeys(shared.id)) } else { try await client.forget(shared.id) }
    }

    func startAgain(_ id: UUID, withDone: Bool) async throws -> UUID { try await client.startAgain(id, withDone: withDone) }

    func startOwn(from shared: SharedDisplay, withDone: Bool, myName: String) async throws -> UUID {
        guard shared.state == .withoutKeys else { return try await client.startOwn(from: shared.id, withDone: withDone, on: server()) }
        return try await client.startOwn(fromWithoutKeys: withoutKeys(shared.id), withDone: withDone, myName: myName, on: server())
    }

    private func withoutKeys(_ id: UUID) async throws -> SharedID {
        guard let known = await client.withoutKeys.first(where: { $0.id.uuid == id }) else { throw SharedError.notAllowed }
        return known.id
    }
}
