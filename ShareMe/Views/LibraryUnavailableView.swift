import ShareMeKit
import SwiftUI

/// Shown instead of the library when its file can't be opened. An empty library here would look like everything was lost.
struct LibraryUnavailableView: View {
    let error: Error
    var onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t Open Your Library", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Nothing has been deleted, and anything you share to \(AppInfo.name) is kept until this is fixed. If your iPhone is almost full, free up some space and try again. Don’t delete the app, because that deletes your library too.")
        } actions: {
            Button("Try Again", action: onRetry).buttonStyle(ActionButtonStyle(kind: .main, fills: false))
            if let supportURL { Link("Email Support", destination: supportURL).buttonStyle(WordButtonStyle(fills: false)) }
        }
        .background(Color.page)
    }

    private var supportURL: URL? {
        guard let address = AppConfig.supportEmail else { return nil }
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = address
        mail.queryItems = [URLQueryItem(name: "subject", value: "\(AppInfo.name) can’t open my library"),
                           URLQueryItem(name: "body", value: "\n\nDetails: \(error)")]
        return mail.url
    }
}
