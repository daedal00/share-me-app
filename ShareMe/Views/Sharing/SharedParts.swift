import SwiftUI
import ShareMeKit

extension SharedDisplay.Post {
    @MainActor private static var known: [SharedID: (content: SharedContent, glance: Glance)] = [:]

    /// Worked out once, like the one of a save in the library.
    @MainActor
    var glance: Glance {
        if let known = Self.known[id], known.content == content { return known.glance }
        let glance = Glance(content.parsed)
        Self.known[id] = (content, glance)
        return glance
    }

    /// What its picture is kept under. A save from this phone has its picture already.
    var pictureID: UUID { source ?? id.uuid }

    var coordinate: PlacedStop? {
        guard let place = content.details.place, let coordinate = place.coordinate else { return nil }
        return PlacedStop(id: id.uuid, name: place.name?.nonEmpty ?? content.title, number: 0, coordinate: coordinate, isDone: isDone)
    }
}

extension SharedDisplay {
    /// In the order they were added, numbered.
    var stops: [PlacedStop] {
        posts.compactMap(\.coordinate).enumerated().map { index, stop in
            PlacedStop(id: stop.id, name: stop.name, number: index + 1, coordinate: stop.coordinate, isDone: stop.isDone)
        }
    }
}

/// What's quiet about a save: who added it, or that others don't see it yet.
struct AddedBy: View {
    let post: SharedDisplay.Post
    let word: DoneWord

    /// For one line and for VoiceOver.
    static func text(_ post: SharedDisplay.Post, _ word: DoneWord) -> String {
        switch post.status {
        case .refused: return "Not shared"
        case .waiting: return "Not sent yet"
        case .shared: return post.isDone ? SharedWords.done(word, by: post.doneBy) : SharedWords.addedBy(post.addedBy)
        }
    }

    var body: some View {
        Text(Self.text(post, word)).foregroundStyle(post.status == .refused ? Color.accentText : .inkSecondary)
    }
}

// MARK: - Covers

/// The post's picture once it's here, and something else until then or instead.
private struct SharedPicture<Fallback: View>: View {
    let post: SharedDisplay.Post
    @ViewBuilder let fallback: Fallback
    @State private var picture: Picture?

    var body: some View {
        Color(hex: post.glance.paper.color)
            .overlay {
                if let picture = picture ?? (post.picture == nil ? nil : ImageStore.cached(post.pictureID)) {
                    Image(uiImage: picture.image).resizable().scaledToFill()
                } else {
                    fallback
                }
            }
            .clipped()
            .task(id: post.picture) {
                guard let url = post.picture else {
                    picture = nil
                    return
                }
                picture = await ImageStore.shared.picture(for: post.pictureID, from: url)
            }
    }
}

/// Fills whatever space it's given.
struct SharedCover: View {
    let post: SharedDisplay.Post

    var body: some View {
        SharedPicture(post: post) {
            // That one says when it was saved, which isn't shared.
            if post.glance.cover == .link { SharedSymbol(post: post) } else {
                WordCover(glance: post.glance, scale: 0.8, id: post.id.uuid, category: post.content.category, platform: post.content.platform)
            }
        }
    }
}

/// Too small for words.
struct SharedThumb: View {
    let post: SharedDisplay.Post
    var size: CGFloat = 56

    var body: some View {
        SharedPicture(post: post) { SharedSymbol(post: post) }
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct SharedSymbol: View {
    let post: SharedDisplay.Post

    var body: some View {
        Image(systemName: post.content.category.symbolName).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color(hex: post.glance.paper.ink))
    }
}

// MARK: - Showing what's in it

/// What can be done with one save, from wherever it's shown.
struct SharedPostActions {
    let canChange: Bool
    let mark: (SharedDisplay.Post) -> Void
    let remove: (SharedDisplay.Post) -> Void
    let report: (SharedReport) -> Void
}

private struct SharedPostMenu: View {
    let post: SharedDisplay.Post
    let shared: SharedDisplay
    let actions: SharedPostActions

