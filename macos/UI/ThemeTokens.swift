import AppKit
import Foundation
import QuartzCore

enum Motion {
    static let quick: TimeInterval = 0.12
    static let hoverOut: TimeInterval = 0.12
    static let reveal: TimeInterval = 0.18
    static let standard: TimeInterval = 0.24
    static let calm: TimeInterval = 0.32
    static let chartDraw: TimeInterval = 0.56
    static let none: TimeInterval = 0

    static func duration(_ value: TimeInterval, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) -> TimeInterval {
        reduceMotion ? none : value
    }
}

enum ThemeTokens {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let sm: CGFloat = 4
        static let md: CGFloat = 6
        static let lg: CGFloat = 10
    }

    enum Typography {
        static let overviewTitle = NSFont.systemFont(ofSize: 26, weight: .bold)
        static let pageTitle = NSFont.systemFont(ofSize: 17, weight: .semibold)
        static let sectionTitle = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: 13, weight: .regular)
        static let bodyDigits = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        static let listTitle = NSFont.systemFont(ofSize: 13, weight: .medium)
        static let secondary = NSFont.systemFont(ofSize: 12, weight: .regular)
        static let secondaryDigits = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        static let caption = NSFont.systemFont(ofSize: 11, weight: .regular)
        static let attention = NSFont.systemFont(ofSize: 11, weight: .medium)
        static let currentStage = NSFont.systemFont(ofSize: 11, weight: .semibold)
        static let mono = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        static let statistic = NSFont.monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        static let followerTotal = NSFont.monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
        static let followerPlatformTotal = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        static let editor = NSFont.systemFont(ofSize: 15, weight: .regular)
        static let code = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    }

    static func isDark(_ appearance: NSAppearance? = nil) -> Bool {
        let app = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func dynamic(_ name: String, light: @escaping @Sendable () -> NSColor, dark: @escaping @Sendable () -> NSColor) -> NSColor {
        NSColor(name: NSColor.Name("Inchwise.\(name)")) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark() : light()
        }
    }

    static let brandBlue = dynamic(
        "brandBlue",
        light: { NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.98, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 0.30, green: 0.72, blue: 1.00, alpha: 1.0) }
    )

    static let brandCoral = dynamic(
        "brandCoral",
        light: { NSColor(calibratedRed: 0.95, green: 0.34, blue: 0.50, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.60, alpha: 1.0) }
    )

    static let brandViolet = NSColor.systemPurple

    static let canvasBackground = NSColor.windowBackgroundColor
    static let cardSurface: NSColor = {
        if #available(macOS 14, *) { return .quaternarySystemFill }
        return NSColor.labelColor.withAlphaComponent(0.05)
    }()
    /// A top-level card on a page's glow: near-white and a little translucent in light mode (the glow warms it
    /// slightly), a faint lift in dark mode. Paired with `raisedShadow`.
    static let raisedSurface = dynamic(
        "raisedSurface",
        light: { NSColor.white.withAlphaComponent(0.92) },
        dark: { NSColor.white.withAlphaComponent(0.065) }
    )
    /// The page canvas under the glow: a step off white in light mode so raised white cards read as cards.
    static let pageCanvas = dynamic(
        "pageCanvas",
        light: { NSColor(srgbRed: 0.965, green: 0.965, blue: 0.972, alpha: 1) },
        dark: { NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1) }
    )
    static let raisedShadow = dynamic(
        "raisedShadow",
        light: { NSColor(calibratedRed: 0.10, green: 0.08, blue: 0.20, alpha: 0.12) },
        dark: { NSColor.black.withAlphaComponent(0.35) }
    )
    static let raisedBorder = dynamic(
        "raisedBorder",
        light: { NSColor.black.withAlphaComponent(0.05) },
        dark: { NSColor.white.withAlphaComponent(0.07) }
    )
    static let elevatedSurface = NSColor.controlBackgroundColor
    static let subtleSurface = cardSurface
    static let inputSurface = NSColor.textBackgroundColor
    static let hairlineBorder = NSColor.separatorColor
    static let selectionFill = NSColor.controlAccentColor.withAlphaComponent(0.12)
    static let selectionBorder = NSColor.controlAccentColor
    static let dropFill = NSColor.controlAccentColor.withAlphaComponent(0.08)
}

