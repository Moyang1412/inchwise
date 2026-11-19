import AppKit

/// 今天 › header: four quiet status pills — 粉丝数据 / TikHub / 侧车 / 待审 — so "is data flowing?" is answered
/// without opening 设置 or 账号. Each is a borderless button; the tooltip says how it was judged.
final class SystemHealthBar: NSStackView {
    var onActivate: ((String) -> Void)?
    private(set) var rendered: SystemHealth?
    /// Show only what needs a look (orange); all-clear stays quiet instead of four grey dots.
    var showsOnlyAttention = false { didSet { if showsOnlyAttention != oldValue, let health = rendered { rendered = nil; update(health) } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = ThemeTokens.Spacing.md
        identifier = NSUserInterfaceItemIdentifier("today.health")
        setAccessibilityRole(.group)
        setAccessibilityLabel("系统状态")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func tint(_ level: SystemHealth.Level) -> NSColor {
        switch level {
        case .ok: return .systemGreen
        case .attention: return .systemOrange
        case .off: return .tertiaryLabelColor
        }
    }

    func update(_ health: SystemHealth) {
        guard health != rendered else { return }
        rendered = health
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for signal in health.signals where !showsOnlyAttention || signal.level == .attention {
            let button = NSButton(title: "", target: self, action: #selector(activate(_:)))
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.identifier = NSUserInterfaceItemIdentifier(signal.id)
            button.attributedTitle = Self.title(signal)
            button.toolTip = signal.help
            button.setAccessibilityLabel("\(signal.title)：\(signal.detail)")
            addArrangedSubview(button)
        }
    }

    static func title(_ signal: SystemHealth.Signal) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "● ", attributes: [
            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: tint(signal.level), .baselineOffset: 1,
        ])
        text.append(NSAttributedString(string: signal.title + " ", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        text.append(NSAttributedString(string: signal.detail, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: signal.level == .attention ? .semibold : .regular),
            .foregroundColor: signal.level == .off ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ]))
        return text
    }

    @objc private func activate(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        onActivate?(id)
    }
}

/// 今天 › 最近一期: the newest published episode at a glance — cover, total plays against the previous episode,
/// the day's follower gain, and each platform's share as one stacked bar. Click to open it in 复盘.
final class LatestEpisodeCard: NSView {
    var onOpen: ((String) -> Void)?
    private(set) var rendered: LatestEpisodeSummary?
    private let defaults: UserDefaults
    private let header = PanelUI.makeInlineCaption("", size: 12)
    private let card = PanelUI.makeCard()
    private let body = NSStackView()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("today.latest-episode")
        header.textColor = .tertiaryLabelColor
        let top = NSStackView(views: [PanelUI.makeSectionTitle("最近一期"), NSView(), header])
        top.alignment = .firstBaseline
        body.orientation = .horizontal
        body.alignment = .top
        body.spacing = ThemeTokens.Spacing.lg
        PanelUI.pin(body, inside: card, insets: NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 16))
        let column = NSStackView(views: [top, card])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ThemeTokens.Spacing.sm
        top.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        card.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        PanelUI.pinFill(column, inside: self)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("打开这一期的复盘")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func comparison(_ total: Int?, previous: Int?) -> Int? {
        guard let total, let previous, previous > 0 else { return nil }
        return Int((Double(total - previous) / Double(previous) * 100).rounded())
    }

