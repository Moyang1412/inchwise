import AppKit

/// One row of the 对标 拉片库 list: platform mark, title (up to 2 lines), author / metric caption, and download/study status.
final class BenchmarkVideoListRow: ThemedLayerView {
    let video: BenchmarkVideo
    var onActivate: (() -> Void)?
    var isSelectedRow = false { didSet { if isSelectedRow != oldValue { updateFill(animated: true) } } }
    private var hovering = false { didSet { if hovering != oldValue { updateFill(animated: true) } } }
    private let statusDot = ThemedLayerView()
    private let statusLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .required)

    static let insets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    static let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .medium)

    init(video: BenchmarkVideo, liveProgress: BenchmarkDownloadProgress?, hasLocalFile: Bool, rowWidth: CGFloat) {
        self.video = video
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("benchmark-video-row.\(video.id)")
        cornerRadiusValue = ThemeTokens.Radius.md
        updateFill()

        let logo = NSImageView(image: PlatformLogo.image(for: video.platform, size: 16))
        logo.imageScaling = .scaleNone
        logo.setContentHuggingPriority(.required, for: .horizontal)
        logo.setContentCompressionResistancePriority(.required, for: .horizontal)

        let displayTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.fallbackTitle(for: video) : video.title
        let titleWidth = max(120, rowWidth - Self.insets.left - Self.insets.right - 26)
        let titleLabel = NSTextField(wrappingLabelWithString: TitleWrap.balanced(displayTitle, font: Self.titleFont, width: titleWidth))
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .labelColor
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let top = NSStackView(views: [logo, titleLabel])
        top.alignment = .top
        top.spacing = 8

        var facts: [String] = []
        if !video.author.isEmpty { facts.append(video.author) }
        if let views = video.views { facts.append("\(PanelUI.formatMetricNumber(views, compact: true)) 播放") }
        else if let likes = video.likes { facts.append("赞 \(PanelUI.formatMetricNumber(likes, compact: true))") }
        if let duration = video.durationSeconds, duration > 0 { facts.append(BenchmarkTimestamp.formatClock(seconds: duration)) }
        if facts.isEmpty { facts.append(video.platform) }
        let meta = PanelUI.makeInlineCaption(facts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor
        meta.setContentCompressionResistancePriority(.init(200), for: .horizontal)

        statusDot.cornerRadiusValue = 3.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),
        ])
        let statusCluster = NSStackView(views: [statusDot, statusLabel])
        statusCluster.alignment = .centerY
        statusCluster.spacing = 4
        statusCluster.setContentHuggingPriority(.required, for: .horizontal)
        statusCluster.setContentCompressionResistancePriority(.required, for: .horizontal)
        applyStatus(liveProgress: liveProgress, hasLocalFile: hasLocalFile)

        let bottom = NSStackView(views: [meta, NSView(), statusCluster])
        bottom.alignment = .centerY
        bottom.spacing = 6

        let column = NSStackView(views: [top, bottom])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 5
        top.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        bottom.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        PanelUI.pin(column, inside: self, insets: Self.insets)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(video.platform) \(displayTitle)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateProgress(_ progress: BenchmarkDownloadProgress?, hasLocalFile: Bool) {
        applyStatus(liveProgress: progress, hasLocalFile: hasLocalFile)
    }

    private func applyStatus(liveProgress: BenchmarkDownloadProgress?, hasLocalFile: Bool) {
        let ink = SketchStyle.ink
        let hasStudy = !video.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !video.aiBreakdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let liveProgress {
            statusDot.dynamicBackgroundProvider = { ink }
            if let fraction = liveProgress.fraction {
                statusLabel.stringValue = "\(Int((fraction * 100).rounded()))%"
            } else {
                statusLabel.stringValue = "下载中"
            }
            statusLabel.textColor = ink
            return
        }
        switch video.downloadState {
        case .downloading:
            statusDot.dynamicBackgroundProvider = { ink }
            statusLabel.stringValue = "下载中"
            statusLabel.textColor = ink
        case .ready where hasLocalFile:
            statusDot.dynamicBackgroundProvider = { .systemGreen }
            statusLabel.stringValue = hasStudy ? "已拆解" : "可拉片"
            statusLabel.textColor = hasStudy ? .systemGreen : .secondaryLabelColor
        case .failed:
            statusDot.dynamicBackgroundProvider = { .systemOrange }
            statusLabel.stringValue = "下载失败"
            statusLabel.textColor = .systemOrange
        default:
            statusDot.dynamicBackgroundProvider = { hasStudy ? .systemGreen : .tertiaryLabelColor }
            statusLabel.stringValue = hasStudy ? "有笔记" : "待下载"
            statusLabel.textColor = hasStudy ? .secondaryLabelColor : .tertiaryLabelColor
        }
    }

    private func updateFill(animated: Bool = false) {
        let selected = isSelectedRow, hovered = hovering
        dynamicBackgroundProvider = {
            if selected { return SketchStyle.cardPaper }
            if hovered { return SketchStyle.inkWash }
            return .clear
        }
        dynamicBorderProvider = { selected ? SketchStyle.inkStrongBorder : nil }
        borderWidthValue = selected ? 1.0 : 0
        if animated, window != nil { animateAppearanceChange(duration: Motion.quick) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        Motion.pop(self, from: 0.985)
        onActivate?()
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate?()
        return true
    }

    static func fallbackTitle(for video: BenchmarkVideo) -> String {
        if let id = video.canonicalID, !id.isEmpty { return "\(video.platform) 视频 · \(id)" }
        return "\(video.platform) 对标视频"
    }
}

