import AppKit

/// 复盘 overview: how the pieces you published did. Four figures against the previous period, one line naming the
/// standout, then one row per work — sortable by any column, click to open its single-episode review.
final class WorksReviewView: NSView {
    enum SortKey: String, CaseIterable { case published, views, engagement, followers }
    static let periods: [(title: String, days: Int?)] = [("近 30 天", 30), ("近 90 天", 90), ("全部", nil)]
    static let periodKey = "CutLoom.worksReview.period"

    var onOpenItem: ((String) -> Void)?
    var onRecord: ((NSView) -> Void)?
    var onCompareCohort: (() -> Void)?
    var onBrowseAll: (() -> Void)?

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let periodControl = NSSegmentedControl(labels: periods.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let subtitle = PanelUI.makeInlineCaption("", size: 13)
    private let figures = NSStackView()
    private let standout = PanelUI.makeInlineCaption("", size: 13)
    private let headerRow = NSStackView()
    private let rows: NSStackView
    private let scroll: NSScrollView
    private(set) var sortKey: SortKey = .published
    private(set) var sortAscending = false
    private(set) var rendered: WorksRetrospective?
    private(set) var rowViews: [String: NSView] = [:]
    /// Column widths: 作品 flexes; then 发布 / 播放 / 互动率 / 当天涨粉 / 结论.
    static let columns: [CGFloat] = [76, 84, 64, 76, 56]

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        (scroll, rows) = PanelUI.makeScrollStack(spacing: 2)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("insights.works")

        periodControl.selectedSegment = min(max(0, defaults.integer(forKey: Self.periodKey)), Self.periods.count - 1)
        periodControl.target = self
        periodControl.action = #selector(periodChanged)
        periodControl.controlSize = .regular
        periodControl.setAccessibilityLabel("时间范围")
        let record = PanelUI.makeActionButton("录入数据…", target: self, action: #selector(recordTapped(_:)))
        let titleRow = NSStackView(views: [PanelUI.overviewTitle("复盘"), NSView(), periodControl, record])
        titleRow.alignment = .centerY
        titleRow.spacing = ThemeTokens.Spacing.md

        subtitle.textColor = .secondaryLabelColor
        figures.distribution = .fillEqually
        figures.spacing = ThemeTokens.Spacing.md
        figures.alignment = .top
        standout.textColor = .labelColor
        standout.lineBreakMode = .byTruncatingTail
        standout.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerRow.alignment = .centerY
        headerRow.spacing = ThemeTokens.Spacing.md
        headerRow.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        rows.identifier = NSUserInterfaceItemIdentifier("insights.works.rows")

        let cohort = PanelUI.makeInlineButton("同龄对比（发布后 24 小时）…", target: self, action: #selector(compareTapped))
        let browse = PanelUI.makeInlineButton("浏览全部条目…", target: self, action: #selector(browseTapped))
        [cohort, browse].forEach { $0.font = NSFont.systemFont(ofSize: 12) }
        let footer = NSStackView(views: [cohort, browse, NSView()])
        footer.spacing = ThemeTokens.Spacing.lg

        let layout = NSStackView(views: [titleRow, subtitle, figures, standout, headerRow, scroll, footer])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = ThemeTokens.Spacing.md
        layout.setCustomSpacing(2, after: titleRow)
        layout.setCustomSpacing(ThemeTokens.Spacing.lg, after: subtitle)
        layout.setCustomSpacing(ThemeTokens.Spacing.lg, after: figures)
        layout.setCustomSpacing(ThemeTokens.Spacing.lg, after: standout)
        layout.setCustomSpacing(4, after: headerRow)
        layout.detachesHiddenViews = true
        for row in [titleRow, figures, standout, headerRow, scroll, footer] {
            row.widthAnchor.constraint(equalTo: layout.widthAnchor).isActive = true
        }
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        PanelUI.pin(layout, inside: self, insets: PanelUI.overviewInsets, maximumWidth: PanelUI.overviewWidth)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var selectedDays: Int? { Self.periods[max(0, periodControl.selectedSegment)].days }

    func reload() {
        let today = FollowerAPI.day(Date())
        let review = store.worksRetrospective(days: selectedDays, endingOn: today)
        render(review)
    }

    func render(_ review: WorksRetrospective) {
        rendered = review
        let current = review.current
        let period = Self.periods[max(0, periodControl.selectedSegment)].title
        subtitle.stringValue = current.workCount == 0 ? "\(period)还没有发布作品" : "\(period)发布了 \(current.workCount) 条"

        figures.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hasPrevious = selectedDays != nil && review.previous.workCount > 0
        for figure in Self.figures(review, comparing: hasPrevious) {
            figures.addArrangedSubview(makeFigure(figure))
        }
        figures.isHidden = current.workCount == 0

        let line = Self.standoutLine(review.works)
        standout.attributedStringValue = line ?? NSAttributedString()
        standout.isHidden = line == nil

        rebuildHeader()
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rowViews.removeAll()
        headerRow.isHidden = review.works.isEmpty
        if review.works.isEmpty {
            let empty = PanelUI.makeEmptyState(symbol: "chart.bar.xaxis", brand: .insights, title: "这段时间没有发布的作品",
                                               subtitle: "发出去之后，这里按作品列出播放、互动和发布当天涨粉。换个时间范围，或在「排期」记一条发布。")
            PanelUI.addFullWidthRow(empty, to: rows)
            return
        }
        for work in Self.sorted(review.works, by: sortKey, ascending: sortAscending) {
            let row = makeRow(work)
            rowViews[work.itemID] = row
            PanelUI.addFullWidthRow(row, to: rows)
        }
    }

    // MARK: Figures

    struct Figure: Equatable { let title: String; let value: String; let change: String?; let changeSign: Int }

    static func figures(_ review: WorksRetrospective, comparing: Bool) -> [Figure] {
        let now = review.current, before = review.previous
        func percent(_ a: Int?, _ b: Int?) -> (String?, Int) {
            guard comparing, let a, let b, b > 0 else { return (nil, 0) }
            let change = Int((Double(a - b) / Double(b) * 100).rounded())
            return ("比上期 \(change > 0 ? "+" : "")\(change)%", change.signum())
        }
        let count = comparing ? before.workCount : nil
        let countChange = count.map { now.workCount - $0 }
        let views = percent(now.totalViews, before.totalViews)
        var rateChange: (String?, Int) = (nil, 0)
        if comparing, let a = now.engagementRate, let b = before.engagementRate {
            let points = (a - b) * 100
            rateChange = (String(format: "比上期 %@%.1f 个点", points > 0 ? "+" : points < 0 ? "−" : "", abs(points)), points > 0.05 ? 1 : points < -0.05 ? -1 : 0)
        }
        let gain = now.followerGain
        let gainChange = percent(now.followerGain, before.followerGain)
        return [
            Figure(title: "发布", value: "\(now.workCount) 条",
                   change: countChange.map { $0 == 0 ? "和上期一样" : "比上期 \($0 > 0 ? "+" : "")\($0) 条" }, changeSign: countChange?.signum() ?? 0),
            Figure(title: "总播放", value: now.totalViews.map(LatestEpisodeCard.plays) ?? "—", change: views.0, changeSign: views.1),
            Figure(title: "互动率", value: now.engagementRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—", change: rateChange.0, changeSign: rateChange.1),
            Figure(title: "涨粉", value: gain.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—", change: gainChange.0, changeSign: gainChange.1),
        ]
    }

    private func makeFigure(_ figure: Figure) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.lg)
        let title = PanelUI.makeInlineCaption(figure.title, size: 12)
        title.textColor = .secondaryLabelColor
        let value = NSTextField(labelWithString: figure.value)
        value.font = ThemeTokens.Typography.followerPlatformTotal
        value.lineBreakMode = .byTruncatingTail
        var views: [NSView] = [title, value]
        if let change = figure.change {
            let tint = figure.changeSign == 0 ? NSColor.secondaryLabelColor
                : FollowerTrendAppearance.deltaColor(figure.changeSign, defaults: defaults)
            views.append(PillLabel(text: change, tint: tint, digits: true))
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 12))
        card.setAccessibilityElement(true)
        card.setAccessibilityLabel("\(figure.title) \(figure.value)\(figure.change.map { "，\($0)" } ?? "")")
        return card
    }

    /// 「播放最高：「…」，是中位数的 2.3 倍」— only with 3+ measured works, so one outlier isn't called a pattern.
    static func standoutLine(_ works: [WorksRetrospective.Work]) -> NSAttributedString? {
        let measured = works.filter { ($0.totalViews ?? 0) > 0 }
        guard measured.count >= 3, let top = measured.max(by: { ($0.totalViews ?? 0) < ($1.totalViews ?? 0) }) else { return nil }
        let sortedViews = measured.compactMap(\.totalViews).sorted()
        let median = Double(sortedViews[sortedViews.count / 2] + sortedViews[(sortedViews.count - 1) / 2]) / 2
        guard median > 0, let views = top.totalViews else { return nil }
        let ratio = Double(views) / median
        guard ratio >= 1.3 else { return nil }
        let text = NSMutableAttributedString(string: "这段时间播放最高：", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        text.append(NSAttributedString(string: "「\(top.title)」", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ]))
        text.append(NSAttributedString(string: String(format: "，是中位数的 %.1f 倍", ratio), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return text
    }

    // MARK: Table

    static func sorted(_ works: [WorksRetrospective.Work], by key: SortKey, ascending: Bool) -> [WorksRetrospective.Work] {
        func value(_ work: WorksRetrospective.Work) -> Double? {
            switch key {
            case .published: return nil
            case .views: return work.totalViews.map(Double.init)
            case .engagement: return work.engagementRate
            case .followers: return work.followerGainOnPublishDay.map(Double.init)
            }
        }
        return works.sorted { lhs, rhs in
            if key == .published {
                return lhs.publishedDay == rhs.publishedDay ? lhs.itemID < rhs.itemID
                    : ascending ? lhs.publishedDay < rhs.publishedDay : lhs.publishedDay > rhs.publishedDay
            }
            switch (value(lhs), value(rhs)) {   // works without the number always sink to the bottom
            case let (l?, r?) where l != r: return ascending ? l < r : l > r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.publishedDay > rhs.publishedDay
            }
        }
    }

    private func rebuildHeader() {
        headerRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let work = PanelUI.makeInlineCaption("作品", size: 11)
        work.textColor = .tertiaryLabelColor
        work.setContentHuggingPriority(.init(1), for: .horizontal)
        headerRow.addArrangedSubview(work)
        let titles: [(String, SortKey?)] = [("发布", .published), ("播放", .views), ("互动率", .engagement), ("当天涨粉", .followers), ("结论", nil)]
        for ((title, key), width) in zip(titles, Self.columns) {
            let view: NSView
            if let key {
                let arrow = key == sortKey ? (sortAscending ? " ↑" : " ↓") : ""
                let button = PanelUI.makeInlineButton(title + arrow, target: self, action: #selector(sortTapped(_:)))
                button.identifier = NSUserInterfaceItemIdentifier("sort.\(key.rawValue)")
                button.font = NSFont.systemFont(ofSize: 11, weight: key == sortKey ? .semibold : .regular)
                button.contentTintColor = key == sortKey ? .labelColor : .tertiaryLabelColor
                button.alignment = .right
                button.setAccessibilityLabel("按\(title)排序")
                view = button
            } else {
                let label = PanelUI.makeInlineCaption(title, size: 11)
                label.textColor = .tertiaryLabelColor
                label.alignment = .center
                view = label
            }
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
            headerRow.addArrangedSubview(view)
        }
    }

    private func makeRow(_ work: WorksRetrospective.Work) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.onActivate = { [weak self] in self?.onOpenItem?(work.itemID) }
        card.identifier = NSUserInterfaceItemIdentifier("insights.works.row.\(work.itemID)")
        card.toolTip = "打开「\(work.title)」的单期复盘"

        let cover = CoverThumbnailView()
        cover.coverImage = work.coverPath.flatMap(NSImage.init(contentsOfFile:))
        cover.titleText = work.title
        cover.platformName = work.platforms.first?.platform
        cover.accentColor = work.platforms.first.map { PanelUI.platformColor($0.platform) } ?? .controlAccentColor
        cover.showsMetadata = false
        cover.cornerRadius = ThemeTokens.Radius.sm
        cover.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cover.widthAnchor.constraint(equalToConstant: 64), cover.heightAnchor.constraint(equalToConstant: 36)])

        let title = NSTextField(labelWithString: work.title)
        title.font = ThemeTokens.Typography.listTitle
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let platformLine = NSMutableAttributedString()
        for (index, stats) in work.platforms.prefix(4).enumerated() {
            if index > 0 { platformLine.append(NSAttributedString(string: "   ")) }
            platformLine.append(NSAttributedString(string: "● ", attributes: [
                .font: NSFont.systemFont(ofSize: 8), .foregroundColor: PanelUI.platformColor(stats.platform), .baselineOffset: 1,
            ]))
            let views = stats.views.map { PanelUI.formatMetricNumber($0, compact: true) } ?? "—"
            platformLine.append(NSAttributedString(string: "\(PanelUI.displayPlatformName(stats.platform)) \(views)", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        let platforms = NSTextField(labelWithAttributedString: platformLine)
        platforms.lineBreakMode = .byTruncatingTail
        platforms.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView(views: [title, platforms])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let lead = NSStackView(views: [cover, text])
        lead.spacing = ThemeTokens.Spacing.md
        lead.alignment = .centerY
        lead.setContentHuggingPriority(.init(1), for: .horizontal)

        let cells: [NSView] = [
            numberCell(LatestEpisodeCard.dayText(work.publishedDay), secondary: true),
            numberCell(work.totalViews.map(LatestEpisodeCard.plays) ?? "—", weight: .semibold),
            numberCell(work.engagementRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—"),
            gainCell(work.followerGainOnPublishDay),
            conclusionCell(work.hasConclusion),
        ]
        let row = NSStackView(views: [lead] + cells)
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.md
        for (cell, width) in zip(cells, Self.columns) { cell.widthAnchor.constraint(equalToConstant: width).isActive = true }
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
        card.setAccessibilityLabel("\(work.title)，\(LatestEpisodeCard.dayText(work.publishedDay))发布，播放 \(work.totalViews.map(LatestEpisodeCard.plays) ?? "暂无")")
        return card
    }

    private func numberCell(_ text: String, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: weight)
        label.textColor = secondary || text == "—" ? .secondaryLabelColor : .labelColor
        label.alignment = .right
        return label
    }

    private func gainCell(_ gain: Int?) -> NSTextField {
        let label = numberCell(gain.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—")
        if let gain, gain != 0 { label.textColor = FollowerTrendAppearance.deltaColor(gain, defaults: defaults) }
        return label
    }

    private func conclusionCell(_ written: Bool) -> NSView {
        let label = NSTextField(labelWithString: written ? "已写" : "未写")
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = written ? .systemGreen : .tertiaryLabelColor
        label.alignment = .center
        label.toolTip = written ? "已写复盘结论" : "打开后可以写一句话复盘"
        return label
    }

    // MARK: Actions

    @objc private func periodChanged() {
        defaults.set(periodControl.selectedSegment, forKey: Self.periodKey)
        reload()
    }

    @objc private func sortTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue.replacingOccurrences(of: "sort.", with: ""), let key = SortKey(rawValue: raw) else { return }
        if key == sortKey { sortAscending.toggle() } else { sortKey = key; sortAscending = false }
        if let rendered { render(rendered) }
    }

    func sortForTest(_ key: SortKey, ascending: Bool) {
        sortKey = key
        sortAscending = ascending
        if let rendered { render(rendered) }
    }

    @objc private func recordTapped(_ sender: NSButton) { onRecord?(sender) }
    @objc private func compareTapped() { onCompareCohort?() }
    @objc private func browseTapped() { onBrowseAll?() }
}
