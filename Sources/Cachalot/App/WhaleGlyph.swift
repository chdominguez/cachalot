import AppKit
import CachalotCore
import CachalotKit

/// The menu bar icon: the same sperm whale as the app icon, as a template image, with a small
/// mark on the right for each state.
enum WhaleGlyph {
    private static var cache: [Conversation.Indicator: NSImage] = [:]

    static func image(for state: Conversation.Indicator) -> NSImage {
        if let cached = cache[state] { return cached }
        let size = NSSize(width: 32, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Cachalot"
        cache[state] = image
        return image
    }

    private static func draw(_ state: Conversation.Indicator) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let faded = state == .disconnected

        // The app icon's whale silhouette (scripts/make-icon.swift), 22 pt wide.
        let box = CGRect(x: 0, y: -1.2, width: 22, height: 17.5)
        ctx.addPath(whalePath(in: box))
        ctx.setFillColor(NSColor.black.withAlphaComponent(faded ? 0.45 : 1).cgColor)
        ctx.fillPath()
        // The eye is a hole.
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        let eye = CGPoint(x: box.minX + box.width * 0.80, y: box.minY + box.height * 0.53)
        ctx.fillEllipse(in: CGRect(x: eye.x - 1.1, y: eye.y - 1.1, width: 2.2, height: 2.2))
        ctx.restoreGState()

        // State mark on the right.
        let black = NSColor.black.cgColor
        ctx.setStrokeColor(black); ctx.setFillColor(black)
        ctx.setLineCap(.round)
        let cx: CGFloat = 23.6, cy: CGFloat = 9
        switch state {
        case .idle:
            break
        case .speaking:
            ctx.setLineWidth(1.4)
            for r in [2.6, 5.2] as [CGFloat] {
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: -.pi / 4, endAngle: .pi / 4, clockwise: false)
                ctx.strokePath()
            }
        case .listening:
            // A small microphone.
            let capsule = CGPath(roundedRect: CGRect(x: 27, y: 8, width: 3.2, height: 6.5), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            ctx.addPath(capsule); ctx.fillPath()
            ctx.setLineWidth(1.1)
            ctx.addArc(center: CGPoint(x: 28.6, y: 10.4), radius: 3.2, startAngle: .pi, endAngle: 0, clockwise: true)
            ctx.strokePath()
            ctx.move(to: CGPoint(x: 28.6, y: 7.2)); ctx.addLine(to: CGPoint(x: 28.6, y: 5.2)); ctx.strokePath()
        case .working:
            for i in 0..<3 {
                ctx.fillEllipse(in: CGRect(x: 24.2 + CGFloat(i) * 2.6, y: 7.6, width: 1.8, height: 1.8))
            }
        case .disconnected:
            ctx.setLineWidth(1.4)
            ctx.move(to: CGPoint(x: 25, y: 4.5)); ctx.addLine(to: CGPoint(x: 30.5, y: 13.5)); ctx.strokePath()
        }
    }
}

/// Same curve as `whalePath` in scripts/make-icon.swift: keep the two in sync.
private func whalePath(in r: CGRect) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
    let w = CGMutablePath()
    w.move(to: p(0.78, 0.70))
    w.addCurve(to: p(0.98, 0.50), control1: p(0.91, 0.70), control2: p(0.98, 0.62))
    w.addCurve(to: p(0.84, 0.31), control1: p(0.98, 0.38), control2: p(0.93, 0.31))
    w.addCurve(to: p(0.44, 0.23), control1: p(0.74, 0.31), control2: p(0.57, 0.21))
    w.addCurve(to: p(0.19, 0.50), control1: p(0.31, 0.25), control2: p(0.23, 0.38))
    w.addCurve(to: p(0.14, 0.67), control1: p(0.17, 0.56), control2: p(0.15, 0.62))
    w.addCurve(to: p(0.00, 0.84), control1: p(0.09, 0.72), control2: p(0.03, 0.78))
    w.addCurve(to: p(0.15, 0.79), control1: p(0.05, 0.84), control2: p(0.11, 0.82))
    w.addCurve(to: p(0.24, 0.96), control1: p(0.18, 0.84), control2: p(0.20, 0.92))
    w.addCurve(to: p(0.21, 0.66), control1: p(0.26, 0.88), control2: p(0.25, 0.74))
    w.addCurve(to: p(0.78, 0.70), control1: p(0.36, 0.74), control2: p(0.65, 0.71))
    w.closeSubpath()
    return w
}
