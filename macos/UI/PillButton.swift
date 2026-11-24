import AppKit

/// A page's own actions (refresh, add, fetch): a capsule with a symbol and a title on a soft tinted fill, brighter
/// under the pointer and dipping when pressed. Pressing it also plays the symbol's own small move (a refresh arrow
/// turns, a plus spins a quarter, others nod). `title` stays the button's text for VoiceOver and tests.
@MainActor
final class PillButton: NSButton {
    enum Style { case tinted, quiet }

    private let symbolView = NSImageView()
    private var hovering = false
    private static let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let symbolSide: CGFloat = 14
    /// The title is drawn (not a text field), so pages that read their labels see the button as one control.
    private var ink: NSColor = .labelColor
    var style: Style { didSet { needsDisplay = true; recolor() } }
    var tint: NSColor { didSet { needsDisplay = true; recolor() } }
    var symbolName: String? { didSet { updateSymbol() } }

    init(title: String, symbol: String?, tint: NSColor = .controlAccentColor, style: Style = .tinted, target: AnyObject?, action: Selector?) {
        self.style = style
        self.tint = tint
        self.symbolName = symbol
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        setButtonType(.momentaryChange)
        imagePosition = .noImage
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        symbolView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        symbolView.imageScaling = .scaleNone
        symbolView.wantsLayer = true
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolView)
        NSLayoutConstraint.activate([
            symbolView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            symbolView.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbolView.widthAnchor.constraint(equalToConstant: Self.symbolSide),
            symbolView.heightAnchor.constraint(equalToConstant: Self.symbolSide),
            heightAnchor.constraint(equalToConstant: 26),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        // Squeezed after the labels around it (which sit at defaultLow), and then the title truncates rather than overflowing.
        setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        self.title = title
        updateSymbol()
        recolor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var title: String {
        didSet { setAccessibilityLabel(title); invalidateIntrinsicContentSize(); needsDisplay = true }
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { hovering = false }
            recolor()
            needsDisplay = true
        }
    }

    private var textWidth: CGFloat { ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) }
    private var textLeft: CGFloat { symbolView.isHidden ? 12 : 10 + Self.symbolSide + 5 }

    override var intrinsicContentSize: NSSize {
        NSSize(width: textLeft + textWidth + 12, height: 26)
    }

    private func updateSymbol() {
        symbolView.image = symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbolView.isHidden = symbolView.image == nil
        invalidateIntrinsicContentSize()
    }

    private var isDestructive: Bool { tint == .systemRed }

    private func recolor() {
        let base: NSColor = isDestructive ? .systemRed : SketchStyle.ink
        ink = isEnabled ? base : .tertiaryLabelColor
        symbolView.contentTintColor = ink
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 1.5, bounds.height > 1.5 else { return }
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = max(0, rect.height / 2)
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let activeHover = isEnabled && hovering
        let activeHighlight = isEnabled && isHighlighted
        SketchStyle.cardPaper.setFill()
        shape.fill()
        if isDestructive {
            let fillAlpha: CGFloat = !isEnabled ? 0.03 : activeHighlight ? 0.14 : activeHover ? 0.09 : 0.04
            NSColor.systemRed.withAlphaComponent(fillAlpha).setFill()
            shape.fill()
            NSColor.systemRed.withAlphaComponent(isEnabled ? ((activeHover || activeHighlight) ? 0.72 : 0.42) : 0.2).setStroke()
            shape.lineWidth = 1.0
            shape.stroke()
        } else {
            if style == .tinted, isEnabled {
                SketchStyle.fillHatch(shape, spacing: 6, color: SketchStyle.hatchStroke, lineWidth: 0.9)
            }
            if activeHighlight || activeHover {
                (activeHighlight ? SketchStyle.inkStrongWash : SketchStyle.inkWash).setFill()
                shape.fill()
            }
            let strokeColor: NSColor = !isEnabled ? SketchStyle.inkFaint
                : (style == .tinted || activeHover || activeHighlight) ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder
            strokeColor.setStroke()
            shape.lineWidth = style == .tinted ? 1.15 : 0.95
            shape.stroke()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: ink, .paragraphStyle: paragraph]
        let height = Self.font.ascender - Self.font.descender
        let textRect = NSRect(x: textLeft, y: (bounds.height - height) / 2 - 0.5, width: max(0, bounds.width - textLeft - 10), height: height)
        (title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
    }

    override func drawFocusRingMask() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = max(0, bounds.height / 2)
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled, !hovering else { return }
        hovering = true
        if window != nil { Motion.crossfade(self, duration: Motion.quick, key: "pill.hover") }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        Motion.press(self, down: false)
        guard hovering else { return }
        hovering = false
        if isEnabled, window != nil { Motion.crossfade(self, duration: Motion.hoverOut, key: "pill.hover") }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        Motion.press(self, down: true, amount: 0.95)
        super.mouseDown(with: event)
        Motion.press(self, down: false)
    }

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        playSymbol()
        return super.sendAction(action, to: target)
    }

    /// The symbol's own move when the button is used.
    func playSymbol() {
        guard !Motion.reduced, let name = symbolName, let layer = symbolView.layer, layer.bounds.width > 0 else { return }
        // Turn about the symbol's centre (AppKit layers anchor at a corner).
        let centre = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        let turn = CAKeyframeAnimation(keyPath: "transform")
        let angle: CGFloat
        if name.hasPrefix("arrow.clockwise") || name.hasPrefix("arrow.triangle.2") { angle = -.pi * 2 }
        else if name.hasPrefix("plus") { angle = -.pi / 2 }
        else { angle = 0 }
        func spin(_ a: CGFloat, _ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(centre.x, centre.y, 0)
            t = CATransform3DRotate(t, a, 0, 0, 1)
            t = CATransform3DScale(t, s, s, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -centre.x, -centre.y, 0))
        }
        if angle != 0 {
            turn.values = [spin(0, 1), spin(angle * 0.85, 1.12), spin(angle, 1)]
            turn.keyTimes = [0, 0.75, 1]
            turn.duration = 0.46
        } else {
            // A nod: dip and come back up a little proud.
            turn.values = [spin(0, 1), spin(0, 0.84), spin(0, 1.12), spin(0, 1)]
            turn.keyTimes = [0, 0.3, 0.7, 1]
            turn.duration = 0.34
        }
        turn.timingFunction = Motion.easeOut
        layer.add(turn, forKey: "pill.symbol")
    }
}

extension PanelUI {
    /// A page-level action as a capsule (see `PillButton`).
    @MainActor
    static func makePillButton(_ title: String, symbol: String?, target: AnyObject, action: Selector,
                               tint: NSColor = .controlAccentColor, style: PillButton.Style = .tinted) -> PillButton {
        PillButton(title: title, symbol: symbol, tint: tint, style: style, target: target, action: action)
    }
}
