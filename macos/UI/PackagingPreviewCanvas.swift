import AppKit

// MARK: - 2. Mobile Cover Safe-Zone Canvas + Studio Workspace (创作台)

final class PackagingPreviewCanvas: NSView {
    var ratio: String = "3:4" { didSet { needsDisplay = true } }
    var coverText: String = "" { didSet { needsDisplay = true } }
    var hookText: String = "" { didSet { needsDisplay = true } }
    var titleText: String = "" { didSet { needsDisplay = true } }
    var backgroundImage: NSImage? { didSet { needsDisplay = true } }
    var onDropFileURL: ((URL) -> Void)? {
        didSet {
            if onDropFileURL != nil {
                registerForDraggedTypes([.fileURL])
            }
        }
    }
    private var isDropHighlighted = false

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard onDropFileURL != nil, ThemeTokens.acceptMediaFileURL(from: sender) != nil else { return [] }
        isDropHighlighted = true
        needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if isDropHighlighted {
            isDropHighlighted = false
            needsDisplay = true
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        needsDisplay = true
        guard let onDropFileURL, let url = ThemeTokens.acceptMediaFileURL(from: sender) else { return false }
        onDropFileURL(url)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let outer = bounds.insetBy(dx: 12, dy: 12)
        guard outer.width > 60, outer.height > 60 else { return }

        let targetAspect: CGFloat
        switch ratio {
        case "9:16": targetAspect = 9.0 / 16.0
        case "16:9": targetAspect = 16.0 / 9.0
        default: targetAspect = 3.0 / 4.0
        }

        let legendH: CGFloat = 24
        let avail = NSRect(x: outer.minX, y: outer.minY + legendH, width: outer.width, height: max(40, outer.height - legendH))
        let drawRect: NSRect
        if avail.width / avail.height > targetAspect {
            let w = avail.height * targetAspect
            drawRect = NSRect(x: avail.midX - w / 2, y: avail.minY, width: w, height: avail.height)
        } else {
            let h = avail.width / targetAspect
            drawRect = NSRect(x: avail.minX, y: avail.midY - h / 2, width: avail.width, height: h)
        }

        // Device chassis bezel
        let bezelRect = drawRect.insetBy(dx: -4, dy: -4)
        ThemeTokens.subtleSurface.setFill()
        NSBezierPath(roundedRect: bezelRect, xRadius: 15, yRadius: 15).fill()

        let framePath = NSBezierPath(roundedRect: drawRect, xRadius: 12, yRadius: 12)
        let grad = NSGradient(starting: NSColor(calibratedRed: 0.13, green: 0.16, blue: 0.25, alpha: 1),
                              ending: NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.15, alpha: 1))
        grad?.draw(in: framePath, angle: -90)
        (isDropHighlighted ? ThemeTokens.brandCoral : ThemeTokens.hairlineBorder).setStroke()
        framePath.lineWidth = isDropHighlighted ? 2.2 : 1.5
        framePath.stroke()

        NSGraphicsContext.saveGraphicsState()
        framePath.addClip()

        if let bg = backgroundImage, bg.size.width > 0, bg.size.height > 0 {
            let targetRatio = drawRect.width / drawRect.height
            let imgRatio = bg.size.width / bg.size.height
            let imgRect: NSRect
            if imgRatio > targetRatio {
                let w = drawRect.height * imgRatio
                imgRect = NSRect(x: drawRect.midX - w / 2, y: drawRect.minY, width: w, height: drawRect.height)
            } else {
                let h = drawRect.width / imgRatio
                imgRect = NSRect(x: drawRect.minX, y: drawRect.midY - h / 2, width: drawRect.width, height: h)
            }
            bg.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSColor.black.withAlphaComponent(0.28).setFill()
            drawRect.fill()
        }

        let topMaskH = drawRect.height * (ratio == "16:9" ? 0.10 : 0.13)
        let bottomMaskH = drawRect.height * (ratio == "9:16" ? 0.23 : 0.14)
        let rightMaskW = ratio == "9:16" ? drawRect.width * 0.16 : 0

        NSColor.systemRed.withAlphaComponent(0.20).setFill()
        NSRect(x: drawRect.minX, y: drawRect.maxY - topMaskH, width: drawRect.width, height: topMaskH).fill()
        NSRect(x: drawRect.minX, y: drawRect.minY, width: drawRect.width, height: bottomMaskH).fill()
        if rightMaskW > 0 {
            let actionCol = NSRect(x: drawRect.maxX - rightMaskW, y: drawRect.minY + bottomMaskH, width: rightMaskW, height: drawRect.height - topMaskH - bottomMaskH)
            actionCol.fill()
            // Simulated like/comment/share circles
            NSColor.white.withAlphaComponent(0.28).setFill()
            for idx in 0..<3 {
                let cy = actionCol.minY + 18 + CGFloat(idx) * 28
                let circle = NSBezierPath(ovalIn: NSRect(x: actionCol.midX - 8, y: cy, width: 16, height: 16))
                circle.fill()
            }
        }
        if ratio == "16:9" {
            NSColor.black.withAlphaComponent(0.65).setFill()
            let pill = NSRect(x: drawRect.maxX - 48, y: drawRect.minY + 6, width: 40, height: 16)
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            let tAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.white]
            ("03:24" as NSString).draw(at: NSPoint(x: pill.minX + 5, y: pill.minY + 2), withAttributes: tAttr)
        }

        // Safe-zone dashed border
        let safeRect = NSRect(
            x: drawRect.minX + 10,
            y: drawRect.minY + bottomMaskH + 6,
            width: max(20, drawRect.width - rightMaskW - 20),
            height: max(20, drawRect.height - topMaskH - bottomMaskH - 12)
        )
        let safePath = NSBezierPath(roundedRect: safeRect, xRadius: 8, yRadius: 8)
        safePath.setLineDash([5, 3], count: 2, phase: 0)
        NSColor.systemGreen.withAlphaComponent(0.85).setStroke()
        safePath.lineWidth = 1.4
        safePath.stroke()

        let headline = coverText.isEmpty ? (titleText.isEmpty ? "封面主视觉大字" : titleText) : coverText
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineSpacing = 3
        let fontSize = min(21, max(13, safeRect.width * 0.082))
        let coverAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .heavy),
            .foregroundColor: NSColor.white,
            .paragraphStyle: para,
        ]
        let headlineRect = safeRect.insetBy(dx: 10, dy: max(10, safeRect.height * 0.22))
        (headline as NSString).draw(in: headlineRect, withAttributes: coverAttr)

        if !hookText.isEmpty {
            let hookAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.systemYellow,
                .paragraphStyle: para,
            ]
            let hookRect = NSRect(x: safeRect.minX + 8, y: safeRect.minY + 8, width: safeRect.width - 16, height: 34)
            (hookText as NSString).draw(in: hookRect, withAttributes: hookAttr)
        }

        let badgeAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ]
        ("画面比例 \(ratio)" as NSString).draw(at: NSPoint(x: drawRect.minX + 10, y: drawRect.maxY - 16), withAttributes: badgeAttr)
        NSGraphicsContext.restoreGraphicsState()

        // Bottom legend
        let legendAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let legend = "绿色虚线框 = 推荐安全文字区   |   红色半透明区 = 平台状态栏 / 文案 / 按钮遮挡区"
        (legend as NSString).draw(in: NSRect(x: outer.minX, y: outer.minY, width: outer.width, height: 18), withAttributes: legendAttr)
    }
}

