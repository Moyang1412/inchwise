import AppKit

/// 排期: which account published what, on which day. A month grid on the left (each entry: the account's photo and
/// the video's title, solid for 已发布, dashed for 已排期); the selected day's videos with their numbers on the right.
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
        brandPopup.controlSize = .small
        brandPopup.target = self
        brandPopup.action = #selector(brandChanged)
        brandPopup.setAccessibilityLabel("按账号筛选")
        let legend = NSStackView(views: [Self.legendSwatch(dashed: false), PanelUI.makeInlineCaption("已发布", size: 11),
                                         Self.legendSwatch(dashed: true), PanelUI.makeInlineCaption("已排期", size: 11)])
        legend.spacing = 5
        legend.setCustomSpacing(12, after: legend.arrangedSubviews[1])
        legend.setVisibilityPriority(.detachOnlyIfNecessary, for: legend.arrangedSubviews[0])
        let titleRow = NSStackView(views: [monthLabel, prev, next, today, NSView(), legend, brandPopup])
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

        let dayHeader = NSStackView(views: [dayTitle, dayMeta])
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
        let monthPrefix = String(FollowerAPI.day(month).prefix(7))
        let inMonth = all.filter { $0.day.hasPrefix(monthPrefix) }
        let published = inMonth.filter { $0.state == .published }.count
        let scheduled = inMonth.count - published
        let activeDays = Set(inMonth.map(\.day)).count
        summaryLabel.stringValue = inMonth.isEmpty ? "这个月还没有发布记录" :
            "这个月发了 \(published) 条" + (scheduled > 0 ? " · 已排 \(scheduled) 条" : "") + " · \(activeDays) 天有更新"
        grid.render(month: month, days: days, entries: all, selectedDay: selectedDay)
        renderDay()
    }

    func selectDay(_ day: String) {
        selectedDay = day
        grid.selectedDay = day
        renderDay()
    }

    private func renderDay() {
        dayStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dayRows.removeAll()
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        let date = parser.date(from: selectedDay) ?? Date()
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = "M月d日 EEEE"
        dayTitle.stringValue = (selectedDay == FollowerAPI.day(Date()) ? "今天 · " : "") + format.string(from: date)
        let todays = entries.filter { $0.day == selectedDay }.sorted { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }
        dayMeta.stringValue = todays.isEmpty ? "这天没有发布" : "\(todays.count) 条"
        guard !todays.isEmpty else {
            let hint = PanelUI.makeCaption("在日历上点有内容的一天，这里会列出各账号当天发的视频和数据。", size: 12)
            PanelUI.addFullWidthRow(hint, to: dayStack)
            hint.setContentHuggingPriority(.defaultLow, for: .horizontal)
            return
        }
        for entry in todays {
            let row: NSView
            if entry.state == .published, let workID = entry.workID, let work = store.publishedWork(id: workID) {
                let workRow = PublishedWorkRow(work: work, showsAccount: true, store: store, compact: true)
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
    }

    @objc private func goToday() {
        month = Self.firstOfMonth(Date())
        selectedDay = FollowerAPI.day(Date())
        reload()
    }

    @objc private func brandChanged() {
        defaults.set(brandFilter, forKey: Self.brandKey)
        reload()
    }

    @objc private func mediaChanged() { if !isHidden, window != nil { reload() } }
}

/// A 已排期 entry in the day panel: time, account, title; opens the item if it has one.
private final class ScheduledEntryRow: ThemedLayerView {
    private let action: () -> Void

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

    override func mouseDown(with event: NSEvent) { action() }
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
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            path.fill()
        }
    }
}
