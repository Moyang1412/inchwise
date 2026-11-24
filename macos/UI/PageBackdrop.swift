import AppKit

/// The page canvas: a step off white (dark: near-black) with a soft glow of the page's colour across the top — 今天 warm
/// orange, 排期 violet, 复盘 green, 账号 slate (the sidebar tiles' colours) — fading to neutral a few hundred points
/// down, so each page has its own light without tinting the data. Under the glow, a fine field of dots in the same
/// colour (积微: small things adding up) thins out to nothing before the fold. Switching pages crossfades it all.
final class PageBackdropView: NSView {
    var mode: WorkspaceMode = .inbox {
        didSet {
            guard mode != oldValue else { return }
            let duration = Motion.duration(Motion.calm)
            if duration > 0, let layer {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = duration
                fade.timingFunction = Motion.standardCurve
                layer.add(fade, forKey: "glow")
            }
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// How strongly each of the two glows shows, per appearance: dark mode needs more to be seen at all.
    static func strengths(dark: Bool) -> (CGFloat, CGFloat) { dark ? (0.22, 0.14) : (0.24, 0.15) }

    override func draw(_ dirtyRect: NSRect) {
        ThemeTokens.pageCanvas.setFill()
        dirtyRect.intersection(bounds).fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = ThemeTokens.isDark(effectiveAppearance)
        drawSketchGrid(context, dark: dark, dirtyRect: dirtyRect)
        let inkDot = dark ? NSColor(srgbRed: 0.92, green: 0.92, blue: 0.90, alpha: 1) : NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1)
        dotField(context, color: inkDot, alpha: Self.dotStrength(dark: dark))
    }

    static func dotStrength(dark: Bool) -> CGFloat { dark ? 0.28 : 0.16 }
    static let dotStep: CGFloat = 16
    static let gridStep: CGFloat = 24

    /// Faint architectural sketchbook grid lines fading cleanly downward over the top band.
    /// Culled to `dirtyRect` and uses a single gradient draw clipped to all visible vertical hairlines.
    private func drawSketchGrid(_ context: CGContext, dark: Bool, dirtyRect: NSRect) {
        let depth = min(bounds.height, 440)
        guard depth > 0, bounds.width > 0 else { return }
        let band = CGRect(x: 0, y: 0, width: bounds.width, height: depth)
        let visible = dirtyRect.intersection(band)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return }

        context.saveGState()
        let baseAlpha: CGFloat = 0.045
        let gray: CGFloat = dark ? 1.0 : 0.08
        context.setLineWidth(0.5)

        let firstY = max(Self.gridStep, floor(visible.minY / Self.gridStep) * Self.gridStep)
        let lastY = min(depth, visible.maxY + 1)
        var y = firstY
        while y < lastY {
            let fade = max(0, 1 - y / depth)
            context.setStrokeColor(gray: gray, alpha: baseAlpha * fade)
            context.move(to: CGPoint(x: visible.minX, y: y))
            context.addLine(to: CGPoint(x: visible.maxX, y: y))
            context.strokePath()
            y += Self.gridStep
        }

        let firstX = max(Self.gridStep, floor(visible.minX / Self.gridStep) * Self.gridStep)
        let lastX = min(bounds.width, visible.maxX + 1)
        var verticalRects: [CGRect] = []
        var x = firstX
        while x < lastX {
            verticalRects.append(CGRect(x: x - 0.25, y: 0, width: 0.5, height: depth))
            x += Self.gridStep
        }
        if !verticalRects.isEmpty {
            let colorSpace = CGColorSpaceCreateDeviceGray()
            let stops = [CGColor(gray: gray, alpha: baseAlpha), CGColor(gray: gray, alpha: 0)] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: stops, locations: [0, 1]) {
                context.clip(to: verticalRects)
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: depth), options: [])
            }
        }
        context.restoreGState()
    }

    /// 1.6 pt dots every 16 pt over the top of the page, fading out downward. Drawing them is not free (a couple of
    /// thousand dots and a fade), so the band is made once as a gray mask — as wide as the window, rounded up to
    /// 512 pt, and the same for every page — and each draw (switching pages, a live resize) just fills the page's
    /// colour through it.
    private func dotField(_ context: CGContext, color: NSColor, alpha: CGFloat) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        let depth = min(bounds.height, 420).rounded(.down)
        guard depth > 0, bounds.width > 0 else { return }
        let width = (bounds.width / 512).rounded(.up) * 512
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard let mask = Self.dotMask(width: width, depth: depth, scale: scale) else { return }
        let band = CGRect(x: 0, y: 0, width: width, height: depth)
        context.saveGState()
        context.translateBy(x: 0, y: depth)   // the view is flipped; the mask is made y-up
        context.scaleBy(x: 1, y: -1)
        context.clip(to: band, mask: mask)
        context.setFillColor(rgb.withAlphaComponent(alpha).cgColor)
        context.fill(band)
        context.restoreGState()
    }

    private static var dotMasks: [String: CGImage] = [:]
    /// White dots on black (white paints), fading from full at the top edge to nothing at the bottom.
    static func dotMask(width: CGFloat, depth: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(width)|\(depth)|\(scale)"
        if let mask = dotMasks[key] { return mask }
        let gray = CGColorSpaceCreateDeviceGray()
        let step = dotStep, radius: CGFloat = 0.8
        let tilePixels = Int(step * scale)
        guard let tileContext = CGContext(data: nil, width: tilePixels, height: tilePixels, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let context = CGContext(data: nil, width: Int(width * scale), height: Int(depth * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        tileContext.scaleBy(x: scale, y: scale)
        tileContext.setFillColor(gray: 0, alpha: 1)
        tileContext.fill(CGRect(x: 0, y: 0, width: step, height: step))
        tileContext.setFillColor(gray: 1, alpha: 1)
        tileContext.fillEllipse(in: CGRect(x: step / 2 - radius, y: step / 2 - radius, width: radius * 2, height: radius * 2))
        guard let tile = tileContext.makeImage() else { return nil }
        context.scaleBy(x: scale, y: scale)
        // One dot in a 16 pt tile, repeated from the top edge (far cheaper than a path of a couple of thousand dots).
        context.saveGState()
        context.translateBy(x: 0, y: depth)
        context.scaleBy(x: 1, y: -1)
        context.draw(tile, in: CGRect(x: 0, y: 0, width: step, height: step), byTiling: true)
        context.restoreGState()
        let fade = [1, 0.35, 0].map { CGColor(gray: $0, alpha: 1) } as CFArray
        if let ramp = CGGradient(colorsSpace: gray, colors: fade, locations: [0, 0.45, 1]) {
            context.setBlendMode(.multiply)
            context.drawLinearGradient(ramp, start: CGPoint(x: 0, y: depth), end: .zero, options: [])
        }
        guard let mask = context.makeImage() else { return nil }
        if dotMasks.count > 8 { dotMasks.removeAll() }
        dotMasks[key] = mask
        return mask
    }
}
