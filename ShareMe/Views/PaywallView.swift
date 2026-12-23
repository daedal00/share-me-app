import SwiftData
import SwiftUI
import ShareMeKit

/// Why the paywall opened, so it can lead with what the person was trying to do. `saves` is the one time it opens by itself.
enum PaywallReason: String, Identifiable {
    case saves, settings, groceries, scaling, deepRead, suggestions

    var id: String { rawValue }

    var headline: String {
        switch self {
        case .groceries: return "One list for every recipe"
        case .scaling: return "Cook for any number"
        case .deepRead: return "Read more of what you save"
        case .suggestions: return "Just your saves"
        case .saves, .settings:
            switch AppConfig.interests.first {
            case .recipe: return "Cook what you save"
            case nil, .place, .product, .trip, .idea: return "Get more from what you save"
            }
        }
    }
}

/// What Pro adds. Only things that work in this build: Deep Read needs a server, so without one it isn't sold.
private struct ProFeature: Identifiable {
    let reason: PaywallReason
    let title: String
    let detail: String
    var id: String { title }

    @MainActor
    static func all(removesSuggestions: Bool) -> [ProFeature] {
        var features: [ProFeature] = []
        if Features.isOn(.groceries) {
            features.append(ProFeature(reason: .groceries, title: "Combined grocery list", detail: "One list for every recipe, added up and sorted by aisle."))
        }
        features.append(ProFeature(reason: .scaling, title: "Recipe scaling", detail: "Halve, double or triple any recipe."))
        if Features.isOn(.deepRead), AppConfig.hostedURL != nil {
            features.append(ProFeature(reason: .deepRead, title: "Automatic Deep Read",
                                       detail: "AI reads text that’s hard to follow, up to 300 posts a month. It asks before the first one."))
        }
        if removesSuggestions {
            features.append(ProFeature(reason: .suggestions, title: "No sponsored suggestions", detail: "No sponsored suggestions under your saves."))
        }
        return features
    }
}

/// The subscription screen. Follows Apple's rules for these: the amount charged is the largest price shown,
/// the trial's length and what follows it are spelled out, and it can always be closed.
struct PaywallView: View {
    let reason: PaywallReason
    @Environment(SuggestionStore.self) private var suggestions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(ProStore.self) private var store
    @State private var selected: ProPlan = .yearly

