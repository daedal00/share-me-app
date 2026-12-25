import SwiftData
import SwiftUI
import ShareMeKit

/// Before the email: everything that goes with it.
struct TellUsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Environment(UndoableDelete.self) private var undoableDelete
    @State private var note: SupportNote?
    @State private var problem: String?
    /// Counted, so another try brings the problem back into view.
    @State private var failures = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        PageTitle("Tell Us", "What worked, what didn’t, what’s missing. The email includes the numbers below, and no titles, links or notes from your saves.")
                        if let note {
                            PageSection("Included in the email") {
                                VStack(alignment: .leading, spacing: 8) { ForEach(note.details, id: \.self) { Text($0).font(.subheadline) } }
                            }
                        }
                        if let problem { ProblemLabel(problem).textSelection(.enabled).padding(.top, 16).accessibilityIdentifier("tellUsProblem").id("problem") }
                    }
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, Metrics.margin)
                    .padding(.vertical, 12)
                    .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                // With large text it's more than a screen down.
                .onChange(of: failures) {
                    withAnimation { page.scrollTo("problem", anchor: .bottom) }
                    if let problem { AccessibilityNotification.Announcement(problem).post() }
                }
            }
            .background(Color.page)
            .floatingAtBottom {
                ActionBar { Button("Write the Email", action: write).buttonStyle(.main).accessibilityIdentifier("writeToUs") }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { note = Self.note(in: context, without: undoableDelete) }
    }

    /// Without what was just deleted and can still be brought back.
    static func note(in context: ModelContext, without deleting: UndoableDelete) -> SupportNote {
        let saves = ((try? context.saves()) ?? []).filter { $0.id != deleting.pending?.id }
        let collections = ((try? context.fetch(FetchDescriptor<ItemCollection>())) ?? []).filter { $0.id != deleting.pendingCollection?.id }
        let info = Bundle.main.infoDictionary
        return SupportNote(version: info?["CFBundleShortVersionString"] as? String ?? "?", build: info?["CFBundleVersion"] as? String ?? "?",
                           system: UIDevice.current.systemVersion, saves: saves.count,
                           unnamed: NameAFewView.waiting(in: context, without: deleting.pending?.id).count, collections: collections.count)
    }

    private func write() {
        guard let address = AppConfig.supportEmail, let mail = note?.mail(to: address) else { return }
        openURL(mail) { isOpen in
            if isOpen { return dismiss() }
            problem = "This iPhone has no mail app set up. Write to \(address) from another one, and include what’s above."
            failures += 1
        }
    }
}
