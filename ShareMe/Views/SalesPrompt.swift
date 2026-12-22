import SwiftUI
import ShareMeKit

/// When the library last scrolled. Not observed, so it can change on every frame.
final class Movement {
    var last = Date.distantPast
}

/// The one time the sales screen comes up by itself: after the fifth save, on a library that's just sitting there.
struct SalesPrompt: ViewModifier {
    let isIdle: Bool
    let movement: Movement
    @Binding var paywall: PaywallReason?
    @Environment(ProStore.self) private var store
    @State private var showingWelcomeOffer = false

    private static let quiet: TimeInterval = 1.5

    private var isDue: Bool {
        SalesMoment.isDue(saves: AppConfig.savesMade, wasShown: AppConfig.salesScreenShown, isForSale: Features.isOn(.pro),
                          hasPro: store.isPro, hasPrices: !store.offers.isEmpty)
    }

    func body(content: Content) -> some View {
        content
            .task(id: isIdle && isDue) {
                guard isIdle, isDue, paywall == nil, !showingWelcomeOffer else { return }
                // Doing anything else in the meantime cancels this, and scrolling starts it over.
                repeat { try? await Task.sleep(for: .seconds(Self.quiet)) } while !Task.isCancelled && Date.now.timeIntervalSince(movement.last) < Self.quiet
                guard !Task.isCancelled else { return }
                AppConfig.salesScreenShown = true
                paywall = .saves
            }
            .task {
                if AppConfig.hasArgument("-showPaywall") { paywall = .settings }
            }
            .sheet(item: $paywall, onDismiss: offerWelcomePrice) { PaywallView(reason: $0) }
            .sheet(isPresented: $showingWelcomeOffer) {
                WelcomeOfferView()
                    .presentationDetents([.fraction(0.65), .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color.page)
            }
    }

    private func offerWelcomePrice() {
        guard Features.isOn(.pro), Features.isOn(.welcomeOffer), !store.isPro, store.offers[.welcome] != nil, !AppConfig.welcomeOfferShown else { return }
        AppConfig.welcomeOfferShown = true
        showingWelcomeOffer = true
    }
}
