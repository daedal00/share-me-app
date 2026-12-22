import Foundation
import ShareMeKit

/// Saving by sending: people message a post to ShareMe on Instagram, as they would to a friend, and it's
/// here the next time the app opens. The server only holds a post until this phone has stored it.
@MainActor
@Observable
final class InstagramInbox {
    /// The chat where Instagram's owner gets their code.
    struct Chat: Equatable {
        let username: String
        let url: URL
    }

    private(set) var isConnected: Bool
    private(set) var username: String?
    /// Set while someone is connecting.
    private(set) var chat: Chat?
    private(set) var isBusy = false
    var message: String?

    private let client: ServerClient
    private let isSample = AppConfig.hasArgument("-sampleInstagram")
    private var sampleIsWaiting = false
    private var defaults: UserDefaults { AppConfig.sharedDefaults }

    init(store: ProStore) {
        client = ServerClient(store: store)
        let saved = AppConfig.isUITesting ? nil : AppConfig.sharedDefaults.string(forKey: "instagramAccount")
        username = saved
        isConnected = saved != nil
    }

    var isAvailable: Bool { hasServer && (Features.isOn(.instagram) || isConnected) }
    private var hasServer: Bool { isSample || ServerClient.baseURL != nil }

    /// Finds out which account to ask for a code. The code comes from that chat, not from here: only someone who
    /// can read an Instagram account's messages may connect it.
    func startConnecting() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        if isSample {
            chat = Chat(username: "shareme", url: URL(string: "https://ig.me/m/shareme?ref=connect")!)
            return
        }
        do {
            let (data, response) = try await client.send("GET", "v1/inbox")
            guard response.statusCode == 200, let remote = await Self.decode(data), let url = remote.chat else { return explain(response.statusCode) }
            if remote.connected { finishConnecting(as: remote.username) } else { chat = Chat(username: remote.username, url: url) }
        } catch {
            message = "Couldn’t reach the server. Check your connection and try again."
        }
    }

    /// Connects the Instagram account that was given this code.
    func connect(code text: String) async {
        guard !isBusy, let chat else { return }
        guard let code = RemoteInbox.code(in: text) else {
            message = "The code is 8 letters and numbers, like ABCD 2345."
            return
        }
        isBusy = true
        defer { isBusy = false }
        if isSample {
            sampleIsWaiting = true
            return finishConnecting(as: chat.username)
        }
        do {
            let (_, response) = try await client.send("POST", "v1/inbox/connection", body: try JSONEncoder().encode(["code": code]))
            if response.statusCode == 200 { finishConnecting(as: chat.username) } else { explain(response.statusCode) }
        } catch {
            message = "Couldn’t reach the server. Check your connection and try again."
        }
    }

    /// Off the main thread, because what's in there comes from anyone on Instagram.
    private static func decode(_ data: Data) async -> RemoteInbox? {
        await Task.detached(priority: .userInitiated) { try? RemoteInbox.decode(data) }.value
    }

    /// Stores anything waiting on the server in the inbox on this phone. Returns true if something arrived.
    func collect(into inbox: SharedInbox = AppConfig.inbox) async -> Bool {
        guard isAvailable, isConnected, !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        if isSample {
            guard sampleIsWaiting else { return false }
            sampleIsWaiting = false
            let post = ShareInput(url: nil, text: "Crispy chili eggs\n\nIngredients\n2 eggs\n1 tbsp chili crisp\n1 slice sourdough\n\nMethod\n1. Fry the eggs in the chili crisp.\n2. Serve on toast.")
            var entry = InboxEntry(input: post)
            entry.parsed = ExtractionPipeline.parse(input: post, metadata: nil)
            entry.parsed?.platform = .instagram
            return (try? inbox.save(entry)) != nil
        }
        guard let (data, response) = try? await client.send("GET", "v1/inbox"), response.statusCode == 200,
              let remote = await Self.decode(data) else { return false }
        if remote.connected {
            finishConnecting(as: remote.username)
        } else if isConnected {
            // Its owner sent "disconnect", or this app hadn't asked for posts in a year.
            forget()
        }
        var stored: [String] = []
        for entry in remote.entries where (try? inbox.save(entry)) != nil { stored.append(entry.id.uuidString) }
        guard !stored.isEmpty else { return false }
        // Only now may the server let go of them. If this fails they come again, and are recognized by their id.
        if let body = try? JSONEncoder().encode(["ids": stored]) { _ = try? await client.send("POST", "v1/inbox/collected", body: body) }
        return true
    }

    func disconnect() async {
        if !isSample {
            guard let (_, response) = try? await client.send("DELETE", "v1/inbox/connection"), response.statusCode == 204 else {
                message = "Couldn’t disconnect. Check your connection and try again."
                return
            }
        }
        forget()
    }

    private func finishConnecting(as name: String) {
        isConnected = true
        username = name
        chat = nil
        if !AppConfig.isUITesting { defaults.set(name, forKey: "instagramAccount") }
    }

    private func forget() {
        isConnected = false
        username = nil
        chat = nil
        if !AppConfig.isUITesting { defaults.removeObject(forKey: "instagramAccount") }
    }

    private func explain(_ status: Int) {
        switch status {
        case 404: message = "This server isn’t set up for Instagram."
        case 409: message = "That Instagram account is connected to \(AppInfo.name) on another phone. Send “disconnect” in the chat first, then “connect” for a new code."
        case 422: message = "That code isn’t right, or it has expired. Send “connect” in the chat for a new one."
        case 429: message = "Too many tries. Please wait an hour and try again."
        default: message = "Something went wrong. Please try again in a minute."
        }
    }
}
