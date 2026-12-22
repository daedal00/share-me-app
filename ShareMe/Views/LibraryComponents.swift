import SwiftUI
import ShareMeKit

struct ItemCard: View {
    let item: Item

    var body: some View {
        CoverView(item: item) { CoverCaption(item: item) }
            .aspectRatio(0.8, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if item.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.black.opacity(0.45), in: .circle)
                        .padding(8)
                }
            }
            .clipShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .contentShape(.rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.category.displayName): \(item.title). \(item.subtitle)\(item.isDone ? ". \(item.category.doneLabel)" : "")")
    }
}

struct FilterBar: View {
    @Binding var selection: LibraryFilter
    let items: [Item]
    var collections: [ItemCollection] = []

    private var categoriesInUse: [ItemCategory] {
        AppConfig.categoryOrder.filter { category in items.contains { $0.category == category } }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(.all, title: "All", symbol: nil, count: items.count)
                    if items.contains(where: \.isFavorite) {
                        chip(.favorites, title: "Favorites", symbol: "star.fill", count: items.filter(\.isFavorite).count)
                    }
                    // What people name themselves comes before what was sorted for them.
                    ForEach(collections) { collection in
                        chip(.collection(collection.id), title: collection.name, symbol: "rectangle.stack",
                             count: items.filter { $0.collections?.contains { $0.id == collection.id } == true }.count)
                    }
                    ForEach(categoriesInUse) { category in
                        chip(.category(category), title: category.pluralName, symbol: category.symbolName,
                             count: items.filter { $0.category == category }.count)
                    }
                }
                .padding(.horizontal)
            }
            // Bring a chip that was cut off fully into view.
            .onChange(of: selection) { _, new in withAnimation(.snappy) { proxy.scrollTo(new, anchor: .center) } }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func chip(_ filter: LibraryFilter, title: String, symbol: String?, count: Int) -> some View {
        let isSelected = selection == filter
        return Button {
            selection = filter
        } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.page.opacity(0.7)) : AnyShapeStyle(.secondary))
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? Color.page : Color.primary)
            .background {
                Capsule().fill(isSelected ? Color.primary : Color.panel)
            }
        }
        .buttonStyle(.plain)
        .id(filter)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// First-run screen: teaches the one gesture that matters.
struct EmptyLibraryView: View {
    @Environment(InstagramInbox.self) private var instagram
    var onAdd: () -> Void
    var onConnectInstagram: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(.tint)
                    Text("Share it to yourself")
                        .font(.display(.title2))
                    Text("Recipes, restaurants, things to buy and trips to take. Save them from any app and ShareMe sorts them for you.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                VStack(alignment: .leading, spacing: 18) {
                    StepRow(number: 1, symbol: "square.and.arrow.up", text: "Tap **Share** on a reel, video or web page.")
                    StepRow(number: 2, symbol: "app.badge", text: "Choose **ShareMe**. Scroll the app row and tap More if you don’t see it.")
                    StepRow(number: 3, symbol: "checklist", text: "It appears here, with ingredients, maps and prices pulled out.")
                }
                .padding(20)
                .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))

                Button(action: onAdd) {
                    Label("Paste a Link", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("emptyAddButton")

                if instagram.isAvailable, !instagram.isConnected {
                    Button(action: onConnectInstagram) {
                        Label("Save by Sending on Instagram", systemImage: "paperplane").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .padding(.top, -16)
                    .accessibilityIdentifier("emptyInstagramButton")
                }
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct StepRow: View {
    let number: Int
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Step \(number). ") + Text(text))
    }
}

/// "Deleted" with a way back, in place of a confirmation for something that's easy to undo.
struct UndoBanner: View {
    let title: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Deleted “\(title)”").font(.subheadline).lineLimit(1)
            Spacer(minLength: 0)
            Button("Undo", action: undo)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("undoDelete")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: .capsule)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .frame(maxWidth: 520)
    }
}
