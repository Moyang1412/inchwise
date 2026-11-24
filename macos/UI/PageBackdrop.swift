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
        bounds.fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = ThemeTokens.isDark(effectiveAppearance)
        let (first, second) = BrandGlyphs.gradient(for: mode)
        let (a, b) = Self.strengths(dark: dark)
        let width = bounds.width
        // Two overlapping ellipses: a wide one from the top-left in the tile's first colour, a smaller one from the
        // top-right in its second, both well above the fold so the cards below sit on near-neutral ground.
        glow(context, color: first, alpha: a, center: CGPoint(x: width * 0.28, y: -60), radii: CGSize(width: max(520, width * 0.62), height: 420))
        glow(context, color: second, alpha: b, center: CGPoint(x: width * 0.88, y: -40), radii: CGSize(width: max(380, width * 0.42), height: 320))
        dotField(context, color: first, alpha: Self.dotStrength(dark: dark))
    }

    static func dotStrength(dark: Bool) -> CGFloat { dark ? 0.34 : 0.4 }
    static let dotStep: CGFloat = 16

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

    private func glow(_ context: CGContext, color: NSColor, alpha: CGFloat, center: CGPoint, radii: CGSize) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        let stops = [rgb.withAlphaComponent(alpha).cgColor, rgb.withAlphaComponent(alpha * 0.45).cgColor, rgb.withAlphaComponent(0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops, locations: [0, 0.45, 1]) else { return }
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: radii.width / radii.height, y: 1)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radii.height, options: [])
        context.restoreGState()
    }
}
