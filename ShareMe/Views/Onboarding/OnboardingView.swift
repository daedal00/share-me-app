import SwiftUI
import ShareMeKit

/// First launch: a few quick questions that change how the app is set up, then a chance to try the share sheet.
/// Everything can be skipped, and every answer is used.
struct OnboardingView: View {
    var onFinish: () -> Void
    @Environment(InstagramInbox.self) private var instagram
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

        /// The tip that fits how they already work.
        var tip: (title: String, detail: String) {
            switch self {
            case .saved: return ("Search looks inside", "By name, ingredient, city, store or anything in the text you saved.")
            case .screenshots: return ("Screenshots work too", "Share one from Photos, or add it with the + button, and \(AppInfo.name) reads the text.")
            case .messages: return ("Add a note as you save", "The share sheet has a line for why you saved it.")
            case .forget: return ("The newest is always on top", "Your library is grouped by when you saved things.")
            }
        }
    }

    @State private var step: Step = .welcome
    @State private var interests: [ItemCategory] = []
    @State private var habit: Habit?

    var body: some View {
        Group {
            if step == .welcome {
                WelcomeStep(onStart: { move(1) }, onSkip: finish).transition(.opacity)
            } else {
                questions
            }
        }
        .background(Color.page)
        .sensoryFeedback(.selection, trigger: interests)
        .sensoryFeedback(.selection, trigger: habit)
        .sheet(isPresented: $connecting) { ConnectInstagramView() }
    }

    // MARK: Frame

    private var questions: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                content
                    .padding(.horizontal, Metrics.margin)
                    .padding(.vertical, 16)
                    .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .id(step)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Button { move(-1) } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(FadeStyle())
            .accessibilityLabel("Back")
            ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                .tint(Color.ink)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Button("Skip", action: finish)
                .buttonStyle(WordButtonStyle(color: .ink, fills: false))
                .opacity(step == .ready ? 0 : 1)
                .disabled(step == .ready)
                .accessibilityHidden(step == .ready)
                .accessibilityIdentifier("skipOnboarding")
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 12)
    }

    private var footer: some View {
        Button {
            if step == .ready { finish() } else { move(1) }
        } label: {
            Text(step == .ready ? "Open My Library" : "Continue")
        }
        .buttonStyle(.main)
        .disabled((step == .interests && interests.isEmpty) || (step == .habit && habit == nil))
        .accessibilityIdentifier("onboardingContinue")
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 12)
        .frame(maxWidth: Metrics.textWidth)
    }

    private func move(_ offset: Int) {
        guard let next = Step(rawValue: step.rawValue + offset) else { return }
        withAnimation(.smooth(duration: reduceMotion ? 0.2 : 0.35)) { step = next }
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
        case .welcome: EmptyView()
        case .interests: interestsStep
        case .habit: habitStep
        case .how: howStep
        case .ready: readyStep
        }
    }

    private var interestsStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle("What do you save most?", "Pick any. These come first in your library.")
            VStack(spacing: 0) {
                ForEach(ItemCategory.allCases) { category in
                    ChoiceRow(title: category == .product ? "Things to buy" : category.pluralName, isSelected: interests.contains(category)) {
                        if let index = interests.firstIndex(of: category) { interests.remove(at: index) } else { interests.append(category) }
                    }
                }
            }
        }
    }

    private var habitStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle("What happens to them now?", "We’ll show you the part of \(AppInfo.name) that helps most.")
            VStack(spacing: 0) {
                ForEach(Habit.allCases) { option in
                    ChoiceRow(title: option.rawValue, isSelected: habit == option) { habit = option }
                }
            }
        }
    }

    private var howStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle("Put \(AppInfo.name) in reach", "One-time setup, about ten seconds. Try it with this recipe.")
            VStack(spacing: 0) {
                TipRow(number: 1, title: "Tap Share", detail: "The button is in Instagram, TikTok, YouTube and Safari. Some apps put it behind More or Share to.")
                TipRow(number: 2, title: "Swipe the app row and tap More", detail: "Then Edit, and add \(AppInfo.name) to your favorites.")
                TipRow(number: 3, title: "Choose \(AppInfo.name)", detail: "The post is saved.")
                TipRow(number: 4, title: "Add its text", detail: "Often only the link comes across. Add a screenshot of the caption, or paste it, to get the ingredients and steps.")
            }
            ShareLink(item: PracticeRecipe.text) { ActionLabel("Try It Now", symbol: "square.and.arrow.up") }
            .buttonStyle(.quiet)
            .accessibilityLabel("Try It Now")
            if instagram.isAvailable {
                Button { connecting = true } label: {
                    OptionLabel(text: instagram.isConnected ? "Instagram Connected" : "Connect Instagram", symbol: instagram.isConnected ? "checkmark" : "paperplane")
                }
                .buttonStyle(.option)
                .padding(.top, -10)
            }
        }
    }

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle("You’re all set", interests.isEmpty ? "Here’s what to know." : "\(interests.map(\.pluralName).formatted(.list(type: .and))) come first in your library.")
            VStack(spacing: 0) {
                if let tip = habit?.tip { TipRow(title: tip.title, detail: tip.detail) }
                TipRow(title: "Reading happens on your iPhone", detail: "No account needed.")
                TipRow(title: "Saving is free and unlimited", detail: "Save as much as you like.")
            }
        }
    }
}

