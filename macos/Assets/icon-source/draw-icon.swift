import AppKit

// 积微 · Inchwise app icon — A5 极简细环 (Minimalist Wireframe Phyllotaxis).
// Pure architectural drafting paper (dark: matte chalkboard) with subtle 64 pt grid, four minimalist
// registration crop marks, 21 golden-angle Fibonacci wireframe ink rings thickening gently from center
// to rim, and a single warm vermilion heart seed — 《荀子》"积微者速成".
// Usage: swift draw-icon.swift <out.png> [dark] [bold|tiny]
//   bold = 32 px slots (fewer, thicker rings), tiny = 16 px slot (13 bold rings, no micro-grid)

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift draw-icon.swift <out.png> [dark] [bold|tiny]\n", stderr)
    exit(1)
}
let outPath = args[1]
let dark = args.contains("dark")
let bold = args.contains("bold")
let tiny = args.contains("tiny")
let regular = !bold && !tiny
let S: CGFloat = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: a
    )
}

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil,
    width: Int(S),
    height: Int(S),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1) // top-down coordinates; shadow dy < 0 casts downward

func grad(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations)!
}

func squircle(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let c = radius * 1.28
    let (x0, y0, x1, y1) = (r.minX, r.minY, r.maxX, r.maxY)
    p.move(to: CGPoint(x: x0 + c, y: y0))
    p.addLine(to: CGPoint(x: x1 - c, y: y0))
    p.addCurve(to: CGPoint(x: x1, y: y0 + c),
               control1: CGPoint(x: x1 - c * 0.3, y: y0),
               control2: CGPoint(x: x1, y: y0 + c * 0.3))
    p.addLine(to: CGPoint(x: x1, y: y1 - c))
    p.addCurve(to: CGPoint(x: x1 - c, y: y1),
               control1: CGPoint(x: x1, y: y1 - c * 0.3),
               control2: CGPoint(x: x1 - c * 0.3, y: y1))
    p.addLine(to: CGPoint(x: x0 + c, y: y1))
    p.addCurve(to: CGPoint(x: x0, y: y1 - c),
               control1: CGPoint(x: x0 + c * 0.3, y: y1),
               control2: CGPoint(x: x0, y: y1 - c * 0.3))
    p.addLine(to: CGPoint(x: x0, y: y0 + c))
    p.addCurve(to: CGPoint(x: x0 + c, y: y0),
               control1: CGPoint(x: x0, y: y0 + c * 0.3),
               control2: CGPoint(x: x0 + c * 0.3, y: y0))
    p.closeSubpath()
    return p
}

// Palette matching SketchStyle (minimalist monochrome sketchbook)
let paperTop = dark ? rgb(0x1B1B20) : rgb(0xFFFFFF)
let paperBot = dark ? rgb(0x111115) : rgb(0xF6F6F3)
let ink = dark ? rgb(0xF0EFEA) : rgb(0x18181B)
let inkCrop = dark ? rgb(0xF0EFEA, 0.42) : rgb(0x18181B, 0.38)
let gridLine = dark ? rgb(0xF0EFEA, 0.062) : rgb(0x18181B, 0.052)
let outerRim = dark ? rgb(0xF0EFEA, 0.30) : rgb(0x18181B, 0.24)
let innerRim = dark ? rgb(0xF0EFEA, 0.09) : rgb(0x18181B, 0.07)
let heartSpark = dark ? rgb(0xFF7852) : rgb(0xE05336)

let body = CGRect(x: 100, y: 92, width: 824, height: 824)
let bodyPath = squircle(body, 185)
let center = CGPoint(x: 512, y: 504)
let sw: CGFloat = tiny ? 2.0 : bold ? 1.45 : 1.0

// 1. Soft macOS elevation drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: rgb(0x000000, dark ? 0.45 : 0.22))
ctx.addPath(bodyPath)
ctx.setFillColor(paperTop)
ctx.fillPath()
ctx.restoreGState()

// 2. Clipped drafting paper interior
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

ctx.drawLinearGradient(
    grad([paperTop, paperBot]),
    start: CGPoint(x: 0, y: body.minY),
    end: CGPoint(x: 0, y: body.maxY),
    options: []
)

