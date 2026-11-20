import AppKit

/// The page canvas: a step off white (dark: near-black) with a soft glow of the page's colour across the top — 今天 warm
/// orange, 排期 violet, 复盘 green, 账号 slate (the sidebar tiles' colours) — fading to neutral a few hundred points
/// down, so each page has its own light without tinting the data. Switching pages crossfades the glow.
final class PageBackdropView: NSView {
    var mode: WorkspaceMode = .inbox {
        didSet {
            guard mode != oldValue else { return }
            let duration = Motion.duration(0.28)
            if duration > 0, let layer {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = duration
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
