import AppKit

/// Borderless floating panel so the pocket card renders with its own crisp 14pt sketchbook silhouette and native shadow.
final class StatusPocketPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Crisp 14pt rounded sketchbook pocket card with subtle top dot-grid and 1.15pt ink rim.
final class StatusPocketCardView: NSView {
    override var isFlipped: Bool { true }
    private static let radius: CGFloat = 14

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        let inset = bounds.insetBy(dx: 0.6, dy: 0.6)
        let r = min(Self.radius, min(inset.width, inset.height) / 2)
        let cardPath = NSBezierPath(roundedRect: inset, xRadius: r, yRadius: r)

        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()
        SketchStyle.paper.setFill()
        cardPath.fill()

        let band = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 76))
        let visible = dirtyRect.intersection(band)
        if !visible.isNull, visible.width > 0, visible.height > 0 {
            let step: CGFloat = 14
            let dark = ThemeTokens.isDark(effectiveAppearance)
            let dotBase: CGFloat = dark ? 0.14 : 0.085
            let firstX = max(step, floor(visible.minX / step) * step)
            let firstY = max(step, floor(visible.minY / step) * step)
            var y = firstY
            while y < min(band.maxY, visible.maxY + 1) {
                let fade = max(0, 1 - y / band.height)
                SketchStyle.ink.withAlphaComponent(dotBase * fade).setFill()
                var x = firstX
                while x < min(bounds.width, visible.maxX + 1) {
                    NSBezierPath(ovalIn: NSRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3)).fill()
                    x += step
                }
                y += step
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        cardPath.lineWidth = 1.15
        SketchStyle.inkBorder.setStroke()
        cardPath.stroke()
    }
}

/// Hatched sketchbook capsule for today's headline delta (e.g. 「今日 +348」).
final class StatusDeltaBadgeView: NSView {
    private let label: NSTextField

    init(text: String, textColor: NSColor) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        label.textColor = textColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        PanelUI.pin(label, inside: self, insets: NSEdgeInsets(top: 3, left: 9, bottom: 3, right: 9))
        widthAnchor.constraint(lessThanOrEqualToConstant: 148).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let r = max(0, rect.height / 2)
        let pill = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        SketchStyle.cardPaper.setFill()
        pill.fill()
        SketchStyle.fillHatch(pill, spacing: 5.5, color: SketchStyle.hatchStroke, lineWidth: 0.75)
        pill.lineWidth = 0.9
        SketchStyle.inkBorder.setStroke()
        pill.stroke()
    }
}

/// Pure single-stroke 30-day sparkline with gap-aware segments and hollow endpoint circle.
final class StatusMiniSparklineView: NSView {
    private let values: [Int?]
    private let tint: NSColor

    init(points: [FollowerTrendPoint], tint: NSColor) {
        self.values = points.map(\.followers)
        self.tint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 8, bounds.height > 6 else { return }
        let left = bounds.minX + 3
        let right = bounds.maxX - 4
        let top = bounds.minY + 3.5
        let bottom = bounds.maxY - 3.5

        let present = values.compactMap { $0 }
        guard let minV = present.min(), let maxV = present.max(), !present.isEmpty else {
            SketchStyle.drawDashedLine(from: NSPoint(x: left, y: bounds.midY), to: NSPoint(x: right, y: bounds.midY),
                                       color: SketchStyle.inkFaint, lineWidth: 1.0, dash: [2.5, 2.5])
            return
        }
        let spread = CGFloat(maxV - minV)
        let stepX = values.count > 1 ? (right - left) / CGFloat(values.count - 1) : 0
        let strokeColor = tint.withAlphaComponent(0.92)
        let curve = NSBezierPath()
        curve.lineWidth = 1.65
        curve.lineCapStyle = .round
        curve.lineJoinStyle = .round

        var inSegment = false
        var segmentCount = 0
        var lastPoint = NSPoint(x: right, y: bounds.midY)
        var isolatedDots: [NSPoint] = []
        var segmentStart: NSPoint?

        for (idx, maybeVal) in values.enumerated() {
            guard let val = maybeVal else {
                if segmentCount == 1, let only = segmentStart { isolatedDots.append(only) }
                inSegment = false
                segmentCount = 0
                segmentStart = nil
                continue
            }
            let x = values.count > 1 ? left + CGFloat(idx) * stepX : (left + right) / 2
            let y = spread > 0 ? bottom - (bottom - top) * (CGFloat(val - minV) / spread) : bounds.midY
            let pt = NSPoint(x: x, y: y)
            if !inSegment {
                curve.move(to: pt)
                inSegment = true
                segmentCount = 1
                segmentStart = pt
            } else {
                curve.line(to: pt)
                segmentCount += 1
            }
            lastPoint = pt
        }
        if segmentCount == 1, let only = segmentStart { isolatedDots.append(only) }

        if present.count >= 2 {
            strokeColor.setStroke()
            curve.stroke()
            for pt in isolatedDots where pt != lastPoint {
                strokeColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: pt.x - 1.3, y: pt.y - 1.3, width: 2.6, height: 2.6)).fill()
            }
        } else {
            SketchStyle.drawDashedLine(from: NSPoint(x: left, y: bounds.midY), to: NSPoint(x: right, y: bounds.midY),
                                       color: SketchStyle.inkFaint, lineWidth: 1.0, dash: [2.5, 2.5])
        }

        let dotR: CGFloat = 2.3
        let dot = NSBezierPath(ovalIn: NSRect(x: lastPoint.x - dotR, y: lastPoint.y - dotR, width: dotR * 2, height: dotR * 2))
        SketchStyle.paper.setFill()
        dot.fill()
        strokeColor.setStroke()
        dot.lineWidth = 1.4
        dot.stroke()
    }
}

/// Hairline dashed sketchbook divider between pocket card sections and platform rows.
final class StatusSketchDivider: NSView {
    private let strong: Bool

    init(strong: Bool) {
        self.strong = strong
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0 else { return }
        SketchStyle.drawDashedLine(from: NSPoint(x: 0, y: 0.5), to: NSPoint(x: bounds.width, y: 0.5),
                                   color: strong ? SketchStyle.inkBorder : SketchStyle.inkFaint,
                                   lineWidth: strong ? 0.75 : 0.65, dash: [3, 3])
    }
}

/// Borderless interactive platform row that reveals a subtle ink wash on hover.
final class StatusPlatformRow: ThemedLayerView {
    private let onActivate: () -> Void
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let prev = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let over = hovering
            dynamicBackgroundProvider = over ? { SketchStyle.inkWash } : nil
            if window != nil { animateBackground(from: prev, duration: Motion.quick) }
        }
    }

    init(content: NSView, onActivate: @escaping () -> Void) {
        self.onActivate = onActivate
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.sm
        PanelUI.pin(content, inside: self, insets: NSEdgeInsets(top: 7, left: 6, bottom: 7, right: 6))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { Motion.press(self, down: false); hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { Motion.press(self, down: true, amount: 0.985) }
    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onActivate() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func accessibilityPerformPress() -> Bool { onActivate(); return true }
}
