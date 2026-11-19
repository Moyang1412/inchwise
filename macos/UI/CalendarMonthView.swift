import AppKit

final class SchedulePlatformLegend: NSStackView {
    private var renderedPlatforms: [String] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = 6
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func reload(accounts: [AccountRecord]) {
        let enabled = Set(accounts.filter(\.enabled).map { PanelUI.displayPlatformName($0.platform) })
        let platforms = accounts.isEmpty ? FollowerAPI.platforms : enabled.sorted()
        isHidden = platforms.isEmpty
        guard platforms != renderedPlatforms else { return }
        renderedPlatforms = platforms
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !platforms.isEmpty else { return }
        addArrangedSubview(PanelUI.makeInlineCaption("拖拽改期:", size: 11))
        for platform in platforms {
            addArrangedSubview(StatusDotLabel(text: platform, tint: PanelUI.platformColor(platform), dotSize: 6))
        }
        addArrangedSubview(NSView())
    }
}

struct CalendarScheduleEntry {
    let itemID: String
    let title: String
    let platform: String
    let scheduledAt: String
}

enum CalendarDisplayMode: Int {
    case month, week
}

final class CalendarMonthView: NSView {
    static let contentDragType = NSPasteboard.PasteboardType("app.cutloom.content-item")
    static func scheduleActionTitle(day: Date, time: Date) -> String {
        "排期到 \(dayFormatter.string(from: day)) \(actionTimeFormatter.string(from: time))"
    }

