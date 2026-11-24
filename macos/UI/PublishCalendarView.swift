import AppKit

/// 排期: which account published what, on which day. A month grid on the left (each entry: the account's photo and
/// the video's title, solid for 已发布, dashed for 已排期); the selected day's videos with their numbers on the right —
/// that day's plays and follower change, or, on an empty day, the nearest days that have something.
final class PublishCalendarView: NSView {
    static let panelWidth: CGFloat = 300
    private static let brandKey = "CutLoom.publishCalendar.brand"

    var onOpenWork: ((String) -> Void)?
    var onOpenItem: ((String) -> Void)?

    let store: WorkspaceStore
    private let defaults: UserDefaults
    let grid: PublishCalendarGridView
    private let monthLabel = NSTextField(labelWithString: "")
    private let summaryLabel = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    private let brandPopup = NSPopUpButton()
    private(set) var legendView: NSStackView?
    private(set) var todayButton: NSButton!
    private let dayHeader = NSStackView()
    private let dayTitle = PanelUI.makeSectionTitle("", size: 15)
    private let dayMeta = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    private let dayStack: NSStackView
    private let dayScroll: NSScrollView
    private(set) var dayRows: [NSView] = []
    private(set) var month: Date
    private(set) var selectedDay: String
    private var entries: [CalendarPublishEntry] = []

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        grid = PublishCalendarGridView(store: store)
        month = Self.firstOfMonth(Date())
        selectedDay = FollowerAPI.day(Date())
        (dayScroll, dayStack) = PanelUI.makeScrollStack(spacing: 2, insets: NSEdgeInsets(top: 4, left: 8, bottom: 16, right: 8))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("publish-calendar")
        build()
        NotificationCenter.default.addObserver(self, selector: #selector(mediaChanged), name: .accountAvatarsDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    static func firstOfMonth(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    private func build() {
        monthLabel.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        let prev = Self.iconButton("chevron.left", "上个月", self, #selector(prevMonth))
        let next = Self.iconButton("chevron.right", "下个月", self, #selector(nextMonth))
        let today = PanelUI.makeInlineButton("回到今天", target: self, action: #selector(goToday))
        todayButton = today
        brandPopup.controlSize = .small
        brandPopup.target = self
        brandPopup.action = #selector(brandChanged)
        brandPopup.setAccessibilityLabel("按账号筛选")
        let legend = NSStackView(views: [Self.legendSwatch(dashed: false), PanelUI.makeInlineCaption("已发布", size: 11),
                                         Self.legendSwatch(dashed: true), PanelUI.makeInlineCaption("已排期", size: 11)])
        legend.spacing = 5
        legend.setCustomSpacing(12, after: legend.arrangedSubviews[1])
        legend.setVisibilityPriority(.detachOnlyIfNecessary, for: legend.arrangedSubviews[0])
        legend.isHidden = true
        legendView = legend
        let titleRow = NSStackView(views: [monthLabel, prev, next, today, NSView(), legend, brandPopup])
        titleRow.detachesHiddenViews = true
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        titleRow.setCustomSpacing(12, after: monthLabel)
        legend.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        let header = NSStackView(views: [titleRow, summaryLabel])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 4
        titleRow.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true

        grid.onSelectDay = { [weak self] day in self?.selectDay(day) }
        grid.onOpenEntry = { [weak self] entry in self?.open(entry) }
        grid.onMoveSelection = { [weak self] delta in self?.moveSelection(by: delta) }

        [dayTitle, dayMeta].forEach(dayHeader.addArrangedSubview)
        dayHeader.orientation = .vertical
        dayHeader.alignment = .leading
        dayHeader.spacing = 3
        dayHeader.edgeInsets = NSEdgeInsets(top: 20, left: 18, bottom: 8, right: 14)
        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }

        [header, grid, hairline, dayHeader, dayScroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        let panel = dayScroll.widthAnchor.constraint(equalToConstant: Self.panelWidth)
        panel.priority = NSLayoutConstraint.Priority(450)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: hairline.leadingAnchor, constant: -16),
            grid.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            grid.trailingAnchor.constraint(equalTo: hairline.leadingAnchor, constant: -10),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),
            hairline.trailingAnchor.constraint(equalTo: dayScroll.leadingAnchor),
            dayHeader.topAnchor.constraint(equalTo: topAnchor),
            dayHeader.leadingAnchor.constraint(equalTo: dayScroll.leadingAnchor),
            dayHeader.trailingAnchor.constraint(equalTo: trailingAnchor),
            dayScroll.topAnchor.constraint(equalTo: dayHeader.bottomAnchor),
            dayScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            dayScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel,
            dayScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
    }

    private static func iconButton(_ symbol: String, _ label: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: target, action: action)
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.toolTip = label
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    private static func legendSwatch(dashed: Bool) -> NSView {
        let view = CalendarLegendSwatch(dashed: dashed)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 14).isActive = true
        view.heightAnchor.constraint(equalToConstant: 10).isActive = true
        return view
    }

