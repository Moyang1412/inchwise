import AppKit
import Foundation

/// Visual episode poster thumbnail: renders actual uploaded/extracted cover image with aspect-fill crop,
/// or a crisp stylized platform/issue poster fallback when no image has been added yet.
final class CoverThumbnailView: NSView {
    var coverImage: NSImage? { didSet { needsDisplay = true } }
    var titleText: String = "" { didSet { needsDisplay = true } }
    var issueCode: String? { didSet { needsDisplay = true } }
    var platformName: String? { didSet { needsDisplay = true } }
    var accentColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 8 { didSet { needsDisplay = true } }
    var compactMode: Bool = false { didSet { needsDisplay = true } }
    var neutralPlaceholder = false { didSet { needsDisplay = true } }
    var showsMetadata = true { didSet { needsDisplay = true } }
    /// Cover wall: the poster rises 2 % with a soft shadow while hovered (120 ms; no scale under Reduce Motion).
    var liftsOnHover = false
    private(set) var isLifted = false
    var onClick: (() -> Void)?
    var onDropFileURL: ((URL) -> Void)? {
        didSet {
            if onDropFileURL != nil {
                registerForDraggedTypes([.fileURL])
            }
        }
    }

    private var isHovered = false
    private var isDropActive = false
    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard onDropFileURL != nil, ThemeTokens.acceptMediaFileURL(from: sender) != nil else { return [] }
        isDropActive = true
        needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if isDropActive {
            isDropActive = false
            needsDisplay = true
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropActive = false
        needsDisplay = true
        guard let onDropFileURL, let url = ThemeTokens.acceptMediaFileURL(from: sender) else { return false }
        onDropFileURL(url)
        return true
    }

    func configure(item: ContentItem, image: NSImage?, compact: Bool = false) {
        self.coverImage = image
        let selectedPkg = item.packagingOptions.first(where: { $0.isSelected }) ?? item.packagingOptions.first
        let pkgCover = selectedPkg?.coverText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.titleText = pkgCover.isEmpty ? item.title : pkgCover
        self.issueCode = PanelUI.extractIssueSummary(from: item.body)?.replacingOccurrences(of: "期号：", with: "")
        self.platformName = item.platform.map { PanelUI.displayPlatformName($0) }
        self.accentColor = PanelUI.platformColor(item.platform)
        self.compactMode = compact
        needsDisplay = true
    }

    func configureEmpty(placeholder: String = "未选择") {
        self.coverImage = nil
        self.titleText = placeholder
        self.issueCode = nil
        self.platformName = nil
        self.accentColor = .secondaryLabelColor
        self.compactMode = false
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        if onClick != nil { isHovered = true; needsDisplay = true; setLifted(true) }
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered { isHovered = false; needsDisplay = true }
        setLifted(false)
    }

