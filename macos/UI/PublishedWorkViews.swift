import AppKit

/// A published video's cover, aspect-filled into a rounded rect. Without a cached cover: a soft platform-tinted tile
/// with a play glyph, so a row never shows a grey hole.
final class WorkCoverView: NSView {
    private let platform: String
    var imageURL: URL? {
        didSet {
            guard imageURL != oldValue else { return }
            let hadImage = image != nil
            image = imageURL.flatMap(BrandAvatarView.cachedImage)
            if !hadImage, image != nil, window != nil { Motion.crossfade(self, duration: Motion.reveal, key: "cover.load") }
            needsDisplay = true
        }
    }
    private var image: NSImage?
    private let radius: CGFloat

    /// `size` fixes both sides; with `flexibleWidth` the cover takes the width it's given and keeps size's proportions.
    init(platform: String, imageURL: URL?, size: NSSize, radius: CGFloat = 6, flexibleWidth: Bool = false) {
        self.platform = platform
        self.imageURL = imageURL
        self.image = imageURL.flatMap(BrandAvatarView.cachedImage)
        self.radius = radius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        if flexibleWidth {
            heightAnchor.constraint(equalTo: widthAnchor, multiplier: size.height / max(size.width, 1)).isActive = true
        } else {
            widthAnchor.constraint(equalToConstant: size.width).isActive = true
            heightAnchor.constraint(equalToConstant: size.height).isActive = true
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let clipPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()
        if let image {
            let size = image.size
            let scale = max(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
            let drawn = NSSize(width: size.width * scale, height: size.height * scale)
            image.draw(in: NSRect(x: bounds.midX - drawn.width / 2, y: bounds.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
        } else {
            // Minimalist monochrome sketchbook placeholder: paper fill, faint diagonal pencil hatch, wireframe play triangle.
            SketchStyle.subtlePaper.setFill()
            clipPath.fill()
            SketchStyle.drawHatch(in: bounds, spacing: 9, color: SketchStyle.hatchStroke, lineWidth: 0.65)

            let halfH = min(bounds.height * 0.16, 7.5)
            let halfW = halfH * 0.92
            let center = NSPoint(x: bounds.midX + halfW * 0.12, y: bounds.midY)
            let play = NSBezierPath()
            play.move(to: NSPoint(x: center.x - halfW, y: center.y - halfH))
            play.line(to: NSPoint(x: center.x + halfW, y: center.y))
            play.line(to: NSPoint(x: center.x - halfW, y: center.y + halfH))
            play.close()
            play.lineWidth = 1.3
            play.lineJoinStyle = .round
            play.lineCapStyle = .round
            SketchStyle.inkMuted.setStroke()
            play.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        let strokeRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let rim = NSBezierPath(roundedRect: strokeRect, xRadius: max(0, radius - 0.5), yRadius: max(0, radius - 0.5))
        rim.lineWidth = 0.85
        SketchStyle.inkBorder.setStroke()
        rim.stroke()
    }
}

enum PublishedWorkFormat {
    static func day(_ date: Date?) -> String {
        guard let date else { return "日期未知" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return format.string(from: date)
    }

    /// 「14:30」, or nil when only the day is known: a midnight stamp is a date without a time, and YouTube only says
    /// 「3天前」, which is counted back from the fetch, so its time of day isn't real.
    static func time(_ work: PublishedWork) -> String? {
        guard let date = work.publishedAt, PanelUI.displayPlatformName(work.platform) != "YouTube" else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        if parts.hour == 0, parts.minute == 0, parts.second == 0 { return nil }
        let format = DateFormatter()
        format.dateFormat = "HH:mm"
        return format.string(from: date)
    }

    static func number(_ value: Int?) -> String { value.map { PanelUI.formatMetricNumber($0, compact: true) } ?? "—" }

    static func signed(_ value: Int?) -> String? {
        guard let value, value != 0 else { return nil }
        return (value > 0 ? "+" : "") + PanelUI.formatMetricNumber(value, compact: true)
    }

    /// 「播放 1.2万 · 赞 860 · 评论 42」, skipping what the platform didn't return.
    static func metricsLine(_ work: PublishedWork) -> String {
        let parts = [("播放", work.views), ("赞", work.likes), ("评论", work.comments)].compactMap { label, value in
            value.map { "\(label) \(PanelUI.formatMetricNumber($0, compact: true))" }
        }
        return parts.isEmpty ? "还没有数据" : parts.joined(separator: " · ")
    }
}

/// One published video as a row: cover · title / date · 播放 (+Δ) · 赞 · 评论. Click opens it in 复盘.
final class PublishedWorkRow: ThemedLayerView {
    let work: PublishedWork
    var onActivate: (() -> Void)?
    private var hovering = false { didSet { if hovering != oldValue { updateFill(animated: true) } } }
    var isSelectedRow = false { didSet { if isSelectedRow != oldValue { updateFill(animated: true) } } }

    static let metricWidths: [CGFloat] = [72, 56, 52]

    /// `showsTime`: the list already names the day (排期's day panel), so the row gives the time of day instead of the date.
    init(work: PublishedWork, showsAccount: Bool = false, store: WorkspaceStore? = nil, compact: Bool = false,
         showsTime: Bool = false, titleLines: Int? = nil, showsAvatar: Bool = true) {
        self.work = work
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("published-work.\(work.id)")
        cornerRadiusValue = ThemeTokens.Radius.md
        updateFill()

        let cover = WorkCoverView(platform: work.platform, imageURL: work.coverFileURL,
                                  size: compact ? NSSize(width: 54, height: 32) : NSSize(width: 72, height: 42))
        let title = NSTextField(wrappingLabelWithString: work.title)
        title.font = compact ? NSFont.systemFont(ofSize: 12, weight: .medium) : ThemeTokens.Typography.listTitle
        title.maximumNumberOfLines = titleLines ?? (compact ? 1 : 2)
        title.lineBreakMode = title.maximumNumberOfLines == 1 ? .byTruncatingTail : .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        title.toolTip = work.title

        var metaParts = showsTime ? [PublishedWorkFormat.time(work)].compactMap { $0 } : [PublishedWorkFormat.day(work.publishedAt)]
        // The time leads (it's short and the part worth keeping when the row truncates); a date trails the account.
        if showsAccount { metaParts.insert("\(PanelUI.displayPlatformName(work.platform)) · \(work.brand)", at: showsTime ? metaParts.count : 0) }
        if work.hasReview { metaParts.append("已复盘") }
        let meta = PanelUI.makeInlineCaption(metaParts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)

        titleLabel = title
        fullTitle = work.title
        let text = NSStackView(views: [title, meta])
        textColumn = text
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        title.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor).isActive = true

        var views: [NSView] = []
        if showsAccount, showsAvatar, let store, let account = store.account(byID: work.accountID) {
            views.append(BrandAvatarView.forAccount(account, store: store, diameter: 20))
        }
        views += [cover, text]
        if compact {
            // 「46 赞」 where the platform keeps plays private (抖音, 小红书) rather than a 「—」 on every row.
            let basis = work.reviewBasis
            let number = PublishedWorkFormat.number(basis.value)
            let play = PanelUI.makeInlineCaption(basis.label == "赞" ? number + " 赞" : number, size: 12)
            play.font = ThemeTokens.Typography.secondaryDigits
            play.alignment = .right
            play.toolTip = basis.label == "赞" ? "赞（\(PanelUI.displayPlatformName(work.platform))不公开播放数）" : "播放"
            viewsLabel = play
        } else {
            let play = Self.metric(PublishedWorkFormat.number(work.views), delta: PublishedWorkFormat.signed(work.viewsDelta), strong: true)
            let likes = Self.metric(PublishedWorkFormat.number(work.likes), delta: nil, strong: false)
            let comments = Self.metric(PublishedWorkFormat.number(work.comments), delta: nil, strong: false)
            for (view, width) in zip([play, likes, comments], Self.metricWidths) {
                view.widthAnchor.constraint(equalToConstant: width).isActive = true
            }
            metricViews = [play, likes, comments]
        }
        let row = NSStackView(views: views + metricViews + [viewsLabel].compactMap { $0 })
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = ThemeTokens.Spacing.md
        [cover].forEach { $0.setContentHuggingPriority(.required, for: .horizontal) }
        PanelUI.pin(row, inside: self, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 10))

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(work.title)，\(PublishedWorkFormat.day(work.publishedAt))，\(PublishedWorkFormat.metricsLine(work))")
        setAccessibilityHelp("打开复盘")
    }

    private var metricViews: [NSView] = []
    private var viewsLabel: NSTextField?
    private var titleLabel: NSTextField?
    /// The title's column: it fills the row (hugging 1), so its width doesn't depend on the title's text.
    private weak var textColumn: NSStackView?
    private var fullTitle = ""
    private var wrapWidth: CGFloat = 0
    /// Rewraps since the window's width last changed. Where a list sizes rows to their content, a rewrap can move
    /// the column it is keyed to (and the row with it); after a few the row keeps the text it has, so layout always
    /// settles. Keyed to the window, which a layout pass can't move, so the count can't be reset by the loop itself.
    private var rewraps = 0
    private var windowWidthAtRewrap: CGFloat = -1
    private static let rewrapLimit = 3

    /// A wrapping title needs its width to report a two-line height, and a two-line title breaks near its middle
    /// (「地铁换乘为什么 / 总要走很远」). Both are keyed to the text column's width — which the text doesn't change —
    /// and applied before the layout pass: keying them to the title's own frame made each rewrap shrink the frame and
    /// ask for another, a layout loop AppKit ends by raising (the 复盘 crash).
    override func layout() {
        applyTitleWidth()
        super.layout()
        // Only when there is a width to wrap to: a column squeezed to zero rewraps nothing, so asking again would never
        // count toward the cap — the same loop by another road.
        if let column = textColumn, column.frame.width > 0, abs(column.frame.width - wrapWidth) > 0.5,
           titleLabel?.maximumNumberOfLines != 1, rewraps < Self.rewrapLimit {
            needsLayout = true   // first pass, or the row was resized: once more with the real width (then stable)
        }
    }

    private func applyTitleWidth() {
        guard let title = titleLabel, title.maximumNumberOfLines != 1, let column = textColumn else { return }
        let width = column.frame.width
        guard width > 0, abs(width - wrapWidth) > 0.5 else { return }
        // The window's width, plus the scroll view's (a sidebar toggling moves it): neither depends on this row's text.
        let windowWidth = (window?.frame.width ?? 0) + (enclosingScrollView?.frame.width ?? 0) * 10_000
        if abs(windowWidth - windowWidthAtRewrap) > 0.5 {
            windowWidthAtRewrap = windowWidth
            rewraps = 0
        }
        guard rewraps < Self.rewrapLimit else { return }
        rewraps += 1
        wrapWidth = width
        // Only touch what changes: each assignment invalidates the label's size and asks the window for a pass.
        if abs(title.preferredMaxLayoutWidth - width) > 0.5 { title.preferredMaxLayoutWidth = width }
        if title.maximumNumberOfLines == 2, let font = title.font {
            let wrapped = TitleWrap.balanced(fullTitle, font: font, width: width)
            if wrapped != title.stringValue { title.stringValue = wrapped }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func metric(_ value: String, delta: String?, strong: Bool) -> NSView {
        let label = NSTextField(labelWithString: value)
        label.font = strong ? ThemeTokens.Typography.bodyDigits : ThemeTokens.Typography.secondaryDigits
        label.textColor = strong ? .labelColor : .secondaryLabelColor
        label.alignment = .right
        guard let delta else { return label }
        let change = NSTextField(labelWithString: delta)
        change.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        change.textColor = .systemOrange
        change.alignment = .right
        let stack = NSStackView(views: [label, change])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 0
        return stack
    }

    /// The header above a list of rows, with the same column widths.
    static func header(leading: CGFloat) -> NSStackView {
        let spacer = NSView()
        spacer.widthAnchor.constraint(equalToConstant: leading).isActive = true
        let fill = NSView()
        fill.setContentHuggingPriority(.init(1), for: .horizontal)
        let columns = zip(["播放", "赞", "评论"], metricWidths).map { title, width -> NSView in
            let label = PanelUI.makeCaption(title, size: 11)
            label.alignment = .right
            label.widthAnchor.constraint(equalToConstant: width).isActive = true
            return label
        }
        let row = NSStackView(views: [spacer, fill] + columns)
        row.distribution = .fill
        row.spacing = ThemeTokens.Spacing.md
        row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
        return row
    }

    private func updateFill(animated: Bool = false) {
        let selected = isSelectedRow, hover = hovering
        let previous = animated ? (layer?.presentation()?.backgroundColor ?? layer?.backgroundColor) : nil
        dynamicBackgroundProvider = {
            selected ? SketchStyle.inkWash : hover ? ThemeTokens.cardSurface : .clear
        }
        if animated, window != nil {
            animateBackground(from: previous, duration: Motion.quick)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) {
        Motion.press(self, down: false)
        hovering = false
    }
    override func mouseDown(with event: NSEvent) {
        Motion.press(self, down: true, amount: 0.992)
        onActivate?()
    }
    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        super.mouseUp(with: event)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func accessibilityPerformPress() -> Bool { onActivate?(); return onActivate != nil }
}
