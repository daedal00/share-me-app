import ShareMeKit
import UIKit

/// Connects shared collections to this app: its Keychain, its server and its switch. `client` does the work.
/// There are no screens for them yet, and while the switch is off nothing is read or sent.
@MainActor
final class SharedCollections {
    let client: SharedClient
    private var network: NetworkStatus?

    init(store: ProStore) {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Shared", isDirectory: true)
        let connection = SharedConnection { server in try await Self.proof(for: server, store: store) }
        client = SharedClient(directory: directory, secrets: SharedKeychain(), connection: connection, isOn: {
            await MainActor.run { Features.isOn(.sharedCollections) && !AppConfig.isUITesting }
        })
    }

    /// Where new ones are started. Each stays on the server it was started on.
    static var server: URL? { ServerClient.baseURL }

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
            network?.onReturn = { [client] in Task { await client.connectionReturned() } }
        }
        await client.syncAll()
    }

    /// An invite is a key. It stays off the person's other devices, and off this one's clipboard after ten minutes.
    static func copy(_ invite: SharedInvite) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": invite.code]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
    }
}