    // MARK: Data

    private var brandFilter: String? { brandPopup.indexOfSelectedItem > 0 ? brandPopup.titleOfSelectedItem : nil }

    func reload() {
        let brands = Array(Set(store.accounts.map(\.brand))).sorted()
        let saved = brandFilter ?? defaults.string(forKey: Self.brandKey)
        brandPopup.removeAllItems()
        brandPopup.addItems(withTitles: ["全部账号"] + brands)
        if let saved, brands.contains(saved) { brandPopup.selectItem(withTitle: saved) } else { brandPopup.selectItem(at: 0) }
        brandPopup.isHidden = brands.count < 2

        let calendar = Calendar.current
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = calendar.isDate(month, equalTo: Date(), toGranularity: .year) ? "M月" : "yyyy年M月"
        monthLabel.stringValue = format.string(from: month)

        let days = PublishCalendarGridView.days(for: month)
        let first = days.first.map(FollowerAPI.day) ?? FollowerAPI.day(month)
        let last = days.last.map(FollowerAPI.day) ?? first
        var all = store.calendarEntries(fromDay: first, toDay: last)
        if let brand = brandFilter { all = all.filter { $0.brand == brand } }
        entries = all
        legendView?.isHidden = !all.contains { $0.state == .scheduled }
        let monthPrefix = String(FollowerAPI.day(month).prefix(7))
        let inMonth = all.filter { $0.day.hasPrefix(monthPrefix) }
        summaryLabel.stringValue = monthSummary(inMonth)
        grid.render(month: month, days: days, entries: all, selectedDay: selectedDay)
        todayButton.isHidden = month == Self.firstOfMonth(Date()) && selectedDay == FollowerAPI.day(Date())
        renderDay()
    }

    /// 「这个月发了 12 条 · 共播放 8.6万 · 比上月多 3 条 · 9 天有更新」. Plays are what the platforms report today.
    private func monthSummary(_ inMonth: [CalendarPublishEntry]) -> String {
        let thisMonth = Self.firstOfMonth(Date())
        if inMonth.isEmpty {
            if month == thisMonth, case let undated = undatedWorks(), undated > 0 { return "这个月没有带日期的发布记录 · \(undated) 条日期未知，不在日历上" }
            return month > thisMonth ? "这个月还没到" : "这个月没有发布记录"
        }
        let published = inMonth.filter { $0.state == .published }
        let scheduled = inMonth.count - published.count
        var parts = [published.isEmpty ? "这个月还没发" : "这个月发了 \(published.count) 条"]
        if scheduled > 0 { parts.append("已排 \(scheduled) 条") }
        let plays = published.compactMap { $0.workID.flatMap(store.publishedWork(id:))?.views }.reduce(0, +)
        if plays > 0 { parts.append("共播放 \(PanelUI.formatMetricNumber(plays, compact: true))") }
        if month <= thisMonth, let before = Calendar.current.date(byAdding: .month, value: -1, to: month) {
            let first = FollowerAPI.day(before)
            let last = FollowerAPI.day(Calendar.current.date(byAdding: .day, value: -1, to: month) ?? before)
            let previous = filtered(store.calendarEntries(fromDay: first, toDay: last)).filter { $0.state == .published }.count
            let change = published.count - previous
            if previous > 0 { parts.append(change == 0 ? "和上月一样多" : "比上月\(change > 0 ? "多" : "少") \(abs(change)) 条") }
        }
        parts.append("\(Set(inMonth.map(\.day)).count) 天有更新")
        if month == thisMonth, case let undated = undatedWorks(), undated > 0 { parts.append("另有 \(undated) 条日期未知，不在日历上") }
        return parts.joined(separator: " · ")
    }

