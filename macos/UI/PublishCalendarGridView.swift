import AppKit

/// The month grid for 排期, drawn in one pass: day number, then one line per video — the account's photo and the
/// title on a platform-tinted chip (solid 已发布, dashed 已排期) — and 「+N」 when a day has more than fits.
/// Click a day (or a chip) to show it in the day panel; double-click a 已发布 chip to open it in 复盘. A day's total
/// plays sit top-right; days still ahead are drawn lighter. Arrow keys move the selected day, Return opens its first video.
final class PublishCalendarGridView: NSView, NSViewToolTipOwner {
    var onSelectDay: ((String) -> Void)?
    var onOpenEntry: ((CalendarPublishEntry) -> Void)?
    var onCreateScheduleOnDay: ((String) -> Void)?
    /// Arrow keys: -1/+1 for a day, -7/+7 for a week. The owner may change month.
    var onMoveSelection: ((Int) -> Void)?
    var selectedDay = "" {
        didSet {
            guard selectedDay != oldValue else { return }
            for rect in [cellRect(oldValue), cellRect(selectedDay)].compactMap({ $0 }) { setNeedsDisplay(rect) }
        }
    }
    private var hoveredDay: String? {
        didSet {
            guard hoveredDay != oldValue else { return }
            for rect in [cellRect(oldValue), cellRect(hoveredDay)].compactMap({ $0 }) { setNeedsDisplay(rect) }
        }
    }

    private let store: WorkspaceStore
    private var month = Date()
    private var days: [Date] = []
    private var byDay: [String: [CalendarPublishEntry]] = [:]
    private(set) var playsByDay: [String: Int] = [:]
    private var playRects: [(day: String, rect: NSRect)] = []
    private var cellRects: [(day: String, rect: NSRect)] = []
    private var chipRects: [(entry: CalendarPublishEntry, rect: NSRect)] = []
    private var hoveredAddRect: (day: String, rect: NSRect)?
    private static let headerHeight: CGFloat = 22
    private static let chipHeight: CGFloat = 18

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("发布日历")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Whole weeks covering the month, starting on the locale's first weekday.
    static func days(for month: Date) -> [Date] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let lead = (weekday - calendar.firstWeekday + 7) % 7
        let total = Int(ceil(Double(lead + range.count) / 7.0)) * 7
        guard let start = calendar.date(byAdding: .day, value: -lead, to: month) else { return [] }
        return (0..<total).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func render(month: Date, days: [Date], entries: [CalendarPublishEntry], selectedDay: String) {
        self.month = month
        self.days = days
        self.selectedDay = selectedDay
        byDay = Dictionary(grouping: entries, by: \.day).mapValues { list in
            list.sorted { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }
        }
        var plays: [String: Int] = [:]
        for entry in entries where entry.state == .published {
            if let views = entry.workID.flatMap(store.publishedWork(id:))?.views { plays[entry.day, default: 0] += views }
        }
        playsByDay = plays
        // Photos looked up once per render, not once per chip per draw.
        avatarImages = Dictionary(entries.compactMap { entry in
            entry.accountID.flatMap { id in store.avatarFileURL(accountID: id).flatMap(BrandAvatarView.cachedImage).map { (id, $0) } }
        }, uniquingKeysWith: { first, _ in first })
        layoutFor = nil
        needsDisplay = true
        setAccessibilityValue("\(entries.count) 条")
    }

    var entryCountForTest: Int { byDay.values.reduce(0) { $0 + $1.count } }
    func chipRectsForTest() -> [(String, NSRect)] { layoutCells(); return chipRects.map { ($0.entry.title, $0.rect) } }
    func addRectForTest(day: String) -> NSRect? { layoutCells(); return cells.first { $0.key == day }?.addRect }

