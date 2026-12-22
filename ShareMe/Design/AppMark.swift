import SwiftUI

/// A play button with a bite out of it, drawn like the app icon's.
struct AppMark: Shape {
    private static let bites: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [(650, 250, 150), (512, 268, 72), (560, 372, 72), (672, 412, 72)]

    private static let mark: Path = {
        var triangle = Path()
        triangle.addLines([CGPoint(x: 290, y: 300), CGPoint(x: 290, y: 724), CGPoint(x: 690, y: 512)])
        triangle.closeSubpath()
        let rounded = triangle.union(triangle.strokedPath(StrokeStyle(lineWidth: 170, lineCap: .round, lineJoin: .round)))
        return bites.reduce(rounded) { path, bite in
            path.subtracting(Path(ellipseIn: CGRect(x: bite.x - bite.radius, y: bite.y - bite.radius, width: bite.radius * 2, height: bite.radius * 2)))
        }
    }()

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 1024
        return Self.mark.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}
