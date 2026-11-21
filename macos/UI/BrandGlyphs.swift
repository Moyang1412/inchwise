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
        case .studio: return (c(0xFF6F61), c(0xEC3F86))
        case .review: return (c(0xF0528F), c(0xA24BEF))
        case .schedule: return (c(0x8C6BFF), c(0x5161F0))
        case .insights: return (c(0x2FC79A), c(0x169A86))
        case .accounts: return (c(0x7A7F9E), c(0x4A4E6B))
        }
    }

    private static var cache: [String: NSImage] = [:]

    /// A ready-to-use tile image (not a template). `size` in points; drawn on a 22-unit grid.
    static func tile(for mode: WorkspaceMode, size: CGFloat = 22) -> NSImage {
        let key = "\(mode.rawValue)@\(size)"
        if let cached = cache[key] { return cached }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            let scale = rect.width / 22
            context.scaleBy(x: scale, y: scale)
            drawTile(mode)
            drawGlyph(mode)
            context.restoreGState()
            return true
        }
        image.accessibilityDescription = mode.title
        cache[key] = image
        return image
    }

    private static func drawTile(_ mode: WorkspaceMode) {
        let tile = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 22, height: 22), xRadius: 6, yRadius: 6)
        let (top, bottom) = gradient(for: mode)
        NSGradient(starting: top, ending: bottom)?.draw(in: tile, angle: -90)
        // Soft top sheen so the tile reads as an object, not a flat swatch.
        NSGraphicsContext.saveGraphicsState()
        tile.addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.22), ending: NSColor.white.withAlphaComponent(0))?
            .draw(in: NSRect(x: 0, y: 11, width: 22, height: 11), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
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
        case .studio:
            // Lines of a script, the last one ending in the caret seed.
            return [line([(6, 15), (16, 15)]), line([(6, 11), (14, 11)]), line([(6, 7), (10.2, 7)]), dot(13.4, 7, 1.6)]
        case .review:
            // Viewfinder corners with the seed in focus.
            let (l, r, b, t, k): (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = (5.5, 16.5, 6.5, 15.5, 3)
            return [line([(l, t - k), (l, t), (l + k, t)]), line([(r - k, t), (r, t), (r, t - k)]),
                    line([(r - k, b), (r, b), (r, b + k)]), line([(l, b + k), (l, b), (l + k, b)]), dot(11, 11, 1.8)]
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
        }
    }

    /// The tile alone (no glyph), for the animated copy to draw its pieces on.
    static func blankTile(for mode: WorkspaceMode, size: CGFloat = 22) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: rect.width / 22, y: rect.width / 22)
            drawTile(mode)
            return true
        }
    }

    private static func drawGlyph(_ mode: WorkspaceMode) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for part in parts(for: mode) {
            switch part {
            case let .stroke(path, alpha):
                context.addPath(path)
                context.setLineWidth(1.6)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.setStrokeColor(NSColor.white.withAlphaComponent(alpha).cgColor)
                context.strokePath()
            case let .dot(center, radius, seed):
                context.setFillColor((seed ? Self.seed : .white).cgColor)
                context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }
}
