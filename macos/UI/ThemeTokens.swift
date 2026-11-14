import AppKit
import Foundation

/// Adaptive Light + Dark design system derived from CutLoom's frosted dual-card icon aesthetic:
/// cool frosted glass surfaces with fine specular borders and restrained sky-blue / coral-pink accents.
enum ThemeTokens {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 10
    }

    enum Typography {
        static let pageTitle = NSFont.systemFont(ofSize: 16, weight: .semibold)
        static let sectionTitle = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: 13, weight: .regular)
        static let caption = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        static let mono = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    }

    static func isDark(_ appearance: NSAppearance? = nil) -> Bool {
        let app = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        return app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func dynamic(_ name: String, light: @escaping @Sendable () -> NSColor, dark: @escaping @Sendable () -> NSColor) -> NSColor {
        NSColor(name: NSColor.Name("CutLoom.\(name)")) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark() : light()
        }
    }

    static let brandBlue = dynamic(
        "brandBlue",
        light: { NSColor(calibratedRed: 0.16, green: 0.56, blue: 0.98, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 0.30, green: 0.72, blue: 1.00, alpha: 1.0) }
    )

    static let brandIndigo = dynamic(
        "brandIndigo",
        light: { NSColor(calibratedRed: 0.30, green: 0.46, blue: 0.96, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 0.44, green: 0.60, blue: 1.00, alpha: 1.0) }
    )

    static let brandCoral = dynamic(
        "brandCoral",
        light: { NSColor(calibratedRed: 0.95, green: 0.34, blue: 0.50, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.60, alpha: 1.0) }
    )

    static let brandViolet = dynamic(
        "brandViolet",
        light: { NSColor(calibratedRed: 0.48, green: 0.41, blue: 0.94, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 0.61, green: 0.54, blue: 1.00, alpha: 1.0) }
    )

    static let canvasBackground = dynamic(
        "canvasBackground",
        light: { NSColor(calibratedRed: 0.948, green: 0.960, blue: 0.980, alpha: 1.0) },
        dark: { NSColor(calibratedRed: 0.082, green: 0.090, blue: 0.116, alpha: 1.0) }
    )

    static let cardSurface = dynamic(
        "cardSurface",
        light: { NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 0.86) },
        dark: { NSColor(calibratedRed: 0.135, green: 0.149, blue: 0.192, alpha: 0.90) }
    )

    static let elevatedSurface = dynamic(
        "elevatedSurface",
        light: { NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 0.96) },
        dark: { NSColor(calibratedRed: 0.172, green: 0.190, blue: 0.242, alpha: 0.96) }
    )

    static let subtleSurface = dynamic(
        "subtleSurface",
        light: { NSColor(calibratedRed: 0.12, green: 0.18, blue: 0.30, alpha: 0.042) },
        dark: { NSColor(calibratedWhite: 1.0, alpha: 0.055) }
    )

    static let inputSurface = dynamic(
        "inputSurface",
        light: { NSColor(calibratedRed: 0.992, green: 0.996, blue: 1.00, alpha: 0.94) },
        dark: { NSColor(calibratedRed: 0.068, green: 0.075, blue: 0.098, alpha: 0.92) }
    )

    static let hairlineBorder = dynamic(
        "hairlineBorder",
        light: { NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.28, alpha: 0.09) },
        dark: { NSColor(calibratedRed: 0.72, green: 0.82, blue: 1.00, alpha: 0.13) }
    )

    static let selectionFill = dynamic(
        "selectionFill",
        light: { NSColor(calibratedRed: 0.18, green: 0.56, blue: 0.98, alpha: 0.11) },
        dark: { NSColor(calibratedRed: 0.30, green: 0.72, blue: 1.00, alpha: 0.18) }
    )

    static let selectionBorder = dynamic(
        "selectionBorder",
        light: { NSColor(calibratedRed: 0.22, green: 0.52, blue: 0.98, alpha: 0.72) },
        dark: { NSColor(calibratedRed: 0.38, green: 0.75, blue: 1.00, alpha: 0.82) }
    )

    static func accentGradient(highlighted: Bool, enabled: Bool) -> NSGradient? {
        let base = NSColor.controlAccentColor
        let alpha: CGFloat = !enabled ? 0.38 : (highlighted ? 0.86 : 1.0)
        return NSGradient(colors: [
            base.withAlphaComponent(alpha),
            base.withAlphaComponent(alpha),
        ])
    }

    static func acceptMediaFileURL(from draggingInfo: NSDraggingInfo) -> URL? {
        guard let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] else {
            return nil
        }
        let exts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "gif", "mp4", "mov", "m4v"]
        return urls.first { exts.contains($0.pathExtension.lowercased()) }
    }
}

