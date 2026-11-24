import AppKit

/// 积微's own icon set for the six workspaces, drawn in code so it stays crisp at any scale.
/// Language (from the 葵心 app icon): a gradient squircle tile, white 1.6 pt rounded strokes,
/// and one warm "seed" dot per glyph — the same seed that makes up the sunflower mark.
/// 今天 is the mark itself in miniature.
enum BrandGlyphs {
    static let seed = NSColor(srgbRed: 1.0, green: 0.878, blue: 0.4, alpha: 1)   // 0xFFE066

    /// Top → bottom gradient stops per workspace; all sit on the icon's warm-to-violet ramp
    /// except 复盘 (data, green) and 账号 (neutral indigo).
    static func gradient(for mode: WorkspaceMode) -> (NSColor, NSColor) {
        func c(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        switch mode {
        case .inbox: return (c(0xFFC24A), c(0xFF7A3D))
        case .schedule: return (c(0x8C6BFF), c(0x5161F0))
        case .insights: return (c(0x2FC79A), c(0x169A86))
        case .accounts: return (c(0x7A7F9E), c(0x4A4E6B))
        case .benchmarks: return (c(0xFF6B8A), c(0xD93B6B))
        }
    }

    private static var cache: [String: NSImage] = [:]

    /// A ready-to-use tile image (not a template). `size` in points; drawn on a 22-unit grid.
    /// Bucketed by Light/Dark appearance so switching appearances never reuses stale paper/ink colours.
    static func tile(for mode: WorkspaceMode, size: CGFloat = 22, appearance: NSAppearance? = nil) -> NSImage {
        let clampedSize = max(1, size.isFinite ? size : 22)
        let effective = appearance ?? NSAppearance.currentDrawing()
        let dark = ThemeTokens.isDark(effective)
        let key = "\(mode.rawValue)@\(clampedSize)@\(dark ? "dark" : "light")"
        if let cached = cache[key] { return cached }
        let drawAppearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? effective
        let image = NSImage(size: NSSize(width: clampedSize, height: clampedSize), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return false }
            drawAppearance.performAsCurrentDrawingAppearance {
                context.saveGState()
                let scale = rect.width / 22
                context.scaleBy(x: scale, y: scale)
                drawTile(mode)
                drawGlyph(mode)
                context.restoreGState()
            }
            return true
        }
        image.accessibilityDescription = mode.title
        cache[key] = image
        return image
    }

    private static func drawTile(_ mode: WorkspaceMode) {
        let tile = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 0.75, width: 20.5, height: 20.5), xRadius: 5.4, yRadius: 5.4)
        SketchStyle.cardPaper.setFill()
        tile.fill()
        SketchStyle.ink.withAlphaComponent(0.78).setStroke()
        tile.lineWidth = 1.25
        tile.stroke()
    }

    /// One piece of a glyph on the 22-unit grid (y up): a white stroke, or a filled dot. The static tile draws them;
    /// `BrandGlyphs+Motion` animates the same pieces in order.
    enum Part {
        case stroke(CGPath, alpha: CGFloat)
        case dot(CGPoint, radius: CGFloat, seed: Bool)
    }

    static func parts(for mode: WorkspaceMode) -> [Part] {
        func line(_ points: [(CGFloat, CGFloat)], alpha: CGFloat = 1) -> Part {
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            return .stroke(path, alpha: alpha)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, seed: Bool = true) -> Part { .dot(CGPoint(x: x, y: y), radius: r, seed: seed) }
        switch mode {
        case .inbox:
            // The 葵心 mark: seeds at the golden angle around a centre seed.
            return [dot(11, 11, 1.7, seed: false)] + (1...8).map { n in
                let angle = CGFloat(n) * 137.508 * .pi / 180
                let radius = 2.05 * CGFloat(n).squareRoot()
                return dot(11 + radius * cos(angle), 11 + radius * sin(angle), 0.8 + 0.13 * CGFloat(n), seed: false)
            }
        case .schedule:
            // A calendar page with one day seeded.
            let page = CGPath(roundedRect: CGRect(x: 5.5, y: 5.5, width: 11, height: 10.5), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
            return [.stroke(page, alpha: 1), line([(5.5, 12.4), (16.5, 12.4)]), line([(8.6, 15.2), (8.6, 17.2)]),
                    line([(13.4, 15.2), (13.4, 17.2)]), dot(13.1, 8.7, 1.5)]
        case .insights:
            // A rising line on a faint baseline, the seed at the latest point.
            return [line([(5.5, 5.6), (16.5, 5.6)], alpha: 0.45), line([(5.5, 8), (9, 11), (11.8, 9.4), (15.6, 14.4)]), dot(15.6, 14.4, 1.75)]
        case .accounts:
            // A person, with a seed badge.
            let head = CGPath(ellipseIn: CGRect(x: 7.4, y: 11, width: 5.2, height: 5.2), transform: nil)
            let shoulders = CGMutablePath()
            shoulders.addArc(center: CGPoint(x: 10, y: 5.6), radius: 4.4, startAngle: .pi, endAngle: 0, clockwise: true)
            return [.stroke(head, alpha: 1), .stroke(shoulders, alpha: 1), dot(15.7, 15.2, 1.5)]
        case .benchmarks:
            // A breakdown film frame with a play triangle and a golden spark seed.
            let frame = CGPath(roundedRect: CGRect(x: 4.8, y: 6.2, width: 12.4, height: 9.6), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)
            let play = CGMutablePath()
            play.addLines(between: [CGPoint(x: 9.6, y: 13.0), CGPoint(x: 9.6, y: 9.0), CGPoint(x: 13.0, y: 11.0)])
            play.closeSubpath()
            return [.stroke(frame, alpha: 1), .stroke(play, alpha: 0.95), dot(16.6, 15.8, 1.55)]
        }
    }

    /// The tile alone (no glyph), for the animated copy to draw its pieces on.
    static func blankTile(for mode: WorkspaceMode, size: CGFloat = 22, appearance: NSAppearance? = nil) -> NSImage {
        let clampedSize = max(1, size.isFinite ? size : 22)
        let effective = appearance ?? NSAppearance.currentDrawing()
        let dark = ThemeTokens.isDark(effective)
        let drawAppearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? effective
        return NSImage(size: NSSize(width: clampedSize, height: clampedSize), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return false }
            drawAppearance.performAsCurrentDrawingAppearance {
                context.saveGState()
                context.scaleBy(x: rect.width / 22, y: rect.width / 22)
                drawTile(mode)
                context.restoreGState()
            }
            return true
        }
    }

    private static func drawGlyph(_ mode: WorkspaceMode) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = SketchStyle.ink
        let accentDot = gradient(for: mode).0
        for part in parts(for: mode) {
            switch part {
            case let .stroke(path, alpha):
                context.addPath(path)
                context.setLineWidth(1.5)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.setStrokeColor(ink.withAlphaComponent(alpha).cgColor)
                context.strokePath()
            case let .dot(center, radius, seed):
                context.setFillColor((seed ? accentDot : ink).cgColor)
                context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }
}

/// An `NSImageView` that displays a `BrandGlyphs` tile and refreshes it automatically when the view switches
/// between Light and Dark appearance.
final class BrandTileImageView: NSImageView {
    private let mode: WorkspaceMode
    private let tileSize: CGFloat

    init(mode: WorkspaceMode, size: CGFloat = 22) {
        self.mode = mode
        self.tileSize = size
        super.init(frame: .zero)
        refreshTile()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTile()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTile()
    }

    private func refreshTile() {
        image = BrandGlyphs.tile(for: mode, size: tileSize, appearance: effectiveAppearance)
    }
}
