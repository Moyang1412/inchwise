import AppKit

/// Space on a list row: a Quick Look–style glance (cover, title, stage, platforms, next release,
/// first 200 characters of the script). Space or Esc closes; Return still opens the item.
@MainActor
final class ContentQuickLook: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private(set) var shownItemID: String?
    static let width: CGFloat = 340

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = Motion.duration(Motion.reveal) > 0
        popover.delegate = self
    }

    var isShown: Bool { popover.isShown }

    func toggle(_ look: ItemQuickLook, relativeTo rect: NSRect, of view: NSView) {
        if popover.isShown {
            let same = shownItemID == look.id
            close()
            if same { return }
        }
        popover.animates = Motion.duration(Motion.reveal) > 0
        popover.contentViewController = Self.makeContent(look)
        shownItemID = look.id
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
    }

    func close() {
        popover.performClose(nil)
        shownItemID = nil
    }

    func popoverDidClose(_ notification: Notification) { shownItemID = nil }

    static func makeContent(_ look: ItemQuickLook) -> NSViewController {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.sm
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        let inner = width - 28

        if let path = look.coverPath, let image = NSImage(contentsOfFile: path) {
            let cover = CoverThumbnailView()
            cover.coverImage = image
            cover.showsMetadata = false
            cover.cornerRadius = ThemeTokens.Radius.sm
            cover.widthAnchor.constraint(equalToConstant: inner).isActive = true
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
            stack.addArrangedSubview(cover)
            stack.setCustomSpacing(ThemeTokens.Spacing.md, after: cover)
        }

        let title = NSTextField(wrappingLabelWithString: look.title)
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.maximumNumberOfLines = 2
        title.preferredMaxLayoutWidth = inner
        stack.addArrangedSubview(title)

        let stage = Int(look.stage).flatMap(PipelineStage.init(rawValue:)) ?? .idea
        let meta = NSStackView(views: [StatusDotLabel(text: stage.title, tint: stage.dotColor)])
        meta.spacing = ThemeTokens.Spacing.sm
        for platform in look.platforms.prefix(3) {
            meta.addArrangedSubview(StatusDotLabel(text: PanelUI.displayPlatformName(platform), tint: PanelUI.platformColor(platform), dotSize: 6))
        }
        let count = PanelUI.makeInlineCaption("\(look.wordCount) 字")
        count.font = ThemeTokens.Typography.secondaryDigits
        meta.addArrangedSubview(count)
        stack.addArrangedSubview(meta)

        if let release = look.nextRelease, let date = ContentPipeline.date(release.scheduledAt) {
            let line = PanelUI.makeInlineCaption("下一次发布 · \(PanelUI.displayPlatformName(release.platform)) · \(RelativeDateText.string(for: date))")
            line.font = ThemeTokens.Typography.secondaryDigits
            line.toolTip = RelativeDateText.tooltip(for: date)
            stack.addArrangedSubview(line)
        }

        let excerpt = NSTextField(wrappingLabelWithString: look.excerpt.isEmpty ? "还没有正文。" : look.excerpt)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 13 * 1.6
        excerpt.attributedStringValue = NSAttributedString(string: excerpt.stringValue, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: look.excerpt.isEmpty ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
        excerpt.preferredMaxLayoutWidth = inner
        excerpt.maximumNumberOfLines = 9
        stack.setCustomSpacing(ThemeTokens.Spacing.md, after: stack.arrangedSubviews.last!)
        stack.addArrangedSubview(excerpt)

        let hint = PanelUI.makeInlineCaption("空格或 Esc 关闭 · ↩ 打开")
        hint.textColor = .tertiaryLabelColor
        stack.setCustomSpacing(ThemeTokens.Spacing.md, after: excerpt)
        stack.addArrangedSubview(hint)

        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        let controller = NSViewController()
        controller.view = stack
        return controller
    }
}
