import SwiftUI
import ShareMeKit

/// How a save looks everywhere: the post's picture with its name on it, or a two-color poster of the name
/// when there is no picture. Fills whatever space it's given.
struct CoverView<Footer: View>: View {
    enum Size {
        case card, large, page

        var type: CGFloat {
            switch self {
            case .card: return 26
            case .large: return 44
            case .page: return 48
            }
        }

        var padding: CGFloat { self == .card ? 12 : 20 }
    }

    let item: Item
    var size: Size = .card
    /// A short line above the name.
    var eyebrow: String?
    var topInset: CGFloat = 0
    @ViewBuilder var footer: Footer

    @State private var image: UIImage?
    @State private var hasNoPicture = false
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1

    private var isPoster: Bool { image == nil && (item.imageURL == nil || hasNoPicture) }

    var body: some View {
        let poster = item.category.poster(for: item.id)
        poster.paper
            .overlay {
                // An overlay, so the picture's size never affects the layout.
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                        .overlay {
                            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.8), location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: size == .card ? 6 : 10) {
                    if !isPoster { Spacer(minLength: 0) }
                    if let eyebrow {
                        Text(eyebrow).font(.subheadline.weight(.semibold))
                    }
                    // A page has room for the whole name.
                    Text(size == .page ? item.title : ShortTitle.make(item.title))
                        .font(.system(size: (isPoster ? size.type * 1.15 : size.type) * scale, weight: .heavy).width(.condensed))
                        .lineSpacing(-2)
                        .lineLimit(isPoster ? 6 : 4)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)
                    if isPoster { Spacer(minLength: 0) }
                    footer
                }
                .foregroundStyle(image == nil ? poster.ink : .white)
                .padding(size.padding)
                .padding(.top, topInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .clipped()
            // Past this the name no longer fits a cover. It's in the accessibility label in full.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .task(id: item.imageURL) {
                hasNoPicture = false
                let loaded = await ImageStore.shared.image(for: item.id, from: item.imageURL)
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    image = loaded
                    hasNoPicture = loaded == nil
                }
            }
    }
}

/// The line at the bottom of a cover in the library.
struct CoverCaption: View {
    let item: Item

    var body: some View {
        HStack(spacing: 5) {
            if item.status == .pending {
                ProgressView().controlSize(.mini)
                Text("Reading…")
            } else {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : item.category.symbolName).imageScale(.small)
                Text(item.isDone ? item.category.doneLabel : item.subtitle).lineLimit(1)
            }
        }
        .font(.caption.weight(.semibold))
    }
}
