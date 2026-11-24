import AppKit

/// Top-left coordinate system view for NSScrollView document containers and stack hosts.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Inline status or platform metadata.
final class StatusDotLabel: NSView {
    private let dotSize: CGFloat
    private var tint: NSColor
    /// A platform's own tile in place of the dot (see `platform(_:text:)`).
    private var logo: NSImage?
    let label: NSTextField

    /// 「[logo] B站」: the platform's icon instead of a coloured dot. `text` defaults to the platform's name.
    static func platform(_ platform: String?, text: String? = nil, logoSize: CGFloat = 14) -> StatusDotLabel {
        let view = StatusDotLabel(text: text ?? PanelUI.displayPlatformName(platform), tint: PanelUI.platformColor(platform), dotSize: logoSize)
        view.logo = PlatformLogo.image(for: platform, size: logoSize)
        view.needsDisplay = true
        return view
    }

    init(text: String, tint: NSColor, dotSize: CGFloat = 7) {
        self.dotSize = dotSize
        self.tint = tint
        label = PanelUI.makeInlineCaption(text, size: 12)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: dotSize + ThemeTokens.Spacing.xs),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        update(text: text, tint: tint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let textSize = label.intrinsicContentSize
        return NSSize(width: dotSize + ThemeTokens.Spacing.xs + textSize.width, height: max(dotSize, textSize.height))
    }

    func update(text: String, tint: NSColor) {
        label.stringValue = text
        label.toolTip = text
        self.tint = tint
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let mark = NSRect(x: 0, y: (bounds.midY - dotSize / 2).rounded(), width: dotSize, height: dotSize)
        if let logo {
            logo.draw(in: mark)
            return
        }
        tint.setFill()
        NSBezierPath(ovalIn: mark).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// A compact label that uses a filled treatment when it needs attention.
final class PillBadgeView: ThemedLayerView {
    var onActivate: (() -> Void)? {
        didSet {
            focusRingType = onActivate == nil ? .none : .default
            // A tappable pill is a button to VoiceOver, filled or not.
            setAccessibilityElement(onActivate != nil)
            window?.invalidateCursorRects(for: self)
            updateTrackingAreas()
            updateChipChrome()
            invalidateIntrinsicContentSize()
        }
    }
    override var acceptsFirstResponder: Bool { onActivate != nil }
    // Unfilled, it is only coloured text: the pointing hand says it can be clicked.
    override func resetCursorRects() {
        if onActivate != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard onActivate != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard onActivate != nil, !hovering else { return }
        hovering = true
        updateHoverVisual()
    }

    override func mouseExited(with event: NSEvent) {
        guard hovering else { return }
        hovering = false
        updateHoverVisual()
    }

    override func mouseDown(with event: NSEvent) {
        guard let onActivate else { super.mouseDown(with: event); return }
        Motion.pop(self, from: 0.93)
        window?.makeFirstResponder(self)
        onActivate()
    }

    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode), let onActivate {
            Motion.pop(self, from: 0.93)
            onActivate()
        } else { super.keyDown(with: event) }
    }

    private let label = NSTextField(labelWithString: "")
    private var horizontalInsets: [NSLayoutConstraint] = []
    private(set) var isFilled = false
    private var baseTint: NSColor = .controlAccentColor
    private var hovering = false

    private func updateHoverVisual() {
        if isFilled {
            let previous = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let tint = baseTint, hovered = hovering
            dynamicBackgroundProvider = { tint.withAlphaComponent(hovered ? 0.19 : 0.12) }
            animateBackground(from: previous, duration: Motion.quick)
            return
        }
        if onActivate != nil {
            let hovered = hovering
            dynamicBackgroundProvider = { hovered ? SketchStyle.inkWash : SketchStyle.cardPaper }
            dynamicBorderProvider = { hovered ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder }
            animateAppearanceChange(duration: Motion.quick)
            return
        }
        let duration = Motion.duration(Motion.quick)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = Motion.easeOut
            label.animator().alphaValue = hovering ? 0.72 : 1.0
        }
    }

    private func updateChipChrome() {
        guard !isFilled else { return }
        if onActivate != nil {
            let hovered = hovering
            borderWidthValue = 0.9
            dynamicBackgroundProvider = { hovered ? SketchStyle.inkWash : SketchStyle.cardPaper }
            dynamicBorderProvider = { hovered ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder }
            for inset in horizontalInsets { inset.constant = ThemeTokens.Spacing.sm }
        } else {
            borderWidthValue = 0
            dynamicBackgroundProvider = nil
            dynamicBorderProvider = nil
            for inset in horizontalInsets { inset.constant = 0 }
        }
    }

    init(text: String, tint: NSColor, textColor: NSColor? = nil, attention: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValue = 9
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
        addSubview(label)
        horizontalInsets = [label.leadingAnchor.constraint(equalTo: leadingAnchor), trailingAnchor.constraint(equalTo: label.trailingAnchor)]
        NSLayoutConstraint.activate(horizontalInsets)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        update(text: text, tint: tint, textColor: textColor, attention: attention)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, tint: NSColor, textColor: NSColor? = nil, attention: Bool = false) {
        isFilled = attention
        baseTint = tint
        label.stringValue = text
        label.font = attention ? ThemeTokens.Typography.attention : ThemeTokens.Typography.secondary
        label.textColor = textColor ?? (attention ? tint : .secondaryLabelColor)
        label.toolTip = text
        if attention {
            borderWidthValue = 0
            dynamicBorderProvider = nil
            for inset in horizontalInsets { inset.constant = ThemeTokens.Spacing.sm }
            let hovered = hovering
            dynamicBackgroundProvider = { tint.withAlphaComponent(hovered ? 0.19 : 0.12) }
        } else {
            updateChipChrome()
        }
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let height = label.intrinsicContentSize.height + ThemeTokens.Spacing.xs
        return NSSize(width: NSView.noIntrinsicMetric, height: onActivate == nil ? height : max(24, height))
    }
}

