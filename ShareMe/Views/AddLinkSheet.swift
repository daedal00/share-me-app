import PhotosUI
import SwiftUI
import ShareMeKit

/// Paste a link (or any text), or choose a picture, inside the app. Handy on first launch and in the Simulator.
struct AddLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @Environment(Sharing.self) private var sharing
    @Environment(SavesImport.self) private var saves
    @Environment(PictureImport.self) private var imports
    /// Where it goes, besides the library.
    var collection: ItemCollection?
    /// Told what was saved, once the sheet is on its way out.
    var onAdded: (Item) -> Void = { _ in }
    @State private var text = ""
    @State private var chosen: [PhotosPickerItem] = []
    /// Several were chosen while something was typed here, so the sheet stayed.
    @State private var addedSeveral = false
    @State private var readingScreenshot = false
    @State private var picture: ChosenPicture?
    /// The link was among the words in a picture, which makes it as private as those.
    @State private var linkIsFromPicture = false
    @State private var problem: Problem?
    @State private var bringing = false
    /// The import before, to tell whether there's been another.
    @State private var lastImport: UUID?
    @FocusState private var focused: Bool

    /// A small copy of what was chosen. With a link it's the save's cover, unless that has one.
    private struct ChosenPicture {
        let data: Data
        let image: UIImage
    }

    private enum Problem: String {
        case unopened = "Couldn’t Open the Picture"
        case unsaved = "Couldn’t Save the Picture"

        var message: String {
            switch self {
            case .unopened: return "It may be too large, or not a picture."
            case .unsaved: return "Your iPhone may be full."
            }
        }
    }

    private var hasLink: Bool { ShareInput(text: text).normalized().url != nil }
    private var canSave: Bool { picture != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Joins what's already there: a link and its post's text belong together.
    private func add(_ more: String) {
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !TextTools.contains(current, more) else { return }
        text = current.isEmpty ? more : current + "\n" + more
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Paste a link or type a note", text: $text, prompt: .hint("Paste a link or type a note"), axis: .vertical)
                        .lineLimit(3...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .accessibilityIdentifier("addLinkField")
                        .fieldStyle(isFocused: focused)
                    Text("A link saves the post. Add its text too, pasted or from a screenshot, and you can search for what it says.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSecondary)
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { add(first) }
                    }
                    .pasteStyle()
                    .labelStyle(.titleAndIcon)
                    if let picture {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(uiImage: picture.image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 260)
                                .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
                                // A white screenshot has no edge of its own.
                                .overlay { RoundedRectangle(cornerRadius: Metrics.coverRadius, style: .continuous).strokeBorder(Color.line, lineWidth: 1) }
                                .accessibilityLabel("Your picture")
                            Button("Remove Picture") { withAnimation(.snappy) { self.picture = nil } }
                                .buttonStyle(.option)
                        }
                    }
                    VStack(spacing: 0) {
                        pictureButton
                            .buttonStyle(.option)
                            .busy(readingScreenshot)
                            .accessibilityIdentifier("choosePicture")
                        // Each is a save, also when there's only one.
                        ManyScreenshotsButton(onPick: { addSeveral($0, isPaced: true) { await $0() } })
                            .buttonStyle(.option)
                            .accessibilityIdentifier("addScreenshots")
                    }
                    if addedSeveral, let status = imports.status(of: collection) { PicturesAdded(status: status) }
                    if collection == nil, Features.isOn(.instagramImport) { bringButton }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add to \(collection?.name ?? AppInfo.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        // An invite is a key. Saved as a link, it would stay readable here.
                        if sharing.open(text) {
                            dismiss()
                        } else if let item = processor.save(ShareInput(text: text, origin: linkIsFromPicture ? .picture : nil), picture: picture?.data, to: collection, into: context) {
                            dismiss()
                            onAdded(item)
                        } else {
                            problem = .unsaved
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                    .accessibilityIdentifier("confirmAddButton")
                }
            }
            .onAppear { focused = true }
            .sheet(isPresented: $bringing, onDismiss: { if saves.job != nil, saves.job?.id != lastImport { dismiss() } }) { BringSavesView() }
            .onChange(of: chosen) { _, picked in
                guard let first = picked.first else { return }
                chosen = []
                if picked.count > 1 {
                    addSeveral(picked) { try? await $0.loadTransferable(type: Data.self) }
                    return
                }
                Task {
                    readingScreenshot = true
                    await use(first)
                    readingScreenshot = false
                }
            }
            .alert(problem?.rawValue ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }, presenting: problem) { _ in
                Button("OK", role: .cancel) {}
            } message: {
                Text($0.message)
            }
        }
    }

    @ViewBuilder
    private var pictureButton: some View {
        let label = OptionLabel(text: readingScreenshot ? "Reading…" : picture == nil ? "Choose a Picture" : "Choose Another Picture", symbol: "photo")
        #if DEBUG
        // The system's picker runs outside the app, where a test can't rely on what's in it.
        if AppConfig.hasArgument("-samplePhotos") {
            Button { addSeveral(SampleData.photos(for: .looks)) { SampleData.photo($0) } } label: { label }
        } else if AppConfig.hasArgument("-samplePicture") {
            // One picture, with a link among its words.
            Button { Task { await use(SampleData.photo(SampleData.linkedScreenshotName)) } } label: { label }
        } else {
            picker(label)
        }
        #else
        picker(label)
        #endif
    }

    private func picker(_ label: OptionLabel) -> some View {
        PhotosPicker(selection: $chosen, maxSelectionCount: 30, selectionBehavior: .ordered, matching: .images) { label }
    }

    /// Each is a save of its own, added the way a collection adds them. It goes on after the sheet has gone,
    /// which it does at once unless that would lose something typed here.
    private func addSeveral<Source>(_ sources: [Source], isPaced: Bool = false, load: @escaping (Source) async -> Data?) {
        let imports = imports, collection = collection, processor = processor, context = context
        Task {
            await imports.add(sources, to: collection, with: processor, in: context, isPaced: isPaced, load: load)
            if let outcome = imports.status(of: collection)?.outcome { AccessibilityNotification.Announcement(outcome.message).post() }
        }
        if !canSave { dismiss() } else { addedSeveral = true }
    }

    private var bringButton: some View {
        Button {
            focused = false
            lastImport = saves.job?.id
            bringing = true
        } label: {
            OptionLabel(text: "Bring Your Instagram Saves", symbol: "tray.and.arrow.down")
        }
        .buttonStyle(.option)
        .accessibilityIdentifier("addBringSaves")
    }

    /// Keeps a small copy of the picture, then reads the text in it.
    private func use(_ picked: PhotosPickerItem) async {
        await use(try? await picked.loadTransferable(type: Data.self))
    }

    private func use(_ data: Data?) async {
        guard let data else {
            problem = .unopened
            return
        }
        let small = await Task.detached(priority: .userInitiated) { PictureLoader.ownCopy(of: data) }.value
        if let small, let image = UIImage(data: small) { withAnimation(.snappy) { picture = ChosenPicture(data: small, image: image) } }
        let found = await ScreenshotReader.text(in: data)
        if let found {
            let hadLink = hasLink
            add(found)
            if !hadLink, hasLink { linkIsFromPicture = true }
        } else if small == nil { problem = .unopened }
    }
}