/// One row of the 对标 对标博主 list: platform mark, blogger name, followers + week delta, and recent works count.
final class BenchmarkBloggerListRow: ThemedLayerView {
    let summary: BenchmarkSummary
    var onActivate: (() -> Void)?
    var isSelectedRow = false { didSet { if isSelectedRow != oldValue { updateFill(animated: true) } } }
    private var hovering = false { didSet { if hovering != oldValue { updateFill(animated: true) } } }

    init(summary: BenchmarkSummary) {
        self.summary = summary
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("benchmark-blogger-row.\(summary.account.id)")
        cornerRadiusValue = ThemeTokens.Radius.md
        updateFill()

        let logo = NSImageView(image: PlatformLogo.image(for: summary.account.platform, size: 18))
        logo.imageScaling = .scaleNone
        logo.setContentHuggingPriority(.required, for: .horizontal)

        let name = NSTextField(labelWithString: summary.account.name)
        name.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        name.textColor = .labelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        var facts: [String] = []
        if let followers = summary.followers { facts.append("粉丝 \(PanelUI.formatMetricNumber(followers, compact: true))") }
        if let delta = summary.weekDelta { facts.append("7 天 \(WeeklyReport.signed(delta))") }
        if !summary.works.isEmpty { facts.append("\(summary.works.count) 条作品") }
        if facts.isEmpty { facts.append("等待刷新") }
        let meta = PanelUI.makeInlineCaption(facts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor

        let text = NSStackView(views: [name, meta])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        name.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        meta.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true

        let row = NSStackView(views: [logo, text])
        row.alignment = .centerY
        row.spacing = 9
        row.distribution = .fill
        PanelUI.pin(row, inside: self, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(summary.account.platform) \(summary.account.name)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateFill(animated: Bool = false) {
        let selected = isSelectedRow, hovered = hovering
        dynamicBackgroundProvider = {
            if selected { return SketchStyle.cardPaper }
            if hovered { return SketchStyle.inkWash }
            return .clear
        }
        dynamicBorderProvider = { selected ? SketchStyle.inkStrongBorder : nil }
        borderWidthValue = selected ? 1.0 : 0
        if animated, window != nil { animateAppearanceChange(duration: Motion.quick) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        Motion.pop(self, from: 0.985)
        onActivate?()
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate?()
        return true
    }
}
