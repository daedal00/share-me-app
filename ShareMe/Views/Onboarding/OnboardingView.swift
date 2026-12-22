import SwiftUI
import ShareMeKit

/// First launch: a few quick questions that change how the app is set up, then a chance to try the share sheet.
/// Everything can be skipped, and every answer is used.
struct OnboardingView: View {
    var onFinish: () -> Void
    @Environment(InstagramInbox.self) private var instagram
    @State private var connecting = false

    enum Step: Int, CaseIterable {
        case welcome, interests, habit, how, ready
    }

    enum Habit: String, CaseIterable, Identifiable {
        case saved = "They pile up in my saved posts"
        case screenshots = "I take screenshots"
        case messages = "I send them to myself"
        case forget = "I forget about them"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .saved: return "bookmark"
            case .screenshots: return "camera.viewfinder"
            case .messages: return "paperplane"
            case .forget: return "questionmark.circle"
            }
        }

        /// The tip that fits how they already work.
        var tip: (symbol: String, title: String, detail: String) {
            switch self {
            case .saved: return ("magnifyingglass", "Search finds everything", "By name, ingredient, city, store or anything in the caption.")
            case .screenshots: return ("camera.viewfinder", "Screenshots work too", "Share one from Photos, or add it with the + button, and ShareMe reads the text.")
            case .messages: return ("note.text", "Add a note as you save", "The share sheet has a line for why you saved it.")
            case .forget: return ("calendar", "The newest is always on top", "Your library is grouped by when you saved things.")
            }
        }
    }

    @State private var step: Step = .welcome
    @State private var interests: [ItemCategory] = []
    @State private var habit: Habit?

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                content
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .id(step)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
        .background(Color.page)
        .sensoryFeedback(.selection, trigger: interests)
        .sensoryFeedback(.selection, trigger: habit)
    }

    // MARK: Frame

    private var header: some View {
        HStack(spacing: 16) {
            Button { move(-1) } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
            }
            .opacity(step == .welcome ? 0 : 1)
            .disabled(step == .welcome)
            .accessibilityHidden(step == .welcome)
            .accessibilityLabel("Back")
            ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Button("Skip", action: finish)
                .frame(minWidth: 44, minHeight: 44)
                .opacity(step == .ready ? 0 : 1)
                .disabled(step == .ready)
                .accessibilityIdentifier("skipOnboarding")
        }
        .padding(.horizontal, 16)
    }

    private var footer: some View {
        Button {
            if step == .ready { finish() } else { move(1) }
        } label: {
            Text(step == .welcome ? "Get Started" : step == .ready ? "Open My Library" : "Continue")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled((step == .interests && interests.isEmpty) || (step == .habit && habit == nil))
        .accessibilityIdentifier("onboardingContinue")
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 560)
    }

    private func move(_ offset: Int) {
        guard let next = Step(rawValue: step.rawValue + offset) else { return }
        withAnimation(.smooth(duration: 0.35)) { step = next }
    }

    private func finish() {
        AppConfig.interests = interests
        AppConfig.onboardingDone = true
        onFinish()
    }

    // MARK: Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcome
        case .interests: interestsStep
        case .habit: habitStep
        case .how: howStep
        case .ready: readyStep
        }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.display(.largeTitle))
            Text(detail).font(.body).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 32) {
            title("Keep what you scroll past", "Share a reel, post or page to ShareMe and get back something you can use.")
            VStack(spacing: 12) {
                ExampleRow(category: .recipe, from: "A recipe reel", to: "Ingredients and steps")
                ExampleRow(category: .place, from: "A café someone posted", to: "A pin on the map")
                ExampleRow(category: .trip, from: "A road trip video", to: "A route with every stop")
                ExampleRow(category: .product, from: "Something to buy", to: "The price and the store")
            }
        }
    }

    private var interestsStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            title("What do you save most?", "Pick any. These come first in your library.")
            VStack(spacing: 10) {
                ForEach(ItemCategory.allCases) { category in
                    ChoiceRow(title: category == .product ? "Things to buy" : category.pluralName, symbol: category.symbolName, tint: category.tint,
                              isSelected: interests.contains(category)) {
                        if let index = interests.firstIndex(of: category) { interests.remove(at: index) } else { interests.append(category) }
                    }
                }
            }
        }
    }

    private var habitStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            title("What happens to them now?", "We’ll show you the part of ShareMe that helps most.")
            VStack(spacing: 10) {
                ForEach(Habit.allCases) { option in
                    ChoiceRow(title: option.rawValue, symbol: option.symbol, tint: .brand, isSelected: habit == option) { habit = option }
                }
            }
        }
    }

    private var howStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            title("Put ShareMe in reach", "One-time setup, about ten seconds. Try it with this recipe.")
            VStack(alignment: .leading, spacing: 18) {
                TipRow(symbol: "square.and.arrow.up", title: "Tap Share", detail: "The same button is in Instagram, TikTok, YouTube and Safari. Some apps put it behind More or Share to.")
                TipRow(symbol: "ellipsis.circle", title: "Swipe the app row and tap More", detail: "Then Edit, and add ShareMe to your favorites.")
                TipRow(symbol: "checkmark.circle", title: "Choose ShareMe", detail: "That’s it. From now on it’s two taps.")
            }
            ShareLink(item: Self.practiceRecipe) {
                Label("Try It Now", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            if instagram.isAvailable {
                Divider()
                TipRow(symbol: "paperplane", title: "On Instagram, just send it",
                       detail: "Message a reel to ShareMe like you would to a friend. You never leave the app.")
                Button { connecting = true } label: {
                    Label(instagram.isConnected ? "Instagram Connected" : "Connect Instagram", systemImage: instagram.isConnected ? "checkmark" : "paperplane")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .sheet(isPresented: $connecting) { ConnectInstagramView() }
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            title("You’re all set", "Here’s how your library is arranged.")
            if !interests.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(interests) { MetaChip(symbol: $0.symbolName, text: $0.pluralName) }
                    }
                }
                .scrollClipDisabled()
            }
            VStack(alignment: .leading, spacing: 18) {
                if let tip = habit?.tip { TipRow(symbol: tip.symbol, title: tip.title, detail: tip.detail) }
                TipRow(symbol: "iphone", title: "Reading happens on your iPhone", detail: "No account needed.")
                TipRow(symbol: "infinity", title: "Saving is free and unlimited", detail: "Save as much as you like.")
            }
        }
    }

    private static let practiceRecipe = """
    One-pan lemon orzo

    Ingredients
    1 cup orzo
    2 cups chicken broth
    1 lemon, zested and juiced
    2 tbsp butter
    1/2 cup parmesan

    Method
    1. Melt the butter and toast the orzo for 2 minutes.
    2. Add the broth and simmer for 12 minutes.
    3. Stir in the lemon and parmesan.
    Serves 2 #recipe
    """
}

private struct ExampleRow: View {
    let category: ItemCategory
    let from: String
    let to: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: category.symbolName)
                .font(.title3)
                .foregroundStyle(category.tint)
                .frame(width: 44, height: 44)
                .background(category.tint.opacity(0.12), in: .rect(cornerRadius: Metrics.innerRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(from).font(.subheadline).foregroundStyle(.secondary)
                Text(to).font(.headline)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ChoiceRow: View {
    let title: String
    let symbol: String
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).foregroundStyle(tint).frame(width: 32)
                Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct TipRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
