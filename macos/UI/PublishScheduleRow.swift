import AppKit

/// A 已排期 entry in the day panel: dashed monochrome sketchbook border, status, platform & brand metadata,
/// plus inline edit/delete affordances for writable schedules.
final class ScheduledEntryRow: ThemedLayerView {
    private let entry: CalendarPublishEntry
    private let statusText: String?
    private let action: () -> Void
    private let onEdit: (() -> Void)?
    private let onDelete: (() -> Void)?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            needsDisplay = true
        }
    }

    init(
        entry: CalendarPublishEntry,
        store: WorkspaceStore,
        statusText: String? = nil,
        action: @escaping () -> Void,
        onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) {
        self.entry = entry
        self.statusText = statusText
        self.action = action
        self.onEdit = onEdit
        self.onDelete = onDelete
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.md
        borderWidthValue = 0

        let time = entry.time.map { date -> String in
            let format = DateFormatter()
            format.dateFormat = "HH:mm"
            return format.string(from: date)
        } ?? "待定"

        var views: [NSView] = []
        if let id = entry.accountID, let account = store.account(byID: id) {
            views.append(BrandAvatarView.forAccount(account, store: store, diameter: 20))
        } else {
            let logo = NSImageView(image: PlatformLogo.image(for: entry.platform, size: 18))
            logo.imageScaling = .scaleNone
            logo.setContentHuggingPriority(.required, for: .horizontal)
            views.append(logo)
        }

        let title = NSTextField(labelWithString: entry.title)
        title.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let prefix = statusText ?? "已排 \(time)"
        let meta = PanelUI.makeInlineCaption(
            "\(prefix) · \(PanelUI.displayPlatformName(entry.platform)) · \(entry.brand)",
            size: 11,
            horizontalCompression: .defaultLow
        )
        let text = NSStackView(views: [title, meta])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        views.append(text)
        views.append(NSView())

        if onEdit != nil || onDelete != nil {
            let actions = NSStackView()
            actions.orientation = .horizontal
            actions.alignment = .centerY
            actions.spacing = 4
            if onEdit != nil {
                let editBtn = PanelUI.makeInlineButton("编辑", target: self, action: #selector(editTapped))
                editBtn.font = ThemeTokens.Typography.caption
                actions.addArrangedSubview(editBtn)
            }
            if onDelete != nil {
                let delBtn = PanelUI.makeInlineButton("删除", target: self, action: #selector(deleteTapped))
                delBtn.font = ThemeTokens.Typography.caption
                delBtn.contentTintColor = .systemRed
                actions.addArrangedSubview(delBtn)
            }
            views.append(actions)
        }

        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pin(row, inside: self, insets: NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 10))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("已排期，\(prefix)，\(entry.title)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 2, bounds.height > 2 else { return }
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = min(ThemeTokens.Radius.md, min(rect.width, rect.height) / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        (hovering ? SketchStyle.subtlePaper : SketchStyle.cardPaper).setFill()
        path.fill()
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.lineWidth = 1.0
        PanelUI.platformColor(entry.platform).withAlphaComponent(hovering ? 0.85 : 0.62).setStroke()
        path.stroke()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { Motion.press(self, down: false); hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { Motion.press(self, down: true, amount: 0.99); action() }
    override func mouseUp(with event: NSEvent) { Motion.press(self, down: false); super.mouseUp(with: event) }
    override func accessibilityPerformPress() -> Bool { action(); return true }

    @objc private func editTapped() { onEdit?() }
    @objc private func deleteTapped() { onDelete?() }
}

final class CalendarLegendSwatch: NSView {
    let dashed: Bool
    init(dashed: Bool) { self.dashed = dashed; super.init(frame: .zero) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 3, yRadius: 3)
        if dashed {
            path.setLineDash([2.5, 2], count: 2, phase: 0)
            path.lineWidth = 1
            NSColor.secondaryLabelColor.setStroke()
            path.stroke()
        } else {
            // Neutral: the chips take their platform's colour, so the key shows only solid vs dashed.
            NSColor.secondaryLabelColor.withAlphaComponent(0.28).setFill()
            path.fill()
        }
    }
}