    func setLifted(_ lifted: Bool) {
        guard liftsOnHover, lifted != isLifted else { return }
        isLifted = lifted
        wantsLayer = true
        guard let layer else { return }
        let duration = Motion.duration(Motion.hoverOut)
        let cx = layer.bounds.midX, cy = layer.bounds.midY
        var target = CATransform3DIdentity
        if lifted, duration > 0 {
            target = CATransform3DMakeTranslation(cx, cy, 0)
            target = CATransform3DScale(target, 1.02, 1.02, 1)
            target = CATransform3DTranslate(target, -cx, -cy, 0)
        }
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: -3)
        layer.shadowRadius = 8
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        CATransaction.setDisableActions(duration == 0)
        let fromTransform = layer.presentation()?.transform ?? layer.transform
        let fromOpacity = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.transform = target
        layer.shadowOpacity = lifted ? 0.22 : 0
        if duration > 0 {
            let scale = CABasicAnimation(keyPath: "transform")
            scale.fromValue = NSValue(caTransform3D: fromTransform)
            scale.toValue = NSValue(caTransform3D: target)
            scale.duration = duration
            layer.add(scale, forKey: "lift")
            let shadow = CABasicAnimation(keyPath: "shadowOpacity")
            shadow.fromValue = fromOpacity
            shadow.toValue = layer.shadowOpacity
            shadow.duration = duration
            layer.add(shadow, forKey: "liftShadow")
        }
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        if let onClick {
            window?.makeFirstResponder(self)
            onClick()
        } else { super.mouseDown(with: event) }
    }

    override var acceptsFirstResponder: Bool { onClick != nil }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }

    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode), let onClick { onClick() }
        else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard rect.width > 8, rect.height > 8 else { return }
        let clip = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)

        NSGraphicsContext.saveGraphicsState()
        clip.addClip()

        if let img = coverImage, img.size.width > 0, img.size.height > 0 {
            let targetRatio = rect.width / rect.height
            let imgRatio = img.size.width / img.size.height
            let drawRect: NSRect
            if imgRatio > targetRatio {
                let w = rect.height * imgRatio
                drawRect = NSRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height)
            } else {
                let h = rect.width / imgRatio
                drawRect = NSRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
            }
            img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)

            if showsMetadata, issueCode?.isEmpty == false {
                let vignette = NSGradient(colors: [NSColor.black.withAlphaComponent(0.68), .clear])
                vignette?.draw(in: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.42), angle: 90)
            }
        } else if neutralPlaceholder || (compactMode && (issueCode ?? "").isEmpty && (platformName ?? "").isEmpty) {
            // No cover and nothing meaningful to badge: a quiet photo glyph, never clipped title initials.
            ThemeTokens.cardSurface.setFill()
            rect.fill()
            let size = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            let style = size.applying(.init(hierarchicalColor: .secondaryLabelColor))
            let symbol = NSImage(systemSymbolName: "photo", accessibilityDescription: "无封面")?.withSymbolConfiguration(style)
            if let symbol {
                let box = NSRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height)
                symbol.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1)
            }
        } else {
            ThemeTokens.cardSurface.setFill()
            rect.fill()

            if compactMode {
                let badge: String
                if let issue = issueCode, !issue.isEmpty {
                    badge = "#\(issue)"
                } else if let plat = platformName, !plat.isEmpty {
                    // No issue number: the platform's own tile says what this is better than two characters.
                    let side = max(12, min(22, min(rect.width, rect.height) * 0.45)).rounded()
                    PlatformLogo.image(for: plat, size: side).draw(in: NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side),
                                                                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    badge = ""
                } else {
                    badge = String(titleText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
                }
                if !badge.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    para.lineBreakMode = .byTruncatingTail
                    let fontSize = max(9.5, min(11.5, rect.height * 0.30))
                    let attr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular),
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .paragraphStyle: para,
                    ]
                    let sz = (badge as NSString).size(withAttributes: attr)
                    let box = NSRect(x: rect.minX + 4, y: rect.midY - sz.height / 2, width: rect.width - 8, height: sz.height + 2)
                    (badge as NSString).draw(in: box, withAttributes: attr)
                }
            } else {
                if let plat = platformName, !plat.isEmpty {
                    let displayPlat = PanelUI.displayPlatformName(plat)
                    let pAttr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 10, weight: .regular),
                        .foregroundColor: NSColor.secondaryLabelColor,
                    ]
                    let width = max(0, min(rect.width - 24, ceil((displayPlat as NSString).size(withAttributes: pAttr).width)))
                    let caption = NSRect(x: rect.maxX - width - 8, y: rect.maxY - 19, width: width, height: 14)
                    PlatformLogo.image(for: plat, size: 12).draw(in: NSRect(x: caption.minX - 15, y: caption.midY - 6, width: 12, height: 12),
                                                                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    (displayPlat as NSString).draw(in: caption, withAttributes: pAttr)
                }

                let headline = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !headline.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    para.lineBreakMode = .byTruncatingTail
                    let fontSize = max(10.5, min(12.5, rect.width * 0.085))
                    let attr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
                        .foregroundColor: NSColor.labelColor,
                        .paragraphStyle: para,
                    ]
                    let bottomReserve: CGFloat = (issueCode?.isEmpty == false) ? 18 : 8
                    let topReserve: CGFloat = 20
                    let availH = max(16, rect.height - bottomReserve - topReserve)
                    let textH = min(availH, fontSize * 2.8)
                    let box = NSRect(x: rect.minX + 10, y: rect.minY + bottomReserve + max(0, (availH - textH) / 2), width: rect.width - 20, height: textH)
                    (headline as NSString).draw(in: box, withAttributes: attr)
                }
            }
        }

        // Bottom-left issue chip (shown on image thumbnails, or on non-compact poster fallbacks)
        if showsMetadata, (!compactMode || coverImage != nil), let issue = issueCode, !issue.isEmpty {
            let fontSize: CGFloat = compactMode ? 8 : 9.5
            let attr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.95),
            ]
            let chipText = "#\(issue)"
            let size = (chipText as NSString).size(withAttributes: attr)
            let pill = NSRect(x: rect.minX + 4, y: rect.minY + 4, width: min(rect.width - 8, size.width + 8), height: size.height + 3)
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
            (chipText as NSString).draw(in: pill.insetBy(dx: 4, dy: 1.5), withAttributes: attr)
        }

        if isHovered || isDropActive {
            NSColor.black.withAlphaComponent(isDropActive ? 0.52 : 0.45).setFill()
            rect.fill()
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let hAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: compactMode ? 9 : 11, weight: .semibold),
                .foregroundColor: NSColor.white,
                .paragraphStyle: para,
            ]
            let cue = isDropActive ? "松开设为封面" : (onDropFileURL != nil ? "点击或拖入封面" : "更换封面")
            (cue as NSString).draw(in: NSRect(x: rect.minX + 4, y: rect.midY - 8, width: rect.width - 8, height: 16), withAttributes: hAttr)
        }

        NSGraphicsContext.restoreGraphicsState()

        if isDropActive {
            ThemeTokens.selectionBorder.setStroke()
            clip.lineWidth = 2
            clip.stroke()
        }
    }
}
