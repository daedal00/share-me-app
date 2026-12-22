import SwiftUI
import ShareMeKit

/// Sets up saving by sending a post to ShareMe on Instagram.
struct ConnectInstagramView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Environment(InstagramInbox.self) private var instagram
    @Environment(InboxProcessor.self) private var processor
    @State private var code = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if instagram.isConnected {
                        connected
                    } else if let chat = instagram.chat {
                        connecting(chat)
                    } else {
                        intro
                    }
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: instagram.isConnected)
                .animation(.snappy, value: instagram.chat)
            }
            .background(Color.page)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .sensoryFeedback(.success, trigger: instagram.isConnected) { _, new in new }
            .scrollDismissesKeyboard(.interactively)
            .alert("Instagram", isPresented: Binding(get: { instagram.message != nil }, set: { if !$0 { instagram.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(instagram.message ?? "")
            }
        }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.display(.largeTitle))
            Text(detail).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var intro: some View {
        Group {
            title("Send it like you’d send a friend", "Save from Instagram without leaving Instagram.")
            VStack(alignment: .leading, spacing: 18) {
                TipRow(symbol: "paperplane", title: "Send a reel or post to ShareMe", detail: "Tap the paper plane and pick our account, just like any chat.")
                TipRow(symbol: "heart", title: "A heart means it’s saved", detail: "Keep scrolling. Reply with a few words to add a note.")
                TipRow(symbol: "square.grid.2x2", title: "Find it here, sorted", detail: "It’s in your library the next time you open ShareMe.")
            }
            VStack(alignment: .leading, spacing: 12) {
                primaryButton("Connect Instagram", isBusy: instagram.isBusy) { Task { await instagram.startConnecting() } }
                    .accessibilityIdentifier("connectInstagram")
                Text("ShareMe only sees what you send to its account. Posts wait on our server until this iPhone picks them up, for up to 30 days, and are then deleted.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func connecting(_ chat: InstagramInbox.Chat) -> some View {
        Group {
            title("Get your code", "Send “connect” to @\(chat.username) on Instagram. It answers with a code to enter here.")
            primaryButton("Open Instagram", isBusy: false) { open(chat) }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Code", text: $code, prompt: Text("ABCD 2345"))
                        .font(.system(.title2, design: .monospaced, weight: .semibold))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(connect)
                        .accessibilityLabel("Code from Instagram")
                        .accessibilityIdentifier("instagramCode")
                    PasteButton(payloadType: String.self) { pasted in
                        // Copying a message in Instagram copies all of it.
                        if let text = pasted.first { code = RemoteInbox.code(in: text) ?? String(text.prefix(20)) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                }
                .padding(16)
                .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                Button(action: connect) {
                    Text("Connect").font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(instagram.isBusy || code.isEmpty)
                .accessibilityIdentifier("checkInstagram")
                Text("The code works for 15 minutes. Don’t give it to anyone: whoever enters it gets the posts you send.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var connected: some View {
        Group {
            title("You’re connected", "Send any reel or post to @\(instagram.username ?? "shareme") and it’ll be here when you open ShareMe.")
            Label("Instagram connected", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Button(role: .destructive) { Task { await instagram.disconnect() } } label: {
                Text("Disconnect").frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private func primaryButton(_ text: String, isBusy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if isBusy { ProgressView() } else { Text(text) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isBusy)
    }

    private func open(_ chat: InstagramInbox.Chat) {
        guard !AppConfig.isUITesting else { return }
        openURL(chat.url)
    }

    private func connect() {
        Task {
            await instagram.connect(code: code)
            guard instagram.isConnected else { return }
            code = ""
            // Posts sent before connecting are waiting already.
            if await instagram.collect() { processor.drain(into: context) }
        }
    }
}
