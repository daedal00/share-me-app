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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Paste a link or type a note", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .accessibilityIdentifier("addLinkField")
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first }
                    }
                    .buttonBorderShape(.capsule)
                    .labelStyle(.titleAndIcon)
                    PhotosPicker(selection: $screenshot, matching: .images) {
                        if readingScreenshot {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("Reading…")
                            }
                        } else {
                            Label("Choose a Screenshot", systemImage: "camera.viewfinder")
                        }
                    }
                    .disabled(readingScreenshot)
                } footer: {
                    Text("ShareMe reads the post or page and sorts it into Recipes, Places, Shopping, Trips or Ideas.")
                }
            }
            .navigationTitle("Add to ShareMe")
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
                        text = found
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
                Text("ShareMe couldn’t read any text in that picture.")
            }
        }
    }
}
