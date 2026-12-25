import SwiftUI
import UIKit
import ShareMeKit

/// One picture at a time, as large as the screen, to show someone. Black in light mode too, so nothing takes away from it.
struct LookViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(UndoableDelete.self) private var undoableDelete
    let collection: ItemCollection
    @State private var current: UUID?

    init(collection: ItemCollection, start: UUID) {
        self.collection = collection
        _current = State(initialValue: start)
    }

    var body: some View {
        let looks = collection.saves(without: undoableDelete.pending?.id)
        let index = looks.firstIndex { $0.id == current } ?? 0
        VStack(spacing: 0) {
            top(index, of: looks.count)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(looks) { LookPage(item: $0).containerRelativeFrame([.horizontal, .vertical]) }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            if looks.indices.contains(index) { buttons(looks, index) }
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func top(_ index: Int, of count: Int) -> some View {
        HStack {
            Button { dismiss() } label: { BarIcon(symbol: "xmark", look: .picture(.graphite)) }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeLooks")
            Spacer()
            Text("\(index + 1) of \(count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(BarIcon.backing(.picture(.graphite)), in: .capsule)
                .accessibilityIdentifier("lookNumber")
        }
        .buttonStyle(FadeStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func buttons(_ looks: [Item], _ index: Int) -> some View {
        let item = looks[index]
        let isDone = item.isDone(in: collection)
        return ActionRow {
            if looks.count > 1 {
                Button("Next Look") { withAnimation(reduceMotion ? nil : .smooth) { current = looks[(index + 1) % looks.count].id } }
                    .buttonStyle(ActionButtonStyle(kind: .onHero(.picture(.graphite))))
                    .accessibilityIdentifier("nextLook")
            }
            Button { withAnimation(reduceMotion ? Feel.calm : .snappy) { item.markDone(!isDone, in: collection) } } label: {
                ActionLabel(collection.style.doneWord.action, symbol: isDone ? "checkmark" : nil)
            }
            .buttonStyle(ActionButtonStyle(kind: .quiet, fills: looks.count == 1))
            .accessibilityAddTraits(isDone ? .isSelected : [])
            .accessibilityIdentifier("lookDone")
            .sensoryFeedback(.success, trigger: isDone) { _, isDone in isDone }
        }
        .environment(\.isFloating, true)
        .frame(maxWidth: Metrics.textWidth)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }
}

/// The whole picture, never cut off or written on: the part someone wants to show may be at its edge.
private struct LookPage: View {
    let item: Item
    @State private var picture: Picture?

    init(item: Item) {
        self.item = item
        _picture = State(initialValue: ImageStore.cached(item.id))
    }

    private var isWide: Bool { picture.map { $0.image.size.width > $0.image.size.height } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            Color.black
                .overlay(alignment: isWide ? .center : .top) {
                    if let picture {
                        Image(uiImage: picture.image).resizable().scaledToFit()
                            .accessibilityLabel(item.isUnnamed ? item.title : "Picture")
                            .accessibilityIdentifier("lookPicture")
                    } else if item.imageURLString == nil {
                        FilledCover(item: item)
                    }
                }
                .clipped()
            if !item.isUnnamed || item.note?.nonEmpty != nil { words }
        }
        .task(id: item.imageURLString) { picture = await ImageStore.shared.picture(for: item.id, from: item.imageURL) }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !item.isUnnamed { NameText(text: item.title, size: 50, line: 46, tracking: -1.2, maxLines: 3, minimumScale: 0.6, ink: .white) }
            if let note = item.note?.nonEmpty {
                // It wraps, and stops growing before it would crowd out the picture.
                Text(note).font(.callout.weight(.medium)).foregroundStyle(.white).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lookWords")
    }
}
