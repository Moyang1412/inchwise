import AppKit

// 积微 · Inchwise app icon — 葵心 (sunflower heart).
// Seeds are placed at the golden angle, the way a sunflower packs them: the tiniest at the heart, each new one a
// little larger and further out. Many small things, by one steady rule, become a flower — 《荀子》"积微者速成".
// Usage: swift draw-icon.swift <out.png> [dark] [bold|tiny]   (bold = 32 px slots, tiny = 16 px: fewer, larger seeds)

let args = CommandLine.arguments
let outPath = args[1]
let dark = args.contains("dark")
let bold = args.contains("bold")
let tiny = args.contains("tiny") // 16 px: just a handful of seeds
let S: CGFloat = 1024
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func comps(_ h: UInt32) -> [CGFloat] { [CGFloat((h >> 16) & 0xFF) / 255, CGFloat((h >> 8) & 0xFF) / 255, CGFloat(h & 0xFF) / 255] }
/// Colour along a multi-stop ramp, t in 0...1.
func ramp(_ stops: [UInt32], _ t: CGFloat) -> CGColor {
    let x = max(0, min(1, t)) * CGFloat(stops.count - 1)
    let i = min(Int(x), stops.count - 2), f = x - CGFloat(i)
    let a = comps(stops[i]), b = comps(stops[i + 1])
    return CGColor(srgbRed: a[0] + (b[0] - a[0]) * f, green: a[1] + (b[1] - a[1]) * f, blue: a[2] + (b[2] - a[2]) * f, alpha: 1)
}
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1) // top-down; shadow dy < 0 means downward
func grad(_ c: [CGColor], _ loc: [CGFloat]? = nil) -> CGGradient { CGGradient(colorsSpace: cs, colors: c as CFArray, locations: loc)! }

func squircle(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    let p = CGMutablePath(), c = radius * 1.28
    let (x0, y0, x1, y1) = (r.minX, r.minY, r.maxX, r.maxY)
    p.move(to: CGPoint(x: x0 + c, y: y0)); p.addLine(to: CGPoint(x: x1 - c, y: y0))
    p.addCurve(to: CGPoint(x: x1, y: y0 + c), control1: CGPoint(x: x1 - c * 0.3, y: y0), control2: CGPoint(x: x1, y: y0 + c * 0.3))
    p.addLine(to: CGPoint(x: x1, y: y1 - c))
    p.addCurve(to: CGPoint(x: x1 - c, y: y1), control1: CGPoint(x: x1, y: y1 - c * 0.3), control2: CGPoint(x: x1 - c * 0.3, y: y1))
    p.addLine(to: CGPoint(x: x0 + c, y: y1))
    p.addCurve(to: CGPoint(x: x0, y: y1 - c), control1: CGPoint(x: x0 + c * 0.3, y: y1), control2: CGPoint(x: x0, y: y1 - c * 0.3))
    p.addLine(to: CGPoint(x: x0, y: y0 + c))
    p.addCurve(to: CGPoint(x: x0 + c, y: y0), control1: CGPoint(x: x0, y: y0 + c * 0.3), control2: CGPoint(x: x0 + c * 0.3, y: y0))
    p.closeSubpath(); return p
}

// Body: deep night indigo with a faint warm bloom at the heart, so the flower glows rather than sits on black.
let body = CGRect(x: 100, y: 92, width: 824, height: 824)
let bodyPath = squircle(body, 185)
let center = CGPoint(x: 512, y: 504)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(rgb(0x120F24)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
ctx.drawLinearGradient(grad(dark ? [rgb(0x110E22), rgb(0x05040B)] : [rgb(0x221C46), rgb(0x0B0918)]),
                       start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.maxY), options: [])
ctx.drawRadialGradient(grad([rgb(0xFF7A45, dark ? 0.16 : 0.24), rgb(0xC0389A, dark ? 0.06 : 0.10), rgb(0x7B5CFF, 0)], [0, 0.5, 1]),
                       startCenter: center, startRadius: 0, endCenter: center, endRadius: 420, options: [])

// Seeds.
let golden = CGFloat.pi * (3 - sqrt(5))          // ≈ 137.5°
let count = tiny ? 13 : bold ? 34 : 89                         // Fibonacci numbers, as in a real seed head
let maxR: CGFloat = tiny ? 268 : bold ? 296 : 316
let minDot: CGFloat = tiny ? 70 : bold ? 22 : 9, maxDot: CGFloat = tiny ? 150 : bold ? 92 : 60
// Heart to rim: 金 → 橘 → 珊瑚 → 品红 → 紫.
let colors: [UInt32] = [0xFFE066, 0xFFA43A, 0xFF5E57, 0xF23C8E, 0x8E5BFF]
for k in 0..<count {
    let t = CGFloat(k) / CGFloat(count - 1)
    let r = maxR * sqrt(t)
    let a = CGFloat(k) * golden - .pi / 2
    let d = minDot + (maxDot - minDot) * pow(t, 0.85)
    let p = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
    ctx.addEllipse(in: CGRect(x: p.x - d / 2 * 1, y: p.y - d / 2 * 1, width: d, height: d))
    ctx.setFillColor(ramp(colors, t)); ctx.fillPath()
}

// Top sheen + hairline rim (kept very light: this is a flat mark).
ctx.drawLinearGradient(grad([rgb(0xFFFFFF, 0.06), rgb(0xFFFFFF, 0)]), start: CGPoint(x: 0, y: body.minY), end: CGPoint(x: 0, y: body.minY + 260), options: [])
ctx.restoreGState()
ctx.addPath(bodyPath); ctx.setStrokeColor(rgb(0xFFFFFF, 0.12)); ctx.setLineWidth(2); ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("wrote", outPath)