    /// Published works the platform sent no date for (and no release dates): they can't go on a day.
    private func undatedWorks() -> Int {
        (brandFilter.map(store.publishedWorks(brand:)) ?? store.allPublishedWorks()).filter { $0.publishedAt == nil }.count
    }

    private func filtered(_ list: [CalendarPublishEntry]) -> [CalendarPublishEntry] {
        guard let brand = brandFilter else { return list }
        return list.filter { $0.brand == brand }
    }

    func selectDay(_ day: String) {
        let changed = selectedDay != day
        selectedDay = day
        grid.selectedDay = day
        todayButton.isHidden = month == Self.firstOfMonth(Date()) && day == FollowerAPI.day(Date())
        if changed, window != nil { Motion.crossfade(dayHeader, duration: Motion.quick, key: "calendar.day") }
        renderDay()
    }

    /// Selects `day`, turning the month when it lies outside the one shown.
    func goTo(day: String) {
        guard let date = Self.date(day) else { return }
        let target = Self.firstOfMonth(date)
        if target != month {
            let forward = target > month
            month = target
            selectedDay = day
            reload()
            Motion.pageTurn(grid, forward: forward)
        } else {
            selectDay(day)
        }
    }

    func moveSelection(by days: Int) {
        guard let date = Self.date(selectedDay), let next = Calendar.current.date(byAdding: .day, value: days, to: date) else { return }
        goTo(day: FollowerAPI.day(next))
    }

