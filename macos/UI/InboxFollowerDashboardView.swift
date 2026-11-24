import AppKit

final class InboxFollowerDashboardView: NSView {
    static let periods = [7, 30, 90]
    private static let periodKey = "CutLoom.followerTrends.period"

    var onSelectPlatform: ((String) -> Void)?
    var onManageAccounts: (() -> Void)?
    var onOpenWork: ((String) -> Void)?
    /// Click a platform card for a small card with its accounts (photo, followers, latest videos).
    lazy var peek: PlatformPeekController = {
        let peek = PlatformPeekController(store: store, defaults: defaults)
        peek.onOpenAccount = { [weak self] account in
            self?.store.selectedAccountID = account.id
            self?.onSelectPlatform?(account.platform)
        }
        peek.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        peek.onHidePlatform = { [weak self] platform in self?.setPlatform(platform, hidden: true) }
        peek.onActiveChange = { [weak self] platform in
            self?.cards.forEach { $0.isPeekActive = $0.platform == platform }
            self?.growthChart.highlightedPlatform = platform ?? self?.pinnedChartPlatform
        }
        return peek
    }()

    let store: WorkspaceStore
    let defaults: UserDefaults
    private let stack = NSStackView()
    private let grid = NSStackView()
    private let periodControl = NSSegmentedControl(labels: InboxFollowerDashboardView.periods.map { "\($0) 天" }, trackingMode: .selectOne,
                                                   target: nil, action: nil)
    /// 增量 / 总量 for the one chart — the gain since the range began, or each platform's follower count itself.
    private(set) lazy var chartModeControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["增量", "总量"], trackingMode: .selectOne, target: self, action: #selector(changeChartMode))
        control.segmentStyle = .roundRect
        control.controlSize = .small
        control.selectedSegment = defaults.integer(forKey: Self.chartModeKey) == 1 ? 1 : 0
        control.identifier = .init("inchwise.today.follower-chart-mode")
        control.setAccessibilityLabel("曲线显示涨了多少还是粉丝总量")
        control.setToolTip("增量：从区间第一天起涨了多少", forSegment: 0)
        control.setToolTip("总量：每个平台的粉丝数", forSegment: 1)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }()
    private(set) lazy var chartPlatformPopup = makeChartPlatformPopup()
    private(set) lazy var chartBrandPopup = makeChartBrandPopup()
    private var cards: [FollowerPlatformCard] = []
    /// One chart for all platforms: followers gained since the range's first day, with a dot per published video.
    private(set) lazy var growthChart: FollowerGrowthChart = {
        let chart = FollowerGrowthChart(defaults: defaults)
        chart.mode = defaults.integer(forKey: Self.chartModeKey) == 1 ? .total : .gain
        chart.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        return chart
    }()
    /// The one sentence under the total: who grew most, which video played best.
    private(set) var insightText = ""
    private(set) var milestoneForTest: FollowerMilestone?
    private(set) var endingOn = ""
    var rendered: (trend: FollowerTrend, inputs: FollowerPageInputs, date: String, days: Int, gainsAreGreen: Bool)?

    init(store: WorkspaceStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        super.init(frame: .zero)
        identifier = .init("inchwise.today.followers")
        for column in [stack, grid] {
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = ThemeTokens.Spacing.md
        }
        PanelUI.pinFill(stack, inside: self)
        periodControl.segmentStyle = .roundRect
        periodControl.controlSize = .small
        periodControl.selectedSegment = Self.periods.firstIndex(of: defaults.integer(forKey: Self.periodKey)) ?? 1
        periodControl.target = self
        periodControl.action = #selector(changePeriod)
        periodControl.identifier = .init("inchwise.today.follower-period")
        periodControl.setAccessibilityLabel("粉丝走势区间")
        periodControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        NotificationCenter.default.addObserver(self, selector: #selector(avatarsChanged), name: .accountAvatarsDidChange, object: nil)
    }

    @objc private func avatarsChanged() {
        rendered = nil
        guard !endingOn.isEmpty, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        reload(endingOn: endingOn)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResized),
                                                   name: NSWindow.didResizeNotification, object: window)
        }
        windowResized()
    }

    func reload(endingOn: String) {
        self.endingOn = endingOn
        let days = Self.periods[periodControl.selectedSegment]
        let all = store.followerTrend(days: days, endingOn: endingOn, brand: chartBrand)
        let gainsAreGreen = FollowerTrendAppearance.gainsAreGreen(in: defaults), inputs = pageInputs
        if let rendered, rendered.inputs == inputs, rendered.date == endingOn,
           rendered.days == days, rendered.gainsAreGreen == gainsAreGreen, rendered.trend == all { return }
        rendered = (all, inputs, endingOn, days, gainsAreGreen)

        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cards.removeAll()
        visibleColumnCount = 0
        guard all.hasData else {
            let label = PanelUI.makeInlineCaption("还没有粉丝数据 · 连接账号后，每天打开就能看到各平台涨了多少",
                                                 size: 12, horizontalCompression: .defaultLow)
            label.toolTip = label.stringValue
            PanelUI.addFullWidthRow(Self.row([label, NSView()] + emptyStateControls() + [manageButton("管理账号")]), to: stack)
            grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
            return
        }

        let platforms = Set(all.perAccount.map(\.account.platform))
        let known = AccountRecord.supportedPlatforms.filter { platforms.contains($0) }
        let hidden = Set(hiddenPlatforms)
        let ordered = (known + platforms.subtracting(known).sorted()).filter { !hidden.contains($0) }
        let trends = ordered.map { ($0, store.followerTrend(platform: $0, days: days, endingOn: endingOn, brand: chartBrand)) }
        let firstDay = all.points.first?.date ?? endingOn
        let works = store.allPublishedWorks().filter { work in
            (chartBrand.map { $0 == work.brand } ?? true) && (work.publishedAt.map { (firstDay...endingOn).contains(FollowerAPI.day($0)) } ?? false)
        }

        PanelUI.addFullWidthRow(makeSummary(all, days: days, works: works), to: stack)
        stack.setCustomSpacing(ThemeTokens.Spacing.lg, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 1])
        growthChart.update(series: trends.map { .init(platform: $0.0, points: $0.1.points, deltas: $0.1.dailyDeltas) },
                           dots: works.compactMap { work in
            work.publishedAt.map { .init(platform: work.platform, day: FollowerAPI.day($0), workID: work.id, title: work.title) }
        }, all: all.points, allDeltas: all.dailyDeltas)
        updateChartPlatformPopup(ordered)
        PanelUI.addFullWidthRow(growthChart, to: stack)
        stack.setCustomSpacing(ThemeTokens.Spacing.lg, after: growthChart)
        PanelUI.addFullWidthRow(grid, to: stack)

        cards = trends.map { platform, trend in
            let card = FollowerPlatformCard(platform: platform, trend: trend, days: days, defaults: defaults, store: store,
                                            manageButton: trend.hasData ? nil : manageButton("录入或连接账号"))
            card.onActivate = { [weak self, weak card] in
                guard let self, let card else { return }
                self.pinnedChartPlatform = platform
                self.peek.toggle(platform: platform, anchor: card)
            }
            card.isPeekActive = peek.isShown && peek.platform == platform
            card.onHoverChange = { [weak self] inside in
                guard let self else { return }
                self.growthChart.highlightedPlatform = inside ? platform : self.restingChartPlatform
            }
            card.onHide = { [weak self] in self?.setPlatform(platform, hidden: true) }
            return card
        }
        let hiddenHere = (known + platforms.subtracting(known).sorted()).filter(hidden.contains)
        if !hiddenHere.isEmpty {
            let names = hiddenHere.map(PanelUI.displayPlatformName).joined(separator: "、")
            let note = PanelUI.makeInlineCaption("已在今天隐藏：\(names)", size: 11, horizontalCompression: .defaultLow)
            let restore = PanelUI.makeInlineButton("全部显示", target: self, action: #selector(showAllPlatforms))
            PanelUI.addFullWidthRow(Self.row([note, restore, NSView()]), to: stack)
        }
        windowResized()
        // Data refreshed under an open peek (a new avatar, a refresh): keep it attached to the rebuilt card.
        if peek.isShown, let platform = peek.platform, let card = cards.first(where: { $0.platform == platform }) {
            layoutSubtreeIfNeeded()
            peek.reanchor(card)
        }
    }

    /// Platforms the user took off 今天 (right-click a card, or 隐藏 in its peek). Accounts and data are untouched.
    static let hiddenPlatformsKey = "CutLoom.today.hiddenPlatforms"
    var hiddenPlatforms: [String] { defaults.stringArray(forKey: Self.hiddenPlatformsKey) ?? [] }

    func setPlatform(_ platform: String, hidden: Bool) {
        var list = hiddenPlatforms.filter { $0 != platform }
        if hidden { list.append(platform) }
        defaults.set(list, forKey: Self.hiddenPlatformsKey)
        if hidden, peek.platform == platform { peek.close() }
        rendered = nil
        if !endingOn.isEmpty { reload(endingOn: endingOn) }
    }

    var visiblePlatformsForTest: [String] { cards.map(\.platform) }

    @objc private func showAllPlatforms() {
        defaults.removeObject(forKey: Self.hiddenPlatformsKey)
        rendered = nil
        if !endingOn.isEmpty { reload(endingOn: endingOn) }
    }

    override func viewDidHide() {
        super.viewDidHide()
        if peek.isShown { peek.close() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, peek.isShown { peek.close() }
    }

    func refreshColors() {
        if !endingOn.isEmpty { reload(endingOn: endingOn) }
    }

    private(set) var visibleColumnCount = 0
    var selectedPeriodIndex: Int { periodControl.selectedSegment }

    @objc private func windowResized() {
        // No cards (every platform hidden) still clears the grid, or the last platform's card stays behind.
        let columns = cards.isEmpty ? 0 : (window?.frame.width ?? 0) >= 1280 ? 4 : 2
        guard columns != visibleColumnCount || cards.isEmpty else { return }
        visibleColumnCount = columns
        for row in grid.arrangedSubviews {
            if let row = row as? NSStackView { row.arrangedSubviews.forEach { $0.removeFromSuperview() } }
            row.removeFromSuperview()
        }
        guard columns > 0 else { return }
        for start in stride(from: 0, to: cards.count, by: columns) {
            let group = cards[start..<min(start + columns, cards.count)]
            let placeholders = (group.count..<columns).map { _ in NSView() }
            let row = Self.row(group.map { $0 as NSView } + placeholders, spacing: ThemeTokens.Spacing.md)
            row.distribution = .fillEqually
            row.alignment = .top
            PanelUI.addFullWidthRow(row, to: grid)
            for card in group.dropFirst() {
                card.heightAnchor.constraint(equalTo: cards[start].heightAnchor).isActive = true
            }
        }
    }

    /// 「20.26 万  近 7 天 +1,240  今天 +80」 and one sentence on where the growth came from.
    private func makeSummary(_ trend: FollowerTrend, days: Int, works: [PublishedWork]) -> NSStackView {
        var heading = (chartBrand.map { "\($0) · " } ?? "") + (trend.latestFollowers == nil ? "全平台粉丝 · 已有数据" : "全平台粉丝")
        if let captured = FollowerFreshness.lastCaptured(accountIDs: trend.perAccount.map(\.account.id), in: store) {
            heading += " · \(FollowerFreshness.text(captured)) 更新"
        }
        // Each account's newest count added up (the same total 账号 shows); an account not fetched today is named.
        let lagging = trend.laggingAccounts
        if let oldest = lagging.compactMap(\.latestDate).min() {
            heading += " · \(lagging.count) 个账号还是\(Self.dayName(oldest))的数"
        }
        let title = PanelUI.makeInlineCaption(heading, size: 12, horizontalCompression: .defaultLow)
        title.toolTip = lagging.isEmpty ? nil : "还没更新：" + lagging.map {
            "\(PanelUI.displayPlatformName($0.account.platform)) · \($0.account.displayName)（\($0.latestDate.map(Self.dayName) ?? "无数据")）"
        }.joined(separator: "、")
        let available = trend.perAccount.compactMap(\.latestFollowers)
        let count = trend.currentFollowers
        let total = Self.number(count.map(Self.totalText) ?? "—", font: ThemeTokens.Typography.followerTotal)
        if let count {
            CountRoll.run(total, key: "today.total.\(ObjectIdentifier(store))." + trend.perAccount.map(\.account.id).joined(separator: ","), to: count, format: Self.totalText)
            let scope = lagging.isEmpty && available.count == trend.perAccount.count
                ? (trend.perAccount.compactMap(\.latestDate).max().map { "数据日期 \($0)" } ?? "")
                : "\(available.count) 个账号各自最近一次的数加起来，其中 \(lagging.count) 个不是今天的"
            total.toolTip = "\(PanelUI.formatMetricNumber(count)) · \(scope)"
            total.setAccessibilityLabel("\(title.stringValue) \(PanelUI.formatMetricNumber(count)) · \(scope)")
        }
        // Deltas only when there's something to compare: a row of 「—」 reads as broken.
        var figures: [NSView] = [total]
        if let (period, prefix) = Self.rangeDelta(trend, days: days) {
            let label = Self.delta(period, prefix: prefix, defaults: defaults)
            label.font = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
            figures.append(label)
        }
        if let today = trend.todayDelta {
            let label = Self.delta(today, prefix: "今天 ", defaults: defaults)
            label.textColor = .secondaryLabelColor
            figures.append(label)
        }
        let numbers = Self.row(figures + [NSView(), chartBrandPopup, chartPlatformPopup, chartModeControl, periodControl], spacing: ThemeTokens.Spacing.md)
        numbers.setCustomSpacing(ThemeTokens.Spacing.sm, after: chartModeControl)
        numbers.alignment = .firstBaseline

        insightText = Self.insight(trend, works: works)
        let insight = PanelUI.makeInlineCaption(insightText, size: 13, horizontalCompression: .defaultLow)
        insight.textColor = .secondaryLabelColor
        insight.toolTip = insightText
        let column = NSStackView()
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 2
        let titleRow = Self.row([title, NSView(), refreshNote, refreshGlyph, browserRefreshButton, refreshButton], spacing: 10)
        titleRow.alignment = .centerY
        updateRefreshButton()
        updateBrowserRefreshButton()
        // Always 90 days, whatever range the chart shows: a 12-day run must not read 「7 天」 on the 7-day chart.
        let longRun = days >= 90 ? trend : store.followerTrend(days: 90, endingOn: endingOn, brand: chartBrand)
        let goal = FollowerMilestone.make(current: count, points: longRun.points, dailyDeltas: longRun.dailyDeltas).map(FollowerMilestoneView.init)
        milestoneForTest = goal?.milestone
        for view in [titleRow, numbers, goal, insight].compactMap({ $0 }) { PanelUI.addFullWidthRow(view, to: column) }
        column.setCustomSpacing(6, after: numbers)
        if let goal { column.setCustomSpacing(6, after: goal) }
        return column
    }

    /// 「刷新粉丝（N 次额度）」: fetch every connected account's count now, one TikHub request each — the way to see a
    /// fresher number than the day's automatic fetch. Kept across re-renders so its 「正在刷新…」 survives a reload.
    private(set) lazy var refreshButton: NSButton = {
        let button = PanelUI.makePillButton("刷新粉丝", symbol: "arrow.clockwise", target: self, action: #selector(refreshFollowersTapped))
        button.identifier = .init("inchwise.today.follower-refresh")
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }()
    private(set) lazy var refreshNote: NSTextField = {
        let note = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
        note.textColor = .systemOrange
        note.isHidden = true
        return note
    }()
    var refreshing = false; let refreshGlyph: MotionGlyphView = { let g = MotionGlyphView(); g.celebrates = true; return g }()   // turning, then ✓ or ! (+Refresh)
    /// 「用登录账号刷新」: the same counts read through each brand's signed-in browser (InboxFollowerDashboardView+Refresh).
    private(set) lazy var browserRefreshButton = PanelUI.makePillButton("用登录账号刷新", symbol: "person.crop.circle.badge.checkmark",
                                                                         target: self, action: #selector(refreshThroughBrowserTapped), style: .quiet)
    var browserRefreshing = false


    /// 「涨得最多：小红书 · 墨点实验室 +640 · 播放最高：「一分钟讲清复利」2.7 万」, or what's missing to say it.
    static func insight(_ trend: FollowerTrend, works: [PublishedWork]) -> String {
        var parts: [String] = []
        let gains = trend.perAccount.compactMap { account in
            (account.periodDelta ?? FollowerGrowthChart.rangeGain(account.points)?.gain).map { (account, $0) }
        }
        if let (best, gain) = gains.filter({ $0.1 > 0 }).max(by: { $0.1 < $1.1 }) {
            let who = best.account.displayName.isEmpty ? best.account.brand : best.account.displayName
            parts.append("涨得最多：\(PanelUI.displayPlatformName(best.account.platform)) · \(who) +\(PanelUI.formatMetricNumber(gain))")
        }
        if let top = works.filter({ ($0.views ?? 0) > 0 }).max(by: { ($0.views ?? 0) < ($1.views ?? 0) }), let views = top.views {
            let title = top.title.count > 16 ? String(top.title.prefix(16)) + "…" : top.title
            parts.append("播放最高：「\(title)」\(PanelUI.formatMetricNumber(views, compact: true))")
        }
        if parts.isEmpty {
            return gains.isEmpty ? "再记录一天，就能看到每个平台涨了多少" : "这段时间粉丝没有明显变化"
        }
        return parts.joined(separator: "　·　")
    }

    private func manageButton(_ title: String) -> NSButton {
        PanelUI.makeInlineButton(title, target: self, action: #selector(manageAccounts))
    }

    @objc private func manageAccounts() { onManageAccounts?() }

    @objc private func changePeriod() {
        guard Self.periods.indices.contains(periodControl.selectedSegment) else { return }
        defaults.set(Self.periods[periodControl.selectedSegment], forKey: Self.periodKey)
        reload(endingOn: endingOn)
    }

    fileprivate static func row(_ views: [NSView], spacing: CGFloat = ThemeTokens.Spacing.sm) -> NSStackView {
        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = spacing
        return row
    }

    fileprivate static func number(_ text: String, font: NSFont = ThemeTokens.Typography.secondaryDigits) -> NSTextField {
        let label = PanelUI.makeInlineCaption(text, size: font.pointSize)
        label.font = font
        label.alignment = .right
        label.textColor = .labelColor
        return label
    }

    fileprivate static func delta(_ value: Int?, prefix: String = "", defaults: UserDefaults) -> NSTextField {
        let amount = value.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—"
        let label = number(prefix + amount)
        label.textColor = value.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? .secondaryLabelColor
        if value == nil { label.toolTip = "缺少对照日期的完整快照" }
        return label
    }
}

final class FollowerPlatformCard: ThemedLayerView {
    var onActivate: (() -> Void)?
    var onHide: (() -> Void)?
    let platform: String
    var onHoverChange: ((Bool) -> Void)?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            updateRing()
            onHoverChange?(hovering)
        }
    }
    /// Its peek card is open: a firmer accent ring ties the card to the popover pointing at it.
    var isPeekActive = false { didSet { if isPeekActive != oldValue { updateRing() } } }

    /// Reached with Tab: the window's automatic first focus on open is not a reason to ring a card.
    private var keyboardFocused = false { didSet { if keyboardFocused != oldValue { updateRing() } } }

    private func updateRing() {
        let active = isPeekActive || keyboardFocused, hover = hovering
        dynamicBorderProvider = {
            active ? NSColor.controlAccentColor.withAlphaComponent(0.75)
                : hover ? NSColor.controlAccentColor.withAlphaComponent(0.3) : ThemeTokens.raisedBorder
        }
        borderWidthValue = active ? 1.5 : hover ? 1 : 0.5; animateAppearanceChange(duration: Motion.quick)
    }
    /// The range's gain, 「+640 · 近 7 天」, for tests and VoiceOver.
    private(set) var deltaText = ""

    /// A compact card: platform and its accounts' faces, the follower count, and how much it moved. The curve lives in
    /// the one chart above; a click opens the peek with each account and its latest videos.
    init(platform: String, trend: FollowerTrend, days: Int, defaults: UserDefaults, store: WorkspaceStore, manageButton: NSButton?) {
        self.platform = platform
        super.init(frame: .zero)
        identifier = .init("inchwise.today.follower-platform.\(platform)")
        cornerRadiusValue = ThemeTokens.Radius.lg
        makeRaised()
        focusRingType = .none

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.xs
        PanelUI.pin(stack, inside: self, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))

        let name = PanelUI.displayPlatformName(platform)
        let dot = StatusDotLabel.platform(platform, text: name, logoSize: 16)
        dot.label.font = ThemeTokens.Typography.listTitle   // the number below carries the weight
        dot.label.textColor = .labelColor
        var headerViews: [NSView] = [dot, NSView()]
        if let captured = FollowerFreshness.lastCaptured(accountIDs: trend.perAccount.map(\.account.id), in: store) {
            let time = PanelUI.makeInlineCaption(FollowerFreshness.text(captured) + " 更新", size: 11)
            time.textColor = .tertiaryLabelColor
            time.toolTip = "这个平台最近一次取到粉丝数的时间"
            headerViews.append(time)
            updatedText = time.stringValue
        }
        PanelUI.addFullWidthRow(InboxFollowerDashboardView.row(headerViews), to: stack)

        // The sum of the rows below it, so the card never disagrees with its own accounts.
        let total = InboxFollowerDashboardView.number(trend.currentFollowers.map { PanelUI.formatMetricNumber($0) } ?? "—", font: ThemeTokens.Typography.followerPlatformTotal)
        if let now = trend.currentFollowers { CountRoll.run(total, key: "today.card.\(ObjectIdentifier(store))." + trend.perAccount.map(\.account.id).joined(separator: ","), to: now) { PanelUI.formatMetricNumber($0) } }
        total.toolTip = trend.latestDate.map { "数据日期 \($0)" } ?? "缺少同一天的完整快照"
        PanelUI.addFullWidthRow(InboxFollowerDashboardView.row([total, NSView()]), to: stack)

        if let manageButton {
            let empty = PanelUI.makeInlineCaption("还没有数据 ·", horizontalCompression: .defaultLow)
            PanelUI.addFullWidthRow(InboxFollowerDashboardView.row([empty, manageButton, NSView()], spacing: 4), to: stack)
        } else {
            let range = InboxFollowerDashboardView.rangeDelta(trend, days: days)
            let period = InboxFollowerDashboardView.delta(range?.0, defaults: defaults)
            period.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            if range == nil { period.textColor = .tertiaryLabelColor }
            let periodNote = PanelUI.makeInlineCaption((range?.1 ?? "近 \(days) 天 ").trimmingCharacters(in: .whitespaces), size: 12)
            var parts: [NSView] = [periodNote, period]
            if let todayDelta = trend.todayDelta {
                let today = PanelUI.makeInlineCaption("· 今天 " + FollowerGrowthChart.signed(todayDelta), size: 12)
                today.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                parts.append(today)
            }
            deltaText = (range?.1 ?? "近 \(days) 天 ") + (range.map { FollowerGrowthChart.signed($0.0) } ?? "—")
            PanelUI.addFullWidthRow(InboxFollowerDashboardView.row(parts + [NSView()], spacing: 4), to: stack)
        }
        addAccountRows(trend.perAccount, to: stack, store: store, defaults: defaults)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(name)，\(trend.perAccount.count) 个账号，粉丝 \(trend.currentFollowers.map { PanelUI.formatMetricNumber($0) } ?? "—")，\(deltaText)")
        setAccessibilityHelp("按回车查看这个平台的账号和最近作品")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Each account's own follower count under the platform total: 「(墨) 墨点实验室   9,582 +6」 — what each account
    /// stands at, not only how the platform grew. Up to three; more read 「还有 N 个账号」.
    private(set) var accountCountsForTest: [String] = []
    /// Accounts in this card not fetched today, for tests.
    private(set) var laggingForTest: [String] = []
    /// 「9:32 更新」 in the card's corner, for tests.
    private(set) var updatedText = ""

    private func addAccountRows(_ accounts: [FollowerAccountTrend], to stack: NSStackView, store: WorkspaceStore, defaults: UserDefaults) {
        guard !accounts.isEmpty else { return }
        let line = ThemedLayerView()
        line.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        PanelUI.addFullWidthRow(line, to: stack)
        stack.setCustomSpacing(8, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])
        stack.setCustomSpacing(7, after: line)
        let sorted = accounts.sorted { ($0.latestFollowers ?? -1) > ($1.latestFollowers ?? -1) }
        for item in sorted.prefix(3) {
            let avatar = BrandAvatarView.forAccount(item.account, store: store, diameter: 16, badge: false)
            let name = PanelUI.makeInlineCaption(item.account.displayName.isEmpty ? item.account.brand : item.account.displayName,
                                                 size: 12, horizontalCompression: .defaultLow)
            name.lineBreakMode = .byTruncatingTail
            let count = NSTextField(labelWithString: item.latestFollowers.map { PanelUI.formatMetricNumber($0) } ?? "—")
            count.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            count.textColor = item.latestFollowers == nil ? .tertiaryLabelColor : .labelColor
            count.setContentCompressionResistancePriority(.required, for: .horizontal)
            var views: [NSView] = [avatar, name, NSView(), count]
            if let latest = item.latestDate, latest < FollowerAPI.day() {
                // Not fetched today: say so in place of today's change, so 「7/8 个账号已更新」 points somewhere.
                let behind = NSTextField(labelWithString: InboxFollowerDashboardView.dayName(latest))
                behind.font = NSFont.systemFont(ofSize: 11)
                behind.textColor = .systemOrange
                behind.toolTip = "今天还没取到这个账号的粉丝数，显示的是\(InboxFollowerDashboardView.dayName(latest))的数"
                behind.setContentCompressionResistancePriority(.required, for: .horizontal)
                views.append(behind)
                laggingForTest.append(name.stringValue)
            } else if let today = item.todayDelta, today != 0 {
                let delta = NSTextField(labelWithString: FollowerGrowthChart.signed(today))
                delta.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
                delta.textColor = FollowerTrendAppearance.deltaColor(today, defaults: defaults)
                delta.toolTip = "今天"
                delta.setContentCompressionResistancePriority(.required, for: .horizontal)
                views.append(delta)
            }
            let row = InboxFollowerDashboardView.row(views, spacing: 6)
            row.toolTip = FollowerFreshness.lastCaptured(accountID: item.account.id, in: store).map { "\(FollowerFreshness.text($0)) 取到" }
            row.setCustomSpacing(3, after: count)
            PanelUI.addFullWidthRow(row, to: stack)
            stack.setCustomSpacing(4, after: row)
            accountCountsForTest.append("\(name.stringValue) \(count.stringValue)")
        }
        if accounts.count > 3 {
            PanelUI.addFullWidthRow(PanelUI.makeInlineCaption("还有 \(accounts.count - 3) 个账号", size: 11), to: stack)
        }
    }

    static func deltaPill(_ label: String, _ value: Int?, defaults: UserDefaults) -> PillLabel {
        let amount = value.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—"
        let tint = value.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? .secondaryLabelColor
        let pill = PillLabel(text: "\(label) \(amount)", tint: tint, digits: true)
        pill.toolTip = value == nil ? "缺少对照日期的完整快照" : nil
        return pill
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadiusValue, yRadius: cornerRadiusValue).fill()
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        keyboardFocused = NSApp.currentEvent?.type == .keyDown
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        keyboardFocused = false
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    // Dip on press, spring back on release; it opens on mouse-up inside, like a button.
    override func mouseDown(with event: NSEvent) { Motion.press(self, down: true) }

    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onActivate?() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { Motion.press(self, down: false); hovering = false }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let hide = NSMenuItem(title: "在今天隐藏「\(PanelUI.displayPlatformName(platform))」", action: #selector(hideTapped), keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)
        return menu
    }

    @objc private func hideTapped() { onHide?() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 49, 76: onActivate?()
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}
