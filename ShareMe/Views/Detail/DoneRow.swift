import SwiftUI
import ShareMeKit

/// Cooked, been there, bought. Saying yes takes a bite out of the picture, here and in the library.
struct DoneRow: View {
    let item: Item
    /// Off when it follows something that already ends in one.
    let hasLineAbove: Bool
    let onToggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // What's showing, which trails `item.isDone` by a moment.
    @State private var bite: CGFloat
    @State private var isRingOn: Bool
    @State private var saysDone: Bool
    @State private var isRingSmall = false
    @State private var isPictureSmall = false
    @State private var bites = 0
    @State private var moment: Task<Void, Never>?

    init(item: Item, hasLineAbove: Bool = false, onToggle: @escaping () -> Void) {
        self.item = item
        self.hasLineAbove = hasLineAbove
        self.onToggle = onToggle
        _bite = State(initialValue: item.isDone ? 1 : 0)
        _isRingOn = State(initialValue: item.isDone)
        _saysDone = State(initialValue: item.isDone)
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 14) {
                SmallCover(item: item, showsKind: true)
                    .frame(width: 56, height: 56)
                    .clipShape(BittenShape(amount: bite, cornerRadius: 12))
                    .scaleEffect(isPictureSmall ? 0.94 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(saysDone ? item.category.doneLabel : item.category.doneQuestion).font(.headline)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary) }
                }
                .contentTransition(.opacity)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                CheckCircle(isOn: isRingOn, size: 32, color: .done, showsCheck: saysDone).scaleEffect(isRingSmall ? 0.8 : 1)
            }
            .foregroundStyle(Color.ink)
        }
        .buttonStyle(RowButtonStyle(minHeight: 84))
        .overlay(alignment: .top) { if hasLineAbove { Hairline() } }
        .onChange(of: item.isDone) { _, done in play(done) }
        .sensoryFeedback(.impact(weight: .medium), trigger: bites)
        .sensoryFeedback(trigger: saysDone) { _, done in done ? .success : .selection }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.category.doneLabel)
        .accessibilityValue(item.isDone ? "On" : "Off")
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityIdentifier("done")
    }

    private var detail: String? {
        guard saysDone else { return item.category.doneHint }
        // Older saves don't say when.
        return item.doneAt.map { date in
            let now = AppConfig.now
            if Calendar.current.isDate(date, inSameDayAs: now), Calendar.current.component(.hour, from: date) >= 17 { return "Tonight" }
            let phrase = SavedDate.phrase(date, now: now)
            return phrase.prefix(1).uppercased() + phrase.dropFirst()
        }
    }

    private func play(_ done: Bool) {
        moment?.cancel()
        guard done, !reduceMotion else {
            withAnimation(reduceMotion ? Feel.calm : .easeOut(duration: 0.2)) {
                (bite, isRingOn, saysDone) = (done ? 1 : 0, done, done)
                (isRingSmall, isPictureSmall) = (false, false)
            }
            return
        }
        moment = Task {
            withAnimation(Feel.press) { isRingSmall = true }
            guard await pause(0.05) else { return }
            bites += 1
            withAnimation(Feel.bite) { (bite, isPictureSmall) = (1, true) }
            guard await pause(0.07) else { return }
            withAnimation(Feel.release) { (isRingOn, isRingSmall, isPictureSmall) = (true, false, false) }
            guard await pause(0.1) else { return }
            withAnimation(Feel.calm) { saysDone = true }
        }
    }

    /// False when it was undone in the meantime.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

private extension ItemCategory {
    var doneQuestion: String {
        switch self {
        case .recipe: return "Cooked it?"
        case .place: return "Been there?"
        case .product: return "Bought it?"
        case .trip, .idea: return "\(doneLabel)?"
        }
    }

    var doneHint: String? {
        switch self {
        case .recipe: return "Tap when it’s on the table"
        case .place: return "Tap when you’ve gone"
        case .product: return "Tap when it’s yours"
        case .trip: return "Tap when you’re back"
        case .idea: return "Tap when you’ve tried it"
        }
    }
}
