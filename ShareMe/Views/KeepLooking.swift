import SwiftUI
import ShareMeKit

/// Under a search that missed: a way to keep its words. Nothing is kept without the tap.
struct KeepLooking: View {
    let words: String

    var body: some View {
        let looking = StillLooking.shared, isKept = looking.isKept(words)
        VStack(alignment: .leading, spacing: 4) {
            if isKept {
                Text("Still looking for “\(words)”").font(.headline).foregroundStyle(Color.ink)
            } else if !looking.isFull {
                Button { looking.keep(words) } label: { OptionLabel(text: "Keep Looking for “\(words)”", symbol: "binoculars", leadsOn: false) }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("keepLooking")
            }
            Text(!isKept && looking.isFull ? "Olmi keeps \(StillLooking.most) searches. Remove one to keep another." : "When you have it, add it to \(AppInfo.name). Then tap Found It in Search, and these words will find it.")
                .font(.footnote).foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
    }
}

/// The kept searches, on the empty search page.
struct StillLookingList: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    let onSearch: (String) -> Void
    let onFound: (String) -> Void

    var body: some View {
        let looking = StillLooking.shared
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        if !looking.words.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Still looking for")
                ForEach(looking.words, id: \.self) { words in
                    layout {
                        Button { onSearch(words) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(Color.inkSecondary).accessibilityHidden(true)
                                Text(words).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(FadeStyle())
                        .accessibilityLabel(words)
                        .accessibilityHint("Searches for it")
                        .accessibilityIdentifier("keptSearch")
                        HStack(spacing: 4) {
                            Button("Found It") { onFound(words) }
                                .font(.headline)
                                .foregroundStyle(Color.accentText)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("foundIt")
                                .accessibilityLabel("Found “\(words)”")
                            Button { remove(words) } label: {
                                Image(systemName: "xmark").foregroundStyle(Color.inkSecondary).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                            }
                            .accessibilityLabel("Remove “\(words)”")
                        }
                        .buttonStyle(FadeStyle())
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
            .frame(maxWidth: Metrics.textWidth, alignment: .leading)
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 16)
        }
    }

    private func remove(_ words: String) {
        let undo = withAnimation(.snappy) { StillLooking.shared.remove(words) }
        undoableDelete.offer("Removed “\(words)”", in: context, undo: undo)
    }
}