final class AccentButton: QuietButton {
    override func configure() {
        super.configure()
        bezelColor = .controlAccentColor
    }

    override var isPrimaryInkStyle: Bool { true }
}

class InlineActionButton: NSButton {
    var onFocusChanged: (() -> Void)?
    private(set) var hasKeyboardFocus = false

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        hasKeyboardFocus = true
        onFocusChanged?()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        hasKeyboardFocus = false
        onFocusChanged?()
        return true
    }
}

final class SoftPopupButton: NSPopUpButton {
    convenience init() {
        self.init(frame: .zero, pullsDown: false)
    }

    override init(frame frameRect: NSRect, pullsDown flag: Bool) {
        super.init(frame: frameRect, pullsDown: flag)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        bezelStyle = .rounded
        controlSize = .regular
        font = ThemeTokens.Typography.secondary
        setContentCompressionResistancePriority(.init(249), for: .horizontal)
    }
}

final class SoftTextField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBezeled = true
        bezelStyle = .roundedBezel
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        focusRingType = .exterior
        font = ThemeTokens.Typography.body
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        setContentCompressionResistancePriority(.init(249), for: .horizontal)
        setContentHuggingPriority(.init(249), for: .horizontal)
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: min(base.width, 96), height: max(24, base.height))
    }
}

class QuietButton: NSButton {
    private var hovering = false
    var isPrimaryInkStyle: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func configure() {
        isBordered = false
        setButtonType(.momentaryChange)
        font = NSFont.systemFont(ofSize: 12, weight: isPrimaryInkStyle ? .medium : .regular)
    }

    private var drawFont: NSFont {
        if controlSize == .small {
            return NSFont.systemFont(ofSize: 11, weight: isPrimaryInkStyle ? .semibold : .medium)
        }
        return font ?? NSFont.systemFont(ofSize: 12, weight: isPrimaryInkStyle ? .medium : .regular)
    }

    override var intrinsicContentSize: NSSize {
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: drawFont]).width)
        return NSSize(width: max(48, titleWidth + 24), height: controlSize == .small ? 24 : 28)
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { hovering = false }
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = min(7, max(0, min(bounds.width, bounds.height) / 2))
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 1.5, bounds.height > 1.5 else { return }
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = min(7, max(0, min(rect.width, rect.height) / 2))
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let activeHover = isEnabled && hovering
        let activeHighlight = isEnabled && isHighlighted
        if isPrimaryInkStyle {
            let fill = isEnabled ? SketchStyle.primaryFill.withAlphaComponent(activeHighlight ? 0.78 : activeHover ? 0.88 : 1.0)
                : SketchStyle.inkFaint
            fill.setFill()
            path.fill()
            SketchStyle.inkStrongBorder.withAlphaComponent(isEnabled ? 1 : 0.35).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        } else {
            (activeHighlight ? SketchStyle.inkStrongWash : activeHover ? SketchStyle.inkWash : SketchStyle.cardPaper).setFill()
            path.fill()
            (isEnabled ? ((activeHover || activeHighlight) ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder) : SketchStyle.inkFaint).setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }
        let fg: NSColor = isPrimaryInkStyle ? (isEnabled ? SketchStyle.primaryText : .tertiaryLabelColor)
            : (isEnabled ? SketchStyle.ink : .tertiaryLabelColor)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: drawFont, .foregroundColor: fg, .paragraphStyle: style]
        let textHeight = drawFont.ascender - drawFont.descender
        let textRect = NSRect(x: 6, y: (bounds.height - textHeight) / 2 - 0.5, width: max(0, bounds.width - 12), height: textHeight)
        (title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }
}