// Subtle 64 pt architectural graph grid (centered symmetrically; skipped at 16/32 px for crispness)
if regular {
    let step: CGFloat = 64
    ctx.setStrokeColor(gridLine)
    ctx.setLineWidth(3)
    var x = center.x.truncatingRemainder(dividingBy: step)
    while x < body.maxX {
        if x > body.minX {
            ctx.move(to: CGPoint(x: x, y: body.minY))
            ctx.addLine(to: CGPoint(x: x, y: body.maxY))
        }
        x += step
    }
    var y = center.y.truncatingRemainder(dividingBy: step)
    while y < body.maxY {
        if y > body.minY {
            ctx.move(to: CGPoint(x: body.minX, y: y))
            ctx.addLine(to: CGPoint(x: body.maxX, y: y))
        }
        y += step
    }
    ctx.strokePath()

    // Four minimalist corner registration crop marks (⌜ ⌝ ⌞ ⌟)
    let m: CGFloat = 208
    let arm: CGFloat = 36
    let left = m, right = S - m
    let top = m - 8, bottom = S - m - 8
    ctx.setStrokeColor(inkCrop)
    ctx.setLineWidth(7.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let corners: [[CGPoint]] = [
        [CGPoint(x: left, y: top + arm), CGPoint(x: left, y: top), CGPoint(x: left + arm, y: top)],
        [CGPoint(x: right - arm, y: top), CGPoint(x: right, y: top), CGPoint(x: right, y: top + arm)],
        [CGPoint(x: left, y: bottom - arm), CGPoint(x: left, y: bottom), CGPoint(x: left + arm, y: bottom)],
        [CGPoint(x: right - arm, y: bottom), CGPoint(x: right, y: bottom), CGPoint(x: right, y: bottom - arm)],
    ]
    for pts in corners {
        ctx.addLines(between: pts)
    }
    ctx.strokePath()
}

// 3. Golden-angle Fibonacci wireframe rings (A5 极简细环)
let golden = CGFloat.pi * (3 - sqrt(5)) // ≈ 137.508°
let count = tiny ? 13 : bold ? 16 : 21
let maxR: CGFloat = tiny ? 248 : bold ? 266 : 284
let minD: CGFloat = tiny ? 68 : bold ? 50 : 42
let maxD: CGFloat = tiny ? 128 : bold ? 108 : 96

for k in 0..<count {
    let t = count <= 1 ? 0 : CGFloat(k) / CGFloat(count - 1)
    let r = maxR * sqrt(t)
    let angle = CGFloat(k) * golden - .pi / 2
    let diameter = minD + (maxD - minD) * pow(t, 0.82)
    let rad = diameter / 2
    let p = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))

    if k == 0 {
        // The single warm heart seed at the exact center
        let heartR = rad * 1.08
        ctx.addEllipse(in: CGRect(x: p.x - heartR, y: p.y - heartR, width: heartR * 2, height: heartR * 2))
        ctx.setFillColor(heartSpark)
        ctx.fillPath()
    } else {
        // Crisp monochrome ink ring, stroke weight thickening gently from heart to rim
        let ringRect = CGRect(x: p.x - rad, y: p.y - rad, width: diameter, height: diameter)
        let ringWidth = (8.0 + t * 11.5) * sw
        ctx.addEllipse(in: ringRect)
        ctx.setFillColor(paperTop)
        ctx.fillPath()
        ctx.addEllipse(in: ringRect)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(ringWidth)
        ctx.strokePath()
    }
}

// Subtle inner hairline frame inside the squircle edge
if regular {
    let innerRect = body.insetBy(dx: 16, dy: 16)
    ctx.addPath(squircle(innerRect, 172))
    ctx.setStrokeColor(innerRim)
    ctx.setLineWidth(4)
    ctx.strokePath()
}
ctx.restoreGState()

// 4. Crisp outer sketchbook hairline border (ensures clear silhouette on white & dark wallpapers)
let rimWidth: CGFloat = tiny ? 22 : bold ? 18 : 12
let rimRect = body.insetBy(dx: rimWidth / 2, dy: rimWidth / 2)
ctx.addPath(squircle(rimRect, 185 - rimWidth / 2))
ctx.setStrokeColor(outerRim)
ctx.setLineWidth(rimWidth)
ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("wrote", outPath)
