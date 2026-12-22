import SwiftUI

/// A cover's outline, with a bite out of the corner once the save is done.
struct BittenShape: Shape {
    /// 0 is whole, 1 is a full bite.
    var amount: CGFloat
    var cornerRadius: CGFloat = Metrics.coverRadius

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    /// Where the teeth met, left and down from the top right corner of a cover 171 wide.
    private static let bite: [CGPoint] = [CGPoint(x: 66, y: 0), CGPoint(x: 53, y: 19), CGPoint(x: 45, y: 41), CGPoint(x: 23, y: 54), CGPoint(x: 0, y: 68)]

    func path(in rect: CGRect) -> Path {
        let outline = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        guard amount > 0.01 else { return outline }
        let scale = min(max(rect.width / 171, 0.5), 1.2) * amount
        let points = Self.bite.map { CGPoint(x: rect.maxX - $0.x * scale, y: rect.minY + $0.y * scale) }
        var corner = Path()
        corner.addLines([CGPoint(x: rect.maxX, y: rect.minY)] + points)
        corner.closeSubpath()
        var result = outline.subtracting(corner)
        for (start, end) in zip(points, points.dropFirst()) {
            let radius = hypot(end.x - start.x, end.y - start.y) / 2
            let center = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            result = result.subtracting(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)))
        }
        return result
    }
}