/// Root pane container that re-resolves canvas background on Light/Dark appearance switches.
class ThemedPaneBackgroundView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        wantsUpdateLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { get { true } set {} }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = ThemeTokens.canvasBackground.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Frosted glass card that dynamically refreshes its background & border across Light/Dark changes.
final class ThemedGlassCard: NSView {
    var radius: CGFloat = ThemeTokens.Radius.md { didSet { layer?.cornerRadius = radius } }
    var borderWidthValue: CGFloat = 0.75 { didSet { needsDisplay = true } }
    var customFillColor: NSColor? { didSet { needsDisplay = true } }
    var customBorderColor: NSColor? { didSet { needsDisplay = true } }
    var isSelectedCard: Bool = false { didSet { needsDisplay = true } }
    var isDropHighlighted: Bool = false { didSet { needsDisplay = true } }
    var acceptedDropExtensions: [String] = [] {
        didSet {
            if acceptedDropExtensions.isEmpty { unregisterDraggedTypes() }
            else { registerForDraggedTypes([.fileURL]) }
        }
    }
    var onDropFileURL: ((URL) -> Void)?

    init(radius: CGFloat = ThemeTokens.Radius.md, borderWidth: CGFloat = 0.75) {
        self.radius = radius
        self.borderWidthValue = borderWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        wantsUpdateLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { get { true } set {} }

    override func updateLayer() {
        layer?.cornerRadius = radius
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isDropHighlighted {
                layer?.backgroundColor = ThemeTokens.selectionFill.cgColor
                layer?.borderColor = ThemeTokens.brandCoral.withAlphaComponent(0.90).cgColor
                layer?.borderWidth = 1.6
            } else if isSelectedCard {
                layer?.backgroundColor = (customFillColor ?? ThemeTokens.selectionFill).cgColor
                layer?.borderColor = (customBorderColor ?? ThemeTokens.selectionBorder).cgColor
                layer?.borderWidth = 1.35
            } else {
                layer?.backgroundColor = (customFillColor ?? ThemeTokens.cardSurface).cgColor
                layer?.borderColor = (customBorderColor ?? ThemeTokens.hairlineBorder).cgColor
                layer?.borderWidth = borderWidthValue
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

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

/// Dynamic pill container whose subtle tint refreshes cleanly across Light/Dark transitions.
class ThemedLayerView: NSView {
    var dynamicBackgroundProvider: (() -> NSColor)? { didSet { needsDisplay = true } }
    var dynamicBorderProvider: (() -> NSColor?)? { didSet { needsDisplay = true } }
    var cornerRadiusValue: CGFloat = 0 { didSet { layer?.cornerRadius = cornerRadiusValue } }
    var borderWidthValue: CGFloat = 0 { didSet { needsDisplay = true } }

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
            if let bg = dynamicBackgroundProvider?() {
                layer?.backgroundColor = bg.cgColor
            }
            layer?.borderColor = dynamicBorderProvider?()?.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// NSScrollView wrapper whose surface background & hairline border dynamically re-resolve in Dark Mode.
final class ThemedScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        wantsUpdateLayer = true
        layer?.cornerRadius = ThemeTokens.Radius.md
        layer?.borderWidth = 0.75
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        wantsUpdateLayer = true
    }

    override var wantsUpdateLayer: Bool { get { true } set {} }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundColor = ThemeTokens.inputSurface
            layer?.backgroundColor = ThemeTokens.inputSurface.cgColor
            layer?.borderColor = ThemeTokens.hairlineBorder.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Non-blocking toast banner for status, save confirmations, and zero-interruption feedback.
final class ToastBannerView: NSView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var currentTint: NSColor = ThemeTokens.brandBlue

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        wantsUpdateLayer = true
        layer?.cornerRadius = ThemeTokens.Radius.lg
        layer?.borderWidth = 0.9
        isHidden = true
        alphaValue = 0

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        label.font = .systemFont(ofSize: 12, weight: .medium)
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

    override var wantsUpdateLayer: Bool { get { true } set {} }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = ThemeTokens.elevatedSurface.cgColor
            layer?.borderColor = currentTint.withAlphaComponent(0.45).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func show(message: String, symbol: String = "checkmark.circle.fill", tint: NSColor = ThemeTokens.brandBlue) {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        currentTint = tint
        if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            iconView.image = sym.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
            iconView.contentTintColor = tint
        }
        label.stringValue = message
        isHidden = false
        needsDisplay = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard !isHidden else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.alphaValue == 0 {
                    self?.isHidden = true
                }
            }
        })
    }
}
