import PhotosUI
import SwiftUI
import ShareMeKit

/// Paste a link (or any text) inside the app. Handy on first launch and in the Simulator.
struct AddLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    @State private var text = ""
    @State private var screenshot: PhotosPickerItem?
    @State private var readingScreenshot = false
    @State private var screenshotFailed = false
    @FocusState private var focused: Bool

    private var canSave: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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
                    Text("A link saves the post. For the ingredients and steps, add its text too, pasted or from a screenshot.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSecondary)
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { add(first) }
                    }
                    .pasteStyle()
                    .labelStyle(.titleAndIcon)
                    PhotosPicker(selection: $screenshot, matching: .images) {
                        OptionLabel(text: readingScreenshot ? "Reading…" : "Choose a Screenshot", symbol: "photo")
                    }
                    .buttonStyle(.option)
                    .busy(readingScreenshot)
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add to \(AppInfo.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        processor.add(ShareInput(text: text), into: context)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                    .accessibilityIdentifier("confirmAddButton")
                }
            }
            .onAppear { focused = true }
            .onChange(of: screenshot) { _, picked in
                guard let picked else { return }
                Task {
                    readingScreenshot = true
                    if let data = try? await picked.loadTransferable(type: Data.self), let found = await ScreenshotReader.text(in: data) {
                        add(found)
                    } else {
                        screenshotFailed = true
                    }
                    readingScreenshot = false
                    screenshot = nil
                }
            }
            .alert("No Text Found", isPresented: $screenshotFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("\(AppInfo.name) couldn’t read any text in that picture.")
            }
        }
    }
}
