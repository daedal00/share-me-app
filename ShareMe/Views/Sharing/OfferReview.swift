import SwiftUI
import ShareMeKit

/// What goes to the others if these saves are shared. Each one opens to show all of it.
struct OfferReview: View {
    let saves: [SharedOffer.Save]
    let offer: SharedOffer
    /// The saves that go with one's own words.
    @Binding var whole: Set<UUID>

    var body: some View {
        let parts = offer.inOrderOfCare
        VStack(alignment: .leading, spacing: 14) {
            ForEach(SharedWords.sent(offer), id: \.self) { Text($0) }
            if let check = SharedWords.doubtfulLinks(offer) { Text(check).font(.headline) }
            VStack(spacing: 0) { ForEach(parts.prefix(3)) { OfferedRow(part: $0, saves: saves, whole: $whole) } }
            if parts.count > 3 {
                NavigationLink { OfferedList(saves: saves, ids: parts.map(\.id), whole: $whole) } label: { OptionLabel(text: "See All \(parts.count) Saves", symbol: "list.bullet") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("seeAllOffered")
            }
            ForEach(SharedWords.notSent(offer), id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.inkSecondary) }
        }
    }
}

private struct OfferedRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let part: SharedOffer.Part
    let saves: [SharedOffer.Save]
    @Binding var whole: Set<UUID>

    private var hasOwnPicture: Bool { saves.first { $0.id == part.id }?.hasOwnPicture == true }

    var body: some View {
        NavigationLink {
            if let save = saves.first(where: { $0.id == part.id }) { OfferedSave(save: save, whole: $whole) }
        } label: {
            HStack(spacing: 14) {
                OfferedPicture(part: part, isOwn: hasOwnPicture)
                VStack(alignment: .leading, spacing: 1) {
                    Text(part.content.title).font(.headline).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                    Text(SharedWords.hint(part, hasOwnPicture: hasOwnPicture)).font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 72))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("offeredSave")
    }
}

private struct OfferedPicture: View {
    let part: SharedOffer.Part
    /// Shown from the library, so they know which one it is. It doesn't go.
    let isOwn: Bool

    var body: some View {
        SharedThumb(post: SharedDisplay.Post(ids: [SharedID(uuid: part.id)], content: part.content, addedBy: [],
                                             picture: isOwn ? URL(string: Item.ownPicture) : part.content.imageURL, source: part.id))
    }
}

private struct OfferedList: View {
    let saves: [SharedOffer.Save]
    /// The order stays the same while they decide.
    let ids: [UUID]
    @Binding var whole: Set<UUID>

    var body: some View {
        let parts = Dictionary(SharedOffer(saves, whole: whole).parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        ScrollView {
            LazyVStack(spacing: 0) { ForEach(ids.compactMap { parts[$0] }) { OfferedRow(part: $0, saves: saves, whole: $whole) } }
                .padding(.horizontal, Metrics.margin)
        }
        .background(Color.page)
        .navigationTitle("What They’ll See")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Everything that goes of one save, word for word.
private struct OfferedSave: View {
    let save: SharedOffer.Save
    @Binding var whole: Set<UUID>

    var body: some View {
        ScrollView {
            if let part = SharedOffer([save], whole: whole).parts.first {
                VStack(alignment: .leading, spacing: 0) {
                    if part.hasMore { choice(part) }
                    if part.hasDoubtfulLink { LinkCheck().padding(.top, part.hasMore ? 16 : 0) }
                    if part.content.imageURL != nil || save.hasOwnPicture {
                        OfferedPicture(part: part, isOwn: save.hasOwnPicture).padding(.top, 16)
                        // Above "everything below", it would look as if it goes too.
                        if save.hasOwnPicture { Text("The picture stays with you.").font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 6) }
                    }
                    ForEach(Array(part.content.shown.enumerated()), id: \.offset) { _, shown in
                        PageSection(shown.title) {
                            VStack(alignment: .leading, spacing: 8) { ForEach(Array(shown.lines.enumerated()), id: \.offset) { Text($0.element) } }
                        }
                    }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.page)
        .navigationTitle("What They’ll See")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ part: SharedOffer.Part) -> some View {
        let isWhole: Binding<Bool> = Binding { whole.contains(save.id) } set: { if $0 { whole.insert(save.id) } else { whole.remove(save.id) } }
        return VStack(alignment: .leading, spacing: 6) {
            Toggle("Share the details too", isOn: isWhole).switchStyle().accessibilityIdentifier("shareDetails")
            Text(about(part))
                .font(.footnote)
                .foregroundStyle(Color.inkSecondary)
        }
    }
}

private struct LinkCheck: View {
    var body: some View {
        Text("Check the link below. It may open something that’s only for you, like an order or an account. If so, don’t share this one.")
            .accessibilityIdentifier("checkLink")
    }
}

private func about(_ part: SharedOffer.Part) -> String {
    if part.isWhole { return "They get everything below. Some of it may be your own words, so read it first." }
    if part.hasDoubtfulLink { return "This page may be only for you, so only a name and the link go. Turn it on to see what else could." }
    let what = part.hasLink ? "Some of the text may be your own, so only the name, link and picture go." : "This comes from your own picture or text, so only the name goes."
    return what + " Turn it on to see what else could."
}

/// Before saves go into a collection that's shared already.
struct AddToSharedSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let saves: [SharedOffer.Save]
    /// How many more it can hold.
    let room: Int
    let onAdd: (SharedOffer) -> Void
    @State private var whole: Set<UUID> = []

    var body: some View {
        let offer = SharedOffer(saves, whole: whole, room: room)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NameText(text: "Add to “\(name)”", size: 46, line: 42, tracking: -1, maxLines: 4, minimumScale: 0.6)
                    PageSection("What they’ll see") { OfferReview(saves: saves, offer: offer, whole: $whole) }
                    PageSection("What stays with you") { Text(Self.staysHere) }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .floatingAtBottom {
                ActionBar {
                    Button(offer.parts.isEmpty ? "Add" : offer.parts.count == 1 ? "Add 1 Save" : "Add \(offer.parts.count) Saves") {
                        onAdd(offer)
                        dismiss()
                    }
                    .buttonStyle(.main)
                    .disabled(offer.parts.isEmpty)
                    .accessibilityIdentifier("addToSharedNow")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    static var staysHere: String {
        "Your notes, your own photos and screenshots, favorites, and when you \(Features.isOn(.planning) ? "saved, planned or did" : "saved or did") something."
    }
}
