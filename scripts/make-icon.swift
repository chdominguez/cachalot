// Draws Cachalot's app icon: a sperm whale (cachalote) speaking, with sound waves from its head.
// Usage: swift scripts/make-icon.swift <out.png> [--full]   (1024×1024; --full = iOS, full-bleed square)
import AppKit
import CoreGraphics

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let fullBleed = CommandLine.arguments.contains("--full")
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// Background: macOS icon grid (824 pt square, continuous corners) with a deep-sea gradient.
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
let sea = CGGradient(colorsSpace: space, colors: [rgb(0x2E86C1), rgb(0x134074), rgb(0x0B2545)] as CFArray,
                     locations: [0, 0.55, 1])!
ctx.drawLinearGradient(sea, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Light from the surface.
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 380, y: 900), startRadius: 0,
                       endCenter: CGPoint(x: 380, y: 900), endRadius: 520, options: [])
// A few bubbles.
for (x, y, r) in [(250.0, 760.0, 14.0), (285.0, 812.0, 9.0), (232.0, 846.0, 6.0), (780.0, 230.0, 10.0), (812.0, 196.0, 6.0)] {
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.35)); ctx.setLineWidth(4)
    ctx.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

// Whale and waves are drawn in a 0.85 scale around the centre to sit inside the tile.
ctx.translateBy(x: 512, y: 512); ctx.scaleBy(x: fullBleed ? 1.0 : 0.86, y: fullBleed ? 1.0 : 0.86); ctx.translateBy(x: -496, y: -505)

// Body: the sperm whale's huge square head on the right, tapering to the tail on the left.
let body = CGMutablePath()
body.move(to: CGPoint(x: 712, y: 588))
body.addQuadCurve(to: CGPoint(x: 716, y: 470), control: CGPoint(x: 724, y: 540))
body.addQuadCurve(to: CGPoint(x: 640, y: 408), control: CGPoint(x: 708, y: 414))
body.addLine(to: CGPoint(x: 470, y: 394))
body.addCurve(to: CGPoint(x: 212, y: 478), control1: CGPoint(x: 360, y: 386), control2: CGPoint(x: 270, y: 420))
body.addLine(to: CGPoint(x: 204, y: 500))
body.addCurve(to: CGPoint(x: 450, y: 614), control1: CGPoint(x: 252, y: 548), control2: CGPoint(x: 330, y: 604))
body.addLine(to: CGPoint(x: 688, y: 608))
body.addQuadCurve(to: CGPoint(x: 712, y: 588), control: CGPoint(x: 710, y: 606))
body.closeSubpath()

// Flukes, raised at the end of the tail.
let flukes = CGMutablePath()
flukes.move(to: CGPoint(x: 250, y: 530))
flukes.addQuadCurve(to: CGPoint(x: 108, y: 612), control: CGPoint(x: 158, y: 566))
flukes.addQuadCurve(to: CGPoint(x: 150, y: 526), control: CGPoint(x: 126, y: 562))
flukes.addQuadCurve(to: CGPoint(x: 86, y: 474), control: CGPoint(x: 120, y: 494))
flukes.addQuadCurve(to: CGPoint(x: 252, y: 462), control: CGPoint(x: 160, y: 456))
flukes.closeSubpath()

let skin = CGGradient(colorsSpace: space, colors: [rgb(0xE8EEF4), rgb(0xA9BCCF)] as CFArray, locations: [0, 1])!
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x020A18, 0.45))
ctx.addPath(body); ctx.addPath(flukes); ctx.setFillColor(rgb(0xC9D6E3)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(body); ctx.addPath(flukes); ctx.clip()
ctx.drawLinearGradient(skin, start: CGPoint(x: 0, y: 615), end: CGPoint(x: 0, y: 390), options: [])
ctx.restoreGState()

// The narrow lower jaw and the eye.
ctx.setStrokeColor(rgb(0x5D7690)); ctx.setLineWidth(9); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 676, y: 432)); ctx.addQuadCurve(to: CGPoint(x: 520, y: 416), control: CGPoint(x: 600, y: 418)); ctx.strokePath()
ctx.setFillColor(rgb(0x0B2545))
ctx.fillEllipse(in: CGRect(x: 574, y: 470, width: 26, height: 26))
ctx.setFillColor(rgb(0xFFFFFF, 0.9))
ctx.fillEllipse(in: CGRect(x: 584, y: 484, width: 8, height: 8))

// Sound waves from the forehead: the whale is talking.
let centre = CGPoint(x: 735, y: 512)
for (i, r) in [70.0, 128.0, 186.0].enumerated() {
    ctx.setStrokeColor(rgb(0xFFFFFF, [0.95, 0.75, 0.5][i])); ctx.setLineWidth(24); ctx.setLineCap(.round)
    ctx.addArc(center: centre, radius: r, startAngle: -.pi / 5, endAngle: .pi / 5, clockwise: false)
    ctx.strokePath()
}

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
