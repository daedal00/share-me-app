import SwiftUI
import ShareMeKit

/// Asks before any post is sent to be read by AI: what goes, to whom and why. Closing it without an answer
/// sends nothing, and neither answer changes how the rest of the app works.
struct AIQuestionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DeepReader.self) private var deepReader
    /// The server the question is about, and the only one the answer is for.
    let reader: AIReader
    var onAllow: () -> Void

    var body: some View {
        let question = AIQuestion(for: reader)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(question.title)
                    .font(.display(.largeTitle))
                    .accessibilityAddTraits(.isHeader)
                TipRow(symbol: "paperplane", title: "What’s sent", detail: question.what)
                TipRow(symbol: "server.rack", title: "Who gets it", detail: question.who)
                TipRow(symbol: "text.viewfinder", title: "Why", detail: question.why)
                TipRow(symbol: "clock", title: "When", detail: question.when)
                Text("If you say no, everything else works the same. You can change this in Settings, under Reading & Privacy.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.page)
        .safeAreaInset(edge: .bottom) { answers }
        .presentationDragIndicator(.visible)
    }

    /// The same size and style, so neither is the obvious one to tap.
    private var answers: some View {
        VStack(spacing: 10) {
            Button { answer(true) } label: { Text("Allow").font(.headline).frame(maxWidth: .infinity, minHeight: 28) }
                .accessibilityIdentifier("allowAI")
            Button { answer(false) } label: { Text("Not Now").font(.headline).frame(maxWidth: .infinity, minHeight: 28) }
                .accessibilityIdentifier("declineAI")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Color.page)
    }

    private func answer(_ allowed: Bool) {
        deepReader.answer(allowed, for: reader)
        dismiss()
        if allowed { onAllow() }
    }
}

/// Shown in the library when a post would have been read automatically but nobody has been asked yet.
struct AIQuestionRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "text.viewfinder").font(.title3).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("A post needs a closer look").font(.headline).foregroundStyle(Color.primary)
                    Text("Choose whether AI can read it. Nothing has been sent.").font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("aiQuestion")
    }
}
