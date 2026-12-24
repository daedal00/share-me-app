import SwiftUI
import ShareMeKit

/// One save in a shared collection, with everything its sender's phone had read of it.
struct SharedPostPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(Sharing.self) private var sharing
    let id: UUID
    let postID: SharedID
    @Binding var backTint: Color?
    @State private var screen = Viewport()
    @State private var heroIsPast = false
    @State private var picture: Picture?
    @State private var isRemoving = false
    @State private var report: SharedReport?
    @State private var problem: String?

    var body: some View {
        if let shared = sharing[id], let post = shared.posts.first(where: { $0.ids.contains(postID) }) {
            asking(page(post, shared), post).modifier(Reporting(shared: shared, report: $report))
        } else {
            ContentUnavailableView("Not Here Any More", systemImage: "square.stack").onAppear { backTint = nil }
        }
    }

    private func page(_ post: SharedDisplay.Post, _ shared: SharedDisplay) -> some View {
        let barBottom = screen.topInset, look = picture.map { HeroLook.picture($0.deep) } ?? .paper(post.glance.paper), barLook = heroIsPast ? nil : look
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroView(look: look, picture: picture?.image, size: HeroSize.page(screen.height), topInset: screen.topInset) { title(post, look) }
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY <= barBottom } action: { heroIsPast = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    status(post, shared)
                    if shared.canChange { doneRow(post, shared) }
                    SharedDetails(content: post.content)
                }
                .padding(.horizontal, Metrics.margin)
            }
            .foregroundStyle(Color.ink)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: .top)
        .floatingAtBottom { if hasAction(post) { ActionBar { action(post) } } }
        .background(Color.page)
        .barOverHero(title: post.glance.name, look: barLook)
        .toolbarRole(.editor)
        .toolbar {
            let offered = SharedReport.offered(.post(post), in: shared)
            if shared.canChange || offered != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let offered { ReportButton { report = offered } }
                        if shared.canChange { Button(role: .destructive) { isRemoving = true } label: { Label("Remove for Everyone", systemImage: "trash") } }
                    } label: {
                        BarIcon(symbol: "ellipsis", look: barLook)
                    }
                    .accessibilityLabel("More")
                }
                .withoutGlass()
            }
        }
        .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
        .onChange(of: barLook, initial: true) { _, look in backTint = look.map { BarIcon.ink($0) } ?? .ink }
        .onAppear { backTint = barLook.map { BarIcon.ink($0) } ?? .ink }
        .task(id: post.picture) {
            guard let url = post.picture else {
                picture = nil
                return
            }
            let loaded = await ImageStore.shared.picture(for: post.pictureID, from: url)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { picture = loaded } }
        }
    }

    private func asking(_ content: some View, _ post: SharedDisplay.Post) -> some View {
        content.confirmationDialog("Remove for everyone?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    problem = await sharing.change(id) { try await $0.remove(post, from: id) }
                    if problem == nil { dismiss() }
                }
            }
        } message: {
            Text("Nobody sees it here any more. Copies in your libraries stay.")
        }
        .alert("Didn’t Work", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func title(_ post: SharedDisplay.Post, _ look: HeroLook) -> some View {
        let isBig = !look.isPicture, content = post.content
        let site = content.platform == .web ? content.url?.host?.replacingOccurrences(of: "www.", with: "") : content.platform == .text ? nil : content.platform.displayName
        return VStack(alignment: .leading, spacing: 0) {
            NameText(text: post.glance.name, size: isBig ? 78 : 50, line: isBig ? 68 : 47, tracking: isBig ? -2 : -1, maxLines: 4, minimumScale: isBig ? 0.5 : 0.6,
                     ink: UIColor(hex: look.inkHex), spoken: content.title)
            VStack(alignment: .leading, spacing: 1) {
                if let author = content.author?.nonEmpty { Text(author).fontWeight(.semibold) }
                if let site { Text(site) }
            }
            .font(.subheadline)
            .lineLimit(2)
            .padding(.top, 14)
        }
    }

    private func status(_ post: SharedDisplay.Post, _ shared: SharedDisplay) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SharedWords.addedBy(post.addedBy))
            if post.status != .shared || post.isDone { AddedBy(post: post, word: shared.style.doneWord) }
        }
        .font(.subheadline)
        .foregroundStyle(Color.inkSecondary)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }

    private func doneRow(_ post: SharedDisplay.Post, _ shared: SharedDisplay) -> some View {
        Button { Task { problem = await sharing.change(id) { try await $0.mark(post, done: !post.isDone, in: id) } } } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(post.isDone ? shared.style.doneWord.label : "\(shared.style.doneWord.label)?").font(.headline)
                    Text("Everyone here sees it").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CheckCircle(isOn: post.isDone, size: 32, color: .done)
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 72))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shared.style.doneWord.label)
        .accessibilityValue(post.isDone ? "On" : "Off")
        .accessibilityHint("Everyone here sees it")
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityIdentifier("sharedDone")
    }

    // MARK: What to do with it

    private func hasAction(_ post: SharedDisplay.Post) -> Bool { post.content.url != nil || directions(post) != nil }

    private func directions(_ post: SharedDisplay.Post) -> PlaceDetails? {
        post.content.details.place.flatMap { $0.coordinate != nil || $0.searchQuery != nil ? $0 : nil }
    }

    @ViewBuilder
    private func action(_ post: SharedDisplay.Post) -> some View {
        let place = directions(post)
        if let place {
            Button { place.openInMaps(named: post.content.title, openURL) } label: { ActionLabel("Directions", symbol: "location.fill") }.buttonStyle(.main)
        }
        if let url = post.content.url {
            Button(place == nil ? post.content.platform.openLabel : "Open") { openURL(url) }
                .buttonStyle(ActionButtonStyle(kind: place == nil ? .main : .quiet, fills: place == nil))
                .accessibilityLabel(post.content.platform.openLabel)
        }
    }
}

/// Everything there is to read, as far as it was shared.
private struct SharedDetails: View {
    let content: SharedContent

    private var details: ItemDetails { content.details }

    var body: some View {
        FactsRow(facts: facts)
        if let address = (details.place?.address ?? details.place?.city)?.nonEmpty { Text(address).textSelection(.enabled).padding(.top, 16) }
        if let summary = content.summary?.nonEmpty { Text(summary).textSelection(.enabled).padding(.top, 16) }
        if let recipe = details.recipe {
            lines("Ingredients", recipe.ingredients)
            steps(recipe.steps)
        }
        if let product = details.product { ProductSection(product: product) }
        if let trip = details.trip { TripSection(trip: trip) }
        lines("Good to know", details.facts)
        lines("Places", details.places.compactMap { place in place.name.map { name in place.city?.nonEmpty.map { "\(name), \($0)" } ?? name } })
        lines("What’s in it", details.list)
        steps(details.steps)
    }

    private var facts: [Fact] {
        guard let recipe = details.recipe else { return [] }
        return [recipe.totalTime.map(Facts.time), recipe.servings.map(Facts.servings)].compactMap { $0 }
    }

    @ViewBuilder
    private func lines(_ title: String, _ texts: [String]) -> some View {
        if !texts.isEmpty {
            PageSection(title) {
                VStack(spacing: 0) {
                    ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                        Text(text).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).overlay(alignment: .bottom) { Hairline() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func steps(_ texts: [String]) -> some View {
        if !texts.isEmpty {
            PageSection("Steps") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(texts.enumerated()), id: \.offset) { StepRow(number: $0.offset + 1, text: $0.element, isLarge: false) }
                }
            }
        }
    }
}
