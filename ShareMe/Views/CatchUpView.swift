import SwiftUI
import SwiftData
import ShareMeKit

/// Goes through forgotten saves one at a time: keep it, plan it, or let it go.
/// Nothing changes until the end, so every step can be taken back. Only Done deletes: swiping the sheet away doesn't.
struct CatchUpView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(LibrarySaver.self) private var saver
    let items: [Item]

    private enum Decision: Equatable {
        case keep, plan(Date), letGo
    }

    @State private var decisions: [Decision] = []
    @State private var weekly = AppConfig.weeklyReminder
    @State private var weeklyFailed = false
    @State private var applied = false
    @State private var isDone = false

    /// Short enough to finish in one sitting.
    static let batch = 12

    var body: some View {
        NavigationStack {
            Group {
                if decisions.count < items.count {
                    card(items[decisions.count])
                        .id(decisions.count)
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                } else {
                    summary
                }
            }
            .frame(maxWidth: 520, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            .background(Color.page)
            .navigationTitle(decisions.count < items.count ? "\(decisions.count + 1) of \(items.count)" : "Catch Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !decisions.isEmpty {
                        Button("Back") { withAnimation(.snappy) { _ = decisions.popLast() } }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isDone = true
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sensoryFeedback(.selection, trigger: decisions.count)
        }
        .onDisappear(perform: apply)
    }

    private func card(_ item: Item) -> some View {
        VStack(spacing: 20) {
            CoverView(item: item, size: .large, eyebrow: item.category.displayName) {
                Text("\(item.subtitle) · Saved \(item.createdAt.formatted(.relative(presentation: .named)))")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 520)
            .clipShape(.rect(cornerRadius: Metrics.heroRadius, style: .continuous))
            .accessibilityElement(children: .combine)

            VStack(spacing: 12) {
                if Features.isOn(.planning) {
                Menu {
                    PlanOptions(isPlanned: false) { date in if let date { decide(.plan(date)) } }
                } label: {
                    Text("Plan It").font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("catchUpPlan")
                }
                HStack(spacing: 12) {
                    Button { decide(.letGo) } label: { Text("Let Go").frame(maxWidth: .infinity, minHeight: 28) }
                        .accessibilityIdentifier("catchUpLetGo")
                    Button { decide(.keep) } label: { Text("Keep").frame(maxWidth: .infinity, minHeight: 28) }
                        .accessibilityIdentifier("catchUpKeep")
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .font(.headline)
            }
            .controlSize(.large)
        }
        .padding(20)
    }

    private var summary: some View {
        let kept = decisions.filter { $0 == .keep }.count
        let gone = decisions.filter { $0 == .letGo }.count
        let planned = decisions.count - kept - gone
        return VStack(spacing: 24) {
            Spacer()
            Image(systemName: "checkmark.circle").font(.system(size: 56, weight: .light)).foregroundStyle(.tint)
            VStack(spacing: 8) {
                Text("All caught up").font(.display(.title))
                Text([(planned, "planned"), (kept, "kept"), (gone, "let go")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if gone > 0 {
                    Text("What you let go is deleted when you tap Done.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if Features.isOn(.weeklyReminder) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Remind Me Weekly", isOn: Binding(get: { weekly }, set: setWeekly))
                Text(weeklyFailed ? "Notifications are off for ShareMe. You can turn them on in the Settings app."
                     : "One notification on Thursdays with a few saves worth opening. It stops if you stay away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            }
        }
        .multilineTextAlignment(.leading)
        .padding(20)
    }

    private func decide(_ decision: Decision) {
        withAnimation(.snappy) { decisions.append(decision) }
    }

    private func setWeekly(_ on: Bool) {
        weekly = on
        Task {
            let worked = await Reminders.setWeekly(on, in: context)
            weeklyFailed = !worked
            weekly = AppConfig.weeklyReminder
        }
    }

    private func apply() {
        guard !applied else { return }
        applied = true
        let context = context, saver = saver, deletes = isDone
        let pairs = Array(zip(items, decisions))
        Task {
            // Asking about notifications can take a while, so plans go last.
            if deletes { UndoableDelete.erase(pairs.filter { $0.1 == .letGo }.map(\.0), in: context, saver: saver) }
            for (item, decision) in pairs where decision == .keep {
                item.lastOpenedAt = AppConfig.now
                item.openedBefore = AppConfig.now // dealt with, so unlike something only opened, it leaves today's picks
            }
            for (item, decision) in pairs {
                if case .plan(let date) = decision { _ = await Reminders.plan(item, for: date) }
            }
            saver.save(context)
        }
    }
}
