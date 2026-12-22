import SwiftUI
import ShareMeKit

/// The hero of a save, with its picture once that has loaded.
struct SavedHero<Content: View>: View {
    let item: Item
    let size: HeroSize
    let topInset: CGFloat
    let onLook: (HeroLook) -> Void
    @ViewBuilder let content: (HeroLook) -> Content

    @State private var picture: Picture?
    @State private var hasNoPicture = false

    init(item: Item, size: HeroSize, topInset: CGFloat = 0, onLook: @escaping (HeroLook) -> Void = { _ in }, @ViewBuilder content: @escaping (HeroLook) -> Content) {
        self.item = item
        self.size = size
        self.topInset = topInset
        self.onLook = onLook
        self.content = content
        _picture = State(initialValue: ImageStore.cached(item.id))
    }

    private var look: HeroLook {
        if let picture { return .picture(picture.deep) }
        return item.imageURLString == nil || hasNoPicture ? .paper(item.digest.glance.paper) : .picture(.graphite)
    }

    var body: some View {
        let look = look
        HeroView(look: look, picture: picture?.image, size: size, topInset: topInset) { content(look) }
            .onChange(of: look, initial: true) { _, new in onLook(new) }
            .task(id: item.imageURLString) {
                let loaded = await ImageStore.shared.picture(for: item.id, from: item.imageURL)
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    if picture !== loaded { picture = loaded }
                    hasNoPicture = loaded == nil
                }
            }
    }
}
