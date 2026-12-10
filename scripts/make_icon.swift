import AppKit

// Minimal, modern app icon: deep navy squircle, glowing mint→sky timer arc, abstract eye.
// Usage: swift make_icon.swift out.png [variant]
let size: CGFloat = 1024
let out = CommandLine.arguments[1]
let variant = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "b"

let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a])!
}
func gradient(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}

// macOS icon grid: 824pt body centered, ~185pt corner radius, soft drop shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: rgb(0x000000, 0.35))
ctx.addPath(squircle); ctx.setFillColor(rgb(0x0E1424)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x24305A), rgb(0x0B1020)]),
                       start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// soft inner light, top-left
ctx.drawRadialGradient(gradient([rgb(0x5EEAD4, 0.20), rgb(0x5EEAD4, 0)]),
                       startCenter: CGPoint(x: 330, y: 760), startRadius: 0,
                       endCenter: CGPoint(x: 330, y: 760), endRadius: 520, options: [])
ctx.restoreGState()

let c = CGPoint(x: 512, y: 512)
let arcStart = CGFloat.pi / 2            // 12 o'clock
let sweep = CGFloat.pi * 2 * 0.78        // 78% of the timer used

func strokeArc(radius: CGFloat, width: CGFloat, glow: Bool) {
    let path = CGMutablePath()
    path.addArc(center: c, radius: radius, startAngle: arcStart, endAngle: arcStart - sweep, clockwise: true)
    let stroked = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
    if glow {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 46, color: rgb(0x3EE0C0, 0.55))
        ctx.addPath(stroked); ctx.setFillColor(rgb(0x3EE0C0)); ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.saveGState()
    ctx.addPath(stroked); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0x6AF5C9), rgb(0x38BDF8)]),
                           start: CGPoint(x: c.x, y: c.y + radius), end: CGPoint(x: c.x, y: c.y - radius), options: [])
    ctx.restoreGState()
}

func track(radius: CGFloat, width: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.08)); ctx.setLineWidth(width)
    ctx.addArc(center: c, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
}

func eyeLid(width w: CGFloat, height h: CGFloat, line: CGFloat, center: CGPoint) {
    // Two clean arcs forming an almond outline.
    let p = CGMutablePath()
    p.move(to: CGPoint(x: center.x - w, y: center.y))
    p.addQuadCurve(to: CGPoint(x: center.x + w, y: center.y), control: CGPoint(x: center.x, y: center.y + h))
    p.addQuadCurve(to: CGPoint(x: center.x - w, y: center.y), control: CGPoint(x: center.x, y: center.y - h))
    p.closeSubpath()
    ctx.saveGState()
    ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setLineWidth(line); ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.addPath(p); ctx.strokePath()
    ctx.restoreGState()
}

func dot(_ r: CGFloat, _ color: CGColor, at p: CGPoint = c) {
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
}

switch variant {
case "b":
    // Eye is the hero; the iris is the timer.
    eyeLid(width: 300, height: 330, line: 40, center: c)
    track(radius: 112, width: 36)
    strokeArc(radius: 112, width: 36, glow: true)
    dot(44, rgb(0xFFFFFF))
default:
    // Timer ring is the hero; minimal eye inside.
    track(radius: 290, width: 58)
    strokeArc(radius: 290, width: 58, glow: true)
    eyeLid(width: 150, height: 160, line: 30, center: c)
    dot(46, rgb(0xFFFFFF))
}

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
