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
    @State private var confirmingDelete = false
    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Short enough to finish in one sitting.
    static let batch = 12

    var body: some View {
        NavigationStack {
            Group {
                if decisions.count < items.count {
                    cards.transition(.opacity)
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
                        Button("Back") { withAnimation(motion) { _ = decisions.popLast() } }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // The last page has a large one of its own, which has already said what it deletes.
                    if decisions.count < items.count {
                        Button("Done") {
                            if letGo > 0 { confirmingDelete = true } else { finish(deleting: true) }
                        }
                        .fontWeight(.semibold)
                        .confirmationDialog("Delete what you let go?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button(letGo == 1 ? "Delete 1 Save" : "Delete \(letGo) Saves", role: .destructive) { finish(deleting: true) }
                            Button(letGo == 1 ? "Leave It for Later" : "Leave Them for Later") { finish(deleting: false) }
                        } message: {
                            Text("This can’t be undone.")
                        }
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: decisions.count)
            .sensoryFeedback(.impact(weight: .light), trigger: abs(drag) > Self.threshold) { _, isPast in isPast }
        }
        .onDisappear(perform: apply)
    }

    private var letGo: Int { decisions.filter { $0 == .letGo }.count }

    private func finish(deleting: Bool) {
        isDone = deleting
        dismiss()
    }

    // MARK: Cards

    /// Let go of past here, a card leaves.
    private static let threshold: CGFloat = 110
    /// How much further down each card behind the first one reaches.
    private static let step: CGFloat = 11.5

    private var motion: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.85) }

    private var cards: some View {
        VStack(spacing: 20) {
            progress
            GeometryReader { proxy in
                ZStack(alignment: .top) {
                    // The one just dealt with, so it can leave and come back, the one in front, and two behind it.
                    let current = decisions.count
                    ForEach(items[max(current - 1, 0)..<min(current + 3, items.count)].reversed()) { item in
                        card(item, depth: depth(of: item), size: CGSize(width: proxy.size.width, height: max(proxy.size.height - Self.step * 2, 0)))
                    }
                }
            }
            .frame(minHeight: 200, maxHeight: 560 + Self.step * 2)
            choices
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private var progress: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { Capsule().fill($0 <= decisions.count ? Color.ink : Color.line) }
        }
        .frame(height: 4)
        .accessibilityHidden(true) // the title says it
    }

    /// 0 is in front, and -1 has been dealt with.
    private func depth(of item: Item) -> Int { (items.firstIndex { $0.id == item.id } ?? 0) - decisions.count }

    private func card(_ item: Item, depth: Int, size: CGSize) -> some View {
        let isFront = depth == 0
        let behind = CGFloat(max(depth, 0))
        let offset = isFront ? drag : depth < 0 && !reduceMotion ? exit(size.width) : 0
        return SavedHero(item: item, size: .card(size.height)) { look in
            VStack(alignment: .leading, spacing: 8) {
                // Without a picture, its name takes the place of one.
                NameText(text: item.digest.glance.name, size: look.isPicture ? 52 : 72, line: look.isPicture ? 48 : 64,
                         ink: UIColor(hex: look.inkHex), spoken: item.title)
                if !look.isPicture { Spacer(minLength: 0) }
                Text(item.digest.subtitle).font(.callout.weight(.medium))
                Text("Saved \(SavedDate.phrase(item.createdAt, now: AppConfig.now))").font(.subheadline)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .clipShape(.rect(cornerRadius: Metrics.heroRadius, style: .continuous))
        .shadow(color: .black.opacity(isFront ? 0.22 : 0), radius: 15, y: 8)
        .scaleEffect(1 - behind * 30 / max(size.width, 1), anchor: .bottom)
        .offset(y: behind * Self.step)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(max(min(offset / 40, 8), -8))), anchor: .bottom)
        .offset(x: offset)
        .opacity(depth < 0 ? 0 : 1)
        .gesture(swipe, including: isFront ? .all : .none)
        .allowsHitTesting(isFront)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!isFront)
        .accessibilityAction(named: "Keep") { decide(.keep) }
        .accessibilityAction(named: "Let Go") { decide(.letGo) }
        .transition(.opacity)
    }

    /// Where the last card went: left when it was let go, right otherwise.
    private func exit(_ width: CGFloat) -> CGFloat { (decisions.last == .letGo ? -1 : 1) * (width + 60) }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { drag = $0.translation.width }
            .onEnded { value in
                let isFlick = abs(value.predictedEndTranslation.width) > 300 && value.predictedEndTranslation.width * value.translation.width > 0
                if abs(value.translation.width) > Self.threshold || isFlick {
                    decide(value.translation.width < 0 ? .letGo : .keep)
                } else {
                    withAnimation(motion) { drag = 0 }
                }
            }
    }

    private var choices: some View {
        ActionRow {
            Button { decide(.letGo) } label: { Text("Let Go") }
                .buttonStyle(ActionButtonStyle(kind: .quiet, height: 56))
                .accessibilityIdentifier("catchUpLetGo")
            if Features.isOn(.planning) {
                Menu {
                    PlanOptions(isPlanned: false) { date in if let date { decide(.plan(date)) } }
                } label: {
                    Text("Plan It")
                }
                .menuStyle(.button)
                .buttonStyle(ActionButtonStyle(kind: .main, height: 56))
                .accessibilityIdentifier("catchUpPlan")
            }
            Button { decide(.keep) } label: { Text("Keep") }
                .buttonStyle(ActionButtonStyle(kind: .quiet, height: 56))
                .accessibilityIdentifier("catchUpKeep")
        }
    }

    private var summary: some View {
        let kept = decisions.filter { $0 == .keep }.count
        let gone = letGo
        let planned = decisions.count - kept - gone
        return ViewThatFits(in: .vertical) {
            summaryPage(planned: planned, kept: kept, gone: gone)
            ScrollView { summaryPage(planned: planned, kept: kept, gone: gone) }
        }
    }

    private func summaryPage(planned: Int, kept: Int, gone: Int) -> some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                NameText(text: "All caught up", size: 60, line: 54, isCentered: true)
                Text([(planned, "planned"), (kept, "kept"), (gone, "let go")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · "))
                    .foregroundStyle(Color.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
            if Features.isOn(.weeklyReminder) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Remind Me Weekly", isOn: Binding(get: { weekly }, set: setWeekly)).switchStyle()
                    Text(weeklyFailed ? "Notifications are off for \(AppInfo.name). You can turn them on in the Settings app."
                         : "One notification on Thursdays with a few saves worth opening. It stops if you stay away.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 16)
                .overlay(alignment: .top) { Hairline() }
                .overlay(alignment: .bottom) { Hairline() }
            }
            VStack(spacing: 12) {
                if gone > 0 {
                    Text("What you let go is deleted when you tap Done.").font(.footnote).foregroundStyle(Color.inkSecondary).multilineTextAlignment(.center)
                }
                Button("Done") { finish(deleting: true) }.buttonStyle(ActionButtonStyle(kind: .main, height: 56))
            }
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private func decide(_ decision: Decision) {
        guard decisions.count < items.count else { return }
        withAnimation(motion) {
            decisions.append(decision)
            drag = 0
        }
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
