import SwiftUI
import ShareMeKit

/// The one quiet line below the first saves. Nothing happens until it's opened and answered.
struct InterestSuggestionRow: View {
    let offer: InterestSuggester.Offer
    let existing: ItemCollection?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "rectangle.stack.badge.plus").font(.title3).foregroundStyle(Color.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(offer.saves.count) saves could go in “\(existing?.name ?? offer.interest.name)”").font(.headline).foregroundStyle(Color.ink)
                    Text(existing == nil ? "Make a collection?" : "Add them?").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 72))
        .accessibilityIdentifier("interestSuggestion")
    }
}

/// Where the question was, once it's been said yes to.
struct InterestMadeRow: View {
    let collection: ItemCollection
    let isNew: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "rectangle.stack").font(.title3).foregroundStyle(Color.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "Made “\(collection.name)”" : "Added to “\(collection.name)”").font(.headline).foregroundStyle(Color.ink)
                    Text("Open the collection").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
        }
        .buttonStyle(RowButtonStyle(minHeight: 72))
        .accessibilityIdentifier("interestMade")
    }
}

/// Large rows slide under the bar's title and Cancel, so there it's solid, as on the share sheet.
private struct SolidBarAtLargeText: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.barOverHero(title: title, look: nil)
        } else {
            content
        }
    }
}

/// Which saves it would be, each of which can be left out, and the answer.
struct InterestSuggestionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let offer: InterestSuggester.Offer
    let existing: ItemCollection?
    let onYes: (Set<UUID>) -> Void
    let onNo: () -> Void
    @State private var left: Set<UUID> = []

    private var chosen: Int { offer.saves.count { !left.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(offer.saves) { row($0) }
                } header: {
                    Text("Tap one to leave it out.").textCase(nil).foregroundStyle(Color.inkSecondary)
                }
                // With large text the answers would cover the list, so they come after it.
                if typeSize.isAccessibilitySize {
                    // The row cuts off what reaches past it, so the button's shadow needs room inside.
                    Section { answers.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 16, trailing: 12)) }
                }
            }
            .navigationTitle(existing.map(\.name) ?? offer.interest.name)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SolidBarAtLargeText(title: existing.map(\.name) ?? offer.interest.name))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if !typeSize.isAccessibilitySize {
                    answers.padding(.horizontal, Metrics.margin).padding(.vertical, 8).background(.bar)
                }
            }
        }
    }

    private var answers: some View {
        VStack(spacing: typeSize.isAccessibilitySize ? 16 : 6) {
            Button {
                dismiss()
                onYes(left)
            } label: {
                ActionLabel(existing == nil ? "Make Collection with \(chosen)" : "Add \(chosen) to Collection")
            }
            .buttonStyle(.main)
            .disabled(chosen == 0)
            .accessibilityIdentifier("interestYes")
            Button("Don’t Ask About \(offer.interest.name)") {
                dismiss()
                onNo()
            }
            .buttonStyle(WordButtonStyle())
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("interestNo")
        }
    }

    private func row(_ item: Item) -> some View {
        let isIn = !left.contains(item.id)
        return Button {
            if isIn { left.insert(item.id) } else { left.remove(item.id) }
        } label: {
            HStack(spacing: 12) {
                if item.imageURLString != nil, !typeSize.isAccessibilitySize {
                    CoverView(item: item, height: 52).frame(width: 52)
                }
                // A save without a name is told apart by what it says.
                Text(item.needsName ? item.rawText.nonEmpty ?? item.title : item.title)
                    .foregroundStyle(isIn ? Color.ink : Color.inkSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: isIn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isIn ? Color.accentText : Color.inkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isIn ? .isSelected : [])
        .accessibilityIdentifier("interestSave")
        .sensoryFeedback(.selection, trigger: isIn)
    }
}
