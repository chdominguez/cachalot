// Draws Cachalot's app icon: a friendly sperm whale (cachalote) talking, sound waves from its head.
// Usage: swift scripts/make-icon.swift <out.png> [--full]   (1024×1024; --full = iOS, full-bleed square)
import AppKit
import CoreGraphics

/// The whale silhouette in a unit box, facing right, y up. Shared with the menu bar glyph
/// (Sources/Cachalot/App/WhaleGlyph.swift); keep the two in sync.
func whalePath(in r: CGRect) -> CGPath {
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
    let w = CGMutablePath()
    w.move(to: p(0.78, 0.70))
    w.addCurve(to: p(0.98, 0.50), control1: p(0.91, 0.70), control2: p(0.98, 0.62))  // forehead
    w.addCurve(to: p(0.84, 0.31), control1: p(0.98, 0.38), control2: p(0.93, 0.31))  // chin
    w.addCurve(to: p(0.44, 0.23), control1: p(0.74, 0.31), control2: p(0.57, 0.21))  // belly
    w.addCurve(to: p(0.19, 0.50), control1: p(0.31, 0.25), control2: p(0.23, 0.38))
    w.addCurve(to: p(0.14, 0.67), control1: p(0.17, 0.56), control2: p(0.15, 0.62))  // tail stock
    w.addCurve(to: p(0.00, 0.84), control1: p(0.09, 0.72), control2: p(0.03, 0.78))  // left fluke
    w.addCurve(to: p(0.15, 0.79), control1: p(0.05, 0.84), control2: p(0.11, 0.82))
    w.addCurve(to: p(0.24, 0.96), control1: p(0.18, 0.84), control2: p(0.20, 0.92))  // right fluke
    w.addCurve(to: p(0.21, 0.66), control1: p(0.26, 0.88), control2: p(0.25, 0.74))
    w.addCurve(to: p(0.78, 0.70), control1: p(0.36, 0.74), control2: p(0.65, 0.71))  // back
    w.closeSubpath()
    return w
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let fullBleed = CommandLine.arguments.contains("--full")
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// Background: deep sea, lit from the surface. macOS gets its rounded tile; iOS masks the square itself.
let tile = fullBleed ? CGRect(x: 0, y: 0, width: 1024, height: 1024) : CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = fullBleed ? CGPath(rect: tile, transform: nil)
    : CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
if !fullBleed {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
    ctx.addPath(tilePath); ctx.setFillColor(rgb(0x0B2545)); ctx.fillPath()
    ctx.restoreGState()
}
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let sea = CGGradient(colorsSpace: space, colors: [rgb(0x3FA9E0), rgb(0x1565A8), rgb(0x0A2A57)] as CFArray, locations: [0, 0.5, 1])!
ctx.drawLinearGradient(sea, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.minY), options: [])
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
let glowCenter = CGPoint(x: tile.minX + tile.width * 0.3, y: tile.maxY)
ctx.drawRadialGradient(glow, startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: tile.width * 0.75, options: [])

// Everything else is drawn in an 824-pt design box centred in the tile.
let design: CGFloat = 824
let s = fullBleed ? 1024 / design * 0.94 : tile.width / design
ctx.translateBy(x: tile.midX, y: tile.midY)
ctx.scaleBy(x: s, y: s)
ctx.translateBy(x: -design / 2, y: -design / 2)

// Bubbles rising behind the tail.
for (x, y, r) in [(118.0, 640.0, 16.0), (150.0, 706.0, 10.0), (110.0, 748.0, 7.0)] {
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.45)); ctx.setLineWidth(5)
    ctx.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

// The whale, swimming slightly upward.
ctx.saveGState()
ctx.translateBy(x: 340, y: 400); ctx.rotate(by: 0.12); ctx.translateBy(x: -340, y: -400)
let body = CGRect(x: 78, y: 175, width: 540, height: 455)
let whale = whalePath(in: body)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x021A3A, 0.45))
ctx.addPath(whale); ctx.setFillColor(rgb(0xDDEBF7)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(whale); ctx.clip()
let skin = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF), rgb(0xD3E6F6), rgb(0x9CBFE0)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(skin, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.setFillColor(rgb(0xFFFFFF, 0.55)) // lighter belly
ctx.fillEllipse(in: CGRect(x: body.minX + body.width * 0.40, y: body.minY + body.height * 0.13,
                           width: body.width * 0.55, height: body.height * 0.22))
ctx.restoreGState()
let eye = CGPoint(x: body.minX + body.width * 0.80, y: body.minY + body.height * 0.52)
ctx.setFillColor(rgb(0x0B2545))
ctx.fillEllipse(in: CGRect(x: eye.x - 19, y: eye.y - 19, width: 38, height: 38))
ctx.setFillColor(rgb(0xFFFFFF))
ctx.fillEllipse(in: CGRect(x: eye.x - 3, y: eye.y + 3, width: 12, height: 12))
ctx.setStrokeColor(rgb(0x3D6A93)); ctx.setLineWidth(11); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: body.minX + body.width * 0.91, y: body.minY + body.height * 0.40))
ctx.addQuadCurve(to: CGPoint(x: body.minX + body.width * 0.71, y: body.minY + body.height * 0.38),
                 control: CGPoint(x: body.minX + body.width * 0.82, y: body.minY + body.height * 0.31))
ctx.strokePath()
ctx.restoreGState()

// Sound waves from the forehead: the whale is talking.
let origin = CGPoint(x: 618, y: 492)
for (i, r) in [62.0, 112.0, 162.0].enumerated() {
    ctx.setStrokeColor(rgb(0xFFFFFF, [0.95, 0.75, 0.5][i])); ctx.setLineWidth(26); ctx.setLineCap(.round)
    ctx.addArc(center: origin, radius: r, startAngle: -.pi / 4.2, endAngle: .pi / 4.2, clockwise: false)
    ctx.strokePath()
}
ctx.restoreGState()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
