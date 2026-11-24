import AppKit

/// Minimalist monochrome sketchbook theme tokens and CoreGraphics drawing primitives (Style B · Restrained):
/// crisp white sketchpad / matte dark chalkboard paper, fine charcoal or chalk ink lines, subtle 45° pencil hatch
/// shading, and restrained semantic accents reserved strictly for data meaning.
enum SketchStyle {
    // MARK: Paper & Ink Palette (live Light / Dark dynamic colors)

    static let paper = ThemeTokens.dynamic(
        "sketch.paper",
        light: { NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1) },
        dark: { NSColor(srgbRed: 0.082, green: 0.082, blue: 0.094, alpha: 1) }
    )

    static let sidebarPaper = ThemeTokens.dynamic(
        "sketch.sidebarPaper",
        light: { NSColor(srgbRed: 0.976, green: 0.976, blue: 0.972, alpha: 1) },
        dark: { NSColor(srgbRed: 0.098, green: 0.098, blue: 0.112, alpha: 1) }
    )

    static let cardPaper = ThemeTokens.dynamic(
        "sketch.cardPaper",
        light: { NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1) },
        dark: { NSColor(srgbRed: 0.114, green: 0.114, blue: 0.130, alpha: 1) }
    )

    static let subtlePaper = ThemeTokens.dynamic(
        "sketch.subtlePaper",
        light: { NSColor(srgbRed: 0.968, green: 0.968, blue: 0.964, alpha: 1) },
        dark: { NSColor(srgbRed: 0.138, green: 0.138, blue: 0.156, alpha: 1) }
    )

    static let ink = ThemeTokens.dynamic(
        "sketch.ink",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 1) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 1) }
    )

    static let inkMuted = ThemeTokens.dynamic(
        "sketch.inkMuted",
        light: { NSColor(srgbRed: 0.35, green: 0.35, blue: 0.38, alpha: 1) },
        dark: { NSColor(srgbRed: 0.64, green: 0.64, blue: 0.67, alpha: 1) }
    )

    static let inkBorder = ThemeTokens.dynamic(
        "sketch.inkBorder",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.24) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.24) }
    )

    static let inkStrongBorder = ThemeTokens.dynamic(
        "sketch.inkStrongBorder",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.72) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.72) }
    )

    static let inkFaint = ThemeTokens.dynamic(
        "sketch.inkFaint",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.12) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.14) }
    )

    static let inkShadow = ThemeTokens.dynamic(
        "sketch.inkShadow",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.10) },
        dark: { NSColor.black.withAlphaComponent(0.42) }
    )

    static let inkWash = ThemeTokens.dynamic(
        "sketch.inkWash",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.055) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.08) }
    )

    static let inkStrongWash = ThemeTokens.dynamic(
        "sketch.inkStrongWash",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.11) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.15) }
    )

    static let primaryFill = ThemeTokens.dynamic(
        "sketch.primaryFill",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 1) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 1) }
    )

    static let primaryText = ThemeTokens.dynamic(
        "sketch.primaryText",
        light: { NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1) },
        dark: { NSColor(srgbRed: 0.082, green: 0.082, blue: 0.094, alpha: 1) }
    )

    static let hatchStroke = ThemeTokens.dynamic(
        "sketch.hatchStroke",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.075) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.095) }
    )

    static let gridLine = ThemeTokens.dynamic(
        "sketch.gridLine",
        light: { NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 0.048) },
        dark: { NSColor(srgbRed: 0.945, green: 0.941, blue: 0.922, alpha: 0.045) }
    )

    // MARK: CoreGraphics Sketch Drawing Helpers

    /// Subtle 45° diagonal pencil hachure inside the current clip region (Excalidraw / sketchbook shading).
    static func drawHatch(in rect: NSRect, spacing: CGFloat = 6, color: NSColor = hatchStroke, lineWidth: CGFloat = 1) {
        guard rect.width > 0, rect.height > 0, spacing >= 2 else { return }
        let path = NSBezierPath()
        let span = rect.width + rect.height
        var offset: CGFloat = -rect.height
        while offset <= span {
            path.move(to: NSPoint(x: rect.minX + offset, y: rect.minY))
            path.line(to: NSPoint(x: rect.minX + offset + rect.height, y: rect.maxY))
            offset += spacing
        }
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()
    }

    /// Clips to `clipPath` and fills with delicate diagonal pencil hachure.
    static func fillHatch(_ clipPath: NSBezierPath, spacing: CGFloat = 6, color: NSColor = hatchStroke, lineWidth: CGFloat = 1) {
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()
        drawHatch(in: clipPath.bounds, spacing: spacing, color: color, lineWidth: lineWidth)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Clean sketchbook dashed rule for chart reference lines and dividers.
    static func drawDashedLine(from a: NSPoint, to b: NSPoint, color: NSColor = inkFaint, lineWidth: CGFloat = 0.8, dash: [CGFloat] = [4, 4]) {
        let path = NSBezierPath()
        path.move(to: a)
        path.line(to: b)
        path.lineWidth = lineWidth
        path.setLineDash(dash, count: dash.count, phase: 0)
        color.setStroke()
        path.stroke()
    }
}
