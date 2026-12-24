import PhotosUI
import SwiftUI
import ShareMeKit

/// For a save that's only a link: what happened, and how to fill it in.
struct LinkOnlySection: View {
    @Environment(\.openURL) private var openURL
    let item: Item
    let onEdit: (RecipeStart) -> Void
    let onName: () -> Void

    private var isPage: Bool { item.platform == .web }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // The note took the place of this in the hero.
            if item.note?.nonEmpty != nil { SectionTitle(item.missingPart) }
            Text(explanation)
            // The quickest fix, so it comes before the longer one.
            Button(action: onName) { OptionLabel(text: "Name It", symbol: "pencil") }
                .buttonStyle(.option)
                .accessibilityIdentifier("nameThis")
            VStack(alignment: .leading, spacing: 0) {
                step(1, item.lacksLink ? "Open your chat with \(AppInfo.name) on Instagram" : isPage ? "Open the page" : "Open the post in \(item.platform.displayName)")
                step(2, isPage ? "Copy the text, or take a screenshot" : "Copy the caption, or take a screenshot")
                step(3, "Come back here")
            }
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .bottom) { Hairline() }
            VStack(spacing: 0) {
                if item.category == .recipe {
                    if Features.isOn(.editDetails) { RecipeWays(onEdit: onEdit) } else { CaptionButtons(item: item) }
                } else {
                    CaptionButtons(item: item)
                }
                if let url = item.sourceURL {
                    Button { openURL(url) } label: { OptionLabel(text: item.platform.openLabel, symbol: "arrow.up.right") }
                        .buttonStyle(.option)
                }
            }
        }
        .padding(.top, 22)
    }

    private var explanation: String {
        let what: String
        switch item.category {
        case .recipe: what = "the ingredients and steps"
        case .place: what = "the name and address"
        case .product: what = "the price and store"
        case .trip: what = "the stops"
        case .idea: what = "the details"
        }
        if let problem = item.readProblem {
            return "\(problem) You can also bring \(isPage ? "its text" : "the caption") over and we’ll pull out \(what)."
        }
        if item.lacksLink { return "Instagram didn’t give us a link to this reel, or its caption. It’s still in your chat there. Bring the caption over and we’ll pull out \(what)." }
        return isPage ? "This page only gave us its link. Bring its text over and we’ll pull out \(what)."
            : "\(item.platform.displayName) only sent the link. Bring the caption over and we’ll pull out \(what)."
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)").font(.display(.title2)).foregroundStyle(Color.accentText).frame(minWidth: 36, alignment: .leading)
            Text(text)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// The ways to fill in a recipe. They all end in the editor, where it can be corrected before it's saved.
struct RecipeWays: View {
    let onEdit: (RecipeStart) -> Void
    @State private var screenshots: [PhotosPickerItem] = []

    var body: some View {
        VStack(spacing: 0) {
            Button { onEdit(.pasting) } label: { ActionLabel("Paste Recipe", symbol: "doc.on.clipboard") }
                .buttonStyle(.main)
                .accessibilityIdentifier("pasteRecipe")
                .padding(.bottom, 8)
            PhotosPicker(selection: $screenshots, maxSelectionCount: RecipeEditor.maximumScreenshots, selectionBehavior: .ordered, matching: .images) {
                OptionLabel(text: "Choose a Screenshot", symbol: "photo")
            }
            .buttonStyle(.option)
            .accessibilityIdentifier("chooseRecipeScreenshot")
            Button { onEdit(.typing) } label: { OptionLabel(text: "Type It In", symbol: "keyboard") }
                .buttonStyle(.option)
                .accessibilityIdentifier("typeRecipe")
        }
        .onChange(of: screenshots) { _, picked in
            guard !picked.isEmpty else { return }
            screenshots = []
            onEdit(.screenshots(picked))
        }
    }
}
