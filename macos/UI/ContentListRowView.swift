import AppKit

final class ContentListRowView: NSTableRowView {
    private let hover = ThemedLayerView()
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hover.dynamicBackgroundProvider = { ThemeTokens.cardSurface }
        hover.alphaValue = 0
        hover.autoresizingMask = [.width, .height]
        addSubview(hover, positioned: .below, relativeTo: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        hover.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override var isSelected: Bool {
        didSet { hover.isHidden = isSelected }
    }

    override func mouseEntered(with event: NSEvent) { hover.alphaValue = 1 }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(Motion.hoverOut)
            hover.animator().alphaValue = 0
        }
    }

    override func drawSeparator(in dirtyRect: NSRect) {
        ThemeTokens.hairlineBorder.setFill()
        NSRect(x: ThemeTokens.Spacing.md, y: bounds.maxY - 0.5,
               width: max(0, bounds.width - ThemeTokens.Spacing.xl), height: 0.5).fill()
    }
}

final class ContentListCellView: NSTableCellView {
    private let thumb = CoverThumbnailView()
    private let titleLabel: NSTextField
    private let metadataLabels: [NSTextField]
    private var contextLabel: (label: NSTextField, tint: NSColor)?

    /// Per-workspace third caption: 创作台 → 字数, 审片 → 批注, 排期 → 发布时间. nil keeps the relative created date.
    static func context(for item: ContentItem, in mode: WorkspaceMode) -> (text: String, tint: NSColor?)? {
        switch mode {
        case .studio:
            let count = item.body.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
            return count == 0 ? ("还没写正文", .tertiaryLabelColor) : ("\(PanelUI.formatMetricNumber(count)) 字", nil)
        case .review:
            let open = item.reviewNotes.filter { !$0.resolved }.count
            if open > 0 { return ("\(open) 条批注待改", .systemOrange) }
            return item.reviewNotes.isEmpty ? nil : ("批注都改完了", .systemGreen)
        case .schedule:
            guard let iso = item.scheduledAt, let text = StudioWorkspaceView.scheduleText(iso) else { return ("未排期", .tertiaryLabelColor) }
            return (text, nil)
        default:
            return nil
        }
    }

    init(item: ContentItem, stage: PipelineStage, image: NSImage?, context: (text: String, tint: NSColor?)? = nil) {
        let stageLabel = StatusDotLabel(text: stage.title, tint: stage.dotColor)
        let title = NSTextField(labelWithString: item.title)
        titleLabel = title
        title.font = ThemeTokens.Typography.listTitle
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.toolTip = item.title

        let metadata = NSStackView(views: [stageLabel])
        metadata.orientation = .horizontal
        metadata.alignment = .centerY
        metadata.spacing = ThemeTokens.Spacing.xs
        var labels = [stageLabel.label]
        var tinted: (NSTextField, NSColor)?
        func appendSeparator() {
            let separator = PanelUI.makeInlineCaption("·", size: 12)
            metadata.addArrangedSubview(separator)
            labels.append(separator)
        }
        if let platform = item.platform, !platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appendSeparator()
            let mark = StatusDotLabel(text: PanelUI.displayPlatformName(platform), tint: PanelUI.platformColor(platform), dotSize: 6)
            metadata.addArrangedSubview(mark)
            labels.append(mark.label)
        }
        if let context {
            appendSeparator()
            let caption = PanelUI.makeInlineCaption(context.text, size: 12)
            caption.font = ThemeTokens.Typography.secondaryDigits
            metadata.addArrangedSubview(caption)
            labels.append(caption)
            tinted = context.tint.map { (caption, $0) }
        } else if let timestamp = item.createdAt, let date = CalendarMonthView.parseISO8601(timestamp) {
            appendSeparator()
            let caption = PanelUI.makeInlineCaption(RelativeDateText.string(for: date), size: 12)
            caption.font = ThemeTokens.Typography.secondaryDigits
            caption.toolTip = "创建于 " + RelativeDateText.tooltip(for: date)
            metadata.addArrangedSubview(caption)
            labels.append(caption)
        }
        metadataLabels = labels
        contextLabel = tinted
        super.init(frame: .zero)
        textField = title

        let openNotes = item.reviewNotes.filter { !$0.resolved }.count
        let noteSummary: String? = openNotes > 0 ? "\(openNotes) 条待处理批注" : nil
        toolTip = [item.title, PanelUI.extractIssueSummary(from: item.body), noteSummary].compactMap { $0 }.joined(separator: "\n")

        let column = NSStackView(views: [title, metadata])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 2
        column.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        metadata.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor).isActive = true

        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.showsMetadata = false
        thumb.widthAnchor.constraint(equalToConstant: 56).isActive = true
        thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
        updateCover(image)

        let row = NSStackView(views: [column, thumb])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.md
        row.detachesHiddenViews = true
        PanelUI.pin(row, inside: self, insets: NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12))
        updateTextColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColors() }
    }

    private func updateTextColors() {
        let isEmphasized = backgroundStyle == .emphasized
        titleLabel.textColor = isEmphasized ? .alternateSelectedControlTextColor : .labelColor
        for label in metadataLabels {
            label.textColor = isEmphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
        if !isEmphasized, let contextLabel { contextLabel.label.textColor = contextLabel.tint }
    }

    var showsPlaceholderCover: Bool { !thumb.isHidden && thumb.coverImage == nil }

    func updateCover(_ image: NSImage?) {
        guard image !== thumb.coverImage || thumb.isHidden != (image == nil) else { return }
        thumb.coverImage = image
        thumb.isHidden = image == nil
    }
}
