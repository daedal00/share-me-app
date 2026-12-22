import SwiftUI
import ShareMeKit

/// The sheet shown when someone shares to ShareMe: a preview, a category guess they can change, and Done.
struct ShareSheetView: View {
    @Bindable var model: ShareModel
    @FocusState private var noteFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch model.phase {
                    case .reading:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Saving…").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                    case .failed:
                        ContentUnavailableView("Nothing to Save",
                                               systemImage: "exclamationmark.triangle",
                                               description: Text("ShareMe couldn’t find a link or any text in what was shared."))
                    case .saved:
                        savedContent
                    }
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.page)
            .navigationTitle("ShareMe")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Couldn’t Save Your Changes", isPresented: $model.changesFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The post itself is saved, but your note and category aren’t. Your iPhone may be full.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.phase == .failed ? "Close" : "Cancel") { model.cancel() }
                }
                if model.phase != .failed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { model.done() }
                            .fontWeight(.semibold)
                            .disabled(model.phase == .reading)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var savedContent: some View {
        if let preview = model.preview {
            PreviewCard(item: preview, category: model.category ?? preview.category)
        }

        Label("Saved to your library", systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.green)
            .symbolEffect(.bounce, value: model.phase)
            .sensoryFeedback(.success, trigger: model.phase) { _, new in new == .saved }

        if !model.isLooking, let preview = model.preview, ReadQuality.needsCaption(preview) {
            Text("There isn’t much text with this link. To save the details too, open it in ShareMe and add a screenshot of the text.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Category")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ItemCategory.allCases) { category in
                        CategoryChip(category: category, isSelected: model.category == category) {
                            withAnimation(.snappy) { model.select(category) }
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: model.category)
        }

        TextField("Add a note", text: $model.note, axis: .vertical)
            .lineLimit(1...4)
            .focused($noteFocused)
            .padding(14)
            .background(Color.panel, in: .rect(cornerRadius: 12, style: .continuous))
    }
}

private struct PreviewCard: View {
    let item: ParsedItem
    let category: ItemCategory
    @State private var picture: CGImage?

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Rectangle().fill(category.tint.opacity(0.12))
                Image(systemName: category.symbolName)
                    .font(.title2)
                    .foregroundStyle(category.tint)
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFill()
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(detailLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.panel, in: .rect(cornerRadius: 16, style: .continuous))
        .animation(.snappy, value: item)
        .task(id: item.imageURL) {
            guard let url = item.imageURL else { return }
            picture = await PictureLoader.load(url, maximumPixels: 220)
        }
    }

    private var detailLine: String {
        var parts: [String] = [item.platform.displayName]
        switch category {
        case .recipe:
            if let count = item.details.recipe?.ingredients.count, count > 0 { parts.append("\(count) ingredients") }
        case .place:
            if let place = item.details.place?.city ?? item.details.place?.address { parts.append(place) }
        case .product:
            if let price = item.details.product?.price { parts.append(price) }
        case .trip:
            if let stops = item.details.trip?.stops.count, stops > 0 { parts.append("\(stops) stops") }
        case .idea:
            if let author = item.author { parts.append(author) }
        }
        return parts.joined(separator: " · ")
    }
}

private struct CategoryChip: View {
    let category: ItemCategory
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(category.displayName, systemImage: category.symbolName)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .foregroundStyle(isSelected ? Color.page : Color.primary)
                .background {
                    Capsule().fill(isSelected ? Color.primary : Color.panel)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