/// Many at once, from Apple's picker showing only screenshots. It needs no permission to see the photos.
struct ManyScreenshotsButton<Label: View>: View {
    /// Given each picture as what loads it.
    let onPick: ([() async -> Data?]) -> Void
    @ViewBuilder let label: Label
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        button.onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            onPick(items.map { item in { try? await item.loadTransferable(type: Data.self) } })
        }
    }

    @ViewBuilder
    private var button: some View {
        #if DEBUG
        // The system's picker runs outside the app, where a test can't rely on what's in it.
        if AppConfig.hasArgument("-samplePhotos") {
            // Or forty, each a little different from the others (`-manyPictures`).
            sample(AppConfig.hasArgument("-manyPictures") ? (1...40).map { "\(SampleData.screenshotName)-\($0)" }
                : SampleData.photos(for: .looks) + [SampleData.screenshotName])
        } else if AppConfig.hasArgument("-samplePicture") {
            // Only one with words.
            sample([SampleData.screenshotName])
        } else {
            picker
        }
        #else
        picker
        #endif
    }

    #if DEBUG
    private func sample(_ names: [String]) -> some View {
        // With `-stuckAdding` none ever arrives, so the button that says "Adding…" stays.
        let isStuck = AppConfig.hasArgument("-stuckAdding")
        return Button {
            onPick(names.map { name in {
                if isStuck { try? await Task.sleep(for: .seconds(3600)) }
                return SampleData.photo(name)
            } })
        } label: { label }
    }
    #endif

    private var picker: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 300, matching: .screenshots) { label }
    }
}

extension ManyScreenshotsButton where Label == OptionLabel {
    init(onPick: @escaping ([() async -> Data?]) -> Void) {
        self.init(onPick: onPick) { OptionLabel(text: "Add Screenshots", symbol: "rectangle.on.rectangle") }
    }
}