// MARK: - The first screen

/// What saves turn into, and one line about how.
private struct WelcomeStep: View {
    let onStart: () -> Void
    let onSkip: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                ScrollView {
                    ExampleCovers().frame(height: 300).padding(.horizontal, 16)
                    words
                }
                buttons
            }
        } else {
            VStack(spacing: 0) {
                // Gives way first on a small phone.
                ExampleCovers().frame(minHeight: 120, maxHeight: 456).padding(.horizontal, 16).layoutPriority(1)
                words
                Spacer(minLength: 0)
                buttons
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            NameText(text: "You saved it.\nNow make it.", size: 56, line: 52, tracking: -1.2, spoken: "You saved it. Now make it.")
            Text("Save a post and add its text with a screenshot or a paste. Get ingredients, steps and tonight’s dinner.")
                .foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: Metrics.textWidth, alignment: .leading)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Button("Get Started", action: onStart)
                .buttonStyle(.main)
                .accessibilityIdentifier("onboardingContinue")
            Button("Skip", action: onSkip)
                .buttonStyle(WordButtonStyle(color: .ink))
                .accessibilityIdentifier("skipOnboarding")
        }
        .padding(.horizontal, Metrics.margin)
        .frame(maxWidth: Metrics.textWidth)
    }
}

/// Covers as the library draws them, for things nobody owns a picture of.
private struct ExampleCovers: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    private struct Example {
        let glance: Glance
        let category: ItemCategory
        let city: String?

        init(_ category: ItemCategory, _ title: String, city: String? = nil, _ details: ItemDetails) {
            glance = Glance(ParsedItem(category: category, title: title, platform: .web, details: details))
            self.category = category
            self.city = city
        }
    }

    private static let orzo = Example(.recipe, "Lemon orzo", ItemDetails(recipe: RecipeDetails(ingredients: ["1 cup orzo", "1 lemon", "2 tbsp butter", "1/2 cup parmesan", "basil"])))
    private static let mug = Example(.product, "Stoneware mug", ItemDetails(product: ProductDetails(price: "$28", store: "Etsy")))
    private static let cafe = Example(.place, "Café", city: "Brooklyn", ItemDetails(place: PlaceDetails(city: "Brooklyn", latitude: 40.7160, longitude: -73.9647)))
    private static let coast = Example(.trip, "Pacific coast", ItemDetails(trip: TripDetails(stops: ["San Francisco", "Big Sur", "Los Angeles"])))
    private static let burrata = Example(.recipe, "Tomatoes and burrata", ItemDetails(recipe: RecipeDetails(ingredients: ["4 tomatoes", "1 burrata", "basil"])))
    private static let mapID = UUID(uuidString: "5A3E1B52-6C0F-4B7E-9D51-2F1C7A0E8D11")!

    var body: some View {
        GeometryReader { proxy in
            // Heights as drawn, with the gaps between them.
            let scale = (proxy.size.height - 24) / 432
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    cover(Self.orzo, 0, height: 222 * scale, textScale: scale)
                    cover(Self.mug, 2, height: 222 * scale, textScale: scale)
                }
                VStack(spacing: 12) {
                    cover(Self.cafe, 1, height: 170 * scale, textScale: scale)
                    cover(Self.coast, 3, height: 130 * scale, textScale: scale * 0.85)
                    cover(Self.burrata, 4, height: 132 * scale, textScale: scale * 0.95)
                }
            }
        }
        .frame(maxWidth: Metrics.textWidth)
        .accessibilityHidden(true)
        .onAppear { isShown = true }
    }

    private func cover(_ example: Example, _ order: Int, height: CGFloat, textScale: CGFloat) -> some View {
        WordCover(glance: example.glance, scale: textScale, id: Self.mapID, category: example.category, city: example.city)
            .frame(maxWidth: .infinity)
            .frame(height: max(height, 0))
            .clipShape(.rect(cornerRadius: Metrics.coverRadius, style: .continuous))
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 24)
            .animation(.spring(duration: 0.5).delay(reduceMotion ? 0 : Double(order) * 0.06), value: isShown)
    }
}

// MARK: - Shared with other setup screens

struct PageTitle: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NameText(text: title, size: 46, line: 43)
            Text(detail).foregroundStyle(Color.inkSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One thing to know, or one step of several.
struct TipRow: View {
    var number: Int?
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let number {
                Text("\(number)").font(.display(.title2)).foregroundStyle(Color.accentText).frame(minWidth: 32, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}
