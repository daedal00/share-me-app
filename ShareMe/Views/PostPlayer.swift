import SwiftUI
import WebKit
import ShareMeKit

/// The cover at the top of an item, edge to edge. The post itself plays in the same place.
struct PostHero: View {
    @Environment(\.openURL) private var openURL
    let item: Item
    /// The height of the status and navigation bars, which the cover goes behind.
    let topInset: CGFloat
    @State private var isShowing = false
    @State private var failed = false

    var body: some View {
        let post = Features.isOn(.playPosts) ? PostEmbed(for: item.sourceURL) : nil
        if isShowing, let post {
            player(post)
                .padding(.horizontal)
                .padding(.top, topInset + 8)
        } else {
            CoverView(item: item, size: .page, eyebrow: item.category.displayName, topInset: topInset) {
                if let post {
                    Button(action: show) {
                        Label(label(post), systemImage: symbol(post))
                            .font(.headline)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 48)
                            .background(.white, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                    .accessibilityIdentifier("showPost")
                }
            }
            .frame(height: 400 + topInset)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous) }

    private func label(_ post: PostEmbed) -> String { post.isVideo ? "Watch Here" : "View Post" }
    private func symbol(_ post: PostEmbed) -> String { post.isVideo ? "play.fill" : "photo" }

    private func show() {
        failed = false
        withAnimation(.snappy) { isShowing = true }
    }

    private func player(_ post: PostEmbed) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Color.panel
                if failed {
                    ContentUnavailableView {
                        Label("Can’t Show This Post", systemImage: "eye.slash")
                    } description: {
                        Text("It may be private or removed. Everything ShareMe saved from it is still here.")
                    } actions: {
                        if let url = item.sourceURL { Button(item.platform.openLabel) { openURL(url) } }
                    }
                } else {
                    ProgressView()
                    PostWebView(post: post, onFail: { failed = true }, onLeave: { openURL($0) })
                }
            }
            .aspectRatio(post.aspectRatio, contentMode: .fit)
            .frame(maxHeight: 600)
            .clipShape(shape)
            Button("Hide") { withAnimation(.snappy) { isShowing = false } }
                .font(.subheadline)
                .frame(minHeight: 32)
                .accessibilityIdentifier("hidePost")
        }
        .frame(maxWidth: .infinity)
    }
}

/// Shows one embeddable player and nothing else. It keeps no cookies, has no connection to the app's own
/// data, and hands every link to Safari or the platform's app.
private struct PostWebView: UIViewRepresentable {
    let post: PostEmbed
    let onFail: () -> Void
    let onLeave: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = [] // they just tapped play
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.allowsLinkPreview = false
        var request = URLRequest(url: post.url, timeoutInterval: 20)
        // YouTube refuses to play for an app that doesn't say who it is.
        request.setValue("https://\((Bundle.main.bundleIdentifier ?? "shareme").lowercased())", forHTTPHeaderField: "Referer")
        view.load(request)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil) // stops the sound
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let parent: PostWebView
        init(_ parent: PostWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            if let frame = action.targetFrame, !frame.isMainFrame { return decisionHandler(.allow) }
            if url.absoluteString == "about:blank" || parent.post.isOwnPage(url) { return decisionHandler(.allow) }
            decisionHandler(.cancel)
            // Only a tap may leave. A page that redirects itself (to a login, say) has nothing to show.
            if action.navigationType == .linkActivated { leave(to: url) } else if action.targetFrame != nil { parent.onFail() }
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400 {
                parent.onFail()
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { leave(to: url) }
            return nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let error = error as NSError
            // Cancelled, or interrupted by one of the decisions above, which have already said what happens.
            let expected = error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102)
            if !expected { parent.onFail() }
        }

        private func leave(to url: URL) {
            if url.scheme == "https" || url.scheme == "http" { parent.onLeave(url) }
        }
    }
}
