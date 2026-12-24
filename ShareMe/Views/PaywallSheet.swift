import SwiftUI
import ShareMeKit

extension View {
    /// The sales screen, for a tap on something in Pro. It never opens by itself.
    func paywallSheet(_ reason: Binding<PaywallReason?>) -> some View { modifier(PaywallSheet(reason: reason)) }
}

private struct PaywallSheet: ViewModifier {
    @Binding var reason: PaywallReason?
    @Environment(ProStore.self) private var store
    @State private var showingWelcomeOffer = false

    func body(content: Content) -> some View {
        content
            .sheet(item: $reason, onDismiss: offerWelcomePrice) { PaywallView(reason: $0) }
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
