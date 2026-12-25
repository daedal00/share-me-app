import SwiftUI
import UIKit
import ShareMeKit

/// One invite for one person, and what they'll read before they join.
struct InviteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Sharing.self) private var sharing
    let id: UUID
    /// After closing.
    var onDone: () -> Void = {}
    @State private var invite: SentInvite?
    @State private var problem: String?
    @State private var isMaking = false
    /// Too many invites are open, so trying again can't help until they're cancelled.
    @State private var isCrowded = false
    @State private var isSending = false
    @State private var isSent = false
    /// It was copied, not sent.
    @State private var hasCopied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NameText(text: isSent ? hasCopied ? "Invite copied" : "Invite someone else?" : "Invite someone", size: 46, line: 42, tracking: -1, maxLines: 3)
                    if let shared = sharing[id] { contents(shared).padding(.top, 10) }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .floatingAtBottom { if let shared = sharing[id], !(isCrowded && shared.hasInvites) { ActionBar { button(shared) } } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold).accessibilityIdentifier("inviteDone") } }
        }
        .task { await make() }
        .onDisappear(perform: onDone)
        .sheet(isPresented: $isSending) {
            if let invite, let shared = sharing[id] {
                // The Copy button beside it keeps the invite on this phone, and not for long.
                ActivitySheet(text: invite.message(name: shared.name), excluded: [.copyToPasteboard, .addToReadingList]) { sent in
                    isSending = false
                    if sent { wasSent() }
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
        .sensoryFeedback(.success, trigger: hasCopied) { _, new in new }
    }

    @ViewBuilder
    private func contents(_ shared: SharedDisplay) -> some View {
        if isSent {
            Text("\(hasCopied ? "Paste it in a message to one person" : "Your invite is on its way"). The next person needs one of their own.").foregroundStyle(Color.inkSecondary).accessibilityIdentifier("inviteSent")
        } else if let invite {
            Text(SharedWords.lasts(until: invite.expires)).foregroundStyle(Color.inkSecondary).accessibilityIdentifier("inviteLasts")
            PageSection("What they’ll read") { InviteCard(name: shared.name, owner: shared.people.first(where: \.isMe)?.name ?? "") }
            Text("Send it only to the person it’s for. Whoever opens it first gets in, and sees everything here with everyone’s names.")
                .font(.footnote)
                .foregroundStyle(Color.inkSecondary)
                .padding(.top, 16)
        } else if isMaking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Making an invite…").foregroundStyle(Color.inkSecondary)
            }
        } else {
            if let notice = sharing.notice(for: shared), !shared.canInvite || !sharing.isOnline {
                NoticeCard(notice: notice) { EmptyView() }
            } else if let problem {
                Text(problem).accessibilityIdentifier("inviteProblem")
            }
            if shared.hasInvites { CancelInvitesRow(id: id) { Task { await make() } }.padding(.top, 16) }
        }
    }

    @ViewBuilder
    private func button(_ shared: SharedDisplay) -> some View {
        if isSent {
            Button("Make Another Invite") { Task { await make() } }.buttonStyle(.main).accessibilityIdentifier("anotherInvite")
        } else if let invite {
            Button { isSending = true } label: { ActionLabel("Send Invite", symbol: "square.and.arrow.up") }
                .buttonStyle(.main)
                .accessibilityIdentifier("sendInvite")
            Button("Copy") {
                invite.copy(name: shared.name)
                hasCopied = true
                // It's out of our hands now, so it isn't offered again.
                wasSent()
            }
            .buttonStyle(ActionButtonStyle(kind: .quiet, fills: false))
            .accessibilityLabel("Copy Invite")
            .accessibilityHint("Stays on your clipboard for ten minutes")
            .accessibilityIdentifier("copyInvite")
        } else {
            Button { Task { await make() } } label: { ActionLabel("Try Again", isBusy: isMaking, spinner: .white) }.buttonStyle(.main).busy(isMaking)
        }
    }

    private func make() async {
        guard !isMaking else { return }
        isMaking = true
        defer { isMaking = false }
        (invite, problem, isSent, hasCopied, isCrowded) = (nil, nil, false, false, false)
        do { invite = try await sharing.invite(to: id) } catch {
            await sharing.refresh()
            isCrowded = error as? SharedFailure == .tooMany
            problem = SharedWords.problem(error, while: .inviting)
        }
    }

    private func wasSent() {
        sharing.sent(id)
        isSent = true
    }
}

/// How an invite greets someone.
struct InviteCard: View {
    let name: String
    let owner: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(owner) invites you to").font(.subheadline)
            Text(name).font(.name(34)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color(hex: Paper.sea.ink))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(hex: Paper.sea.color), in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inviteCard")
    }
}

struct CancelInvitesRow: View {
    @Environment(Sharing.self) private var sharing
    let id: UUID
    var onCancelled: () -> Void = {}
    @State private var isAsking = false
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isAsking = true } label: { OptionLabel(text: "Cancel Open Invites", symbol: "xmark.circle", leadsOn: false) }
                .buttonStyle(.option)
                .busy(isBusy)
                .accessibilityIdentifier("cancelInvites")
            if let problem { ProblemLabel(problem) }
        }
        .confirmationDialog("Cancel open invites?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Cancel Invites", role: .destructive) {
                isBusy = true
                Task {
                    problem = await sharing.cancelInvites(in: id)
                    isBusy = false
                    if problem == nil { onCancelled() }
                }
            }
            Button("Keep Them", role: .cancel) {}
        } message: {
            Text("Invites that nobody has used yet stop working. Everyone who’s in stays.")
        }
    }
}

/// The system's share sheet. Unlike `ShareLink`, it says whether something was really sent, and that uses up an invite.
struct ActivitySheet: UIViewControllerRepresentable {
    let text: String
    var excluded: [UIActivity.ActivityType] = []
    var onClose: (_ sent: Bool) -> Void = { _ in }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        controller.completionWithItemsHandler = { _, sent, _, _ in onClose(sent) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
