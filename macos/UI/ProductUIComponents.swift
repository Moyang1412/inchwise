import AppKit

/// Top-left coordinate system view for NSScrollView document containers and stack hosts.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Compact pill badge with dynamically adapting frosted glass tint & hairline border.
final class PillBadgeView: ThemedLayerView {
    private let label = NSTextField(labelWithString: "")
    private var pillTint: NSColor = ThemeTokens.brandBlue

    init(text: String, tint: NSColor, textColor: NSColor? = nil) {
        self.pillTint = tint
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cornerRadiusValue = 9
        borderWidthValue = 0.6
        dynamicBackgroundProvider = { [weak self] in
            let t = self?.pillTint ?? ThemeTokens.brandBlue
            return t.withAlphaComponent(ThemeTokens.isDark(self?.effectiveAppearance) ? 0.22 : 0.13)
        }
        dynamicBorderProvider = { [weak self] in
            let t = self?.pillTint ?? ThemeTokens.brandBlue
            return t.withAlphaComponent(ThemeTokens.isDark(self?.effectiveAppearance) ? 0.36 : 0.20)
        }

        label.stringValue = text
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = textColor ?? tint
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
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2.5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2.5),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, tint: NSColor, textColor: NSColor? = nil) {
        pillTint = tint
        label.stringValue = text
        label.textColor = textColor ?? tint
        needsDisplay = true
    }
}

final class BrandMarkView: NSView {
    private static let cachedLightImage: NSImage? = {
        if let path = Bundle.main.path(forResource: "BrandMark", ofType: "png"),
           let img = NSImage(contentsOfFile: path) {
            return img
        }
        if let icnsPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let img = NSImage(contentsOfFile: icnsPath) {
            return img
        }
        return nil
    }()

    private static let cachedDarkImage: NSImage? = {
        if let path = Bundle.main.path(forResource: "BrandMark-Dark", ofType: "png"),
           let img = NSImage(contentsOfFile: path) {
            return img
        }
        if let icnsPath = Bundle.main.path(forResource: "AppIcon-Dark", ofType: "icns"),
           let img = NSImage(contentsOfFile: icnsPath) {
            return img
        }
        return nil
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let clip = NSBezierPath(roundedRect: rect, xRadius: 8.5, yRadius: 8.5)
        let isDark = ThemeTokens.isDark(effectiveAppearance)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()

        let img = isDark ? (Self.cachedDarkImage ?? Self.cachedLightImage) : Self.cachedLightImage
        if let img {
            // Zoom ~18% so the centered 824/1024 squircle fills the compact sidebar badge cleanly
            let inset = -rect.width * 0.115
            img.draw(in: rect.insetBy(dx: inset, dy: inset), from: .zero, operation: .sourceOver, fraction: 1.0)
        } else {
            let bg = isDark
                ? NSGradient(colors: [
                    NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.21, alpha: 1),
                    NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1),
                ])
                : NSGradient(colors: [
                    NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 1),
                    NSColor(calibratedRed: 0.87, green: 0.90, blue: 0.95, alpha: 1),
                ])
            bg?.draw(in: rect, angle: -35)

            let blueRect = NSRect(x: rect.minX + 6, y: rect.midY - 4, width: 15, height: 11)
            ThemeTokens.brandBlue.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: blueRect, xRadius: 3, yRadius: 3).fill()

            let coralRect = NSRect(x: rect.midX - 3, y: rect.minY + 6, width: 15, height: 11)
            ThemeTokens.brandCoral.withAlphaComponent(0.88).setFill()
            NSBezierPath(roundedRect: coralRect, xRadius: 3, yRadius: 3).fill()

            let gem = NSBezierPath(ovalIn: NSRect(x: bounds.midX - 4.5, y: bounds.midY - 4.5, width: 9, height: 9))
            (isDark ? NSColor(calibratedRed: 0.15, green: 0.17, blue: 0.23, alpha: 0.96) : NSColor.white.withAlphaComponent(0.95)).setFill()
            gem.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        ThemeTokens.hairlineBorder.setStroke()
        clip.lineWidth = 0.75
        clip.stroke()
    }
}