class ThemedPaneBackgroundView: ThemedLayerView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        dynamicBackgroundProvider = { ThemeTokens.canvasBackground }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

}

/// A borderless group, with optional activation and file drop affordances.
final class ThemedGlassCard: ThemedLayerView {
    var customFillColor: NSColor? { didSet { needsDisplay = true } }
    /// A top-level card on a page: raised surface with a soft shadow instead of the flat grey fill.
    var raised = false {
        didSet {
            borderWidthValue = raised ? 0.5 : 0
            dynamicShadowProvider = raised ? { ThemeTokens.raisedShadow } : nil
        }
    }
    var isSelectedCard: Bool = false {
        didSet {
            guard isSelectedCard != oldValue else { return }
            animateAppearanceChange(duration: Motion.reveal)
            updateHoverActions(animated: true)
        }
    }
    var isDropHighlighted: Bool = false {
        didSet {
            guard isDropHighlighted != oldValue else { return }
            let previousBorder = layer?.presentation()?.borderColor ?? layer?.borderColor
            let previousWidth = layer?.presentation()?.borderWidth ?? layer?.borderWidth ?? 0
            borderWidthValue = isDropHighlighted ? 2 : (raised ? 0.5 : 0)
            animateAppearanceChange(duration: Motion.quick, previousBorder: previousBorder, previousBorderWidth: previousWidth)
        }
    }
    var acceptedDropExtensions: [String] = [] {
        didSet {
            if acceptedDropExtensions.isEmpty { unregisterDraggedTypes() }
            else { registerForDraggedTypes([.fileURL]) }
        }
    }
    var onDropFileURL: ((URL) -> Void)?
    var onActivate: (() -> Void)? { didSet { focusRingType = acceptsFirstResponder ? .default : .none } }
    private var pointerArea: NSTrackingArea?
    private var pointerOver = false { didSet { needsDisplay = true } }
    private var rowHasFocus = false
    private var hoverActions: [NSButton] = []

