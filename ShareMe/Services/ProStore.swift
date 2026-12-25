import Foundation
import ShareMeKit
import StoreKit

enum ProPlan: String, CaseIterable, Identifiable {
    case yearly = "shareme.pro.yearly"
    case monthly = "shareme.pro.monthly"
    /// A lower yearly price, offered once while its switch is on. It renews at the same price.
    case welcome = "shareme.pro.yearly.welcome"

    var id: String { rawValue }
}

/// What the paywall shows for a plan. Every price comes from the App Store, already in the customer's currency.
struct PlanOffer: Identifiable, Equatable {
    let plan: ProPlan
    let price: String
    let amount: Decimal
    /// "year" or "month"
    let period: String
    let monthlyEquivalent: String?
    /// Nil when there is no trial or this customer already used it.
    let trialDays: Int?

    var id: ProPlan { plan }
}

/// Olmi Pro: products, purchases and entitlement, all through StoreKit 2.
@MainActor
@Observable
final class ProStore {
    private(set) var isPro = false
    private(set) var offers: [ProPlan: PlanOffer] = [:]
    private(set) var isLoading = false
    private(set) var isPurchasing = false
    var message: String?

    /// Whether paid features can be used: the App Store says they paid, or our own service says Pro isn't on sale.
    /// Then there's no way to pay, so nothing is locked.
    var unlocksEverything: Bool { isPro || !Features.isOn(.pro) }

    private var products: [ProPlan: Product] = [:]
    private var updates: Task<Void, Never>?

    init() {
        if AppConfig.hasArgument("-forcePro") { isPro = true }
        if AppConfig.hasArgument("-samplePrices") { offers = Self.sampleOffers }
        updates = Task { [weak self] in
            // Renewals, refunds, Ask to Buy approvals and purchases on other devices.
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
        Task {
            await refresh()
            await loadProducts()
        }
    }

    /// The App Store is only asked while Pro is on sale.
    func loadProducts() async {
        guard Features.isOn(.pro), products.isEmpty, !isLoading, !AppConfig.hasArgument("-samplePrices") else { return }
        isLoading = true
        defer { isLoading = false }
        guard let loaded = try? await Product.products(for: ProPlan.allCases.map(\.rawValue)) else { return }
        for product in loaded {
            guard let plan = ProPlan(rawValue: product.id), let subscription = product.subscription else { continue }
            products[plan] = product
            var trial: Int?
            if let intro = subscription.introductoryOffer, intro.paymentMode == .freeTrial, await subscription.isEligibleForIntroOffer {
                trial = intro.period.days * intro.periodCount
            }
            let yearly = subscription.subscriptionPeriod.unit == .year
            offers[plan] = PlanOffer(plan: plan, price: product.displayPrice, amount: product.price, period: yearly ? "year" : "month",
                                     monthlyEquivalent: yearly ? (product.price / 12).formatted(product.priceFormatStyle) : nil,
                                     trialDays: trial)
        }
    }

    /// Returns true when the purchase went through.
    func purchase(_ plan: ProPlan) async -> Bool {
        guard let product = products[plan], !isPurchasing else { return false }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refresh()
                if let days = offers[plan]?.trialDays { await TrialReminder.schedule(trialDays: days) }
                return isPro
            case .success(.unverified):
                message = "The App Store couldn’t verify this purchase. You haven’t been given Pro; please try again."
            case .pending:
                message = "Waiting for approval. Pro turns on as soon as the purchase is approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "The purchase didn’t go through. \(error.localizedDescription)"
        }
        return false
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await refresh()
            message = isPro ? "\(AppInfo.name) Pro is back." : "No \(AppInfo.name) Pro subscription was found for this Apple Account."
        } catch StoreKitError.userCancelled {
            // Nothing to say.
        } catch {
            message = "Couldn’t reach the App Store. Please try again."
        }
    }

    func refresh() async {
        if AppConfig.hasArgument("-forcePro") { return }
        var active: Transaction?
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, ProPlan(rawValue: transaction.productID) != nil,
               transaction.revocationDate == nil {
                active = transaction
            }
        }
        isPro = active != nil
        if let active, let status = await active.subscriptionStatus, case .verified(let renewal) = status.renewalInfo, !renewal.willAutoRenew {
            // Already cancelled: a "your trial is ending" nudge would only confuse.
            TrialReminder.cancel()
        } else if active == nil {
            TrialReminder.cancel()
        }
    }

    /// Apple-signed records the ShareMe server checks. No account, email or device ID is involved.
    func proofs() async throws -> (app: String, pro: String?) {
        let app = try await AppTransaction.shared.jwsRepresentation
        var pro: String?
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, ProPlan(rawValue: transaction.productID) != nil {
                pro = entitlement.jwsRepresentation
            }
        }
        return (app, pro)
    }

    private static let sampleOffers: [ProPlan: PlanOffer] = [
        .yearly: PlanOffer(plan: .yearly, price: "$29.99", amount: 29.99, period: "year", monthlyEquivalent: "$2.50", trialDays: 7),
        .monthly: PlanOffer(plan: .monthly, price: "$4.99", amount: 4.99, period: "month", monthlyEquivalent: nil, trialDays: nil),
        .welcome: PlanOffer(plan: .welcome, price: "$19.99", amount: 19.99, period: "year", monthlyEquivalent: "$1.67", trialDays: nil),
    ]
}

private extension Product.SubscriptionPeriod {
    var days: Int {
        switch unit {
        case .day: return value
        case .week: return value * 7
        case .month: return value * 30
        case .year: return value * 365
        @unknown default: return value
        }
    }
}
