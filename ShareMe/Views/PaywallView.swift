import SwiftUI
import ShareMeKit

/// Why the paywall opened, so it can lead with what the person was trying to do.
enum PaywallReason: String, Identifiable {
    case onboarding, settings, groceries, scaling, deepRead, suggestions

    var id: String { rawValue }

    var headline: String {
        switch self {
        case .groceries: return "One list for every recipe"
        case .scaling: return "Cook for any number"
        case .deepRead: return "Read more of what you save"
        case .suggestions: return "Just your saves"
        case .onboarding, .settings:
            switch AppConfig.interests.first {
            case .recipe: return "Cook what you save"
            case nil, .place, .product, .trip, .idea: return "Get more from what you save"
            }
        }
    }
}

struct ProFeature: Identifiable {
    let symbol: String
    let title: String
    let detail: String
    var id: String { title }

    /// Only things that work in this build. Deep Read needs a server, so without one it isn't sold.
    @MainActor
    static func all(removesSuggestions: Bool) -> [ProFeature] {
        var features = [
            ProFeature(symbol: "person.2", title: "Recipe scaling", detail: "Halve, double or triple the ingredients."),
        ]
        if Features.isOn(.groceries) {
            features.insert(
            ProFeature(symbol: "cart", title: "Combined grocery list", detail: "Add several recipes. Amounts are totaled and sorted by aisle."), at: 0)
        }
        if Features.isOn(.deepRead), AppConfig.hostedURL != nil {
            features.append(ProFeature(symbol: "text.viewfinder", title: "Automatic Deep Read",
                                       detail: "Posts with messy captions are sorted out for you by AI, up to 300 a month. It asks before the first one."))
        }
        if removesSuggestions {
            features.append(ProFeature(symbol: "xmark.circle", title: "No sponsored suggestions", detail: "Only the things you saved."))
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
    @Environment(ProStore.self) private var store
    @State private var selected: ProPlan = .yearly

    private var offers: [PlanOffer] { [ProPlan.yearly, .monthly].compactMap { store.offers[$0] } }
    private var offer: PlanOffer? { store.offers[selected] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ShareMe Pro")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.tint)
                        Text(reason.headline)
                            .font(.display(.largeTitle))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(ProFeature.all(removesSuggestions: suggestions.hasAny)) { feature in
                            FeatureRow(feature: feature)
                        }
                    }

                    if store.isPro {
                        Label("You have ShareMe Pro", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.green)
                    } else if offers.isEmpty {
                        unavailable
                    } else {
                        VStack(spacing: 10) {
                            ForEach(offers) { offer in
                                PlanCard(offer: offer, isSelected: offer.plan == selected) { selected = offer.plan }
                            }
                        }
                        .sensoryFeedback(.selection, trigger: selected)
                        if let days = offer?.trialDays, let price = offer?.price {
                            TrialTimeline(days: days, price: price)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: selected)
            }
            .background(Color.page)
            .safeAreaInset(edge: .bottom) { if !store.isPro { footer } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("closePaywall")
                }
            }
            .task { await store.loadProducts() }
            .storeMessage(store)
        }
    }

    private var unavailable: some View {
        HStack(spacing: 10) {
            if store.isLoading {
                ProgressView()
                Text("Loading prices…")
            } else {
                Text("Prices aren’t available right now.")
                Button("Try Again") { Task { await store.loadProducts() } }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let offer {
                Button {
                    Task { if await store.purchase(offer.plan) { dismiss() } }
                } label: {
                    Group {
                        if store.isPurchasing { ProgressView() } else { Text(offer.trialDays == nil ? "Subscribe" : "Start Free Trial") }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.isPurchasing)
                .accessibilityIdentifier("purchaseButton")

                Text(offer.terms)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LegalLinks()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

extension PlanOffer {
    var terms: String {
        let renewal = "\(price) per \(period), renews automatically until you cancel in Settings."
        guard let trialDays else { return renewal }
        return "\(trialDays) days free, then \(renewal)"
    }
}

/// Shown once, right after the first paywall is closed. No countdown and no wheel to spin: the price is real,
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
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Text("A welcome price")
                        .font(.display(.title))
                    Text(saving.map { "ShareMe Pro for \($0)% less than the regular yearly plan, for as long as you stay subscribed. We only offer this once." }
                         ?? "We only offer this once.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 28)

                VStack(spacing: 2) {
                    Text("\(offer.price) per \(offer.period)")
                        .font(.system(.largeTitle, weight: .bold))
                    if let regular = store.offers[.yearly]?.price {
                        Text("Regular price \(regular) per year").font(.footnote).foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 10) {
                    Button {
                        Task { if await store.purchase(.welcome) { dismiss() } }
                    } label: {
                        Text("Subscribe").font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.isPurchasing)

                    Button("No Thanks") { dismiss() }
                        .font(.headline)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("declineOffer")
                }

                VStack(spacing: 10) {
                    Text("No free trial. \(offer.terms)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    LegalLinks()
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .storeMessage(store)
        }
    }
}

private struct FeatureRow: View {
    let feature: ProFeature

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: feature.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.headline)
                Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlanCard: View {
    let offer: PlanOffer
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.plan == .monthly ? "Monthly" : "Yearly").font(.subheadline.weight(.medium))
                    if let trialDays = offer.trialDays {
                        Text("\(trialDays) days free first").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(offer.price) / \(offer.period)").font(.title3.weight(.semibold))
                    if let monthly = offer.monthlyEquivalent {
                        Text("\(monthly) a month").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(Color.panel, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What happens when, so nobody is surprised by the charge.
private struct TrialTimeline: View {
    let days: Int
    let price: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("lock.open", "Today", "Everything in Pro is on. You pay nothing.", last: false)
            if days > TrialReminder.daysBefore {
                row("bell", "Day \(days - TrialReminder.daysBefore)", "We remind you, if you allow notifications.", last: false)
            }
            row("creditcard", "Day \(days)", "You’re charged \(price) for the year, unless you’ve cancelled.", last: true)
        }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(.tint).frame(width: 34, height: 24)
                if !last { Capsule().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, last ? 0 : 18)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct LegalLinks: View {
    @Environment(ProStore.self) private var store

    var body: some View {
        HStack(spacing: 18) {
            Button("Restore Purchases") { Task { await store.restore() } }
            Link("Terms", destination: AppConfig.termsURL)
            if let privacy = AppConfig.privacyURL { Link("Privacy", destination: privacy) }
        }
        .font(.footnote)
    }
}

private extension View {
    func storeMessage(_ store: ProStore) -> some View {
        alert("ShareMe Pro", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }
}