    override var acceptsFirstResponder: Bool { onActivate != nil || hoverActions.contains(where: \.isEnabled) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadiusValue, yRadius: cornerRadiusValue).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard onActivate != nil, let hit = super.hitTest(point) else { return super.hitTest(point) }
        return hit is NSButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        guard let onActivate else { super.mouseDown(with: event); return }
        Motion.press(self, down: true, amount: 0.985)
        window?.makeFirstResponder(self)
        onActivate()
    }

    override func mouseUp(with event: NSEvent) {
        if onActivate != nil { Motion.press(self, down: false) }
        super.mouseUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard [36, 49, 76].contains(event.keyCode) else { super.keyDown(with: event); return }
        if let onActivate { onActivate() }
        else if let action = hoverActions.first(where: \.isEnabled) { action.performClick(nil) }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        rowHasFocus = true
        updateHoverActions(animated: false)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        rowHasFocus = false
        updateHoverActions(animated: false)
        return true
    }

    func revealOnHover(_ buttons: [NSButton]) {
        hoverActions = buttons
        focusRingType = .default
        for button in buttons.compactMap({ $0 as? InlineActionButton }) {
            button.onFocusChanged = { [weak self] in self?.updateHoverActions(animated: false) }
        }
        updateHoverActions(animated: false)
    }

    private func updateHoverActions(animated: Bool) {
        guard !hoverActions.isEmpty else { return }
        let childHasFocus = hoverActions.contains { ($0 as? InlineActionButton)?.hasKeyboardFocus == true }
        let alpha: CGFloat = pointerOver || isSelectedCard || rowHasFocus || childHasFocus ? 1 : 0
        let duration = animated ? Motion.duration(Motion.hoverOut) : 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            for button in hoverActions { button.animator().alphaValue = alpha }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        guard onActivate != nil || !hoverActions.isEmpty else { return }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.removeAnimation(forKey: "hoverBackground")
        pointerOver = true
        updateHoverActions(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        Motion.press(self, down: false)
        let previousColor = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        pointerOver = false
        updateHoverActions(animated: true)
        animateBackground(from: previousColor, duration: Motion.hoverOut)
    }

    init(radius: CGFloat, filled: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValue = radius
        dynamicBackgroundProvider = { [weak self] in
            guard let self else { return .clear }
            if isDropHighlighted { return ThemeTokens.dropFill }
            if isSelectedCard { return ThemeTokens.selectionFill }
            if pointerOver { return ThemeTokens.subtleSurface }
            return customFillColor ?? (filled ? (raised ? ThemeTokens.raisedSurface : ThemeTokens.cardSurface) : .clear)
        }
        dynamicBorderProvider = { [weak self] in
            guard let self else { return nil }
            if isDropHighlighted { return ThemeTokens.selectionBorder }
            return raised ? ThemeTokens.raisedBorder : nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func droppedMatchingURL(_ info: NSDraggingInfo) -> URL? {
        guard !acceptedDropExtensions.isEmpty,
              let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              let url = urls.first,
              acceptedDropExtensions.contains(url.pathExtension.lowercased()) else {
            return nil
        }
        return url
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard droppedMatchingURL(sender) != nil else { return [] }
        isDropHighlighted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropHighlighted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropHighlighted = false
        guard let url = droppedMatchingURL(sender) else { return false }
        onDropFileURL?(url)
        return true
    }
}

/// Layer-backed colors resolved against each view's effective AppKit appearance.
class ThemedLayerView: NSView {
    var dynamicBackgroundProvider: (() -> NSColor)? { didSet { needsDisplay = true } }
    var dynamicBorderProvider: (() -> NSColor?)? { didSet { needsDisplay = true } }
    var cornerRadiusValue: CGFloat = 0 { didSet { layer?.cornerRadius = cornerRadiusValue } }
    var borderWidthValue: CGFloat = 0 { didSet { needsDisplay = true } }
    /// A soft drop shadow (colour per appearance); nil for none. Raised cards on a page's glow use it.
    var dynamicShadowProvider: (() -> NSColor?)? { didSet { needsDisplay = true } }
    var shadowRadiusValue: CGFloat = 10

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        wantsUpdateLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        wantsUpdateLayer = true
    }

    override var wantsUpdateLayer: Bool { get { true } set {} }

    override func updateLayer() {
        layer?.cornerRadius = cornerRadiusValue
        layer?.borderWidth = borderWidthValue
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = dynamicBackgroundProvider?().cgColor
            layer?.borderColor = dynamicBorderProvider?()?.cgColor
            if let shadow = dynamicShadowProvider?() {
                layer?.shadowColor = shadow.cgColor
                layer?.shadowOpacity = 1
                layer?.shadowRadius = shadowRadiusValue
                layer?.shadowOffset = CGSize(width: 0, height: -2)
                layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadiusValue, cornerHeight: cornerRadiusValue, transform: nil)
            } else {
                layer?.shadowOpacity = 0
            }
        }
    }

    override func layout() {
        super.layout()
        if dynamicShadowProvider != nil {
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadiusValue, cornerHeight: cornerRadiusValue, transform: nil)
        }
    }

    /// Turns this view into a raised card: near-white surface, hairline edge, soft shadow.
    func makeRaised() {
        dynamicBackgroundProvider = { ThemeTokens.raisedSurface }
        dynamicBorderProvider = { ThemeTokens.raisedBorder }
        borderWidthValue = 0.5
        dynamicShadowProvider = { ThemeTokens.raisedShadow }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Smoothly transitions the layer's background color from a prior color without layout work.
    func animateBackground(from previousColor: CGColor?, duration: TimeInterval) {
        let resolved = Motion.duration(duration)
        guard resolved > 0, let previousColor, let layer else { needsDisplay = true; return }
        updateLayer()
        let transition = CABasicAnimation(keyPath: "backgroundColor")
        transition.fromValue = previousColor
        transition.toValue = layer.backgroundColor
        transition.duration = resolved
        transition.timingFunction = Motion.easeOut
        layer.add(transition, forKey: "hoverBackground")
    }

    /// Smoothly transitions background, border colour and border width from their current presentation values.
    func animateAppearanceChange(duration: TimeInterval = Motion.quick, previousBorder: CGColor? = nil, previousBorderWidth: CGFloat? = nil) {
        let prevBg = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
        let prevBorder = previousBorder ?? layer?.presentation()?.borderColor ?? layer?.borderColor
        let prevWidth = previousBorderWidth ?? layer?.presentation()?.borderWidth ?? layer?.borderWidth
        let resolved = Motion.duration(duration)
        guard resolved > 0, let layer, window != nil else { needsDisplay = true; return }
        updateLayer()
        if let prevBg, prevBg != layer.backgroundColor {
            let bg = CABasicAnimation(keyPath: "backgroundColor")
            bg.fromValue = prevBg
            bg.toValue = layer.backgroundColor
            bg.duration = resolved
            bg.timingFunction = Motion.easeOut
            layer.add(bg, forKey: "hoverBackground")
        }
        if let prevBorder, prevBorder != layer.borderColor {
            let border = CABasicAnimation(keyPath: "borderColor")
            border.fromValue = prevBorder
            border.toValue = layer.borderColor
            border.duration = resolved
            border.timingFunction = Motion.easeOut
            layer.add(border, forKey: "hoverBorder")
        }
        if let prevWidth, abs(prevWidth - layer.borderWidth) > 0.05 {
            let width = CABasicAnimation(keyPath: "borderWidth")
            width.fromValue = prevWidth
            width.toValue = layer.borderWidth
            width.duration = resolved
            width.timingFunction = Motion.easeOut
            layer.add(width, forKey: "hoverBorderWidth")
        }
    }
}

