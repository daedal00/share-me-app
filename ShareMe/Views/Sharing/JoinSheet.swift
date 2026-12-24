import SwiftUI
import ShareMeKit

/// From an invite to being in. It needs nothing else of the app, not even the welcome pages.
struct JoinSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Sharing.self) private var sharing
    let onJoined: (UUID) -> Void
    @State private var invite: SharedInvite?
    @State private var greeting: SharedGreeting?
    @State private var text = ""
    @State private var name = SharedNameField.known
    @State private var problem: String?
    @State private var isLooking = false
    @FocusState private var focused: Bool

    init(invite: SharedInvite?, onJoined: @escaping (UUID) -> Void) {
        _invite = State(initialValue: invite)
        self.onJoined = onJoined
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let greeting { greet(greeting) } else if invite != nil { opening } else { ask }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .scrollDismissesKeyboard(.interactively)
            .floatingAtBottom { ActionBar { button } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() }.accessibilityIdentifier("notNow") } }
        }
        .interactiveDismissDisabled(sharing.isWorking)
        .task(id: invite) { await look() }
    }

    // MARK: Asking for the invite

    @ViewBuilder
    private var ask: some View {
        NameText(text: "Got an invite?", size: 46, line: 42, tracking: -1)
        Text("Copy the whole message you were sent, and paste it here.").foregroundStyle(Color.inkSecondary).padding(.top, 10)
        TextField("Paste your invite", text: $text, prompt: .hint("Paste your invite"), axis: .vertical)
            .lineLimit(2...5)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .accessibilityIdentifier("inviteField")
            .fieldStyle(isFocused: focused, problem: problem)
            .padding(.top, 20)
            .onChange(of: text) { problem = nil }
        PasteButton(payloadType: String.self) { strings in
            guard let first = strings.first else { return }
            text = first
            use()
        }
        .pasteStyle()
        .labelStyle(.titleAndIcon)
        .padding(.top, 16)
    }

    private func use() {
        guard let found = sharing.findInvite(in: text) else {
            problem = "There’s no invite in that. Copy the whole message, then paste it again."
            return
        }
        focused = false
        problem = nil
        invite = found
    }

    // MARK: Opening it

    @ViewBuilder
    private var opening: some View {
        NameText(text: problem == nil ? "Opening your invite" : "That didn’t open", size: 46, line: 42, tracking: -1)
        if let problem {
            Text(problem).padding(.top, 10).accessibilityIdentifier("joinProblem")
        } else {
            ProgressView().padding(.top, 20)
        }
    }

    private func look() async {
        guard let invite, greeting == nil else { return }
        (problem, isLooking) = (nil, true)
        do {
            let found = try await sharing.service.look(invite)
            if !Task.isCancelled { greeting = found }
        } catch {
            if !Task.isCancelled { problem = SharedWords.problem(error, while: .looking) }
        }
        isLooking = false
    }

    // MARK: Joining

    @ViewBuilder
    private func greet(_ greeting: SharedGreeting) -> some View {
        NameText(text: "You’re invited", size: 46, line: 42, tracking: -1)
        InviteCard(name: greeting.name, owner: greeting.ownerName).padding(.top, 16)
        PageSection("What everyone in it sees") {
            Text("Your name, and what you add or tick off there. Your own library, notes and photos stay with you.")
        }
        SharedNameField(name: $name).padding(.top, Metrics.sectionGap)
        if let problem { ProblemLabel(problem).padding(.top, 16).accessibilityIdentifier("joinProblem") }
    }

    @ViewBuilder
    private var button: some View {
        if greeting != nil {
            Button(action: join) { ActionLabel("Join", isBusy: sharing.isWorking, spinner: .white) }
                .buttonStyle(.main)
                .disabled(name.trimmedName == nil)
                .busy(sharing.isWorking)
                .accessibilityIdentifier("join")
        } else if invite == nil {
            Button("Open Invite", action: use).buttonStyle(.main).disabled(text.trimmedName == nil).accessibilityIdentifier("openInvite")
        } else if problem != nil {
            Button { Task { await look() } } label: { ActionLabel("Try Again", isBusy: isLooking, spinner: .white) }.buttonStyle(.main).busy(isLooking)
            Button("Use Another") { (invite, problem, text) = (nil, nil, "") }.buttonStyle(ActionButtonStyle(kind: .quiet, fills: false)).accessibilityLabel("Use Another Invite")
        }
    }

    private func join() {
        guard let invite, let name = name.trimmedName else { return }
        problem = nil
        Task {
            do {
                guard let id = try await sharing.once({ try await sharing.service.join(invite, myName: name) }) else { return }
                AppConfig.sharedName = name
                dismiss()
                onJoined(id)
            } catch {
                problem = SharedWords.problem(error, while: .joining)
            }
        }
    }
}
