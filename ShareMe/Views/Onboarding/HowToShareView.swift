import SwiftUI
import ShareMeKit

/// How to save from other apps, for someone who started with screenshots and hasn't needed to know.
struct HowToShareView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(InstagramInbox.self) private var instagram
    @State private var connecting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageTitle("Save from Any App", "One-time setup, about ten seconds. Try it with our example.")
                    VStack(spacing: 0) {
                        TipRow(number: 1, title: "Tap Share", detail: "The button is in Instagram, TikTok, YouTube and Safari. Some apps put it behind More or Share to.")
                        TipRow(number: 2, title: "Swipe the app row and tap More", detail: "Then Edit, and add \(AppInfo.name) to your favorites.")
                        TipRow(number: 3, title: "Choose \(AppInfo.name)", detail: "The post is saved.")
                        TipRow(number: 4, title: "Add its text", detail: "Often only the link comes across. Add a screenshot of the caption, or paste it, and you can search for what it says.")
                    }
                    ShareLink(item: PracticeSave.text(for: PracticeSave.category(for: AppConfig.interests))) { ActionLabel("Try It Now", symbol: "square.and.arrow.up") }
                        .buttonStyle(.quiet)
                        .accessibilityLabel("Try It Now")
                    if instagram.isAvailable {
                        Button { connecting = true } label: {
                            OptionLabel(text: instagram.isConnected ? "Instagram Connected" : "Connect Instagram", symbol: instagram.isConnected ? "checkmark" : "paperplane")
                        }
                        .buttonStyle(.option)
                        .padding(.top, -10)
                    }
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 16)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $connecting) { ConnectInstagramView() }
        }
    }
}
