import SwiftUI
import ShareMeKit

extension SharedReport {
    /// Nil while there's nowhere to send it: see `SUPPORT_EMAIL` in Shared.xcconfig.
    static func offered(_ subject: Subject, in shared: SharedDisplay) -> SharedReport? {
        AppConfig.supportEmail == nil ? nil : SharedReport(subject, in: shared)
    }
}

/// In a menu.
struct ReportButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("Report…", systemImage: "exclamationmark.bubble") }
    }
}

/// Before the email: what it will say, who hears of it, and what helps at once.
struct ReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let report: SharedReport
    let shared: SharedDisplay
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NameText(text: "Report “\(report.name)”", size: 46, line: 42, tracking: -1, maxLines: 4, minimumScale: 0.6)
                    Text("Write to us and say what’s wrong. We can’t see what’s in a shared collection, so the email says what it’s about. Nobody in the collection is told.")
                        .foregroundStyle(Color.inkSecondary)
                        .padding(.top, 10)
                    PageSection("What the email says") {
                        VStack(alignment: .leading, spacing: 8) { ForEach(report.details, id: \.self) { Text($0).font(.subheadline) } }
                    }
                    if let now { PageSection("What you can do now") { Text(now) } }
                    if let problem { ProblemLabel(problem).textSelection(.enabled).padding(.top, 16).accessibilityIdentifier("reportProblem") }
                }
                .foregroundStyle(Color.ink)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .floatingAtBottom {
                ActionBar { Button("Write the Email", action: write).buttonStyle(.main).accessibilityIdentifier("writeReport") }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var now: String? {
        guard !shared.isOver else { return nil }
        var ways: [String] = []
        if case .post = report.subject, shared.canChange { ways.append("You can remove this save for everyone.") }
        if !shared.isMine { ways.append("If you leave, you see nothing more from the people here. Leave is under People.") } else if shared.canChange {
            ways.append("You can remove a person under People. They see nothing more, and can’t add anything.")
        }
        return ways.isEmpty ? nil : ways.joined(separator: " ")
    }

    private func write() {
        guard let address = AppConfig.supportEmail, let mail = report.mail(to: address) else { return }
        openURL(mail) { isOpen in
            if isOpen { dismiss() } else { problem = "This iPhone has no mail app set up. Write to \(address) from another one, and include what’s above." }
        }
    }
}

/// The sheet for whatever is being reported.
struct Reporting: ViewModifier {
    let shared: SharedDisplay
    @Binding var report: SharedReport?

    func body(content: Content) -> some View {
        content.sheet(item: $report) { ReportSheet(report: $0, shared: shared) }
    }
}
