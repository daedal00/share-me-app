import SwiftUI

/// Olmi the seal, for places where there's nothing of the person's own to look at yet. A decoration: VoiceOver skips it.
struct OlmiSeal: View {
    enum Pose {
        /// Out of the water with something to keep. A blank card, because it could be anything.
        case holding
        /// Only the head, for when there's nothing to hold.
        case looking
        /// Only the head, cut off straight at the bottom, to put behind an edge.
        case peeking
    }

    let pose: Pose
    let width: CGFloat
    /// Comes up once, when it first appears. With Reduce Motion it's simply there.
    var popsUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false

    /// Where the water is, in the drawing's own units.
    private var level: CGFloat { pose == .holding ? 868 : 660 }
    /// Part of the pool lies in front of the seal.
    private var height: CGFloat { pose == .peeking ? level : level + 70 }

    var body: some View {
        let scale = width / OlmiDrawing.side
        let isDown = popsUp && !isUp && !reduceMotion
        ZStack(alignment: .top) {
            if pose != .peeking {
                Ellipse().fill(Color(light: 0x0F4A5A, dark: 0x1F7C91)).frame(width: width, height: 140 * scale).offset(y: (level - 70) * scale)
            }
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                OlmiDrawing.seal(in: context, holds: pose == .holding)
            }
            .frame(width: width, height: width)
            .offset(y: isDown ? level * scale : 0)
            .frame(width: width, height: height * scale, alignment: .top)
            .clipShape(AboveWater(level: level * scale, hasPool: pose != .peeking))
        }
        .frame(width: width, height: height * scale, alignment: .top)
        .accessibilityHidden(true)
        .onAppear { withAnimation(.spring(response: 0.55, dampingFraction: 0.72).delay(0.25)) { isUp = true } }
    }
}

/// Everything above the middle of the pool, and the front of the pool itself, where the seal goes in.
private struct AboveWater: Shape {
    let level: CGFloat
    let hasPool: Bool

    func path(in rect: CGRect) -> Path {
        let air = Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: level))
        guard hasPool else { return air }
        // A little inside the pool, so water shows around it.
        let reach = (rect.maxY - level) * 0.55
        return air.union(Path(ellipseIn: CGRect(x: rect.width * 0.03, y: level - reach, width: rect.width * 0.94, height: reach * 2)))
    }
}

/// The app icon, for pictures that show where to find the app.
struct OlmiIcon: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(OlmiDrawing.lemon))
            context.scaleBy(x: size.width / OlmiDrawing.side, y: size.height / OlmiDrawing.side)
            // Only the head, a little larger and lower than in the drawing.
            var head = context
            head.translateBy(x: 512, y: 130)
            head.scaleBy(x: 1.08, y: 1.08)
            head.translateBy(x: -512, y: -90)
            OlmiDrawing.seal(in: head, holds: false)
            context.fill(OlmiDrawing.waves, with: .color(Color(hex: 0x0F4A5A)))
        }
        .accessibilityHidden(true)
    }
}

/// On a square of 1024, with the same numbers as the app icon's pictures.
private enum OlmiDrawing {
    static let side: CGFloat = 1024
    static let lemon = Color(hex: 0xF6CF45)
    private static let red = Color(hex: 0xD9381E)
    private static let coat = Color(hex: 0x6FA9B5)
    private static let flipper = Color(hex: 0x4C8794)
    private static let muzzle = Color(hex: 0xE4F3F2)
    private static let ink = Color(hex: 0x10232B)

    static func seal(in context: GraphicsContext, holds: Bool) {
        context.fill(body, with: .color(coat))
        context.stroke(whiskers, with: .color(ink), style: StrokeStyle(lineWidth: 22, lineCap: .round))
        for x: CGFloat in [335, 689] {
            context.fill(oval(x, 336, 66, 66), with: .color(ink))
            context.fill(oval(x + 21, 312, 23, 23), with: .color(.white))
        }
        for x: CGFloat in [434, 590] { context.fill(oval(x, 480, 113, 90), with: .color(muzzle)) }
        context.fill(nose, with: .color(ink))
        guard holds else { return }
        let sheet = Path(roundedRect: CGRect(x: 252, y: 618, width: 520, height: 480), cornerRadius: 72, style: .circular)
        context.fill(turned(sheet, -6, CGPoint(x: 512, y: 858)), with: .color(red))
        context.fill(turned(oval(240, 752, 74, 116), 14, CGPoint(x: 240, y: 752)), with: .color(flipper))
        context.fill(turned(oval(778, 728, 74, 116), -20, CGPoint(x: 778, y: 728)), with: .color(flipper))
    }

    private static let body = Path { path in
        path.move(to: CGPoint(x: 512, y: 90))
        path.addCurve(to: CGPoint(x: 868, y: 420), control1: CGPoint(x: 726, y: 90), control2: CGPoint(x: 852, y: 230))
        path.addCurve(to: CGPoint(x: 968, y: 1154), control1: CGPoint(x: 880, y: 590), control2: CGPoint(x: 940, y: 730))
        path.addLine(to: CGPoint(x: 56, y: 1154))
        path.addCurve(to: CGPoint(x: 156, y: 420), control1: CGPoint(x: 84, y: 730), control2: CGPoint(x: 144, y: 590))
        path.addCurve(to: CGPoint(x: 512, y: 90), control1: CGPoint(x: 172, y: 230), control2: CGPoint(x: 298, y: 90))
        path.closeSubpath()
    }

    private static let nose = Path { path in
        path.move(to: CGPoint(x: 441, y: 404))
        path.addCurve(to: CGPoint(x: 583, y: 404), control1: CGPoint(x: 441, y: 378), control2: CGPoint(x: 583, y: 378))
        path.addCurve(to: CGPoint(x: 512, y: 471), control1: CGPoint(x: 583, y: 445), control2: CGPoint(x: 540, y: 471))
        path.addCurve(to: CGPoint(x: 441, y: 404), control1: CGPoint(x: 484, y: 471), control2: CGPoint(x: 441, y: 445))
        path.closeSubpath()
    }

    private static let whiskers = Path { path in
        for side: CGFloat in [-1, 1] {
            path.move(to: CGPoint(x: 512 + side * 231, y: 468))
            path.addLine(to: CGPoint(x: 512 + side * 309, y: 452))
            path.move(to: CGPoint(x: 512 + side * 227, y: 525))
            path.addLine(to: CGPoint(x: 512 + side * 302, y: 539))
        }
    }

    static let waves = Path { path in
        path.move(to: CGPoint(x: -60, y: 760))
        for index in 0..<5 {
            let x = CGFloat(index) * 256 - 60, y: CGFloat = index.isMultiple(of: 2) ? 726 : 794
            path.addCurve(to: CGPoint(x: x + 256, y: 760), control1: CGPoint(x: x + 85, y: y), control2: CGPoint(x: x + 171, y: y))
        }
        path.addLine(to: CGPoint(x: 1220, y: side))
        path.addLine(to: CGPoint(x: -60, y: side))
        path.closeSubpath()
    }

    private static func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - width, y: y - height, width: width * 2, height: height * 2))
    }

    private static func turned(_ path: Path, _ degrees: CGFloat, _ center: CGPoint) -> Path {
        path.applying(CGAffineTransform(translationX: center.x, y: center.y).rotated(by: degrees * .pi / 180).translatedBy(x: -center.x, y: -center.y))
    }
}
