import PhotosUI
import SwiftUI
import ShareMeKit

/// For a post whose words didn't come with the link. The person can see them, so this asks for them.
struct AddCaptionCard: View {
    @Environment(\.modelContext) private var context
    @Environment(InboxProcessor.self) private var processor
    let item: Item

    @State private var screenshot: PhotosPickerItem?
    @State private var isReading = false
    @State private var problem: String?

    var body: some View {
        // A recipe has its own ways to add what's missing, which also let you correct it first.
        if item.status != .pending, !(item.category == .recipe && Features.isOn(.editDetails)), ReadQuality.needsCaption(item.parsed) {
            SectionCard(title: item.platform == .web ? "Add the Text" : "Add the Caption") {
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                PhotosPicker(selection: $screenshot, matching: .images) {
                    HStack(spacing: 8) {
                        if isReading { ProgressView() } else { Image(systemName: "camera.viewfinder") }
                        Text(isReading ? "Reading…" : "Choose a Screenshot")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(isReading)
                .accessibilityIdentifier("captionScreenshot")
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { paste(first) }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)
                if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
            }
            .onChange(of: screenshot) { _, picked in
                if let picked { read(picked) }
            }
        }
    }

    private var explanation: String {
        let isEmpty = item.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let kind = item.platform == .web ? "page" : "post"
        let what = isEmpty ? "ShareMe couldn’t get this \(kind)’s text." : "There isn’t much text with this \(kind)."
        let player = Features.isOn(.playPosts) ? PostEmbed(for: item.sourceURL) : nil
        let watch = player.map { $0.isVideo ? " You can still watch it above." : " You can still see it above." } ?? ""
        return what + watch + " To save the details, choose a screenshot that shows the text, or copy it and paste it here."
    }

    private func paste(_ text: String) {
        // Copying from a social app often gives the link instead.
        guard ShareInput(text: text).normalized().text != nil else {
            problem = "That’s a link. Copy the words themselves, or use a screenshot."
            return
        }
        problem = nil
        processor.addCaption(text, to: item, in: context)
    }

    private func read(_ picked: PhotosPickerItem) {
        problem = nil
        isReading = true
        Task {
            if let data = try? await picked.loadTransferable(type: Data.self), let found = await ScreenshotReader.text(in: data) {
                processor.addCaption(found, to: item, in: context)
            } else {
                problem = "ShareMe couldn’t read any text in that picture."
            }
            isReading = false
            screenshot = nil
        }
    }
}
