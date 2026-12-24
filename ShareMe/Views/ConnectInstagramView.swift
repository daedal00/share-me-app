import ShareMeKit
import SwiftUI

/// Sets up saving by sending a post to ShareMe on Instagram. The code comes from the chat there and is typed in here.
struct ConnectInstagramView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Environment(InstagramInbox.self) private var instagram
    @Environment(InboxProcessor.self) private var processor
    @State private var code = ""
    @State private var confirmingDisconnect = false
    @FocusState private var isTyping: Bool

    /// Shown at the code while that's being typed, and in an alert otherwise.
    private var codeProblem: String? { instagram.chat != nil && !instagram.isConnected ? instagram.message : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if instagram.isConnected {
                        connected
                    } else if let chat = instagram.chat {
                        connecting(chat)
                    } else {
                        intro
                    }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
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
            .alert("Instagram", isPresented: Binding(get: { instagram.message != nil && codeProblem == nil }, set: { if !$0 { instagram.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(instagram.message ?? "")
            }
        }
    }

    private var intro: some View {
        Group {
            PageTitle("Save from an Instagram chat", "Send a post to our account, and its link is in your library the next time you open \(AppInfo.name).")
            VStack(spacing: 0) {
                TipRow(number: 1, title: "Connect once", detail: "Our account gives you a code to enter here.")
                TipRow(number: 2, title: "Send a post to our chat", detail: "A heart means it’s saved. Reply with a few words to add a note.")
                TipRow(number: 3, title: "Add its text here", detail: "Instagram only passes on a link and sometimes a title. A screenshot of the caption, or pasting it, gives you the rest.")
            }
            VStack(alignment: .leading, spacing: 14) {
                Button { Task { await instagram.startConnecting() } } label: {
                    ActionLabel(instagram.isBusy ? "Connecting…" : "Connect Instagram", isBusy: instagram.isBusy, spinner: .white)
                }
                .buttonStyle(.main)
                .busy(instagram.isBusy)
                .accessibilityIdentifier("connectInstagram")
                small("\(AppInfo.name) only sees what you send to its account. Posts wait on our server until this iPhone picks them up, for up to 30 days, and are then deleted.")
            }
        }
    }

    private func connecting(_ chat: InstagramInbox.Chat) -> some View {
        Group {
            PageTitle("Get your code", "It comes from our chat on Instagram, and you type it in here.")
            VStack(spacing: 0) {
                TipRow(number: 1, title: "Open the chat with @\(chat.username)", detail: "Use the Instagram account you save from.")
                TipRow(number: 2, title: "Send the word “connect”", detail: "The answer is a code of 8 letters and numbers.")
                TipRow(number: 3, title: "Come back and enter it", detail: "It works for 15 minutes.")
            }
            codeField
            VStack(alignment: .leading, spacing: 10) {
                // Whichever comes next is the one that stands out.
                Button("Open Instagram") { open(chat) }
                    .buttonStyle(ActionButtonStyle(kind: code.isEmpty ? .main : .quiet))
                    .accessibilityIdentifier("openInstagram")
                Button(action: connect) {
                    ActionLabel(instagram.isBusy ? "Connecting…" : "Connect", isBusy: instagram.isBusy, spinner: code.isEmpty ? .ink : .white)
                }
                .buttonStyle(ActionButtonStyle(kind: code.isEmpty ? .quiet : .main))
                .disabled(code.isEmpty)
                .busy(instagram.isBusy)
                .accessibilityIdentifier("checkInstagram")
                small("Don’t give the code to anyone: whoever enters it gets the posts you send.").padding(.top, 4)
            }
        }
    }

    private var codeField: some View {
        HStack(spacing: 12) {
            TextField("Code", text: $code, prompt: .hint("ABCD 2345"))
                .font(.system(.title, design: .monospaced, weight: .semibold))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(connect)
                .focused($isTyping)
                .onChange(of: code) { instagram.message = nil }
                .accessibilityLabel("Code from Instagram")
                .accessibilityIdentifier("instagramCode")
            PasteButton(payloadType: String.self) { pasted in
                // Copying a message in Instagram copies all of it.
                if let text = pasted.first { code = RemoteInbox.code(in: text) ?? String(text.prefix(20)) }
            }
            .labelStyle(.iconOnly)
            .pasteStyle()
            .controlSize(.large)
            .frame(height: 44)
            .padding(.vertical, -6) // the field stays as high as it was
        }
        .fieldStyle(isFocused: isTyping, problem: codeProblem)
    }

    private var connected: some View {
        Group {
            PageTitle("You’re connected", "Send a post to \(instagram.username.map { "@\($0)" } ?? "our account") and its link is here when you open \(AppInfo.name). Then add its text with a screenshot or a paste.")
            VStack(spacing: 0) {
                OptionLabel(text: "@\(instagram.username ?? "")", symbol: "checkmark", symbolColor: .done, isBold: true, leadsOn: false)
                    .frame(minHeight: 56)
                    .overlay(alignment: .bottom) { Hairline() }
                Button { confirmingDisconnect = true } label: {
                    Text(instagram.isBusy ? "Disconnecting…" : "Disconnect").foregroundStyle(Color.accentText)
                }
                .buttonStyle(.option)
                .busy(instagram.isBusy)
            }
            .confirmationDialog("Disconnect Instagram?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await instagram.disconnect() } }
            } message: {
                Text("Anything you’ve sent that isn’t in your library yet is deleted.")
            }
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Color.inkSecondary).fixedSize(horizontal: false, vertical: true)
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