final class SidebarNavButton: NSButton {
    var badgeCount: Int = 0 { didSet { needsDisplay = true } }
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBordered = false
        imagePosition = .imageLeading
        alignment = .left
        font = .systemFont(ofSize: 13, weight: .medium)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.sm, yRadius: ThemeTokens.Radius.sm)
        let isSelected = (state == .on)
        let isDark = ThemeTokens.isDark(effectiveAppearance)
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.22 : 0.14).setFill()
            path.fill()
            let barRect = NSRect(x: rect.minX + 3, y: rect.minY + 6, width: 3, height: max(8, rect.height - 12))
            let bar = NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5)
            NSColor.controlAccentColor.setFill()
            bar.fill()
        } else if isHighlighted {
            ThemeTokens.subtleSurface.setFill()
            path.fill()
        }

        let fg: NSColor = isSelected ? .controlAccentColor : .labelColor
        if let img = image {
            let iconSize: CGFloat = 15
            let iconRect = NSRect(x: rect.minX + 12, y: rect.midY - iconSize / 2, width: iconSize, height: iconSize)
            if let tinted = img.copy() as? NSImage {
                tinted.lockFocus()
                fg.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.draw(in: iconRect)
            } else {
                img.draw(in: iconRect)
            }
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: isSelected ? .semibold : .medium),
            .foregroundColor: fg,
        ]
        let tSize = (cleanTitle as NSString).size(withAttributes: attrs)
        let rightSpace: CGFloat = badgeCount > 0 ? 40 : 10
        let textRect = NSRect(
            x: rect.minX + 34,
            y: rect.midY - tSize.height / 2 - 0.5,
            width: max(20, rect.width - 34 - rightSpace),
            height: tSize.height + 2
        )
        (cleanTitle as NSString).draw(in: textRect, withAttributes: attrs)

        if badgeCount > 0 {
            let text = badgeCount > 99 ? "99+" : "\(badgeCount)"
            let bAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: isSelected ? NSColor.white : NSColor.secondaryLabelColor,
            ]
            let size = (text as NSString).size(withAttributes: bAttr)
            let pillW = max(18, size.width + 10)
            let pillH: CGFloat = 17
            let pillRect = NSRect(x: bounds.maxX - pillW - 8, y: bounds.midY - pillH / 2, width: pillW, height: pillH)
            let pillColor = isSelected ? ThemeTokens.brandCoral : ThemeTokens.subtleSurface
            pillColor.setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2, yRadius: pillH / 2).fill()
            (text as NSString).draw(at: NSPoint(x: pillRect.midX - size.width / 2, y: pillRect.midY - size.height / 2), withAttributes: bAttr)
        }
    }
}

final class AccentButton: NSButton {
    override var isHighlighted: Bool { didSet { needsDisplay = true } }
    override var isEnabled: Bool { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .semibold)
        contentTintColor = .white
    }

    private func effectiveFont() -> NSFont {
        if controlSize == .small {
            return NSFont.systemFont(ofSize: 11, weight: .semibold)
        }
        return font ?? NSFont.systemFont(ofSize: 12, weight: .semibold)
    }

    override var intrinsicContentSize: NSSize {
        let drawFont = effectiveFont()
        let textW = ceil((title as NSString).size(withAttributes: [.font: drawFont]).width)
        let textH = ceil((title as NSString).size(withAttributes: [.font: drawFont]).height)
        let padW: CGFloat = controlSize == .small ? 20 : 28
        let minH: CGFloat = controlSize == .small ? 24 : 30
        let minW: CGFloat = controlSize == .small ? 36 : 44
        return NSSize(width: max(minW, textW + padW), height: max(minH, textH + (controlSize == .small ? 9 : 13)))
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.sm, yRadius: ThemeTokens.Radius.sm)
        let baseColor = NSColor.controlAccentColor
        let fillColor: NSColor
        if !isEnabled {
            fillColor = baseColor.withAlphaComponent(0.38)
        } else if isHighlighted {
            fillColor = baseColor.blended(withFraction: 0.16, of: .black) ?? baseColor.withAlphaComponent(0.85)
        } else {
            fillColor = baseColor
        }
        fillColor.setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.12).setStroke()
        path.lineWidth = 0.5
        path.stroke()

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: effectiveFont(),
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1.0 : 0.7),
            .paragraphStyle: para,
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let textRect = NSRect(x: rect.minX + 6, y: (bounds.height - size.height) / 2 - 0.5, width: rect.width - 12, height: size.height + 2)
        (title as NSString).draw(in: textRect, withAttributes: attrs)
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
        font = .systemFont(ofSize: 12, weight: .medium)
        setContentCompressionResistancePriority(.init(249), for: .horizontal)
    }
}

