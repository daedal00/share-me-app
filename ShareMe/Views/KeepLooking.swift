import SwiftUI

/// Under a search that missed: a way to keep its words. Nothing is kept without the tap.
struct KeepLooking: View {
    let words: String

    var body: some View {
        let looking = StillLooking.shared, isKept = looking.isKept(words)
        VStack(alignment: .leading, spacing: 4) {
            if isKept {
                Text("Still looking for “\(words)”").font(.headline).foregroundStyle(Color.ink)
            } else if !looking.isFull {
                Button { looking.keep(words) } label: { OptionLabel(text: "Keep Looking for “\(words)”", symbol: "binoculars") }
                    .buttonStyle(.option)
                    .accessibilityIdentifier("keepLooking")
            }
            Text(!isKept && looking.isFull ? "Olmi keeps \(StillLooking.most) searches. Remove one to keep another." : "Add it when you come across it, and these words will find it.")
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
    let onFound: (String) -> Void

    var body: some View {
        let looking = StillLooking.shared
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        if !looking.words.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Still looking for")
                ForEach(looking.words, id: \.self) { words in
                    layout {
                        Text(words).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 4) {
                            Button("Found It") { onFound(words) }
                                .font(.headline)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("foundIt")
                                .accessibilityLabel("Found “\(words)”")
                            Button { withAnimation(.snappy) { looking.remove(words) } } label: {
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
}
