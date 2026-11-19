import AppKit

/// The month grid for 排期, drawn in one pass: day number, then one line per video — the account's photo and the
/// title on a platform-tinted chip (solid 已发布, dashed 已排期) — and 「+N」 when a day has more than fits.
/// Click a day (or a chip) to show it in the day panel; double-click a 已发布 chip to open it in 复盘.
final class PublishCalendarGridView: NSView, NSViewToolTipOwner {
    var onSelectDay: ((String) -> Void)?
    var onOpenEntry: ((CalendarPublishEntry) -> Void)?
    var selectedDay = "" { didSet { if selectedDay != oldValue { needsDisplay = true } } }

    private let store: WorkspaceStore
    private var month = Date()
    private var days: [Date] = []
    private var byDay: [String: [CalendarPublishEntry]] = [:]
    private var cellRects: [(day: String, rect: NSRect)] = []
    private var chipRects: [(entry: CalendarPublishEntry, rect: NSRect)] = []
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
        needsDisplay = true
        setAccessibilityValue("\(entries.count) 条")
    }

    var entryCountForTest: Int { byDay.values.reduce(0) { $0 + $1.count } }
    func chipRectsForTest() -> [(String, NSRect)] { chipRects.map { ($0.entry.title, $0.rect) } }

    override func draw(_ dirtyRect: NSRect) {
        cellRects.removeAll()
        chipRects.removeAll()
        removeAllToolTips()
        guard !days.isEmpty else { return }
        let calendar = Calendar.current
        let columns = 7, rows = days.count / 7
        let gap: CGFloat = 4
        let cellW = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellH = max(44, (bounds.height - Self.headerHeight - gap * CGFloat(rows - 1)) / CGFloat(rows))
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let headerAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]
        for column in 0..<columns {
            let index = (calendar.firstWeekday - 1 + column) % 7
            let text = "周" + symbols[index]
            let size = (text as NSString).size(withAttributes: headerAttrs)
            let x = CGFloat(column) * (cellW + gap) + 6
            (text as NSString).draw(at: NSPoint(x: x, y: (Self.headerHeight - size.height) / 2 - 2), withAttributes: headerAttrs)
            _ = size
        }

        let todayKey = FollowerAPI.day(Date())
        for (index, date) in days.enumerated() {
            let key = FollowerAPI.day(date)
            let column = index % 7, row = index / 7
            let rect = NSRect(x: CGFloat(column) * (cellW + gap), y: Self.headerHeight + CGFloat(row) * (cellH + gap), width: cellW, height: cellH)
            cellRects.append((key, rect))
            let inMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
            let cell = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            let base = inMonth ? (dark ? NSColor.white.withAlphaComponent(0.05) : NSColor.black.withAlphaComponent(0.035)) : NSColor.clear
            base.setFill()
            cell.fill()
            if key == selectedDay {
                NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
                cell.fill()
                NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
                cell.lineWidth = 1.2
                cell.stroke()
            }

            let number = "\(calendar.component(.day, from: date))"
            let isToday = key == todayKey
            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: isToday ? .bold : .medium),
                .foregroundColor: isToday ? NSColor.white : (inMonth ? NSColor.labelColor : NSColor.tertiaryLabelColor),
            ]
            let numberSize = (number as NSString).size(withAttributes: numberAttrs)
            let numberOrigin = NSPoint(x: rect.minX + 7, y: rect.minY + 5)
            if isToday {
                let pill = NSRect(x: numberOrigin.x - 4, y: numberOrigin.y - 1, width: max(numberSize.width + 8, numberSize.height + 2), height: numberSize.height + 2)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
                (number as NSString).draw(at: NSPoint(x: pill.midX - numberSize.width / 2, y: numberOrigin.y), withAttributes: numberAttrs)
            } else {
                (number as NSString).draw(at: numberOrigin, withAttributes: numberAttrs)
            }

            guard let list = byDay[key], !list.isEmpty else { continue }
            let top = rect.minY + numberSize.height + 9
            let available = rect.maxY - 4 - top
            let fit = max(0, Int((available + 2) / (Self.chipHeight + 2)))
            let shown = list.count > fit ? max(0, fit - 1) : list.count
            for (offset, entry) in list.prefix(shown).enumerated() {
                let chip = NSRect(x: rect.minX + 4, y: top + CGFloat(offset) * (Self.chipHeight + 2), width: rect.width - 8, height: Self.chipHeight)
                drawChip(entry, in: chip, dark: dark)
                chipRects.append((entry, chip))
                addToolTip(chip, owner: self, userData: nil)
            }
            if list.count > shown {
                let more = "+\(list.count - shown) 条"
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
                (more as NSString).draw(at: NSPoint(x: rect.minX + 8, y: top + CGFloat(shown) * (Self.chipHeight + 2) + 1), withAttributes: attrs)
            }
        }
    }

    private func drawChip(_ entry: CalendarPublishEntry, in rect: NSRect, dark: Bool) {
        let tint = PanelUI.platformColor(entry.platform)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        if entry.state == .published {
            tint.withAlphaComponent(dark ? 0.26 : 0.14).setFill()
            path.fill()
        } else {
            let dashed = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            dashed.setLineDash([3, 2], count: 2, phase: 0)
            dashed.lineWidth = 1
            tint.withAlphaComponent(0.8).setStroke()
            dashed.stroke()
        }
        var textX = rect.minX + 5
        let avatar = NSRect(x: rect.minX + 3, y: rect.minY + 2, width: rect.height - 4, height: rect.height - 4)
        if let image = entry.accountID.flatMap(store.avatarFileURL(accountID:)).flatMap(BrandAvatarView.cachedImage) {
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
        let textRect = NSRect(x: textX, y: rect.minY + 2, width: rect.maxX - 4 - textX, height: rect.height - 3)
        (entry.title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let hit = chipRects.first(where: { $0.rect.contains(point) })?.entry else { return "" }
        var lines = [hit.title, "\(PanelUI.displayPlatformName(hit.platform)) · \(hit.brand) · \(hit.state == .published ? "已发布" : "已排期")"]
        if let id = hit.workID, let work = store.publishedWork(id: id) { lines.append(PublishedWorkFormat.metricsLine(work)) }
        return lines.joined(separator: "\n")
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let chip = chipRects.first(where: { $0.rect.contains(point) }) {
            onSelectDay?(chip.entry.day)
            if event.clickCount >= 2 { onOpenEntry?(chip.entry) }
            return
        }
        if let cell = cellRects.first(where: { $0.rect.contains(point) }) { onSelectDay?(cell.day) }
    }

    override func resetCursorRects() {
        for chip in chipRects { addCursorRect(chip.rect, cursor: .pointingHand) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }
}
