import AppKit

final class InboxWeeklyRhythmView: NSView {
    var onSelectDay: ((Date) -> Void)?
    private(set) var dates: [Date] = []
    private let defaults: UserDefaults
    private let weekStack = NSStackView()
    private lazy var goalButton = PanelUI.makeInlineButton("", target: self, action: #selector(editWeeklyGoal(_:)))
    private let goalField = NSTextField(string: "")
    private let goalError = PanelUI.makeCaption("请输入大于 0 的整数")
    private var goalPopover: NSPopover?
    private var weeklyCount = 0

    private static let goalKey = "CutLoom.creatorPipeline.weeklyGoal"
    private static let weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private var weeklyGoal: Int {
        let saved = defaults.integer(forKey: Self.goalKey)
        return saved > 0 ? saved : 3
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        goalButton.toolTip = "更改每周发布目标"
        let weekHeader = NSStackView(views: [PanelUI.makeSectionTitle("本周节奏"), NSView(), goalButton])
        weekHeader.alignment = .centerY
        weekHeader.spacing = ThemeTokens.Spacing.sm
        weekStack.orientation = .horizontal
        weekStack.alignment = .top
        weekStack.distribution = .fillEqually
        weekStack.spacing = ThemeTokens.Spacing.xs
        let weekSection = NSStackView()
        weekSection.orientation = .vertical
        weekSection.alignment = .leading
        weekSection.spacing = ThemeTokens.Spacing.xs
        PanelUI.addFullWidthRow(weekHeader, to: weekSection)
        PanelUI.addFullWidthRow(weekStack, to: weekSection)
        PanelUI.pinFill(weekSection, inside: self)
    }

    func reload(schedules: [PipelineSchedule], titles: [String: String], today: Date, calendar: Calendar) -> (thisWeek: Int, today: Set<String>) {
        let daysSinceMonday = (calendar.component(.weekday, from: today) + 5) % 7
        dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - daysSinceMonday, to: today) }
        let byDay = Dictionary(grouping: schedules) { calendar.startOfDay(for: $0.date) }
        weeklyCount = Set(dates.flatMap { byDay[$0, default: []].map(\.itemID) }).count
        updateGoalTitle()
        reloadWeek(byDay, titles: titles, today: today, calendar: calendar)
        return (weeklyCount, Set(byDay[today, default: []].map(\.itemID)))
    }

    private func reloadWeek(_ schedules: [Date: [PipelineSchedule]], titles: [String: String], today: Date, calendar: Calendar) {
        weekStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, day) in dates.enumerated() {
            let scheduled = schedules[day, default: []].sorted {
                if $0.date != $1.date { return $0.date < $1.date }
                return $0.itemID < $1.itemID
            }
            var seen = Set<String>()
            let groups = Dictionary(grouping: scheduled, by: \.itemID)
            let entries = scheduled.compactMap { entry -> (title: String, platforms: [String])? in
                guard let title = titles[entry.itemID], seen.insert(entry.itemID).inserted else { return nil }
                let platforms = groups[entry.itemID, default: []].compactMap(\.platform).map(PanelUI.displayPlatformName)
                return (title, Array(Set(platforms)).sorted())
            }
            let month = calendar.component(.month, from: day)
            let date = calendar.component(.day, from: day)
            let button = WeeklyRhythmDayButton(weekday: Self.weekdays[index], date: "\(month)/\(date)", entries: entries,
                                               today: day == today, workday: index < 5)
            button.target = self
            button.action = #selector(selectDay(_:))
            button.tag = index
            button.identifier = NSUserInterfaceItemIdentifier("cutloom.pipeline.week-day")
            weekStack.addArrangedSubview(button)
        }
    }

    private func updateGoalTitle() {
        goalButton.title = "本周已排 \(weeklyCount) 条，目标 \(weeklyGoal) 条"
        goalButton.setAccessibilityLabel(goalButton.title + "，编辑每周目标")
    }

    @objc private func editWeeklyGoal(_ sender: NSButton) {
        if goalPopover?.isShown == true { goalPopover?.performClose(nil); return }
        goalField.stringValue = String(weeklyGoal)
        goalField.setAccessibilityLabel("每周发布条数")
        goalField.font = ThemeTokens.Typography.mono
        goalField.target = self
        goalField.action = #selector(saveWeeklyGoal)
        goalError.textColor = .systemRed
        goalError.isHidden = true
        let save = PanelUI.makeActionButton("确认", target: self, action: #selector(saveWeeklyGoal))
        let input = NSStackView(views: [goalField, save])
        input.alignment = .centerY
        input.spacing = ThemeTokens.Spacing.sm
        let column = NSStackView()
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = ThemeTokens.Spacing.sm
        column.addArrangedSubview(PanelUI.makeInlineCaption("每周发布目标", size: 12))
        PanelUI.addFullWidthRow(input, to: column)
        column.addArrangedSubview(goalError)
        let controller = NSViewController()
        controller.view = NSView()
        PanelUI.pin(column, inside: controller.view)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 214, height: 111)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        goalPopover = popover
        goalField.selectText(nil)
    }

    @objc private func saveWeeklyGoal() {
        guard let goal = Int(goalField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), goal > 0 else {
            goalError.isHidden = false
            goalField.selectText(nil)
            return
        }
        defaults.set(goal, forKey: Self.goalKey)
        updateGoalTitle()
        goalPopover?.performClose(nil)
    }

    @objc private func selectDay(_ sender: NSButton) {
        guard dates.indices.contains(sender.tag) else { return }
        onSelectDay?(dates[sender.tag])
    }
}