    private static let monthFormatter = makeFormatter("yyyy年 M月")
    private static let dayFormatter = makeFormatter("M月d日", locale: Locale(identifier: "zh_CN"))
    private static let actionTimeFormatter = makeFormatter("HH:mm", locale: Locale(identifier: "zh_CN"))
    private static let timeFormatter = makeFormatter("HH:mm")
    private static let releaseFormatter = makeFormatter("MM-dd HH:mm")
    private static let isoFormatter = ISO8601DateFormatter()
    private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func makeFormatter(_ format: String, locale: Locale = .autoupdatingCurrent) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = format
        return formatter
    }

    static func formatMonth(_ date: Date) -> String {
        monthFormatter.string(from: date)
    }

    static func combine(day: Date, time: Date) -> Date {
        let calendar = Calendar.current
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: clock.hour ?? 18, minute: clock.minute ?? 0, second: 0, of: day) ?? day
    }
    var displayedMonth: Date = Date() { didSet { needsDisplay = true } }
    var selectedDate: Date = Date() { didSet { needsDisplay = true } }
    var scheduleEntries: [CalendarScheduleEntry] = [] { didSet { releaseInfoCache.removeAll(); needsDisplay = true } }
    /// (itemID, platform) → 已发布 / 已定时 / 等你点发布 / 计划中 / 异常; see CalendarMonthView+ReleaseState.
    var releaseInfoProvider: ((String, String) -> ReleaseCalendarInfo)? { didSet { releaseInfoCache.removeAll(); needsDisplay = true } }
    var releaseInfoCache: [String: ReleaseCalendarInfo] = [:]
    var renderedChipStates: [ReleaseCalendarState] = []
    var onSelectDate: ((Date) -> Void)?
    var onRescheduleEntry: ((String, String, Date) -> Void)?
    var onScheduleItem: ((String, Date) -> Bool)?
    /// 月 shows the whole month; 周 shows the week containing `selectedDate`, laid out by hour.
    var displayMode: CalendarDisplayMode = .month { didSet { if oldValue != displayMode { needsDisplay = true } } }

    // Week layout, rebuilt on every draw.
    private var weekColumns: [(date: Date, rect: NSRect)] = []
    private var weekGrid = (top: CGFloat(0), hourHeight: CGFloat(18), firstHour: 8, lastHour: 22)
    private var weekDrop: (column: Int, hour: Int)? { didSet { if weekDrop?.column != oldValue?.column || weekDrop?.hour != oldValue?.hour { needsDisplay = true } } }

    private var cellRects: [(day: Int, rect: NSRect)] = []
    private var pillHits: [(rect: NSRect, entry: CalendarScheduleEntry)] = []
    private(set) var lastRenderedPillCount: Int = 0
    private var hoveredDay: Int? { didSet { if oldValue != hoveredDay { needsDisplay = true } } }
    private var dropTargetDay: Int? { didSet { if oldValue != dropTargetDay { needsDisplay = true } } }
    /// Clock time the dragged item will keep when dropped; drawn as 「排到 11月21日 08:00」 in the target cell.
    private var dropClock: Date?
    private var dayTrackingArea: NSTrackingArea?
    private let headers = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.string, Self.contentDragType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let dayTrackingArea { removeTrackingArea(dayTrackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        dayTrackingArea = area
    }

    static func parseISO8601(_ iso: String) -> Date? {
        isoFormatter.date(from: iso) ?? fractionalISOFormatter.date(from: iso)
    }

    static func formatMinute(_ iso: String) -> String {
        guard let date = parseISO8601(iso) else { return "" }
        return timeFormatter.string(from: date)
    }

    static func formatMonthDayMinute(_ iso: String) -> String {
        guard let date = parseISO8601(iso) else { return String(iso.prefix(16)) }
        return releaseFormatter.string(from: date)
    }

    static func pillSlotLayout(forBoundsHeight height: CGFloat, rows: Int) -> (pillHeight: CGFloat, pillStep: CGFloat, maxVisible: Int, rowHeight: CGFloat) {
        let headerH: CGFloat = 18
        let gridH = max(60, height - headerH)
        let rowH = gridH / CGFloat(max(5, rows))
        let cellH = rowH - 4
        let pillH: CGFloat = 15
        let pillStep: CGFloat = 17
        let available = max(0, cellH - 22)
        let maxVisible = available >= pillH ? 1 + Int(floor((available - pillH) / pillStep)) : 0
        return (pillH, pillStep, maxVisible, rowH)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        cellRects.removeAll()
        pillHits.removeAll()
        weekColumns.removeAll()
        lastRenderedPillCount = 0
        renderedChipStates.removeAll()
        if displayMode == .week { drawWeek(); return }
        let cal = Calendar.current
        let headerH: CGFloat = 18
        let colW = bounds.width / 7.0

        let comps = cal.dateComponents([.year, .month], from: displayedMonth)
        guard let firstOfMonth = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstOfMonth) else { return }
        let startWeekday = cal.component(.weekday, from: firstOfMonth)
        let totalSlots = (startWeekday - 1) + range.count
        let numRows = max(5, Int(ceil(Double(totalSlots) / 7.0)))
        let layout = Self.pillSlotLayout(forBoundsHeight: bounds.height, rows: numRows)
        let rowH = layout.rowHeight

        let hPara = NSMutableParagraphStyle()
        hPara.alignment = .center
        let hAttr: [NSAttributedString.Key: Any] = [
            .font: ThemeTokens.Typography.caption,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: hPara,
        ]
        for (c, title) in headers.enumerated() {
            (title as NSString).draw(in: NSRect(x: CGFloat(c) * colW, y: 1, width: colW, height: 16), withAttributes: hAttr)
        }

        let byDay: [Int: [CalendarScheduleEntry]] = Dictionary(grouping: scheduleEntries.filter { entry in
            guard let d = Self.parseISO8601(entry.scheduledAt) else { return false }
            let dc = cal.dateComponents([.year, .month], from: d)
            return dc.year == comps.year && dc.month == comps.month
        }, by: { entry in
            let d = Self.parseISO8601(entry.scheduledAt) ?? Date()
            return cal.component(.day, from: d)
        }).mapValues { $0.sorted { $0.scheduledAt < $1.scheduledAt } }

        let todayComps = cal.dateComponents([.year, .month, .day], from: Date())
        let startOfToday = cal.startOfDay(for: Date())
        let selComps = cal.dateComponents([.year, .month, .day], from: selectedDate)

        for day in range {
            let slot = (startWeekday - 1) + (day - 1)
            let row = slot / 7
            let col = slot % 7
            let rect = NSRect(x: CGFloat(col) * colW + 2, y: headerH + CGFloat(row) * rowH + 2, width: colW - 4, height: rowH - 4)
            cellRects.append((day, rect))

            let isSelected = (selComps.year == comps.year && selComps.month == comps.month && selComps.day == day)
            let isToday = (todayComps.year == comps.year && todayComps.month == comps.month && todayComps.day == day)
            let isHovered = (hoveredDay == day)
            let isDrop = (dropTargetDay == day)
            var dayComps = comps
            dayComps.day = day
            let isPast = (cal.date(from: dayComps).map { $0 < startOfToday }) ?? false
            let isWeekend = (col == 0 || col == 6)

            let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.md, yRadius: ThemeTokens.Radius.md)
            let fill: NSColor
            if isDrop {
                fill = ThemeTokens.dropFill
            } else if isSelected {
                fill = ThemeTokens.selectionFill
            } else if isHovered {
                fill = NSColor.labelColor.withAlphaComponent(0.08)
            } else {
                // Weekends sit one step quieter so the working week reads first.
                fill = isWeekend ? NSColor.labelColor.withAlphaComponent(0.025) : ThemeTokens.cardSurface
            }
            fill.setFill()
            path.fill()

            if isDrop {
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = 2
                path.stroke()
            }

            let dayStr = "\(day)"
            let dayColor: NSColor = isToday ? .white : (isSelected ? .controlAccentColor : (isPast ? .tertiaryLabelColor : .labelColor))
            if isToday {
                let circleRect = NSRect(x: rect.minX + 5, y: rect.minY + 3, width: 17, height: 17)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: circleRect).fill()
            }
            let dAttr: [NSAttributedString.Key: Any] = [
                .font: ThemeTokens.Typography.mono,
                .foregroundColor: dayColor,
            ]
            (dayStr as NSString).draw(at: NSPoint(x: rect.minX + (isToday ? (day >= 10 ? 7 : 10.5) : 7), y: rect.minY + 4), withAttributes: dAttr)

            let dayEntries = byDay[day] ?? []
            let maxPills = max(1, min(2, layout.maxVisible))
            for (idx, entry) in dayEntries.prefix(maxPills).enumerated() {
                let pillY = rect.minY + 21 + CGFloat(idx) * layout.pillStep
                guard pillY + layout.pillHeight <= rect.maxY - 2 else { break }
                let pillRect = NSRect(x: rect.minX + 4, y: pillY, width: rect.width - 8, height: layout.pillHeight)
                drawEntryChip(entry, in: pillRect, time: Self.formatMinute(entry.scheduledAt), isPast: isPast, radius: 3)
                pillHits.append((pillRect, entry))
                lastRenderedPillCount += 1
            }
            if isDrop, let dropClock, let target = dateForDay(day, preservingTimeOf: dropClock) {
                let hint = "排到 \(Self.dayFormatter.string(from: target)) \(Self.actionTimeFormatter.string(from: target))"
                let hintAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: NSColor.controlAccentColor,
                ]
                let size = (hint as NSString).size(withAttributes: hintAttr)
                if size.width <= rect.width - 8 {
                    (hint as NSString).draw(at: NSPoint(x: rect.minX + 6, y: rect.maxY - size.height - 4), withAttributes: hintAttr)
                }
            }
            if dayEntries.count > maxPills {
                let moreAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
                let extra = dayEntries.count - maxPills
                let moreText = rect.width < 96 ? "+\(extra)" : "+\(extra) 更多"
                let moreW = ceil((moreText as NSString).size(withAttributes: moreAttr).width)
                (moreText as NSString).draw(at: NSPoint(x: rect.maxX - moreW - 5, y: rect.minY + 4), withAttributes: moreAttr)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard displayMode == .month else { return }
        let pt = convert(event.locationInWindow, from: nil)
        hoveredDay = cellRects.first(where: { $0.rect.contains(pt) })?.day
    }

    override func mouseExited(with event: NSEvent) {
        hoveredDay = nil
    }

    private func dateForDay(_ day: Int, preservingTimeOf baseline: Date) -> Date? {
        let cal = Calendar.current
        let timeComps = cal.dateComponents([.hour, .minute], from: baseline)
        var comps = cal.dateComponents([.year, .month], from: displayedMonth)
        comps.day = day
        comps.hour = timeComps.hour ?? 18
        comps.minute = timeComps.minute ?? 0
        comps.second = 0
        return cal.date(from: comps)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if displayMode == .week {
            guard let column = weekColumns.first(where: { $0.rect.contains(pt) }) else { return }
            let date = Self.combine(day: column.date, time: selectedDate)
            selectedDate = date
            onSelectDate?(date)
        } else {
            guard let hit = cellRects.first(where: { $0.rect.contains(pt) }) else { return }
            if let date = dateForDay(hit.day, preservingTimeOf: selectedDate) {
                selectedDate = date
                onSelectDate?(date)
            }
        }
        if let pillHit = pillHits.first(where: { $0.rect.contains(pt) }) {
            let pb = NSPasteboardItem()
            pb.setString("\(pillHit.entry.itemID)|\(pillHit.entry.platform)|\(pillHit.entry.scheduledAt)", forType: .string)
            let dragItem = NSDraggingItem(pasteboardWriter: pb)
            dragItem.setDraggingFrame(pillHit.rect, contents: nil)
            beginDraggingSession(with: [dragItem], event: event, source: self)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource != nil else { return [] }
        let pt = convert(sender.draggingLocation, from: nil)
        if displayMode == .week {
            weekDrop = weekSlot(at: pt)
            guard weekDrop != nil else { return [] }
            return sender.draggingPasteboard.availableType(from: [Self.contentDragType]) != nil ? .copy : .move
        }
        dropTargetDay = cellRects.first(where: { $0.rect.contains(pt) })?.day
        guard dropTargetDay != nil else { return [] }
        if sender.draggingPasteboard.availableType(from: [Self.contentDragType]) != nil {
            dropClock = selectedDate
        } else if let payload = sender.draggingPasteboard.string(forType: .string) {
            let parts = payload.split(separator: "|", maxSplits: 2).map(String.init)
            dropClock = parts.count == 3 ? (Self.parseISO8601(parts[2]) ?? selectedDate) : selectedDate
        }
        return sender.draggingPasteboard.availableType(from: [Self.contentDragType]) != nil ? .copy : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTargetDay = nil
        dropClock = nil
        weekDrop = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropTargetDay = nil; dropClock = nil; weekDrop = nil }
        let pt = convert(sender.draggingLocation, from: nil)
        if displayMode == .week { return performWeekDrop(sender, at: pt) }
        guard sender.draggingSource != nil, let day = cellRects.first(where: { $0.rect.contains(pt) })?.day else { return false }
        if let id = sender.draggingPasteboard.string(forType: Self.contentDragType), let date = dateForDay(day, preservingTimeOf: selectedDate) {
            let scheduled = onScheduleItem?(id, date) ?? false
            if scheduled { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            return scheduled
        }
        guard let payload = sender.draggingPasteboard.string(forType: .string) else { return false }
        let parts = payload.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return false }
        let origDate = Self.parseISO8601(parts[2]) ?? selectedDate
        guard let newDate = dateForDay(day, preservingTimeOf: origDate) else { return false }
        selectedDate = newDate
        onRescheduleEntry?(parts[0], parts[1], newDate)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return true
    }
}

