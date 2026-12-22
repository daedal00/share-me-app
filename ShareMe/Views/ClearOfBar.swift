import SwiftUI

/// The words, buttons and page dots of a hero on Home, one under the other and resting on its bottom edge.
/// The buttons never start out under the floating bar: they're above it, or if they don't fit there, below the screen.
struct ClearOfBar: Layout {
    /// From the top of the screen to the top of this.
    let top: CGFloat
    let screen: Viewport

    private static let spacing: CGFloat = 18

    /// Where the buttons have to end to be above the bar.
    private var limit: CGFloat { screen.height - screen.bottomInset - HomeBar.height - 8 - top }

    private struct Rows {
        let words: CGFloat
        let buttons: CGFloat
        /// With the space above them.
        let dots: CGFloat

        var tail: CGFloat { buttons + dots }
        var buttonsStart: CGFloat { words + ClearOfBar.spacing }
    }

    private func measure(_ subviews: Subviews, _ width: CGFloat?) -> Rows {
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return Rows(words: heights[0], buttons: heights[1], dots: heights.count > 2 ? Self.spacing + heights[2] : 0)
    }

    /// The first place at or below the end of the words where the buttons can be. `wanted` if that's fine.
    private func buttonsStart(_ rows: Rows, wanted: CGFloat) -> CGFloat {
        let belowScreen = screen.height - top + 8
        if wanted + rows.buttons <= limit || wanted >= belowScreen { return wanted }
        let above = limit - rows.buttons
        return above >= rows.buttonsStart ? above : belowScreen
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = measure(subviews, proposal.width)
        let needed = buttonsStart(rows, wanted: rows.buttonsStart) + rows.tail
        let offered = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: max(needed, offered))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = measure(subviews, bounds.width)
        let wanted = bounds.height - rows.tail
        let start = buttonsStart(rows, wanted: wanted)
        // Down to the buttons, except when those had to go below the screen: then the words stay up where they show.
        let words = start > wanted || start >= screen.height - top ? rows.words : start - Self.spacing
        func place(_ index: Int, _ y: CGFloat, _ height: CGFloat) {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), proposal: ProposedViewSize(width: bounds.width, height: height))
        }
        place(0, 0, words)
        place(1, start, rows.buttons)
        if subviews.count > 2 { place(2, start + rows.buttons + Self.spacing, rows.dots - Self.spacing) }
    }
}
