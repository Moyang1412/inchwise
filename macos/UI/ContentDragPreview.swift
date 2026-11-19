import AppKit

/// The card that follows the pointer when a list item is dragged (e.g. onto the 排期 calendar):
/// cover (or a platform-tinted tile) + title + stage, on a rounded material-like card with a shadow.
enum ContentDragPreview {
    static let cardSize = NSSize(width: 220, height: 56)
    static let shadowPadding: CGFloat = 12

    static func image(title: String, stage: PipelineStage, platform: String?, cover: NSImage?,
                      appearance: NSAppearance? = NSApp.effectiveAppearance) -> NSImage {
        let pad = shadowPadding
        let size = NSSize(width: cardSize.width + pad * 2, height: cardSize.height + pad * 2)
        let image = NSImage(size: size, flipped: false) { _ in
            let draw = {
                let card = NSRect(x: pad, y: pad, width: cardSize.width, height: cardSize.height)
                let shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
                shadow.shadowBlurRadius = 10
                shadow.shadowOffset = NSSize(width: 0, height: -3)
                shadow.set()
                NSColor.windowBackgroundColor.setFill()
                shape.fill()
                NSGraphicsContext.restoreGraphicsState()
                NSColor.labelColor.withAlphaComponent(0.12).setStroke()
                shape.lineWidth = 0.5
                shape.stroke()

                // 16:9 cover tile on the left.
                let tile = NSRect(x: card.minX + 8, y: card.minY + 8, width: 71, height: 40)
                let tileShape = NSBezierPath(roundedRect: tile, xRadius: 5, yRadius: 5)
                NSGraphicsContext.saveGraphicsState()
                tileShape.addClip()
                if let cover, cover.size.width > 0, cover.size.height > 0 {
                    let ratio = cover.size.width / cover.size.height
                    let fill = ratio > tile.width / tile.height
                        ? NSRect(x: tile.midX - tile.height * ratio / 2, y: tile.minY, width: tile.height * ratio, height: tile.height)
                        : NSRect(x: tile.minX, y: tile.midY - tile.width / ratio / 2, width: tile.width, height: tile.width / ratio)
                    cover.draw(in: fill)
                } else {
                    PanelUI.platformColor(platform).withAlphaComponent(0.22).setFill()
                    tile.fill()
                    if let glyph = NSImage(systemSymbolName: "film", accessibilityDescription: nil)?
                        .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) {
                        let g = NSRect(x: tile.midX - glyph.size.width / 2, y: tile.midY - glyph.size.height / 2,
                                       width: glyph.size.width, height: glyph.size.height)
                        PanelUI.platformColor(platform).set()
                        glyph.draw(in: g, from: .zero, operation: .sourceOver, fraction: 0.8)
                    }
                }
                NSGraphicsContext.restoreGraphicsState()

                let textX = tile.maxX + 10
                let textWidth = card.maxX - 10 - textX
                let truncating = NSMutableParagraphStyle()
                truncating.lineBreakMode = .byTruncatingTail
                (title as NSString).draw(in: NSRect(x: textX, y: card.minY + 26, width: textWidth, height: 18), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: truncating,
                ])
                let dot = NSRect(x: textX, y: card.minY + 14, width: 6, height: 6)
                stage.dotColor.setFill()
                NSBezierPath(ovalIn: dot).fill()
                let meta = [stage.title, platform.map { PanelUI.displayPlatformName($0) }].compactMap { $0 }.joined(separator: " · ")
                (meta as NSString).draw(in: NSRect(x: dot.maxX + 5, y: card.minY + 9, width: textWidth - 11, height: 15), withAttributes: [
                    .font: ThemeTokens.Typography.caption,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: truncating,
                ])
            }
            if let appearance { appearance.performAsCurrentDrawingAppearance(draw) } else { draw() }
            return true
        }
        return image
    }
}