    var body: some View {
        NavigationLink(value: Route.sharedPost(shared.id, post.id)) { Label("Open", systemImage: "arrow.up.forward.square") }
        let report = SharedReport.offered(.post(post), in: shared)
        if actions.canChange {
            Button { actions.mark(post) } label: { Label(shared.style.doneWord.action, systemImage: post.isDone ? "checkmark.circle.fill" : "circle") }
            Divider()
            if let report { ReportButton { actions.report(report) } }
            Button(role: .destructive) { actions.remove(post) } label: { Label("Remove for Everyone", systemImage: "trash") }
        } else if let report {
            ReportButton { actions.report(report) }
        }
    }
}

/// Pictures side by side: big ones to look at, or small ones to tick off.
struct SharedGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    let shared: SharedDisplay
    let actions: SharedPostActions

    private var isSet: Bool { shared.style.view == .haveWant }

    var body: some View {
        let columns = isSet && !typeSize.isAccessibilitySize ? (width == .regular ? 6 : 3) : typeSize.isAccessibilitySize && !isSet ? 1 : width == .regular ? 4 : 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.columnGap, alignment: .top), count: columns), alignment: .leading, spacing: 18) {
            ForEach(shared.posts) { card($0) }
        }
        .padding(.top, 16)
    }

    private func card(_ post: SharedDisplay.Post) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            NavigationLink(value: Route.sharedPost(shared.id, post.id)) {
                VStack(alignment: .leading, spacing: 6) {
                    Color.panel
                        .aspectRatio(isSet ? 0.72 : 0.9, contentMode: .fit)
                        .overlay { SharedCover(post: post).saturation(isSet && !post.isDone ? 0 : 1).opacity(isSet && !post.isDone ? 0.75 : 1) }
                        .clipShape(.rect(cornerRadius: isSet ? 10 : Metrics.coverRadius, style: .continuous))
                    Text(post.content.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                .multilineTextAlignment(.leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressScaleStyle())
            .contextMenu { SharedPostMenu(post: post, shared: shared, actions: actions) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(post.content.title)
            .accessibilityValue(AddedBy.text(post, shared.style.doneWord))
            .accessibilityAddTraits(.isButton)
            HStack(alignment: .top, spacing: 0) {
                AddedBy(post: post, word: shared.style.doneWord)
                    .font(.footnote)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                if isSet, actions.canChange { MarkButton(post: post, word: shared.style.doneWord, size: 24, height: 44) { actions.mark(post) } }
            }
        }
    }
}

/// One under the other, with numbers when they're on the map.
struct SharedRows: View {
    let shared: SharedDisplay
    let actions: SharedPostActions

    var body: some View {
        let numbers = Dictionary(shared.stops.map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
        VStack(spacing: 0) {
            ForEach(shared.posts) { post in
                HStack(spacing: 4) {
                    NavigationLink(value: Route.sharedPost(shared.id, post.id)) {
                        HStack(spacing: 14) {
                            SharedThumb(post: post)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title(post, shared.style.view == .map ? numbers[post.id.uuid] : nil))
                                    .font(.headline).foregroundStyle(post.isDone ? Color.inkSecondary : .ink).lineLimit(3)
                                AddedBy(post: post, word: shared.style.doneWord).font(.subheadline).lineLimit(2)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(FadeStyle())
                    .contextMenu { SharedPostMenu(post: post, shared: shared, actions: actions) }
                    if actions.canChange { MarkButton(post: post, word: shared.style.doneWord, size: 26, height: 56) { actions.mark(post) } }
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
        .padding(.top, 8)
    }

    private func title(_ post: SharedDisplay.Post, _ number: Int?) -> String { number.map { "\($0). \(post.content.title)" } ?? post.content.title }
}

private struct MarkButton: View {
    let post: SharedDisplay.Post
    let word: DoneWord
    let size: CGFloat
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CheckCircle(isOn: post.isDone, size: size, color: .done).frame(width: 44, height: height, alignment: .trailing).contentShape(.rect)
        }
        .buttonStyle(FadeStyle())
        .accessibilityLabel("\(word.action): \(post.content.title)")
        .accessibilityHint("Everyone here sees it")
        .accessibilityAddTraits(post.isDone ? .isSelected : [])
    }
}

// MARK: - What's going on

/// How the collection is doing, when that isn't simply "fine", and the way out if there is one.
struct NoticeCard<Actions: View>: View {
    let notice: SharedNotice
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title).font(.headline).foregroundStyle(Color.ink)
                Text(notice.text).font(.subheadline).foregroundStyle(Color.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sharedNotice")
            actions.buttonStyle(WordButtonStyle(fills: false))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        .padding(.top, 16)
    }
}

/// Asks what the others may call this person. Once: after that it only says so.
struct SharedNameField: View {
    @Binding var name: String
    @State private var isAsking = AppConfig.sharedName == nil
    @FocusState private var focused: Bool

    static let longest = 30
    static var known: String { AppConfig.sharedName ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isAsking {
                Text("Your name").font(.display(.title3)).foregroundStyle(Color.ink)
                TextField("What they call you", text: $name, prompt: .hint("What they call you"))
                    .focused($focused)
                    .textContentType(.givenName)
                    .submitLabel(.done)
                    .onChange(of: name) { _, new in if new.count > Self.longest { name = String(new.prefix(Self.longest)) } }
                    .accessibilityIdentifier("sharedNameField")
                    .fieldStyle(isFocused: focused)
                Text(SharedWords.canBeName(name) ? "Everyone in the collection sees it. You’re asked only once." : "Everyone sees “you” where they did something themselves. Pick another name.")
                    .font(.footnote)
                    .foregroundStyle(Color.inkSecondary)
            } else {
                Text("They see you as \(name).").foregroundStyle(Color.ink)
                Button("Use Another Name") {
                    isAsking = true
                    focused = true
                }
                .buttonStyle(WordButtonStyle(fills: false))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension String {
    /// Without spaces around it, or nil if nothing is left.
    var trimmedName: String? { trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
    /// The same, or nil if it can't be what someone is called.
    var personName: String? { trimmedName.flatMap { SharedWords.canBeName($0) ? $0 : nil } }
}

// MARK: - Home

/// What this person shares with others, and the way in for someone with an invite.
struct SharedShelf: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @Environment(Sharing.self) private var sharing

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !sharing.collections.isEmpty {
                SectionTitle("Shared")
                let columns = LibraryRows.columns(for: typeSize, width)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.columnGap, alignment: .top), count: columns), alignment: .leading, spacing: 20) {
                    ForEach(sharing.collections) { SharedCard(shared: $0, notice: sharing.notice(for: $0)) }
                }
            }
            if sharing.canStart { JoinButton() }
        }
        .padding(.horizontal, Metrics.margin)
    }
}

struct JoinButton: View {
    @Environment(Sharing.self) private var sharing

    var body: some View {
        Button { sharing.joining = Sharing.Joining() } label: { OptionLabel(text: "Join With an Invite", symbol: "person.badge.plus") }
            .buttonStyle(.option)
            .accessibilityIdentifier("joinWithInvite")
    }
}

/// In Settings, where people also look for it.
struct InviteSetting: View {
    @Environment(Sharing.self) private var sharing

    var body: some View {
        if sharing.canStart {
            Section {
                Button("Join With an Invite") { sharing.askForInvite() }.foregroundStyle(Color.ink).accessibilityIdentifier("joinFromSettings")
            } footer: {
                Text("For when someone shares a collection with you.")
            }
        }
    }
}

private struct SharedCard: View {
    let shared: SharedDisplay
    let notice: SharedNotice?

    var body: some View {
        NavigationLink(value: Route.shared(shared.id)) {
            VStack(alignment: .leading, spacing: 1) {
                Color.panel
                    .frame(height: 171)
                    .overlay { cover }
                    .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
                    .padding(.bottom, 8)
                Text(shared.name).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
                Text(facts).font(.subheadline).foregroundStyle(Color.inkSecondary).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shared collection: \(shared.name)")
        .accessibilityValue([shared.summary, SharedWords.with(shared), notice?.title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }

    private var facts: String { notice?.title ?? SharedWords.with(shared) ?? "Only you so far" }

    @ViewBuilder
    private var cover: some View {
        if let post = shared.posts.first(where: { $0.picture != nil }) ?? shared.posts.first {
            SharedCover(post: post)
        } else {
            let paper = shared.style.view.paper
            Color(hex: paper.color).overlay {
                Image(systemName: shared.style.view.symbolName).font(.system(size: 30, weight: .semibold)).foregroundStyle(Color(hex: paper.ink))
            }
        }
    }
}
