import SwiftUI
import ShareMeKit

/// The sheet shown when someone shares to ShareMe: what was saved, a category they can change, and a note.
/// Only when nothing says what it is does it ask for a name.
struct ShareSheetView: View {
    @Bindable var model: ShareModel
    @FocusState private var noteFocused: Bool
    @FocusState private var nameFocused: Bool
    @State private var screen = Viewport()
    @State private var heroIsPast = false
    @State private var picture: SharedPicture?
    /// An address that didn't lead to a picture.
    @State private var failed: URL?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var look: HeroLook {
        guard let item = model.preview, let glance = model.glance else { return .picture(.graphite) }
        guard let url = item.imageURL, url != failed else { return .paper(glance.paper) }
        return .picture(picture?.url == url ? picture?.deep ?? .graphite : .graphite)
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.phase == .failed {
                    problem("Nothing to Save", "\(AppInfo.name) couldn’t find a link, text or a picture it can open in what was shared.")
                } else if case .unsaved(let reason) = model.phase {
                    problem("Couldn’t Save", why(reason), canTryAgain: reason != .noInbox)
                } else {
                    sheet
                }
            }
            .background(Color.page)
            .onGeometryChange(for: Viewport.self) { Viewport($0) } action: { screen = $0 }
            .alert("Couldn’t Save Your Changes", isPresented: $model.changesFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The post itself is saved, but what you added isn’t. Your iPhone may be full.")
            }
        }
        .sensoryFeedback(.success, trigger: model.phase) { _, new in new == .saved }
        .onDisappear { model.store() }
        .task(id: model.preview?.imageURL) {
            guard let url = model.preview?.imageURL else { return }
            let loaded = await SharedPicture.load(url)
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.25)) {
                picture = loaded
                if loaded == nil { failed = url }
            }
        }
    }

    private func why(_ reason: ShareModel.Unsaved) -> String {
        switch reason {
        case .noInbox: return "\(AppInfo.name) can’t receive shares right now. Open \(AppInfo.name) and add it there instead."
        case .full: return "Your iPhone is full. Free up some space, then try again."
        case .other: return "\(AppInfo.name) couldn’t write it to your iPhone. Unlock your iPhone if it’s locked, then try again."
        }
    }

    private func problem(_ title: String, _ message: String, canTryAgain: Bool = false) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            // The system's own colour for this is too pale to read easily.
            Text(message).foregroundStyle(Color.inkSecondary)
        } actions: {
            if canTryAgain {
                Button("Try Again") { Task { await model.tryAgain() } }.buttonStyle(ActionButtonStyle(kind: .main, fills: false))
            }
        }
            .navigationTitle(AppInfo.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { model.cancel() } } }
    }

    private var sheet: some View {
        let look = look, barBottom = screen.topInset, barLook = heroIsPast ? nil : look
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroView(look: look, picture: look.isPicture ? picture?.image : nil, size: model.asksName ? .shareAsking : .share, topInset: screen.topInset, wordsBelow: model.pictureHasWords) { words(look) }
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .named("sheet")).maxY <= barBottom } action: { heroIsPast = $0 }
                if let item = model.preview {
                    details(item)
                        .padding(.bottom, 24)
                        .frame(maxWidth: Metrics.textWidth)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .coordinateSpace(.named("sheet"))
        .scrollDismissesKeyboard(.interactively)
        .floatingAtBottom {
            ActionBar {
                Button("Done") { model.done() }
                    .buttonStyle(.main)
                    .disabled(model.phase == .reading)
            }
        }
        // Once the picture has scrolled away, the page's own color keeps "Don't Save" apart from what's under it.
        .barOverHero(title: "", look: barLook)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // Once it's stored, this removes it, and says so.
                Button { model.cancel() } label: { BarWord(word: model.phase == .saved ? "Don’t Save" : "Cancel", look: barLook) }
            }
        }
    }

    @ViewBuilder
    private func words(_ look: HeroLook) -> some View {
        if let item = model.preview, let glance = model.glance {
            VStack(alignment: .leading, spacing: 6) {
                Label(savedLine, systemImage: "checkmark")
                    .font(.callout.weight(.semibold))
                    .symbolEffect(.bounce, value: model.phase)
                if model.missedPictures > 0 {
                    Text(model.missedPictures == 1 ? "Look in \(AppInfo.name) to see which one is missing, then share it again."
                         : "Look in \(AppInfo.name) to see which ones are missing, then share them again.")
                        .font(.callout.weight(.medium))
                }
                NameText(text: several ?? glance.name, size: 50, line: 46, ink: UIColor(hex: look.inkHex), spoken: several ?? item.title)
                // What was read in the first says nothing about the others.
                if several == nil, let line = secondLine(item, glance) { Text(line).font(.callout.weight(.medium)).padding(.top, 4) }
            }
        } else {
            Text("Saving…").font(.callout.weight(.semibold))
        }
    }

    /// What to call them all, when there's more than one.
    private var several: String? { model.savedPictures > 1 ? "\(model.savedPictures) pictures" : nil }

    private var savedLine: String {
        let saved = model.savedPictures, missed = model.missedPictures
        return missed > 0 ? "\(saved) of \(saved + missed) saved" : "Saved"
    }

    private func secondLine(_ item: ParsedItem, _ glance: Glance) -> String? {
        // The question for a name says it all already.
        if glance.isLinkOnly { return model.isLooking || model.asksName ? nil : "\(item.category.missingPart) any time." }
        let facts = Facts.found(in: item)
        if !facts.isEmpty { return facts.map { item.category == .product ? $0.value : $0.spoken }.joined(separator: " · ") }
        switch item.category {
        case .place: return item.details.place?.address ?? item.details.place?.city
        case .product: return item.details.product?.store
        case .recipe, .trip, .idea: return nil
        }
    }

    private func details(_ item: ParsedItem) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            // First, because a save with no name is hard to find again.
            if model.asksName { nameQuestion }
            if !model.isLooking, !model.asksName, ReadQuality.needsCaption(item) {
                Text("There isn’t much text with this link. To add it, open the post in \(AppInfo.name) and use a screenshot or paste the text.")
                    .font(.subheadline)
                    .foregroundStyle(Color.inkSecondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(several == nil ? "Save as" : "Save all as").font(.headline).accessibilityAddTraits(.isHeader)
                CategoryPicker(selection: model.category) { model.select($0) }
            }
            if !model.collections.isEmpty { collectionChoices }
            VStack(alignment: .leading, spacing: 10) {
                Text(several == nil ? "Note" : "Note for all").font(.headline).accessibilityAddTraits(.isHeader)
                TextField("Note", text: $model.note, prompt: Text(typeSize.isAccessibilitySize ? "Why this?" : "Why did you save it?").foregroundStyle(Color.inkSecondary), axis: .vertical)
                    .lineLimit(1...4)
                    .focused($noteFocused)
                    .fieldStyle(isFocused: noteFocused)
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 20)
        .animation(.snappy, value: model.asksName)
    }

    /// Optional too. A second tap takes the choice back.
    private var collectionChoices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(several == nil ? "Add to a collection" : "Add all to a collection").font(.headline).accessibilityAddTraits(.isHeader)
            // One row, so the note stays in view. Large words need a line each.
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    ForEach(model.collections) { collection in
                        ChoiceRow(title: collection.name, isSelected: model.collectionID == collection.id) { model.choose(collection.id) }
                    }
                }
            } else {
                ScrollViewReader { row in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(model.collections) { collectionButton($0) } }
                            .padding(.horizontal, Metrics.margin)
                            // Room for their shadows.
                            .padding(.vertical, 6)
                    }
                    // Bring one that was cut off fully into view.
                    .onChange(of: model.collectionID) { _, id in
                        if let id { withAnimation(.snappy) { row.scrollTo(id, anchor: .center) } }
                    }
                }
                .padding(.horizontal, -Metrics.margin)
                .padding(.vertical, -6)
            }
        }
        .sensoryFeedback(.selection, trigger: model.collectionID)
    }

    private func collectionButton(_ collection: CollectionChoice) -> some View {
        let isChosen = model.collectionID == collection.id
        return Button { model.choose(collection.id) } label: {
            // A long name is cut short, so the next one still shows.
            NoWiderThan(width: 220) { ActionLabel(collection.name, symbol: isChosen ? "checkmark" : nil) }
        }
        .buttonStyle(ActionButtonStyle(kind: isChosen ? .chosen : .quiet, fills: false, height: 44))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// Optional, like the note.
    private var nameQuestion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What is it?").font(.headline).accessibilityAddTraits(.isHeader)
            TextField("What is it?", text: $model.name, prompt: Text("Give it a name").foregroundStyle(Color.inkSecondary))
                .focused($nameFocused)
                .submitLabel(.done)
                .accessibilityIdentifier("whatIsIt")
                .fieldStyle(isFocused: nameFocused)
            if model.glance?.isLinkOnly == true {
                Group {
                    Text("Only the link came with it. You can add the rest later in \(AppInfo.name).")
                    Text("Or share a screenshot of it. \(AppInfo.name) can search what’s in the picture.")
                }
                .font(.footnote)
                .foregroundStyle(Color.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Its one view at its own width, up to `width`. A scrolling row offers any width, so `frame(maxWidth:)` can't do this.
private struct NoWiderThan: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The post's picture. An extension has little memory, so it's kept small.
private struct SharedPicture {
    let url: URL
    let image: UIImage
    let deep: DeepColor

    static func load(_ url: URL) async -> SharedPicture? {
        #if DEBUG
        // A drawing in the debug build, for screenshots.
        if url.scheme == "sample", let path = Bundle.main.path(forResource: url.absoluteString.replacingOccurrences(of: "sample:", with: "Sample-"), ofType: "jpg"),
           let image = UIImage(contentsOfFile: path), let picture = image.cgImage {
            return SharedPicture(url: url, image: image, deep: DeepColor.of(picture))
        }
        #endif
        // Shared by itself. It was made small when it was saved.
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data), let picture = image.cgImage else { return nil }
            let deep = await Task.detached(priority: .userInitiated) { DeepColor.of(picture) }.value
            return SharedPicture(url: url, image: image, deep: deep)
        }
        guard let small = await PictureLoader.load(url, maximumPixels: 1000) else { return nil }
        let deep = await Task.detached(priority: .userInitiated) { DeepColor.of(small) }.value
        return SharedPicture(url: url, image: UIImage(cgImage: small), deep: deep)
    }
}