func makePipelineDot(color: NSColor, size: CGFloat) -> NSView {
    let dot = ThemedLayerView()
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.cornerRadiusValue = size / 2
    dot.dynamicBackgroundProvider = { color }
    NSLayoutConstraint.activate([
        dot.widthAnchor.constraint(equalToConstant: size),
        dot.heightAnchor.constraint(equalToConstant: size),
    ])
    return dot
}

private final class WeeklyRhythmDayButton: NSButton {
    private let isToday: Bool

    init(weekday: String, date: String, entries: [(title: String, platforms: [String])], today: Bool, workday: Bool) {
        isToday = today
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .default
        let dateLabel = PanelUI.makeInlineCaption(date, size: 12)
        dateLabel.font = ThemeTokens.Typography.secondaryDigits
        dateLabel.textColor = today ? .controlAccentColor : .labelColor
        if today { dateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold) }
        let labels = NSStackView(views: [PanelUI.makeInlineCaption(weekday), dateLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = ThemeTokens.Spacing.xs
        PanelUI.pin(labels, inside: self, insets: NSEdgeInsets(top: 8, left: 7, bottom: 8, right: 7))
        // Keep the entries aligned at the top when the day has fewer scheduled items.
        labels.setContentHuggingPriority(.defaultLow, for: .vertical)
        labels.detachesHiddenViews = true
        heightAnchor.constraint(equalToConstant: 96).isActive = true
        for entry in entries.prefix(2) {
            let title = PanelUI.makeInlineCaption(entry.title, horizontalCompression: .defaultLow)
            title.textColor = .secondaryLabelColor
            let titleBox = NSView()
            PanelUI.pinFill(title, inside: titleBox)
            let dots = entry.platforms.prefix(2).map { makePipelineDot(color: PanelUI.platformColor($0), size: 6) }
            let row = NSStackView(views: dots + [titleBox])
            row.spacing = 3
            row.alignment = .centerY
            PanelUI.addFullWidthRow(row, to: labels)
        }
        if entries.count > 2 { labels.addArrangedSubview(PanelUI.makeInlineCaption("+\(entries.count - 2)")) }
        // An empty day stays empty: the tooltip says 「暂无排期」, the grid doesn't need to shout it.
        labels.addArrangedSubview(NSView())
        let scheduledTitles = entries.map { entry in
            ([entry.title] + entry.platforms).joined(separator: " · ")
        }
        let description = ([today ? "今天 · \(weekday) \(date)" : "\(weekday) \(date)"]
            + (scheduledTitles.isEmpty ? ["暂无排期"] : scheduledTitles)).joined(separator: "，")
        toolTip = description
        setAccessibilityLabel(description)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        let outline = NSBezierPath(roundedRect: frame, xRadius: ThemeTokens.Radius.md, yRadius: ThemeTokens.Radius.md)
        if isToday {
            ThemeTokens.selectionFill.setFill()
            outline.fill()
        }
        if isHighlighted {
            ThemeTokens.subtleSurface.setFill()
            outline.fill()
        }
        super.draw(dirtyRect)
    }
}