/// Text editors use the system text surface and native scrolling.
final class ThemedScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .textBackgroundColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .textBackgroundColor
    }
}

/// Non-blocking toast banner for status, save confirmations, and zero-interruption feedback.
final class ToastBannerView: ThemedLayerView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var visibilityToken = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValue = ThemeTokens.Radius.lg
        dynamicBackgroundProvider = { ThemeTokens.elevatedSurface }
        dynamicShadowProvider = { ThemeTokens.raisedShadow }
        shadowRadiusValue = 14
        isHidden = true
        alphaValue = 0

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        label.font = ThemeTokens.Typography.secondary
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        let dismissIcon = NSImageView()
        dismissIcon.translatesAutoresizingMaskIntoConstraints = false
        dismissIcon.setContentHuggingPriority(.required, for: .horizontal)
        if let xSym = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭提示") {
            dismissIcon.image = xSym.withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
            dismissIcon.contentTintColor = .tertiaryLabelColor
        }

        let row = NSStackView(views: [iconView, label, dismissIcon])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 13),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            widthAnchor.constraint(lessThanOrEqualToConstant: 560),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(message: String, symbol: String = "checkmark.circle.fill", tint: NSColor = .systemGreen) {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        visibilityToken &+= 1
        let wasHidden = isHidden || alphaValue < 0.05
        if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            iconView.image = sym.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
            iconView.contentTintColor = tint
        }
        label.stringValue = message
        isHidden = false
        needsDisplay = true
        layoutSubtreeIfNeeded()
        if wasHidden, !Motion.reduced, let layer {
            let from = CATransform3DConcat(Motion.scale(0.96, in: layer.bounds), CATransform3DMakeTranslation(0, -6, 0))
            let spring = Motion.smoothSpring(keyPath: "transform")
            spring.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? from)
            spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
            layer.add(spring, forKey: "toast.motion")
        } else if !wasHidden {
            Motion.crossfade(self, duration: Motion.quick, key: "toast.swap")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.reveal)
            ctx.timingFunction = Motion.easeOut
            animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard !isHidden else { return }
        visibilityToken &+= 1
        let token = visibilityToken
        if !Motion.reduced, let layer {
            let drop = CABasicAnimation(keyPath: "transform")
            drop.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity)
            drop.toValue = NSValue(caTransform3D: CATransform3DConcat(Motion.scale(0.97, in: layer.bounds), CATransform3DMakeTranslation(0, -4, 0)))
            drop.duration = Motion.reveal
            drop.timingFunction = Motion.easeOut
            layer.add(drop, forKey: "toast.motion")
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.duration(Motion.reveal)
            ctx.timingFunction = Motion.easeOut
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.visibilityToken == token else { return }
                self.isHidden = true
                self.layer?.removeAnimation(forKey: "toast.motion")
            }
        })
    }
}