    static func date(_ day: String) -> Date? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: day)
    }

    /// Set when the day changes (not on a reload of the same day), so its rows play their entrance once.
    private var animateDay = false
    private var renderedDay = ""

    private func renderDay() {
        animateDay = animateDay || (renderedDay != selectedDay && !renderedDay.isEmpty)
        renderedDay = selectedDay
        dayStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dayRows.removeAll()
        let date = Self.date(selectedDay) ?? Date()
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "M月d日 EEEE" : "yyyy年M月d日 EEEE"
        dayTitle.stringValue = (Self.relativeName(selectedDay).map { "\($0) · " } ?? "") + format.string(from: date)
        let todays = entries.filter { $0.day == selectedDay }.sorted { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }
        dayMeta.stringValue = dayMetaText(todays)
        guard !todays.isEmpty else {
            renderEmptyDay()
            return
        }
        for entry in todays {
            let row: NSView
            if entry.state == .published, let workID = entry.workID, let work = store.publishedWork(id: workID) {
                let workRow = PublishedWorkRow(work: work, showsAccount: true, store: store, compact: true, showsTime: true, titleLines: 2)
                workRow.onActivate = { [weak self] in self?.onOpenWork?(workID) }
                row = workRow
            } else {
                row = ScheduledEntryRow(entry: entry, store: store) { [weak self] in
                    if let itemID = entry.itemID { self?.onOpenItem?(itemID) }
                }
            }
            dayRows.append(row)
            PanelUI.addFullWidthRow(row, to: dayStack)
        }
        // A newly picked day's videos arrive one after another.
        if animateDay {
            layoutSubtreeIfNeeded()
            for (index, row) in dayRows.enumerated() { Motion.enter(row, delay: Double(index) * 0.05, offset: 10) }
        }
        animateDay = false
    }

    static func relativeName(_ day: String) -> String? {
        let calendar = Calendar.current
        for (offset, name) in [(0, "今天"), (-1, "昨天"), (1, "明天")] {
            if let date = calendar.date(byAdding: .day, value: offset, to: Date()), FollowerAPI.day(date) == day { return name }
        }
        return nil
    }

    /// 「3 条 · 播放 2.1万 · 粉丝 +120」: what went out that day and how the followers moved, for the days already past.
    private func dayMetaText(_ todays: [CalendarPublishEntry]) -> String {
        var parts: [String] = []
        let published = todays.filter { $0.state == .published }
        if todays.isEmpty {
            let hasScheduledInRange = entries.contains { $0.state == .scheduled }
            parts.append(selectedDay > FollowerAPI.day(Date()) ? (hasScheduledInRange ? "还没有排期" : "这天还没到") : "这天没有发布")
        } else {
            parts.append("\(todays.count) 条" + (published.count < todays.count && !published.isEmpty ? "（已排 \(todays.count - published.count) 条）" : ""))
        }
        if let plays = grid.playsByDay[selectedDay], plays > 0 { parts.append("播放 \(PanelUI.formatMetricNumber(plays, compact: true))") }
        if let delta = followerChange(on: selectedDay), delta != 0 {
            parts.append("粉丝 \(delta > 0 ? "+" : "")\(PanelUI.formatMetricNumber(delta, compact: true))")
        }
        return parts.joined(separator: " · ")
    }

    /// Followers gained on `day` across the accounts shown (the brand filter applies); nil when there's no record.
    func followerChange(on day: String) -> Int? {
        guard day <= FollowerAPI.day(Date()) else { return nil }
        // Summed per account: the all-accounts total goes blank when any one account missed that day's record.
        let brand = brandFilter
        let deltas = store.followerTrend(days: 2, endingOn: day).perAccount
            .filter { brand == nil || $0.account.brand == brand }.compactMap(\.todayDelta)
        return deltas.isEmpty ? nil : deltas.reduce(0, +)
    }

    /// An empty day says whether it's past or ahead, and offers the nearest days that do have videos.
    private func renderEmptyDay() {
        let future = selectedDay > FollowerAPI.day(Date())
        let hint = PanelUI.makeCaption(future ? "这天还没到。发布后的作品会在刷新后出现在这里。"
                                              : "这天没有发视频。日历上有标签的日子，点开能看各账号当天的作品和数据。", size: 12)
        hint.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // A sprout growing out of the page: the day is still open.
        let art = LineArtView(.day, tint: BrandGlyphs.gradient(for: .schedule).0, size: CGSize(width: 126, height: 90))
        PanelUI.addFullWidthRow(NSStackView(views: [art, NSView()]), to: dayStack)
        PanelUI.addFullWidthRow(hint, to: dayStack)
        animateDay = false
        let (previous, next) = nearestDays(around: selectedDay)
        let short = DateFormatter()
        short.locale = Locale(identifier: "zh_CN")
        short.dateFormat = "M月d日"
        var jumps: [NSView] = []
        if let previous, let date = Self.date(previous) {
            jumps.append(jumpButton("← 上一次 \(short.string(from: date))", day: previous))
        }
        if let next, let date = Self.date(next) {
            jumps.append(jumpButton("下一次 \(short.string(from: date)) →", day: next))
        }
        guard !jumps.isEmpty else { return }
        let row = NSStackView(views: jumps + [NSView()])
        row.spacing = ThemeTokens.Spacing.md
        row.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 0, right: 0)
        PanelUI.addFullWidthRow(row, to: dayStack)
    }

    private func jumpButton(_ title: String, day: String) -> NSButton {
        let earlier = title.hasPrefix("←")
        let words = title.replacingOccurrences(of: "← ", with: "").replacingOccurrences(of: " →", with: "")
        let button = PanelUI.makePillButton(words, symbol: earlier ? "chevron.left" : "chevron.right", target: self,
                                            action: #selector(jump(_:)), tint: BrandGlyphs.gradient(for: .schedule).1, style: .tinted)
        button.identifier = NSUserInterfaceItemIdentifier(day)
        return button
    }

    @objc private func jump(_ sender: NSButton) {
        if let day = sender.identifier?.rawValue { goTo(day: day) }
    }

    /// The closest days within a year either side of `day` that have something on them.
    func nearestDays(around day: String) -> (previous: String?, next: String?) {
        guard let date = Self.date(day), let start = Calendar.current.date(byAdding: .day, value: -365, to: date),
              let end = Calendar.current.date(byAdding: .day, value: 365, to: date) else { return (nil, nil) }
        let days = Set(filtered(store.calendarEntries(fromDay: FollowerAPI.day(start), toDay: FollowerAPI.day(end))).map(\.day))
        return (days.filter { $0 < day }.max(), days.filter { $0 > day }.min())
    }

    private func open(_ entry: CalendarPublishEntry) {
        selectDay(entry.day)
        if entry.state == .published, let workID = entry.workID { onOpenWork?(workID) }
    }

    @objc private func prevMonth() { shiftMonth(-1) }
    @objc private func nextMonth() { shiftMonth(1) }

    func shiftMonth(_ delta: Int) {
        month = Calendar.current.date(byAdding: .month, value: delta, to: month).map(Self.firstOfMonth) ?? month
        reload()
        Motion.pageTurn(grid, forward: delta > 0)
    }

    @objc private func goToday() {
        let target = Self.firstOfMonth(Date())
        let turn = target != month
        let forward = target > month
        month = target
        selectedDay = FollowerAPI.day(Date())
        reload()
        if turn { Motion.pageTurn(grid, forward: forward) }
    }

    @objc private func brandChanged() {
        defaults.set(brandFilter, forKey: Self.brandKey)
        reload()
    }

    @objc private func mediaChanged() { if !isHiddenOrHasHiddenAncestor, window != nil { reload() } }
}

