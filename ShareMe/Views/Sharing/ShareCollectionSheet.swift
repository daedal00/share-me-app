import SwiftUI
import ShareMeKit

/// Before anything leaves the phone: what others will see, what they won't, and what they call this person.
struct ShareCollectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Sharing.self) private var sharing
    let collection: ItemCollection
    /// Without one that's just been deleted.
    let saves: [Item]
    @State private var name = SharedNameField.known
    @State private var withDone = false
    @State private var problem: String?
    @State private var shared: UUID?

    var body: some View {
        if let shared {
            InviteSheet(id: shared) { sharing.show(shared) }
        } else {
            NavigationStack { question(SharedCopies.offer(saves, from: collection)) }
        }
    }

    private func question(_ offer: SharedOffer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                NameText(text: "Share “\(collection.name)”", size: 46, line: 42, tracking: -1, maxLines: 4, minimumScale: 0.6)
                Text("You start a shared copy and invite people to it. Your own collection stays as it is.").foregroundStyle(Color.inkSecondary).padding(.top, 10)
                PageSection("What they’ll see") { seen(offer) }
                PageSection("What stays with you") {
                    Text("Your notes, your photos and screenshots, captions, favorites, and when you saved, planned or did something.")
                }
                SharedNameField(name: $name).padding(.top, Metrics.sectionGap)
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
                    .disabled(name.trimmedName == nil || offer.parts.isEmpty)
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
        if offer.parts.isEmpty {
            Text("Nothing here can be shared yet. Photos stay with you, so give them a name first.").foregroundStyle(Color.inkSecondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("The name, link, picture and details of \(offer.parts.count == 1 ? "1 save" : "\(offer.parts.count) saves"), and that you added \(offer.parts.count == 1 ? "it" : "them").")
                VStack(spacing: 0) { ForEach(offer.parts.prefix(3)) { row($0) } }
                if offer.parts.count > 3 { Text("And \(offer.parts.count - 3) more").font(.subheadline).foregroundStyle(Color.inkSecondary) }
                ForEach(leftOut(offer), id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.inkSecondary) }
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

    private func row(_ part: SharedOffer.Part) -> some View {
        HStack(spacing: 14) {
            SharedThumb(post: SharedDisplay.Post(ids: [SharedID(uuid: part.id)], content: part.content, addedBy: [], picture: part.content.imageURL, source: part.id))
            Text(part.content.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func leftOut(_ offer: SharedOffer) -> [String] {
        var lines: [String] = []
        if offer.onlyPhotos > 0 { lines.append(offer.onlyPhotos == 1 ? "1 photo without a name stays with you." : "\(offer.onlyPhotos) photos without names stay with you.") }
        if offer.leftOut > 0 { lines.append("\(offer.leftOut == 1 ? "1 save doesn’t" : "\(offer.leftOut) saves don’t") fit. A shared collection holds \(SharedOffer.most).") }
        return lines
    }

    private func share(_ offer: SharedOffer) {
        guard let name = name.trimmedName else { return }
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
