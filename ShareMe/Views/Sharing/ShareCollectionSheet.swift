import SwiftUI
import ShareMeKit

/// Before anything leaves the phone: what others will see, what they won't, and what they call this person.
struct ShareCollectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Sharing.self) private var sharing
    let collection: ItemCollection
    /// As they were when this opened, so what's sent is what was looked at.
    @State private var saves: [SharedOffer.Save]
    @State private var whole: Set<UUID> = []
    @State private var name = SharedNameField.known
    @State private var withDone = false
    @State private var problem: String?
    @State private var shared: UUID?

    /// - Parameter saves: without one that's just been deleted.
    init(collection: ItemCollection, saves: [Item]) {
        self.collection = collection
        _saves = State(initialValue: SharedCopies.saves(saves, from: collection))
    }

    var body: some View {
        if let shared {
            InviteSheet(id: shared) { sharing.show(shared) }
        } else {
            NavigationStack { question(SharedOffer(saves, whole: whole)) }
        }
    }

    private func question(_ offer: SharedOffer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                NameText(text: "Share “\(collection.name)”", size: 46, line: 42, tracking: -1, maxLines: 4, minimumScale: 0.6)
                Text("You start a shared copy and invite people to it. Your own collection stays as it is.").foregroundStyle(Color.inkSecondary).padding(.top, 10)
                // First, because the button below waits for it.
                SharedNameField(name: $name).padding(.top, Metrics.sectionGap)
                PageSection("What they’ll see") { seen(offer) }
                PageSection("What stays with you") {
                    Text(AddToSharedSheet.staysHere)
                }
                if let problem { ProblemLabel(problem).padding(.top, 16) }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, Metrics.margin)
            .padding(.vertical, 12)
            .frame(maxWidth: Metrics.textWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .scrollDismissesKeyboard(.interactively)
        .floatingAtBottom {
            ActionBar {
                Button { share(offer) } label: { ActionLabel("Share and Invite", isBusy: sharing.isWorking, spinner: .white) }
                    .buttonStyle(.main)
                    .disabled(name.personName == nil || offer.parts.isEmpty)
                    .busy(sharing.isWorking)
                    .accessibilityIdentifier("shareAndInvite")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .interactiveDismissDisabled(sharing.isWorking)
    }

    @ViewBuilder
    private func seen(_ offer: SharedOffer) -> some View {
        Text("Only the people you invite can read it. We can’t.").padding(.bottom, 14)
        if offer.parts.isEmpty {
            Text("Nothing here can be shared yet. Photos stay with you, so give them a name first.").foregroundStyle(Color.inkSecondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                OfferReview(saves: saves, offer: offer, whole: $whole)
                if offer.done > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Share what’s ticked off", isOn: $withDone).switchStyle().accessibilityIdentifier("shareDone")
                        Text(withDone ? "They’ll see “\(collection.style.doneWord.label)” on \(offer.done), but not when." : "They won’t see that you ticked off \(offer.done).")
                            .font(.footnote)
                            .foregroundStyle(Color.inkSecondary)
                    }
                }
            }
        }
    }

    private func share(_ offer: SharedOffer) {
        guard let name = name.personName else { return }
        problem = nil
        Task {
            do {
                let id = try await sharing.once {
                    try await sharing.service.share(offer, withDone: withDone, name: collection.name, style: collection.style, myName: name, from: collection.id)
                }
                AppConfig.sharedName = name
                if let id { shared = id }
            } catch {
                problem = SharedWords.problem(error, while: .sharing)
            }
        }
    }
}

/// In the person's own collection, the way to the one they share.
struct SharedVersionRow: View {
    let shared: SharedDisplay

    var body: some View {
        NavigationLink(value: Route.shared(shared.id)) {
            HStack(spacing: 0) {
                Image(systemName: "person.2").font(.system(size: 19)).frame(minWidth: 36, alignment: .leading).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Shared Version").font(.headline)
                    Text("What you add here stays with you.").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Chevron()
            }
            .foregroundStyle(Color.ink)
        }
        .buttonStyle(RowButtonStyle(minHeight: 64))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sharedVersion")
    }
}
