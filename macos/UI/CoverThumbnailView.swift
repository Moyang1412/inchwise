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
        if onClick != nil { isHovered = true; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered { isHovered = false; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        if let onClick { onClick() } else { super.mouseDown(with: event) }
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

            // Bottom subtle readability vignette
            let vignette = NSGradient(colors: [
                NSColor.black.withAlphaComponent(0.68),
                NSColor.black.withAlphaComponent(0.0),
            ])
            vignette?.draw(in: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.42), angle: 90)
        } else {
            // Native understated poster fallback (adaptive Light/Dark, no glowing orbs)
            let darkMode = ThemeTokens.isDark(effectiveAppearance)
            let baseFill = darkMode
                ? (accentColor.blended(withFraction: 0.86, of: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)) ?? NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1))
                : (accentColor.blended(withFraction: 0.90, of: NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.97, alpha: 1)) ?? NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.97, alpha: 1))
            baseFill.setFill()
            rect.fill()

            let primaryFg = darkMode ? NSColor.white.withAlphaComponent(0.92) : NSColor(calibratedRed: 0.12, green: 0.15, blue: 0.21, alpha: 0.92)

            if compactMode {
                let badge: String
                if let issue = issueCode, !issue.isEmpty {
                    badge = "#\(issue)"
                } else if let plat = platformName, !plat.isEmpty {
                    badge = String(PanelUI.displayPlatformName(plat).prefix(2))
                } else {
                    badge = String(titleText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2))
                }
                if !badge.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    para.lineBreakMode = .byTruncatingTail
                    let fontSize = max(9.5, min(11.5, rect.height * 0.30))
                    let attr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
                        .foregroundColor: primaryFg,
                        .paragraphStyle: para,
                    ]
                    let sz = (badge as NSString).size(withAttributes: attr)
                    let box = NSRect(x: rect.minX + 4, y: rect.midY - sz.height / 2, width: rect.width - 8, height: sz.height + 2)
                    (badge as NSString).draw(in: box, withAttributes: attr)
                }
            } else {
                let frameInset = rect.insetBy(dx: 5, dy: 5)
                ThemeTokens.hairlineBorder.withAlphaComponent(0.55).setStroke()
                let framePath = NSBezierPath(roundedRect: frameInset, xRadius: max(3, cornerRadius - 3), yRadius: max(3, cornerRadius - 3))
                framePath.lineWidth = 0.75
                framePath.stroke()

                if let plat = platformName, !plat.isEmpty {
                    let displayPlat = PanelUI.displayPlatformName(plat)
                    let pAttr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 8.5, weight: .semibold),
                        .foregroundColor: primaryFg,
                    ]
                    let pSize = (displayPlat as NSString).size(withAttributes: pAttr)
                    let pillW = min(rect.width * 0.52, pSize.width + 10)
                    let pillRect = NSRect(x: rect.maxX - pillW - 7, y: rect.maxY - 19, width: pillW, height: 14)
                    accentColor.withAlphaComponent(darkMode ? 0.30 : 0.16).setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()
                    (displayPlat as NSString).draw(in: pillRect.insetBy(dx: 5, dy: 1.5), withAttributes: pAttr)
                }

                let headline = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !headline.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    para.lineBreakMode = .byTruncatingTail
                    let fontSize = max(10.5, min(12.5, rect.width * 0.085))
                    let attr: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                        .foregroundColor: primaryFg,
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
        if (!compactMode || coverImage != nil), let issue = issueCode, !issue.isEmpty {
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

        let rimColor = isDropActive ? ThemeTokens.brandCoral : ThemeTokens.hairlineBorder.withAlphaComponent(isHovered ? 0.85 : 0.65)
        rimColor.setStroke()
        clip.lineWidth = isDropActive ? 1.8 : 0.8
        clip.stroke()
    }
}