    /// One day's place in the grid, worked out when the month, its videos or the size change — not on every draw, so
    /// moving the pointer across days repaints just the two cells it leaves and enters.
    private struct Cell {
        let key: String, date: Date, rect: NSRect, inMonth: Bool, isFuture: Bool, isToday: Bool
        let number: String, numberOrigin: NSPoint, numberSize: NSSize
        let addRect: NSRect?
        let play: (text: String, origin: NSPoint)?
        let chips: [(entry: CalendarPublishEntry, rect: NSRect)]
        let more: (text: String, origin: NSPoint)?
    }
    private var cells: [Cell] = []
    private var layoutFor: (size: NSSize, today: String, timeZone: String)?
    private var avatarImages: [String: NSImage] = [:]
    private static let headerAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]
    private static let playFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    private static let moreAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]

    private func numberFont(today: Bool) -> NSFont { NSFont.monospacedDigitSystemFont(ofSize: 12, weight: today ? .bold : .medium) }

    /// Also runs again when the day turns over or the time zone changes; the whole grid is then repainted, since a
    /// pointer move or click that noticed it would otherwise repaint only the cells it touched.
    private func layoutCells() {
        let todayKey = FollowerAPI.day(Date()), zone = TimeZone.current.identifier
        if let layoutFor, layoutFor.size == bounds.size, layoutFor.today == todayKey, layoutFor.timeZone == zone { return }
        if layoutFor != nil { needsDisplay = true }   // (a render or resize has already asked for the whole grid)
        layoutFor = (bounds.size, todayKey, zone)
        cells.removeAll()
        cellRects.removeAll()
        chipRects.removeAll()
        playRects.removeAll()
        removeAllToolTips()
        guard !days.isEmpty, bounds.width > 0, bounds.height > 0 else {
            window?.invalidateCursorRects(for: self)
            return
        }
        let calendar = Calendar.current
        let columns = 7, rows = days.count / 7
        let gap: CGFloat = 4
        let cellW = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        guard cellW > 2 else {
            window?.invalidateCursorRects(for: self)
            return
        }
        let cellH = max(44, (bounds.height - Self.headerHeight - gap * CGFloat(rows - 1)) / CGFloat(rows))
        for (index, date) in days.enumerated() {
            let key = FollowerAPI.day(date)
            let column = index % 7, row = index / 7
            let rect = NSRect(x: CGFloat(column) * (cellW + gap), y: Self.headerHeight + CGFloat(row) * (cellH + gap), width: cellW, height: cellH)
            cellRects.append((key, rect))
            let isToday = key == todayKey
            let number = "\(calendar.component(.day, from: date))"
            let numberSize = (number as NSString).size(withAttributes: [.font: numberFont(today: isToday)])
            let numberOrigin = NSPoint(x: rect.minX + 7, y: rect.minY + 5)
            var play: (text: String, origin: NSPoint)?
            if let plays = playsByDay[key], plays > 0, rect.width >= 84 {
                let text = "▶ " + PanelUI.formatMetricNumber(plays, compact: true)
                let size = (text as NSString).size(withAttributes: [.font: Self.playFont])
                let origin = NSPoint(x: rect.maxX - 7 - size.width, y: numberOrigin.y + (numberSize.height - size.height) / 2)
                play = (text, origin)
                let hit = NSRect(origin: origin, size: size).insetBy(dx: -3, dy: -2)
                playRects.append((key, hit))
                addToolTip(hit, owner: self, userData: nil)
            }
            let addRect: NSRect?
            if rect.width >= 48 {
                let side: CGFloat = 15
                let addX = play == nil ? (rect.maxX - 5 - side) : (numberOrigin.x + numberSize.width + (isToday ? 10 : 6))
                let addY = numberOrigin.y + (numberSize.height - side) / 2
                let candidate = NSRect(x: addX, y: addY, width: side, height: side)
                let overlapsPlay = play.map { candidate.maxX > $0.origin.x - 4 } ?? false
                addRect = overlapsPlay ? nil : candidate
            } else {
                addRect = nil
            }
            var chips: [(entry: CalendarPublishEntry, rect: NSRect)] = []
            var more: (text: String, origin: NSPoint)?
            if let list = byDay[key], !list.isEmpty {
                let top = rect.minY + numberSize.height + 9
                let available = rect.maxY - 4 - top
                let fit = max(0, Int((available + 2) / (Self.chipHeight + 2)))
                let chipW = rect.width - 8
                let shown = chipW > 12 ? (list.count > fit ? max(0, fit - 1) : list.count) : 0
                for (offset, entry) in list.prefix(shown).enumerated() {
                    let chip = NSRect(x: rect.minX + 4, y: top + CGFloat(offset) * (Self.chipHeight + 2), width: chipW, height: Self.chipHeight)
                    chips.append((entry, chip))
                    chipRects.append((entry, chip))
                    addToolTip(chip, owner: self, userData: nil)
                }
                if list.count > shown, rect.width >= 24 {
                    more = ("+\(list.count - shown) 条", NSPoint(x: rect.minX + 8, y: top + CGFloat(shown) * (Self.chipHeight + 2) + 1))
                }
            }
            cells.append(Cell(key: key, date: date, rect: rect, inMonth: calendar.isDate(date, equalTo: month, toGranularity: .month),
                              isFuture: key > todayKey, isToday: isToday, number: number, numberOrigin: numberOrigin,
                              numberSize: numberSize, addRect: addRect, play: play, chips: chips, more: more))
        }
        window?.invalidateCursorRects(for: self)
    }

    private func cellRect(_ day: String?) -> NSRect? {
        guard let day else { return nil }
        return cells.first { $0.key == day }?.rect.insetBy(dx: -2, dy: -2)
    }

    override func draw(_ dirtyRect: NSRect) {
        layoutCells()
        guard !days.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        let calendar = Calendar.current
        let columns = 7
        let gap: CGFloat = 4
        let cellW = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        guard cellW > 2 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        if dirtyRect.minY < Self.headerHeight {
            let symbols = calendar.veryShortStandaloneWeekdaySymbols
            for column in 0..<columns {
                let index = (calendar.firstWeekday - 1 + column) % 7
                let text = "周" + symbols[index]
                let size = (text as NSString).size(withAttributes: Self.headerAttrs)
                let x = CGFloat(column) * (cellW + gap) + 6
                (text as NSString).draw(at: NSPoint(x: x, y: (Self.headerHeight - size.height) / 2 - 2), withAttributes: Self.headerAttrs)
            }
        }

        for item in cells where item.rect.intersects(dirtyRect) {
            let rect = item.rect, key = item.key
            guard rect.width > 2, rect.height > 2 else { continue }
            let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let cellRadius = min(7, max(0, min(insetRect.width, insetRect.height) / 2))
            let cell = NSBezierPath(roundedRect: insetRect, xRadius: cellRadius, yRadius: cellRadius)
            if item.inMonth {
                (item.isFuture ? SketchStyle.paper : SketchStyle.cardPaper).setFill()
                cell.fill()
                if item.isFuture {
                    cell.setLineDash([3, 3], count: 2, phase: 0)
                    SketchStyle.inkFaint.setStroke()
                } else {
                    SketchStyle.inkBorder.withAlphaComponent(0.18).setStroke()
                }
                cell.lineWidth = 0.85
                cell.stroke()
                cell.setLineDash([], count: 0, phase: 0)
            }
            if key == hoveredDay, key != selectedDay {
                SketchStyle.inkWash.setFill()
                cell.fill()
            }
            if key == selectedDay {
                SketchStyle.fillHatch(cell, spacing: 6, color: SketchStyle.hatchStroke, lineWidth: 0.9)
                SketchStyle.inkStrongBorder.setStroke()
                cell.lineWidth = 1.3
                cell.stroke()
            }

            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: numberFont(today: item.isToday),
                .foregroundColor: item.isToday ? SketchStyle.primaryText : !item.inMonth ? NSColor.tertiaryLabelColor : item.isFuture ? NSColor.secondaryLabelColor : NSColor.labelColor,
            ]
            let numberSize = item.numberSize, numberOrigin = item.numberOrigin
            if item.isToday {
                let pill = NSRect(x: numberOrigin.x - 4, y: numberOrigin.y - 1, width: max(numberSize.width + 8, numberSize.height + 2), height: numberSize.height + 2)
                SketchStyle.primaryFill.setFill()
                NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
                (item.number as NSString).draw(at: NSPoint(x: pill.midX - numberSize.width / 2, y: numberOrigin.y), withAttributes: numberAttrs)
            } else {
                (item.number as NSString).draw(at: numberOrigin, withAttributes: numberAttrs)
            }

            if let play = item.play {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: Self.playFont, .foregroundColor: item.inMonth ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor,
                ]
                (play.text as NSString).draw(at: play.origin, withAttributes: attrs)
            }
            if key == hoveredDay, let addRect = item.addRect {
                hoveredAddRect = (key, addRect)
                let addPath = NSBezierPath(roundedRect: addRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                SketchStyle.paper.setFill()
                addPath.fill()
                SketchStyle.inkBorder.setStroke()
                addPath.lineWidth = 0.85
                addPath.stroke()
                let plus = NSBezierPath()
                plus.move(to: NSPoint(x: addRect.midX - 3, y: addRect.midY))
                plus.line(to: NSPoint(x: addRect.midX + 3, y: addRect.midY))
                plus.move(to: NSPoint(x: addRect.midX, y: addRect.midY - 3))
                plus.line(to: NSPoint(x: addRect.midX, y: addRect.midY + 3))
                plus.lineWidth = 1.2
                plus.lineCapStyle = .round
                SketchStyle.ink.setStroke()
                plus.stroke()
            } else if hoveredAddRect?.day == key {
                hoveredAddRect = nil
            }
            for chip in item.chips { drawChip(chip.entry, in: chip.rect, dark: dark) }
            if let more = item.more { (more.text as NSString).draw(at: more.origin, withAttributes: Self.moreAttrs) }
        }
    }

    private func drawChip(_ entry: CalendarPublishEntry, in rect: NSRect, dark: Bool) {
        guard rect.width > 4, rect.height > 4 else { return }
        let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
        let chipRadius = min(5, max(0, min(insetRect.width, insetRect.height) / 2))
        let path = NSBezierPath(roundedRect: insetRect, xRadius: chipRadius, yRadius: chipRadius)
        if entry.state == .published {
            SketchStyle.subtlePaper.setFill()
            path.fill()
            SketchStyle.inkBorder.setStroke()
            path.lineWidth = 0.85
            path.stroke()
        } else {
            path.setLineDash([3, 2], count: 2, phase: 0)
            path.lineWidth = 0.9
            SketchStyle.inkStrongBorder.withAlphaComponent(0.65).setStroke()
            path.stroke()
        }
        // The platform's own tile leads every chip; a wide chip also shows whose account it is.
        let side = min(rect.height - 4, rect.width - 6)
        guard side >= 4 else { return }
        let logo = NSRect(x: rect.minX + 3, y: rect.minY + 2, width: side, height: side)
        PlatformLogo.image(for: entry.platform, size: side)
            .draw(in: logo, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        var textX = logo.maxX + 4
        let avatar = NSRect(x: textX, y: rect.minY + 2, width: side, height: side)
        if rect.width < 140 {
            // Narrow: the photo would leave two characters of title.
        } else if let image = entry.accountID.flatMap({ avatarImages[$0] }) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: avatar).addClip()
            image.draw(in: avatar)
            NSGraphicsContext.restoreGraphicsState()
            textX = avatar.maxX + 4
        } else {
            BrandAvatarView.colour(for: entry.brand).setFill()
            NSBezierPath(ovalIn: avatar).fill()
            let initial = String(entry.brand.prefix(1)) as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8, weight: .bold), .foregroundColor: NSColor.white]
            let size = initial.size(withAttributes: attrs)
            initial.draw(at: NSPoint(x: avatar.midX - size.width / 2, y: avatar.midY - size.height / 2), withAttributes: attrs)
            textX = avatar.maxX + 4
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ]
        let textWidth = rect.maxX - 4 - textX
        guard textWidth > 2 else { return }
        let textRect = NSRect(x: textX, y: rect.minY + 2, width: textWidth, height: rect.height - 3)
        (entry.title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        if let play = playRects.first(where: { $0.rect.contains(point) }), let total = playsByDay[play.day] {
            return "这天发的作品共播放 \(PanelUI.formatMetricNumber(total, compact: false))"
        }
        guard let hit = chipRects.first(where: { $0.rect.contains(point) })?.entry else { return "" }
        var lines = [hit.title, "\(PanelUI.displayPlatformName(hit.platform)) · \(hit.brand) · \(hit.state == .published ? "已发布" : "已排期")"]
        if let id = hit.workID, let work = store.publishedWork(id: id) { lines.append(PublishedWorkFormat.metricsLine(work)) }
        return lines.joined(separator: "\n")
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onMoveSelection?(-1)
        case 124: onMoveSelection?(1)
        case 126: onMoveSelection?(-7)
        case 125: onMoveSelection?(7)
        case 36, 76:
            if let entry = byDay[selectedDay]?.first(where: { $0.state == .published }) ?? byDay[selectedDay]?.first {
                onOpenEntry?(entry)
            } else {
                NSSound.beep()
            }
        default: super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        layoutCells()
        let point = convert(event.locationInWindow, from: nil)
        let nextDay = cellRects.first(where: { $0.rect.contains(point) })?.day
        hoveredDay = nextDay
        if let nextDay, let cell = cells.first(where: { $0.key == nextDay }), let addRect = cell.addRect {
            hoveredAddRect = (nextDay, addRect)
        } else {
            hoveredAddRect = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredDay = nil
        hoveredAddRect = nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        layoutCells()
        let point = convert(event.locationInWindow, from: nil)
        if let hoveredAddRect, hoveredAddRect.day == hoveredDay, hoveredAddRect.rect.contains(point) {
            onSelectDay?(hoveredAddRect.day)
            onCreateScheduleOnDay?(hoveredAddRect.day)
            return
        }
        if let chip = chipRects.first(where: { $0.rect.contains(point) }) {
            onSelectDay?(chip.entry.day)
            if event.clickCount >= 2 { onOpenEntry?(chip.entry) }
            return
        }
        if let cell = cellRects.first(where: { $0.rect.contains(point) }) { onSelectDay?(cell.day) }
    }

    override func resetCursorRects() {
        layoutCells()
        for chip in chipRects { addCursorRect(chip.rect, cursor: .pointingHand) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutFor = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
}