    func update(_ summary: LatestEpisodeSummary?) {
        guard summary != rendered else { return }
        rendered = summary
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isHidden = summary == nil
        guard let summary else { return }
        header.stringValue = Self.dayText(summary.publishedDay) + "发布"

        let cover = CoverThumbnailView()
        cover.coverImage = summary.coverPath.flatMap(NSImage.init(contentsOfFile:))
        cover.titleText = summary.title
        cover.platformName = summary.platforms.first?.platform
        cover.accentColor = summary.platforms.first.map { PanelUI.platformColor($0.platform) } ?? .controlAccentColor
        cover.showsMetadata = cover.coverImage == nil   // no cover: a title poster with the lead platform, not initials
        cover.cornerRadius = ThemeTokens.Radius.sm
        cover.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cover.widthAnchor.constraint(equalToConstant: 160),
            cover.heightAnchor.constraint(equalToConstant: 90),
        ])
        body.addArrangedSubview(cover)

        let info = NSStackView()
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = ThemeTokens.Spacing.sm
        let title = NSTextField(labelWithString: summary.title)
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        info.addArrangedSubview(title)

        var figures: [NSView] = []
        let plays = NSTextField(labelWithString: summary.totalViews.map(Self.plays) ?? "—")
        plays.font = ThemeTokens.Typography.followerPlatformTotal
        let playsCaption = PanelUI.makeInlineCaption(summary.totalViews == nil ? "还没有播放数据" : "播放", size: 12)
        figures += [plays, playsCaption]
        if let change = Self.comparison(summary.totalViews, previous: summary.previousTotalViews) {
            let pill = PillLabel(text: "比上一期 \(change > 0 ? "+" : "")\(change)%",
                                 tint: FollowerTrendAppearance.deltaColor(change, defaults: defaults), digits: true)
            pill.toolTip = summary.previousTotalViews.map { "上一期 \(PanelUI.formatMetricNumber($0)) 次播放" }
            figures.append(pill)
        }
        if let gain = summary.followerGainOnPublishDay {
            figures.append(PillLabel(text: "发布当天涨粉 \(gain > 0 ? "+" : "")\(PanelUI.formatMetricNumber(gain))",
                                     tint: FollowerTrendAppearance.deltaColor(gain, defaults: defaults), digits: true))
        }
        let figureRow = NSStackView(views: figures)
        figureRow.alignment = .firstBaseline
        figureRow.spacing = ThemeTokens.Spacing.sm
        figureRow.setCustomSpacing(4, after: plays)
        figureRow.setCustomSpacing(ThemeTokens.Spacing.md, after: playsCaption)
        info.addArrangedSubview(figureRow)

        let measured = summary.platforms.filter { ($0.views ?? 0) > 0 }
        if measured.count >= 2 {
            let bar = PlatformShareBar(shares: measured.map { ($0.platform, $0.views ?? 0) })
            PanelUI.addFullWidthRow(bar, to: info)
        }
        for stats in summary.platforms.prefix(4) {
            PanelUI.addFullWidthRow(Self.platformRow(stats), to: info)
        }
        body.addArrangedSubview(info)
        setAccessibilityLabel("最近一期：\(summary.title)，\(header.stringValue)，播放 \(plays.stringValue)")
    }

    static func platformRow(_ stats: LatestEpisodeSummary.PlatformStats) -> NSView {
        let name = StatusDotLabel(text: PanelUI.displayPlatformName(stats.platform), tint: PanelUI.platformColor(stats.platform), dotSize: 6)
        name.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
        let views = NSTextField(labelWithString: stats.views.map { PanelUI.formatMetricNumber($0) } ?? "—")
        views.font = ThemeTokens.Typography.secondaryDigits
        views.alignment = .right
        views.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        let parts = [("赞", stats.likes), ("评", stats.comments), ("转", stats.shares), ("藏", stats.saves)]
            .compactMap { label, value in value.map { "\(label) \(PanelUI.formatMetricNumber($0, compact: true))" } }
        let detail = PanelUI.makeInlineCaption(parts.isEmpty ? "还没有互动数据" : parts.joined(separator: " · "), size: 12,
                                               horizontalCompression: .defaultLow)
        detail.font = ThemeTokens.Typography.secondaryDigits
        let row = NSStackView(views: [name, views, detail, NSView()])
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.md
        row.toolTip = stats.url
        return row
    }

    /// 「3.2 万」 with the space the rest of 今天 uses (「20.26 万」).
    static func plays(_ value: Int) -> String {
        PanelUI.formatMetricNumber(value, compact: true).replacingOccurrences(of: "万", with: " 万")
    }

    static func dayText(_ day: String) -> String {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let date = Int(parts[2]) else { return day }
        return "\(month)月\(date)日"
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        if let id = rendered?.itemID { onOpen?(id) }
    }

    override func resetCursorRects() { addCursorRect(card.frame, cursor: .pointingHand) }

    override func accessibilityPerformPress() -> Bool {
        guard let id = rendered?.itemID, let onOpen else { return false }
        onOpen(id)
        return true
    }
}

/// One 6 pt bar split by each platform's share of plays, in platform colours, with 1 pt gaps.
final class PlatformShareBar: NSView {
    let shares: [(String, Int)]

    init(shares: [(String, Int)]) {
        self.shares = shares
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 6).isActive = true
        let total = max(1, shares.reduce(0) { $0 + $1.1 })
        toolTip = shares.map { "\(PanelUI.displayPlatformName($0.0)) \(Int((Double($0.1) / Double(total) * 100).rounded()))%" }
            .joined(separator: " · ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let total = CGFloat(max(1, shares.reduce(0) { $0 + $1.1 }))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).addClip()
        let gaps = CGFloat(max(0, shares.count - 1))
        let usable = max(0, bounds.width - gaps)
        var x = bounds.minX
        for (platform, value) in shares {
            let width = usable * CGFloat(value) / total
            PanelUI.platformColor(platform).setFill()
            NSRect(x: x, y: bounds.minY, width: width, height: bounds.height).fill()
            x += width + 1
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
