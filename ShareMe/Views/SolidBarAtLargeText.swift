import SwiftUI

/// Large rows slide under the bar's title and Cancel, so there it's solid, as on the share sheet.
struct SolidBarAtLargeText: ViewModifier {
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
