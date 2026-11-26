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

        // Whale, from the app icon's geometry (x 86…724, y 394…614), squeezed into 22×11.5 pt.
        ctx.saveGState()
        ctx.translateBy(x: 0.5, y: 3)
        ctx.scaleBy(x: 22.0 / 640, y: 11.5 / 230)
        ctx.translateBy(x: -86, y: -390)
        let whale = CGMutablePath()
        whale.move(to: CGPoint(x: 712, y: 588))
        whale.addQuadCurve(to: CGPoint(x: 716, y: 470), control: CGPoint(x: 724, y: 540))
        whale.addQuadCurve(to: CGPoint(x: 640, y: 408), control: CGPoint(x: 708, y: 414))
        whale.addLine(to: CGPoint(x: 470, y: 394))
        whale.addCurve(to: CGPoint(x: 212, y: 478), control1: CGPoint(x: 360, y: 386), control2: CGPoint(x: 270, y: 420))
        whale.addLine(to: CGPoint(x: 204, y: 500))
        whale.addCurve(to: CGPoint(x: 450, y: 614), control1: CGPoint(x: 252, y: 548), control2: CGPoint(x: 330, y: 604))
        whale.addLine(to: CGPoint(x: 688, y: 608))
        whale.addQuadCurve(to: CGPoint(x: 712, y: 588), control: CGPoint(x: 710, y: 606))
        whale.closeSubpath()
        whale.move(to: CGPoint(x: 250, y: 530))
        whale.addQuadCurve(to: CGPoint(x: 108, y: 640), control: CGPoint(x: 158, y: 580))
        whale.addQuadCurve(to: CGPoint(x: 150, y: 526), control: CGPoint(x: 126, y: 572))
        whale.addQuadCurve(to: CGPoint(x: 86, y: 456), control: CGPoint(x: 116, y: 488))
        whale.addQuadCurve(to: CGPoint(x: 252, y: 462), control: CGPoint(x: 160, y: 450))
        whale.closeSubpath()
        ctx.addPath(whale)
        ctx.setFillColor(NSColor.black.withAlphaComponent(faded ? 0.45 : 1).cgColor)
        ctx.fillPath()
        // The eye is a hole.
        ctx.setBlendMode(.clear)
        ctx.fillEllipse(in: CGRect(x: 566, y: 470, width: 44, height: 44))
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
