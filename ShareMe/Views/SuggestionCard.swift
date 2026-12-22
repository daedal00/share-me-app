import SwiftUI
import ShareMeKit

/// One sponsored suggestion, at the very end of an item and nowhere else. It says who paid, why it's
/// there, and how to be rid of it.
struct SuggestionCard: View {
    @Environment(SuggestionStore.self) private var suggestions
    @Environment(\.openURL) private var openURL
    let item: Item
    @State private var explaining: Suggestion.Match?
    @State private var paywall: PaywallReason?

    var body: some View {
        if let match = suggestions.match(for: item) {
            card(match)
                .alert("Why This Suggestion?", isPresented: Binding(get: { explaining != nil }, set: { if !$0 { explaining = nil } }), presenting: explaining) { _ in
                    Button("OK", role: .cancel) {}
                } message: { match in
                    Text("\(match.suggestion.advertiser) paid to be suggested with things that mention \(match.because.formatted(.list(type: .and))). Your iPhone made the match. Neither \(AppInfo.name) nor the advertiser is told what you save.")
                }
                .sheet(item: $paywall) { PaywallView(reason: $0) }
        }
    }

    private func card(_ match: Suggestion.Match) -> some View {
        let suggestion = match.suggestion
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sponsored · \(suggestion.advertiser)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(1)
                Spacer()
                Menu {
                    Button { explaining = match } label: { Label("Why This Suggestion?", systemImage: "questionmark.circle") }
                    Button { withAnimation(.snappy) { suggestions.hide(suggestion) } } label: { Label("Hide This", systemImage: "eye.slash") }
                    if Features.isOn(.pro) {
                        Button { paywall = .suggestions } label: { Label("Remove with Pro", systemImage: "xmark.circle") }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color.inkSecondary).frame(width: 44, height: 32, alignment: .trailing).contentShape(.rect)
                }
                .accessibilityLabel("Suggestion Options")
                .accessibilityIdentifier("suggestionOptions")
            }
            Button { openURL(suggestion.url) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(suggestion.title).font(.headline).foregroundStyle(Color.primary)
                        if let detail = suggestion.detail {
                            Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(FadeStyle())
            .accessibilityLabel("Sponsored by \(suggestion.advertiser): \(suggestion.title)")
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Hairline() }
        .overlay(alignment: .bottom) { Hairline() }
    }
}