private final class PaddedTextFieldCell: NSTextFieldCell {
    private let padding = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        super.drawingRect(forBounds: rect.insetBy(dx: padding.left, dy: padding.top))
    }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        super.titleRect(forBounds: rect.insetBy(dx: padding.left, dy: padding.top))
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: rect.insetBy(dx: padding.left, dy: padding.top), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: rect.insetBy(dx: padding.left, dy: padding.top), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

final class SoftTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { PaddedTextFieldCell.self }
        set {}
    }

    override var isEditable: Bool { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBezeled = false
        isBordered = false
        drawsBackground = false
        focusRingType = .exterior
        font = .systemFont(ofSize: 12.5)
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        setContentCompressionResistancePriority(.init(249), for: .horizontal)
        setContentHuggingPriority(.init(249), for: .horizontal)
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: min(base.width, 96), height: max(30, base.height + 12))
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.sm, yRadius: ThemeTokens.Radius.sm)
        let isFocused = (window?.firstResponder != nil && window?.firstResponder === currentEditor())
        (isEditable ? ThemeTokens.inputSurface : ThemeTokens.subtleSurface).setFill()
        path.fill()
        (isFocused ? ThemeTokens.brandBlue.withAlphaComponent(0.75) : ThemeTokens.hairlineBorder).setStroke()
        path.lineWidth = isFocused ? 1.2 : 0.8
        path.stroke()
        super.draw(dirtyRect)
    }
}

final class QuietButton: NSButton {
    override var isHighlighted: Bool { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBordered = false
        font = .systemFont(ofSize: 12, weight: .medium)
    }

    private func effectiveFont() -> NSFont {
        if controlSize == .small {
            return NSFont.systemFont(ofSize: 11, weight: .medium)
        }
        return font ?? NSFont.systemFont(ofSize: 12, weight: .medium)
    }

    override var intrinsicContentSize: NSSize {
        let drawFont = effectiveFont()
        let textW = ceil((title as NSString).size(withAttributes: [.font: drawFont]).width)
        let textH = ceil((title as NSString).size(withAttributes: [.font: drawFont]).height)
        let padW: CGFloat = controlSize == .small ? 18 : 26
        let minH: CGFloat = controlSize == .small ? 24 : 29
        let minW: CGFloat = controlSize == .small ? 34 : 42
        return NSSize(width: max(minW, textW + padW), height: max(minH, textH + (controlSize == .small ? 8 : 11)))
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.sm, yRadius: ThemeTokens.Radius.sm)
        let bg = isHighlighted ? ThemeTokens.selectionFill : ThemeTokens.cardSurface
        bg.setFill()
        path.fill()
        (isHighlighted ? ThemeTokens.selectionBorder : ThemeTokens.hairlineBorder).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: effectiveFont(),
            .foregroundColor: isEnabled ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            .paragraphStyle: para,
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let textRect = NSRect(x: rect.minX + 6, y: (bounds.height - size.height) / 2 - 0.5, width: rect.width - 12, height: size.height + 2)
        (title as NSString).draw(in: textRect, withAttributes: attrs)
    }
}
