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
            addArrangedSubview(PillBadgeView(text: platform, tint: PanelUI.platformColor(platform)))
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

final class CalendarMonthView: NSView {
    var displayedMonth: Date = Date() { didSet { needsDisplay = true } }
    var selectedDate: Date = Date() { didSet { needsDisplay = true } }
    var scheduleEntries: [CalendarScheduleEntry] = [] { didSet { needsDisplay = true } }
    var onSelectDate: ((Date) -> Void)?
    var onRescheduleEntry: ((String, String, Date) -> Void)?

    private var cellRects: [(day: Int, rect: NSRect)] = []
    private var pillHits: [(rect: NSRect, entry: CalendarScheduleEntry)] = []
    private(set) var lastRenderedPillCount: Int = 0
    private var hoveredDay: Int? { didSet { if oldValue != hoveredDay { needsDisplay = true } } }
    private var dropTargetDay: Int? { didSet { if oldValue != dropTargetDay { needsDisplay = true } } }
    private var dayTrackingArea: NSTrackingArea?
    private let headers = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.string])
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
        let base = ISO8601DateFormatter()
        if let date = base.date(from: iso) { return date }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: iso)
    }

    static func formatMinute(_ iso: String) -> String {
        guard let date = parseISO8601(iso) else { return "" }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }

    static func formatMonthDayMinute(_ iso: String) -> String {
        guard let date = parseISO8601(iso) else { return String(iso.prefix(16)) }
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }

    static func pillSlotLayout(forBoundsHeight height: CGFloat, rows: Int) -> (pillHeight: CGFloat, pillStep: CGFloat, maxVisible: Int, rowHeight: CGFloat) {
        let headerH: CGFloat = 18
        let gridH = max(60, height - headerH)
        let rowH = gridH / CGFloat(max(5, rows))
        let cellH = rowH - 4
        let pillH: CGFloat = 13
        let pillStep: CGFloat = 14
        let available = max(0, cellH - 22)
        let maxVisible = available >= pillH ? 1 + Int(floor((available - pillH) / pillStep)) : 0
        return (pillH, pillStep, maxVisible, rowH)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        cellRects.removeAll()
        pillHits.removeAll()
        lastRenderedPillCount = 0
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
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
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

            let path = NSBezierPath(roundedRect: rect, xRadius: ThemeTokens.Radius.md, yRadius: ThemeTokens.Radius.md)
            let fill: NSColor
            if isDrop {
                fill = NSColor.controlAccentColor.withAlphaComponent(0.22)
            } else if isSelected {
                fill = NSColor.controlAccentColor.withAlphaComponent(0.13)
            } else if isHovered {
                fill = NSColor.labelColor.withAlphaComponent(0.055)
            } else if isToday {
                fill = NSColor.controlAccentColor.withAlphaComponent(0.05)
            } else {
                fill = NSColor.labelColor.withAlphaComponent(0.025)
            }
            fill.setFill()
            path.fill()

            let strokeColor: NSColor
            if isDrop || isSelected {
                strokeColor = NSColor.controlAccentColor.withAlphaComponent(isDrop ? 0.95 : 0.78)
            } else if isToday {
                strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.45)
            } else if isHovered {
                strokeColor = NSColor.labelColor.withAlphaComponent(0.18)
            } else {
                strokeColor = NSColor.labelColor.withAlphaComponent(0.07)
            }
            strokeColor.setStroke()
            path.lineWidth = (isDrop || isSelected) ? 1.5 : (isToday ? 1.1 : 0.65)
            path.stroke()

            let dayStr = "\(day)"
            let dayColor: NSColor = isToday ? .white : (isSelected ? .controlAccentColor : .labelColor)
            if isToday {
                let circleRect = NSRect(x: rect.minX + 5, y: rect.minY + 3, width: 17, height: 17)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: circleRect).fill()
                let todayTag: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                    .foregroundColor: NSColor.controlAccentColor,
                ]
                ("今天" as NSString).draw(at: NSPoint(x: rect.minX + 25, y: rect.minY + 5), withAttributes: todayTag)
            }
            let dAttr: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: (isSelected || isToday) ? .bold : .medium),
                .foregroundColor: dayColor,
            ]
            (dayStr as NSString).draw(at: NSPoint(x: rect.minX + (isToday ? (day >= 10 ? 7 : 10.5) : 7), y: rect.minY + 4), withAttributes: dAttr)

            let dayEntries = byDay[day] ?? []
            let maxPills = max(1, min(2, layout.maxVisible))
            for (idx, entry) in dayEntries.prefix(maxPills).enumerated() {
                let pillY = rect.minY + 21 + CGFloat(idx) * layout.pillStep
                guard pillY + layout.pillHeight <= rect.maxY - 2 else { break }
                let pillRect = NSRect(x: rect.minX + 4, y: pillY, width: rect.width - 8, height: layout.pillHeight)
                let color = PanelUI.platformColor(entry.platform)
                color.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 3.5, yRadius: 3.5).fill()
                let timeStr = Self.formatMinute(entry.scheduledAt)
                let platName = PanelUI.displayPlatformName(entry.platform)
                let label = timeStr.isEmpty ? "\(platName) \(entry.title)" : "\(timeStr) \(platName) \(entry.title)"
                let pAttr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
                    .foregroundColor: color,
                ]
                (label as NSString).draw(in: pillRect.insetBy(dx: 3, dy: 0.5), withAttributes: pAttr)
                pillHits.append((pillRect, entry))
                lastRenderedPillCount += 1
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
        guard let hit = cellRects.first(where: { $0.rect.contains(pt) }) else { return }
        if let date = dateForDay(hit.day, preservingTimeOf: selectedDate) {
            selectedDate = date
            onSelectDate?(date)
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
        let pt = convert(sender.draggingLocation, from: nil)
        dropTargetDay = cellRects.first(where: { $0.rect.contains(pt) })?.day
        return dropTargetDay == nil ? [] : .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let pt = convert(sender.draggingLocation, from: nil)
        dropTargetDay = cellRects.first(where: { $0.rect.contains(pt) })?.day
        return dropTargetDay == nil ? [] : .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTargetDay = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropTargetDay = nil }
        let pt = convert(sender.draggingLocation, from: nil)
        guard let day = cellRects.first(where: { $0.rect.contains(pt) })?.day,
              let payload = sender.draggingPasteboard.string(forType: .string) else { return false }
        let parts = payload.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return false }
        let origDate = Self.parseISO8601(parts[2]) ?? selectedDate
        guard let newDate = dateForDay(day, preservingTimeOf: origDate) else { return false }
        selectedDate = newDate
        onRescheduleEntry?(parts[0], parts[1], newDate)
        return true
    }
}

extension CalendarMonthView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}