    private var offers: [PlanOffer] { [ProPlan.yearly, .monthly].compactMap { store.offers[$0] } }
    private var offer: PlanOffer? { store.offers[selected] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    let isLarge = typeSize.isAccessibilitySize
                    NameText(text: reason.headline, size: 46, line: 43)
                    // In large text the examples would fill the screen, and what it costs comes first.
                    if !isLarge { whatYouGet }
                    if store.isPro {
                        Label("You have \(AppInfo.name) Pro", systemImage: "checkmark").font(.headline).foregroundStyle(Color.done)
                    } else if offers.isEmpty {
                        unavailable
                    } else {
                        plans
                    }
                    if isLarge {
                        whatYouGet
                        if !store.isPro { LegalLinks() }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
            }
            .background(Color.page)
            .safeAreaInset(edge: .bottom) {
                if !store.isPro { footer.padding(.horizontal, 24).frame(maxWidth: .infinity).background(Color.page) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { BarIcon(symbol: "xmark", look: nil, isInSheet: true) }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("closePaywall")
                }
            }
            .task { await store.loadProducts() }
            .onAppear {
                // Seen after the fifth save, so it needn't come up by itself any more.
                if AppConfig.savesMade >= SalesMoment.saves, !store.offers.isEmpty { AppConfig.salesScreenShown = true }
            }
            .storeMessage(store)
        }
    }

    // MARK: Parts

    @ViewBuilder
    private var whatYouGet: some View {
        let features = ProFeature.all(removesSuggestions: suggestions.hasAny)
        switch reason {
        case .deepRead, .suggestions:
            VStack(spacing: 0) {
                // What they tapped goes first.
                ForEach(features.filter { $0.reason == reason } + features.filter { $0.reason != reason }) { TipRow(title: $0.title, detail: $0.detail) }
            }
        case .saves, .settings, .groceries, .scaling:
            VStack(alignment: .leading, spacing: 14) {
                let showsList = reason != .scaling && Features.isOn(.groceries)
                if !typeSize.isAccessibilitySize { if showsList { GroceryExample() } else { ScalingExample() } }
                Text(features.map { showsList && !typeSize.isAccessibilitySize && $0.reason == .groceries ? "Amounts added up and sorted by aisle." : $0.detail }.joined(separator: "\n")).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var plans: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ForEach(offers) { offer in
                PlanTile(offer: offer, isSelected: offer.plan == selected) { selected = offer.plan }
            }
        }
        .fixedSize(horizontal: false, vertical: true) // as tall as the taller one
        .sensoryFeedback(.selection, trigger: selected)
        VStack(alignment: .leading, spacing: 14) {
            if let days = offer?.trialDays, let price = offer?.price, let period = offer?.period {
                TrialTimeline(days: days, price: price, period: period)
            }
            Text("To cancel, open the Settings app, tap your name, then Subscriptions.\(offer?.trialDays == nil ? "" : " Cancel at least a day before the trial ends and you pay nothing.")")
                .font(.subheadline)
                .foregroundStyle(Color.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var unavailable: some View {
        HStack(spacing: 10) {
            if store.isLoading {
                ProgressView()
                Text("Loading prices…")
            } else {
                Text("Prices aren’t available right now.")
                Button("Try Again") { Task { await store.loadProducts() } }.buttonStyle(WordButtonStyle(fills: false))
            }
        }
        .font(.callout)
        .foregroundStyle(Color.inkSecondary)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if let offer {
                Button {
                    Task { if await store.purchase(offer.plan) { dismiss() } }
                } label: {
                    ActionLabel(store.isPurchasing ? "Waiting for the App Store…" : offer.trialDays == nil ? "Subscribe" : "Start Free Trial",
                                isBusy: store.isPurchasing, spinner: .white)
                }
                .buttonStyle(ActionButtonStyle(kind: .main, height: typeSize.isAccessibilitySize ? 64 : 56))
                .busy(store.isPurchasing)
                .accessibilityIdentifier("purchaseButton")
                Text(offer.terms)
                    .font(.footnote)
                    .foregroundStyle(Color.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            // In large text only what's needed to decide stays in reach. The links are at the end of the page.
            if typeSize.isAccessibilitySize { Color.clear.frame(height: 6) } else { LegalLinks() }
        }
        .padding(.top, 10)
        .frame(maxWidth: Metrics.textWidth)
        // It would cover the plans in the very largest sizes, which show the price too.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

// MARK: - What it does, shown

/// The start of a combined list: their own, once two recipes are on it, or an example.
private struct GroceryExample: View {
    @Query(sort: \GroceryEntry.createdAt) private var entries: [GroceryEntry]

    private struct Line: Identifiable {
        let amount: String
        let name: String
        let source: String
        var id: String { name }
    }

    private static let example = [Line(amount: "1¼ cups", name: "Butter", source: "Orzo + cookies"),
                                  Line(amount: "1", name: "Lemon", source: "Orzo"), Line(amount: "2", name: "Eggs", source: "Cookies")]

    private var lines: [Line] {
        let open = entries.filter { !$0.isChecked && $0.recipeID != nil }
        guard Set(open.map(\.recipeID)).count > 1 else { return Self.example }
        let titles = Dictionary(open.map { ($0.id, ShortTitle.make($0.recipeTitle ?? "")) }, uniquingKeysWith: { first, _ in first })
        let lines = GroceryList.rows(from: open.map { GroceryList.Entry(id: $0.id, text: $0.text) }).map { row in
            let recipes = Set(row.entryIDs.compactMap { titles[$0] })
            return (count: recipes.count, line: Line(amount: row.amount ?? "", name: row.title, source: recipes.count > 1 ? "\(recipes.count) recipes" : recipes.first ?? ""))
        }
        // The ones that were added up say the most.
        return (lines.filter { $0.count > 1 } + lines.filter { $0.count <= 1 }).prefix(3).map(\.line)
    }

    var body: some View {
        let lines = lines
        PaperList {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                PaperRow(amount: line.amount, name: line.name, note: line.source, isLast: index == lines.count - 1)
            }
        }
    }
}

private struct ScalingExample: View {
    var body: some View {
        PaperList {
            PaperRow(amount: "1 cup", name: "Orzo", note: "Serves 2", isLast: false)
            PaperRow(amount: "2 cups", name: "Orzo", note: "Serves 4", isLast: true)
        }
    }
}

private struct PaperList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .foregroundStyle(Color(hex: Paper.lemon.ink))
            .background(Color(hex: Paper.lemon.color), in: .rect(cornerRadius: 18, style: .continuous))
    }
}

private struct PaperRow: View {
    let amount: String
    let name: String
    let note: String
    let isLast: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(amount).fontWeight(.semibold).frame(width: typeSize.isAccessibilitySize ? nil : 72, alignment: .leading)
            Text(name).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(note).font(.subheadline).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .overlay(alignment: .bottom) {
            if !isLast { Color(hex: Paper.lemon.ink).opacity(0.25).frame(height: 1) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Prices

extension PlanOffer {
    var terms: String {
        let renewal = "\(price) per \(period), renews automatically until you cancel in Settings."
        guard let trialDays else { return renewal }
        return "\(trialDays) days free, then \(renewal)"
    }
}

/// Shown once, right after the first paywall is closed, and only while its own switch is on. No countdown and no wheel to spin: the price is real,
/// it renews at the same price, and "only once" is literally how it works.
struct WelcomeOfferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProStore.self) private var store

    private var saving: Int? {
        guard let yearly = store.offers[.yearly]?.amount, let welcome = store.offers[.welcome]?.amount, yearly > welcome else { return nil }
        return Int((NSDecimalNumber(decimal: (yearly - welcome) / yearly).doubleValue * 100).rounded(.down))
    }

    var body: some View {
        if let offer = store.offers[.welcome] {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageTitle("A welcome price", saving.map { "\(AppInfo.name) Pro for \($0)% less than the regular yearly plan, for as long as you stay subscribed. We only offer this once." }
                              ?? "We only offer this once.")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(offer.price) per \(offer.period)").font(.title.bold())
                        if let regular = store.offers[.yearly]?.price {
                            Text("Regular price \(regular) per year").font(.subheadline).foregroundStyle(Color.inkSecondary)
                        }
                    }
                    VStack(spacing: 10) {
                        Button("Subscribe") { Task { if await store.purchase(.welcome) { dismiss() } } }
                            .buttonStyle(.main)
                            .busy(store.isPurchasing)
                        Button("No Thanks") { dismiss() }
                            .buttonStyle(.quiet)
                            .accessibilityIdentifier("declineOffer")
                    }
                    Text("No free trial. \(offer.terms) To cancel, open the Settings app, tap your name, then Subscriptions.")
                        .font(.footnote)
                        .foregroundStyle(Color.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LegalLinks().frame(maxWidth: .infinity)
                }
                .padding(24)
                .padding(.top, 8)
                .frame(maxWidth: Metrics.textWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .storeMessage(store)
        }
    }
}

private struct PlanTile: View {
    let offer: PlanOffer
    let isSelected: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize: CGFloat = 40

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(offer.plan == .monthly ? "Monthly" : "Yearly").font(.headline)
                    Spacer(minLength: 4)
                    CheckCircle(isOn: isSelected, size: 24)
                }
                // What's charged is larger than anything else about the price, as Apple asks.
                Text(offer.price).font(.name(priceSize)).lineLimit(1).minimumScaleFactor(0.6).padding(.top, 4)
                Text("a \(offer.period)").font(.subheadline)
                if let monthly = offer.monthlyEquivalent {
                    Text("\(monthly) a month").font(.subheadline).foregroundStyle(Color.inkSecondary)
                }
                if let trialDays = offer.trialDays {
                    Text("\(trialDays) days free first").font(.subheadline.weight(.semibold)).padding(.top, 6)
                }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(Color.ink)
        }
        .buttonStyle(TileStyle(isSelected: isSelected))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What happens when, so nobody is surprised by the charge.
private struct TrialTimeline: View {
    let days: Int
    let price: String
    let period: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Today", "Everything in Pro is on. You pay nothing.")
            if days > TrialReminder.daysBefore {
                row("Day \(days - TrialReminder.daysBefore)", "We remind you, if you allow notifications.")
            }
            row("Day \(days)", "You’re charged \(price) for the \(period), unless you’ve cancelled.")
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(title).fontWeight(.semibold).frame(minWidth: 56, alignment: .leading)
            Text(detail).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private struct LegalLinks: View {
    @Environment(ProStore.self) private var store

    var body: some View {
        ActionRow {
            Button("Restore Purchases") { Task { await store.restore() } }.frame(minWidth: 44, minHeight: 44)
            Link("Terms", destination: AppConfig.termsURL).frame(minWidth: 44, minHeight: 44)
            if let privacy = AppConfig.privacyURL { Link("Privacy", destination: privacy).frame(minWidth: 44, minHeight: 44) }
        }
        .buttonStyle(FadeStyle())
        .font(.footnote)
        .foregroundStyle(Color.ink)
    }
}

private extension View {
    func storeMessage(_ store: ProStore) -> some View {
        alert("\(AppInfo.name) Pro", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }
}