extension CalendarMonthView {
    static let weekHeaderHeight: CGFloat = 38
    static let weekGutter: CGFloat = 40

    /// Sunday-first week containing `date`, matching the month grid's 周日…周六 header.
    static func weekDays(containing date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: start)
        let sunday = calendar.date(byAdding: .day, value: -(weekday - 1), to: start) ?? start
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: sunday) }
    }

    /// Hours shown: at least 08–22, stretched to include anything scheduled earlier or later.
    static func weekHourRange(for entryHours: [Int]) -> (first: Int, last: Int) {
        let first = min(8, entryHours.min() ?? 8)
        let last = max(22, (entryHours.max() ?? 21) + 1)
        return (max(0, first), min(24, last))
    }

    static func formatWeek(_ days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        let cal = Calendar.current
        let sameMonth = cal.component(.month, from: first) == cal.component(.month, from: last)
        let start = dayFormatter.string(from: first)
        let end = sameMonth ? "\(cal.component(.day, from: last))日" : dayFormatter.string(from: last)
        return "\(cal.component(.year, from: first))年 \(start) – \(end)"
    }

    fileprivate func weekSlot(at point: NSPoint) -> (column: Int, hour: Int)? {
        guard let index = weekColumns.firstIndex(where: { $0.rect.minX <= point.x && point.x < $0.rect.maxX }),
              point.y >= weekGrid.top else { return nil }
        let hour = weekGrid.firstHour + Int(floor((point.y - weekGrid.top) / weekGrid.hourHeight))
        return (index, min(max(hour, weekGrid.firstHour), weekGrid.lastHour - 1))
    }

    fileprivate func performWeekDrop(_ sender: NSDraggingInfo, at point: NSPoint) -> Bool {
        guard sender.draggingSource != nil, let slot = weekSlot(at: point) else { return false }
        let cal = Calendar.current
        let day = weekColumns[slot.column].date
        func at(minuteOf baseline: Date) -> Date? {
            cal.date(bySettingHour: slot.hour, minute: cal.component(.minute, from: baseline), second: 0, of: day)
        }
        if let id = sender.draggingPasteboard.string(forType: Self.contentDragType), let date = at(minuteOf: selectedDate) {
            let scheduled = onScheduleItem?(id, date) ?? false
            if scheduled { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            return scheduled
        }
        guard let payload = sender.draggingPasteboard.string(forType: .string) else { return false }
        let parts = payload.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3, let newDate = at(minuteOf: Self.parseISO8601(parts[2]) ?? selectedDate) else { return false }
        selectedDate = newDate
        onRescheduleEntry?(parts[0], parts[1], newDate)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return true
    }

    fileprivate func drawWeek() {
        let cal = Calendar.current
        let days = Self.weekDays(containing: selectedDate)
        let dayStarts = days.map { cal.startOfDay(for: $0) }
        let entries: [(entry: CalendarScheduleEntry, date: Date, column: Int)] = scheduleEntries.compactMap { entry in
            guard let date = Self.parseISO8601(entry.scheduledAt),
                  let column = dayStarts.firstIndex(of: cal.startOfDay(for: date)) else { return nil }
            return (entry, date, column)
        }
        let range = Self.weekHourRange(for: entries.map { cal.component(.hour, from: $0.date) })
        let headerH = Self.weekHeaderHeight, gutter = Self.weekGutter
        let rows = CGFloat(range.last - range.first)
        let hourH = max(12, (bounds.height - headerH - 4) / rows)
        weekGrid = (headerH, hourH, range.first, range.last)
        let colW = (bounds.width - gutter) / 7
        let startOfToday = cal.startOfDay(for: Date())
        let selectedStart = cal.startOfDay(for: selectedDate)

        // Hour lines and labels (every hour a hairline, every other hour a label).
        let hourAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]
        for hour in range.first...range.last {
            let y = headerH + CGFloat(hour - range.first) * hourH
            NSColor.labelColor.withAlphaComponent(hour % 2 == 0 ? 0.1 : 0.05).setFill()
            NSRect(x: gutter, y: y, width: bounds.width - gutter, height: 0.5).fill()
            if hour % 2 == 0, hour < range.last {
                let label = String(format: "%02d:00", hour) as NSString
                let size = label.size(withAttributes: hourAttr)
                label.draw(at: NSPoint(x: gutter - size.width - 6, y: y - size.height / 2), withAttributes: hourAttr)
            }
        }

        let headerPara = NSMutableParagraphStyle()
        headerPara.alignment = .center
        for (index, day) in days.enumerated() {
            let column = NSRect(x: gutter + CGFloat(index) * colW, y: 0, width: colW, height: bounds.height)
            weekColumns.append((day, column))
            let isToday = dayStarts[index] == startOfToday
            let isPast = dayStarts[index] < startOfToday
            let isSelected = dayStarts[index] == selectedStart
            let body = NSRect(x: column.minX + 1, y: headerH, width: colW - 2, height: hourH * rows)
            if isSelected {
                NSColor.controlAccentColor.withAlphaComponent(0.06).setFill() // a wash, not a block: the hour grid must stay readable
                NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4).fill()
            } else if index == 0 || index == 6 {
                NSColor.labelColor.withAlphaComponent(0.025).setFill()
                NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4).fill()
            }
            // Header: 周一 over the date number; today's number sits in an accent disc.
            let weekdayAttr: [NSAttributedString.Key: Any] = [
                .font: ThemeTokens.Typography.caption,
                .foregroundColor: isPast ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor,
                .paragraphStyle: headerPara,
            ]
            (headers[index] as NSString).draw(in: NSRect(x: column.minX, y: 1, width: colW, height: 14), withAttributes: weekdayAttr)
            let number = "\(cal.component(.day, from: day))" as NSString
            let numberAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: isToday ? .semibold : .regular),
                .foregroundColor: isToday ? NSColor.white : (isPast ? NSColor.tertiaryLabelColor : (isSelected ? NSColor.controlAccentColor : NSColor.labelColor)),
            ]
            let numberSize = number.size(withAttributes: numberAttr)
            let numberOrigin = NSPoint(x: column.midX - numberSize.width / 2, y: 17)
            if isToday {
                NSColor.controlAccentColor.setFill()
                let d = max(numberSize.width, numberSize.height) + 6
                NSBezierPath(ovalIn: NSRect(x: column.midX - d / 2, y: numberOrigin.y + numberSize.height / 2 - d / 2, width: d, height: d)).fill()
            }
            number.draw(at: numberOrigin, withAttributes: numberAttr)
        }

        // Entries: chips at their clock time; same-hour entries share the column width.
        let grouped = Dictionary(grouping: entries) { "\($0.column)-\(cal.component(.hour, from: $0.date))" }
        for (_, group) in grouped {
            let sorted = group.sorted { $0.date < $1.date }
            for (slot, item) in sorted.enumerated() {
                let column = weekColumns[item.column].rect
                let minutes = CGFloat(cal.component(.hour, from: item.date) - range.first) + CGFloat(cal.component(.minute, from: item.date)) / 60
                let width = (column.width - 6) / CGFloat(sorted.count)
                let chipH = max(16, min(hourH * 1.6, 30))
                let y = min(headerH + minutes * hourH, headerH + hourH * rows - chipH)
                let chip = NSRect(x: column.minX + 3 + CGFloat(slot) * width, y: y, width: width - 2, height: chipH)
                let isPast = cal.startOfDay(for: item.date) < startOfToday
                drawEntryChip(item.entry, in: chip, time: Self.timeFormatter.string(from: item.date), isPast: isPast, radius: 4, textHeight: 18)
                pillHits.append((chip, item.entry))
                lastRenderedPillCount += 1
            }
        }

        // Now line in today's column.
        if let todayIndex = dayStarts.firstIndex(of: startOfToday) {
            let now = Date()
            let hours = CGFloat(cal.component(.hour, from: now) - range.first) + CGFloat(cal.component(.minute, from: now)) / 60
            if hours >= 0, hours <= rows {
                let column = weekColumns[todayIndex].rect
                let y = headerH + hours * hourH
                NSColor.systemRed.setFill()
                NSRect(x: column.minX + 1, y: y - 0.5, width: column.width - 2, height: 1).fill()
                NSBezierPath(ovalIn: NSRect(x: column.minX - 2, y: y - 3, width: 6, height: 6)).fill()
            }
        }

        // Drop target: the hour slot lights up with 「排到 …」.
        if let weekDrop, weekDrop.column < weekColumns.count {
            let column = weekColumns[weekDrop.column].rect
            let slot = NSRect(x: column.minX + 2, y: headerH + CGFloat(weekDrop.hour - range.first) * hourH, width: column.width - 4, height: hourH)
            let path = NSBezierPath(roundedRect: slot, xRadius: 4, yRadius: 4)
            ThemeTokens.dropFill.setFill(); path.fill()
            NSColor.controlAccentColor.setStroke(); path.lineWidth = 1.5; path.stroke()
            if let target = cal.date(bySettingHour: weekDrop.hour, minute: cal.component(.minute, from: dropClock ?? selectedDate), second: 0, of: weekColumns[weekDrop.column].date) {
                let hint = "排到 \(Self.dayFormatter.string(from: target)) \(Self.actionTimeFormatter.string(from: target))" as NSString
                let attr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                    .foregroundColor: NSColor.controlAccentColor,
                ]
                let size = hint.size(withAttributes: attr)
                let x = min(max(gutter, column.midX - size.width / 2), bounds.width - size.width - 2)
                hint.draw(at: NSPoint(x: x, y: max(headerH, slot.minY - size.height - 2)), withAttributes: attr)
            }
        }
    }
}

extension CalendarMonthView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}
