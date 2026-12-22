import SwiftUI
import ShareMeKit

/// The top of an item: its picture or paper, its name, and where it came from. The post itself plays in the same place.
struct ItemHero: View {
    @Environment(\.openURL) private var openURL
    let item: Item
    let screen: Viewport
    /// Nil while the post is playing, when there's no hero.
    @Binding var look: HeroLook?
    @State private var isShowing = false

    private var glance: Glance { item.digest.glance }

    var body: some View {
        let post = Features.isOn(.playPosts) ? PostEmbed(for: item.sourceURL) : nil
        if isShowing, let post {
            VStack(alignment: .leading, spacing: 16) {
                PostPlayer(item: item, post: post) { withAnimation(.snappy) { isShowing = false } }
                Text(glance.name).font(.display(.largeTitle)).accessibilityLabel(item.title).accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.top, screen.topInset + 8)
            .onAppear { look = nil }
        } else {
            SavedHero(item: item, size: size, topInset: screen.topInset, onLook: { look = $0 }) { look in
                VStack(alignment: .leading, spacing: 0) {
                    name(look)
                    if let line = placeLine { Text(line).font(.body).padding(.top, 6) }
                    source(look, post).padding(.top, 14)
                }
            }
        }
    }

    private var size: HeroSize {
        let page = HeroSize.page(screen.height)
        return item.isLinkOnly ? HeroSize(height: page.height, picture: page.picture, melt: page.melt, paper: 372) : page
    }

    private func name(_ look: HeroLook) -> some View {
        let isBig = !look.isPicture && !item.isLinkOnly
        var text = item.status == .pending ? item.title : glance.name
        if item.isLinkOnly { text = item.note?.nonEmpty.map { "“\($0)”" } ?? item.missingPart }
        return NameText(text: text, size: isBig ? 78 : item.isLinkOnly ? 64 : 50, line: isBig ? 68 : item.isLinkOnly ? 58 : 47,
                        tracking: isBig ? -2 : -1, maxLines: 4, minimumScale: isBig ? 0.5 : 0.6, ink: UIColor(hex: look.inkHex),
                        spoken: item.isLinkOnly ? text : item.title)
    }

    /// "Café in Brooklyn".
    private var placeLine: String? {
        guard item.category == .place, let place = item.digest.details.place else { return nil }
        guard let kind = place.kind?.nonEmpty else { return place.city?.nonEmpty }
        return place.city?.nonEmpty.map { "\(kind) in \($0)" } ?? kind
    }

    private func source(_ look: HeroLook, _ post: PostEmbed?) -> some View {
        ActionRowLeading {
            VStack(alignment: .leading, spacing: 1) {
                if item.status == .pending {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(look.ink)
                        Text("Reading the post…")
                    }
                } else {
                    if let first = sourceLines.first { Text(first).fontWeight(.semibold) }
                    Text(sourceLines.last ?? "")
                }
            }
            .font(.subheadline)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let post {
                let show = { withAnimation(.snappy) { isShowing = true } }
                if post.isVideo {
                    Button(action: show) { Image(systemName: "play.fill") }
                        .buttonStyle(PlayButtonStyle(look: look))
                        .accessibilityLabel("Watch")
                        .accessibilityIdentifier("showPost")
                } else {
                    Button(action: show) { ActionLabel("View Post", symbol: "photo") }
                        .buttonStyle(ActionButtonStyle(kind: .onHero(look), fills: false, height: 44))
                        .accessibilityIdentifier("showPost")
                }
            } else if let url = item.sourceURL, !item.hasOpenAction {
                Button("Open") { openURL(url) }
                    .buttonStyle(ActionButtonStyle(kind: .onHero(look), fills: false, height: 44))
                    .accessibilityLabel(item.platform.openLabel)
                    .accessibilityIdentifier("openPost")
            }
        }
    }

    /// Who it's from, then where and when.
    private var sourceLines: [String] {
        let saved = SavedDate.phrase(item.createdAt, now: AppConfig.now)
        if item.isLinkOnly { return [glance.name, "Saved \(saved)"] }
        if item.platform == .text { return ["Added by you", "Saved \(saved)"] }
        let site = item.platform == .web ? item.sourceURL?.host?.replacingOccurrences(of: "www.", with: "") ?? "Web" : item.platform.displayName
        if let author = item.author?.nonEmpty { return [author, "\(site), saved \(saved)"] }
        return [site, "Saved \(saved)"]
    }
}

extension Item {
    /// Its page already has a large button that opens the post.
    var hasOpenAction: Bool { sourceURL != nil && (category == .product || category == .idea) }
}

/// Side by side, or under each other from the left when the text is large.
private struct ActionRowLeading<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
        layout { content }
    }
}