/// A 已排期 entry in the day panel: time, account, title; opens the item if it has one.
private final class ScheduledEntryRow: ThemedLayerView {
    private let action: () -> Void
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let prev = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let over = hovering
            dynamicBackgroundProvider = over ? { ThemeTokens.cardSurface } : nil
            if window != nil { animateBackground(from: prev, duration: Motion.quick) }
        }
    }

    init(entry: CalendarPublishEntry, store: WorkspaceStore, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.md
        dynamicBorderProvider = { PanelUI.platformColor(entry.platform).withAlphaComponent(0.55) }
        borderWidthValue = 1
        let time = entry.time.map { date -> String in
            let format = DateFormatter()
            format.dateFormat = "HH:mm"
            return format.string(from: date)
        } ?? "待定"
        var views: [NSView] = []
        if let id = entry.accountID, let account = store.account(byID: id) {
            views.append(BrandAvatarView.forAccount(account, store: store, diameter: 20))
        }
        let title = NSTextField(labelWithString: entry.title)
        title.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let meta = PanelUI.makeInlineCaption("已排 \(time) · \(PanelUI.displayPlatformName(entry.platform)) · \(entry.brand)", size: 11,
                                             horizontalCompression: .defaultLow)
        let text = NSStackView(views: [title, meta])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        views.append(text)
        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pin(row, inside: self, insets: NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 10))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("已排期，\(time)，\(entry.title)")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}

private final class CalendarLegendSwatch: NSView {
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
