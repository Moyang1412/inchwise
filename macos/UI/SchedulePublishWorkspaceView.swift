import AppKit

// MARK: - 4. Custom Monthly Calendar + Schedule & Platform Variant Workspace (排期)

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

    private var cellRects: [(day: Int, rect: NSRect)] = []
    private(set) var lastRenderedPillCount: Int = 0
    private let headers = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    override var isFlipped: Bool { true }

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
        let pillH: CGFloat = 12
        let pillStep: CGFloat = 13
        let available = max(0, cellH - 21)
        let maxVisible = available >= pillH ? 1 + Int(floor((available - pillH) / pillStep)) : 0
        return (pillH, pillStep, maxVisible, rowH)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        cellRects.removeAll()
        lastRenderedPillCount = 0
        let cal = Calendar.current
        let headerH: CGFloat = 18
        let colW = bounds.width / 7.0

        let comps = cal.dateComponents([.year, .month], from: displayedMonth)
        guard let firstOfMonth = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstOfMonth) else { return }
        let startWeekday = cal.component(.weekday, from: firstOfMonth) // 1..7
        let totalSlots = (startWeekday - 1) + range.count
        let numRows = max(5, Int(ceil(Double(totalSlots) / 7.0)))
        let layout = Self.pillSlotLayout(forBoundsHeight: bounds.height, rows: numRows)
        let rowH = layout.rowHeight

        // Draw weekday headers
        let hPara = NSMutableParagraphStyle()
        hPara.alignment = .center
        let hAttr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: hPara]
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

            let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            let fill = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.14) : NSColor.labelColor.withAlphaComponent(0.025)
            fill.setFill()
            path.fill()
            let strokeColor = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.75) : NSColor.labelColor.withAlphaComponent(0.06)
            strokeColor.setStroke()
            path.lineWidth = isSelected ? 1.5 : 0.6
            path.stroke()

            let dayStr = "\(day)"
            let dayColor: NSColor = isToday ? .white : (isSelected ? .controlAccentColor : .labelColor)
            if isToday {
                let circleRect = NSRect(x: rect.minX + 5, y: rect.minY + 2, width: 16, height: 16)
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: circleRect).fill()
            }
            let dAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: isSelected || isToday ? .bold : .medium), .foregroundColor: dayColor]
            (dayStr as NSString).draw(at: NSPoint(x: rect.minX + (isToday ? (day >= 10 ? 7 : 10) : 6), y: rect.minY + 3), withAttributes: dAttr)

            let dayEntries = byDay[day] ?? []
            let maxPills = max(1, min(2, layout.maxVisible))
            for (idx, entry) in dayEntries.prefix(maxPills).enumerated() {
                let pillY = rect.minY + 19 + CGFloat(idx) * layout.pillStep
                guard pillY + layout.pillHeight <= rect.maxY - 2 else { break }
                let pillRect = NSRect(x: rect.minX + 4, y: pillY, width: rect.width - 8, height: layout.pillHeight)
                let color = PanelUI.platformColor(entry.platform)
                color.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 3.5, yRadius: 3.5).fill()
                let timeStr = Self.formatMinute(entry.scheduledAt)
                let label = timeStr.isEmpty ? "\(entry.platform) \(entry.title)" : "\(timeStr) \(entry.platform) \(entry.title)"
                let pAttr: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium), .foregroundColor: color]
                (label as NSString).draw(in: pillRect.insetBy(dx: 3, dy: 0.5), withAttributes: pAttr)
                lastRenderedPillCount += 1
            }
            if dayEntries.count > maxPills {
                let moreAttr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5), .foregroundColor: NSColor.secondaryLabelColor]
                ("+\(dayEntries.count - maxPills)" as NSString).draw(at: NSPoint(x: rect.maxX - 24, y: rect.minY + 3), withAttributes: moreAttr)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = cellRects.first(where: { $0.rect.contains(pt) }) else { return }
        let cal = Calendar.current
        let timeComps = cal.dateComponents([.hour, .minute], from: selectedDate)
        var comps = cal.dateComponents([.year, .month], from: displayedMonth)
        comps.day = hit.day
        comps.hour = timeComps.hour ?? 18
        comps.minute = timeComps.minute ?? 0
        if let date = cal.date(from: comps) {
            selectedDate = date
            onSelectDate?(date)
        }
    }
}

final class SchedulePublishWorkspaceView: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    private let store: WorkspaceStore
    var onMutated: (() -> Void)?

    private let monthLabel = NSTextField(labelWithString: "")
    private let calendarView = CalendarMonthView()
    private var displayedMonth: Date = Date()
    private var selectedDate: Date = Date()
    private var lastLoadedItemID: String?
    private var lastLoadedPlatform: String?
    private var variantDirty = false
    private var itemControls: [NSControl] = []
    private var lastStagingFeedback: (isError: Bool, text: String)?

    private let scheduleTimePicker = NSDatePicker()
    private let platformPopup = SoftPopupButton()
    private let counterLabel = NSTextField(labelWithString: "")
    private let varTitleField = SoftTextField()
    private let varTagsField = SoftTextField()
    private let varScroll: NSScrollView
    private let varBodyView: NSTextView
    private let specScroll: NSScrollView
    private let specStack: NSStackView

    init(store: WorkspaceStore) {
        self.store = store
        (varScroll, varBodyView) = PanelUI.makeTextView(editable: true, font: .systemFont(ofSize: 13))
        (specScroll, specStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        // Top calendar card
        let calCard = PanelUI.makeCard()
        let prevBtn = PanelUI.makeActionButton("◀ 上月", target: self, action: #selector(prevMonthTapped))
        let nextBtn = PanelUI.makeActionButton("下月 ▶", target: self, action: #selector(nextMonthTapped))
        monthLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        scheduleTimePicker.datePickerStyle = .textFieldAndStepper
        scheduleTimePicker.datePickerElements = .hourMinute
        scheduleTimePicker.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let schedBtn = PanelUI.makeActionButton("排期当前平台", target: self, action: #selector(scheduleTapped), prominent: true)
        let clearSchedBtn = PanelUI.makeActionButton("取消当前平台排期", target: self, action: #selector(clearScheduleTapped))

        let calHdr = NSStackView(views: [prevBtn, monthLabel, nextBtn, NSView(), scheduleTimePicker, schedBtn, clearSchedBtn])
        calHdr.orientation = .horizontal
        calHdr.alignment = .centerY
        calHdr.spacing = 8
        calHdr.translatesAutoresizingMaskIntoConstraints = false
        calendarView.translatesAutoresizingMaskIntoConstraints = false
        calendarView.onSelectDate = { [weak self] d in
            self?.selectedDate = d
        }

        calCard.addSubview(calHdr)
        calCard.addSubview(calendarView)
        NSLayoutConstraint.activate([
            calCard.heightAnchor.constraint(equalToConstant: 380),
            calHdr.topAnchor.constraint(equalTo: calCard.topAnchor, constant: 12),
            calHdr.leadingAnchor.constraint(equalTo: calCard.leadingAnchor, constant: 14),
            calHdr.trailingAnchor.constraint(equalTo: calCard.trailingAnchor, constant: -14),
            calendarView.topAnchor.constraint(equalTo: calHdr.bottomAnchor, constant: 10),
            calendarView.leadingAnchor.constraint(equalTo: calCard.leadingAnchor, constant: 10),
            calendarView.trailingAnchor.constraint(equalTo: calCard.trailingAnchor, constant: -10),
            calendarView.bottomAnchor.constraint(equalTo: calCard.bottomAnchor, constant: -10),
        ])

        // Bottom left: platform variant editor
        let varCard = PanelUI.makeCard()
        platformPopup.addItems(withTitles: PlatformSpecRegistry.supportedPlatforms)
        platformPopup.target = self
        platformPopup.action = #selector(platformChanged)
        varTitleField.placeholderString = "平台专属标题"
        varTagsField.placeholderString = "标签（逗号分隔）"
        varTitleField.delegate = self
        varTagsField.delegate = self
        varBodyView.delegate = self
        counterLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        counterLabel.textColor = .secondaryLabelColor

        let saveVarBtn = PanelUI.makeActionButton("保存变体", target: self, action: #selector(saveVariantTapped), prominent: true)
        let stageBtn = PanelUI.makeActionButton("本地 Staging", target: self, action: #selector(stageTapped))
        let topVar = NSStackView(views: [PanelUI.makeSectionTitle("多平台变体"), platformPopup, counterLabel, NSView(), saveVarBtn, stageBtn])
        topVar.orientation = .horizontal
        topVar.alignment = .centerY
        topVar.spacing = 6
        topVar.translatesAutoresizingMaskIntoConstraints = false

        let metaRow = NSStackView(views: [
            PanelUI.makeFormField(label: "平台标题", control: varTitleField),
            PanelUI.makeFormField(label: "平台标签", control: varTagsField),
        ])
        metaRow.orientation = .horizontal
        metaRow.distribution = .fillEqually
        metaRow.spacing = 10
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        varScroll.translatesAutoresizingMaskIntoConstraints = false

        varCard.addSubview(topVar)
        varCard.addSubview(metaRow)
        varCard.addSubview(varScroll)
        NSLayoutConstraint.activate([
            topVar.topAnchor.constraint(equalTo: varCard.topAnchor, constant: 12),
            topVar.leadingAnchor.constraint(equalTo: varCard.leadingAnchor, constant: 12),
            topVar.trailingAnchor.constraint(equalTo: varCard.trailingAnchor, constant: -12),
            metaRow.topAnchor.constraint(equalTo: topVar.bottomAnchor, constant: 8),
            metaRow.leadingAnchor.constraint(equalTo: varCard.leadingAnchor, constant: 12),
            metaRow.trailingAnchor.constraint(equalTo: varCard.trailingAnchor, constant: -12),
            varScroll.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 8),
            varScroll.leadingAnchor.constraint(equalTo: varCard.leadingAnchor, constant: 12),
            varScroll.trailingAnchor.constraint(equalTo: varCard.trailingAnchor, constant: -12),
            varScroll.bottomAnchor.constraint(equalTo: varCard.bottomAnchor, constant: -12),
        ])

        // Bottom right: spec checklist + release summary
        let specCard = PanelUI.makeCard()
        let specTitle = PanelUI.makeSectionTitle("发布规格门禁 & 排期清单")
        specTitle.translatesAutoresizingMaskIntoConstraints = false
        specScroll.translatesAutoresizingMaskIntoConstraints = false
        specCard.addSubview(specTitle)
        specCard.addSubview(specScroll)
        NSLayoutConstraint.activate([
            specTitle.topAnchor.constraint(equalTo: specCard.topAnchor, constant: 12),
            specTitle.leadingAnchor.constraint(equalTo: specCard.leadingAnchor, constant: 12),
            specTitle.trailingAnchor.constraint(equalTo: specCard.trailingAnchor, constant: -12),
            specScroll.topAnchor.constraint(equalTo: specTitle.bottomAnchor, constant: 8),
            specScroll.leadingAnchor.constraint(equalTo: specCard.leadingAnchor, constant: 12),
            specScroll.trailingAnchor.constraint(equalTo: specCard.trailingAnchor, constant: -12),
            specScroll.bottomAnchor.constraint(equalTo: specCard.bottomAnchor, constant: -12),
        ])

        let bottom = NSView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        varCard.translatesAutoresizingMaskIntoConstraints = false
        specCard.translatesAutoresizingMaskIntoConstraints = false
        bottom.addSubview(varCard)
        bottom.addSubview(specCard)
        NSLayoutConstraint.activate([
            varCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            varCard.leadingAnchor.constraint(equalTo: bottom.leadingAnchor),
            varCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            specCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            specCard.leadingAnchor.constraint(equalTo: varCard.trailingAnchor, constant: 12),
            specCard.trailingAnchor.constraint(equalTo: bottom.trailingAnchor),
            specCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            varCard.widthAnchor.constraint(equalTo: specCard.widthAnchor, multiplier: 1.15),
        ])

        addSubview(calCard)
        addSubview(bottom)
        NSLayoutConstraint.activate([
            calCard.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            calCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            calCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bottom.topAnchor.constraint(equalTo: calCard.bottomAnchor, constant: 12),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        itemControls = [schedBtn, clearSchedBtn, scheduleTimePicker, platformPopup, varTitleField, varTagsField, saveVarBtn, stageBtn]
    }

    private func buildCalendarEntries() -> [CalendarScheduleEntry] {
        let titleByID = Dictionary(uniqueKeysWithValues: store.items.map { ($0.id, $0.title) })
        var entries: [CalendarScheduleEntry] = []
        var seenPairs = Set<String>()
        for rel in store.allReleases() {
            guard let itemID = rel["episodeId"] as? String,
                  let iso = rel["scheduledAt"] as? String, !iso.isEmpty,
                  let platform = rel["platform"] as? String else { continue }
            seenPairs.insert("\(itemID)::\(platform)")
            entries.append(CalendarScheduleEntry(itemID: itemID, title: titleByID[itemID] ?? itemID, platform: platform, scheduledAt: iso))
        }
        for item in store.items {
            guard let iso = item.scheduledAt, !iso.isEmpty else { continue }
            let plat = item.platform ?? "未指定"
            if !seenPairs.contains("\(item.id)::\(plat)") {
                entries.append(CalendarScheduleEntry(itemID: item.id, title: item.title, platform: plat, scheduledAt: iso))
            }
        }
        return entries
    }

    func reload() {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy年 M月"
        monthLabel.stringValue = fmt.string(from: displayedMonth)
        calendarView.displayedMonth = displayedMonth
        calendarView.selectedDate = selectedDate
        calendarView.scheduleEntries = buildCalendarEntries()

        if let item = store.selectedItem {
            itemControls.forEach { $0.isEnabled = true }
            varBodyView.isEditable = true
            if lastLoadedItemID != item.id, let plat = item.platform, PlatformSpecRegistry.supportedPlatforms.contains(plat) {
                platformPopup.selectItem(withTitle: plat)
            }
            loadVariantFields(itemID: item.id, platform: platformPopup.titleOfSelectedItem ?? "小红书")
        } else {
            lastLoadedItemID = nil
            lastLoadedPlatform = nil
            variantDirty = false
            lastStagingFeedback = nil
            varTitleField.stringValue = ""
            varTagsField.stringValue = ""
            varBodyView.string = ""
            varBodyView.isEditable = false
            counterLabel.stringValue = "无选中条目"
            specStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "calendar.badge.clock", title: "未选中内容条目", subtitle: "请先在左侧选择一条内容后再设置多平台变体与排期。"), to: specStack)
            itemControls.forEach { $0.isEnabled = false }
        }
    }

    private func loadVariantFields(itemID: String, platform: String) {
        let data = store.platformVariantData(for: itemID, platform: platform)
        let contextChanged = (lastLoadedItemID != itemID || lastLoadedPlatform != platform)
        lastLoadedItemID = itemID
        lastLoadedPlatform = platform
        if contextChanged {
            lastStagingFeedback = nil
            if let rel = store.scheduledRelease(for: itemID, platform: platform),
               let iso = rel["scheduledAt"] as? String,
               let parsedDate = CalendarMonthView.parseISO8601(iso) {
                scheduleTimePicker.dateValue = parsedDate
                selectedDate = parsedDate
                calendarView.selectedDate = parsedDate
            }
        }
        if contextChanged || !variantDirty {
            varTitleField.stringValue = data.title
            varTagsField.stringValue = data.tags.joined(separator: ", ")
            varBodyView.string = data.body
            variantDirty = false
        }
        refreshSpecCheck(itemID: itemID, platform: platform, titleCount: varTitleField.stringValue.count, tagCount: parsedTags().count)
    }

    private func parsedTags() -> [String] {
        varTagsField.stringValue
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func controlTextDidChange(_ obj: Notification) {
        variantDirty = true
    }

    func textDidChange(_ notification: Notification) {
        variantDirty = true
    }

    func commitPendingEdits() {
        guard variantDirty,
              let itemID = lastLoadedItemID,
              let platform = lastLoadedPlatform,
              store.items.contains(where: { $0.id == itemID }) else { return }
        let existing = store.platformVariantData(for: itemID, platform: platform)
        let newTitle = varTitleField.stringValue
        let newBody = varBodyView.string
        let newTags = parsedTags()
        if newTitle != existing.title || newBody != existing.body || newTags != existing.tags {
            _ = store.upsertPlatformVariant(itemID: itemID, platform: platform, title: newTitle, body: newBody, tags: newTags)
        }
        variantDirty = false
    }

    private func refreshSpecCheck(itemID: String, platform: String, titleCount: Int, tagCount: Int) {
        let check = store.validatePlatformSpec(itemID: itemID, platform: platform)
        counterLabel.stringValue = "标题 \(titleCount)/\(check.maxTitleChars) • 标签 \(tagCount)/\(check.maxTags) • \(check.recommendedRatio)"

        specStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let bannerCard = PanelUI.makeCard(radius: 8)
        let bannerRow = NSStackView(views: [
            PillBadgeView(text: check.isValid ? "门禁通过" : "禁止发布", tint: check.isValid ? .systemGreen : .systemRed),
            PanelUI.makeCaption("\(check.platform) · 推荐比例 \(check.recommendedRatio) · 正文上限 \(check.maxBodyChars) 字"),
        ])
        bannerRow.orientation = .horizontal
        bannerRow.alignment = .centerY
        bannerRow.spacing = 8
        PanelUI.pin(bannerRow, inside: bannerCard, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        PanelUI.addFullWidthRow(bannerCard, to: specStack)

        let existingRel = store.scheduledRelease(for: itemID, platform: platform)
        let feedback: (isError: Bool, text: String)? = lastStagingFeedback ?? (existingRel?["stagingPath"] as? String).flatMap {
            $0.isEmpty ? nil : (false, "已生成 \(platform) Staging 包：exports/releases/\($0)")
        }
        if let feedback {
            let fbCard = PanelUI.makeCard(radius: 8)
            let fbRow = NSStackView(views: [
                PillBadgeView(text: feedback.isError ? "Staging 阻断" : "Staging 路径", tint: feedback.isError ? .systemRed : .systemGreen),
                PanelUI.makeCaption(feedback.text),
            ])
            fbRow.orientation = .horizontal
            fbRow.spacing = 6
            PanelUI.pin(fbRow, inside: fbCard, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(fbCard, to: specStack)
        }

        let itemReleases = store.scheduledReleases(for: itemID)
        if !itemReleases.isEmpty {
            let schedTitle = PanelUI.makeSectionTitle("当前条目各平台独立排期", size: 12)
            PanelUI.addFullWidthRow(schedTitle, to: specStack)
            for rel in itemReleases {
                let plat = rel["platform"] as? String ?? ""
                let when = CalendarMonthView.formatMonthDayMinute(rel["scheduledAt"] as? String ?? "")
                let r = NSStackView(views: [PillBadgeView(text: plat, tint: PanelUI.platformColor(plat)), PanelUI.makeCaption(when)])
                r.orientation = .horizontal; r.spacing = 6
                PanelUI.addFullWidthRow(r, to: specStack)
            }
        }

        for b in check.blockers {
            let row = PanelUI.makeCard(radius: 8)
            let s = NSStackView(views: [PillBadgeView(text: "阻塞", tint: .systemRed), PanelUI.makeCaption(b)])
            s.orientation = .horizontal; s.spacing = 6
            PanelUI.pin(s, inside: row, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(row, to: specStack)
        }
        for w in check.warnings {
            let row = PanelUI.makeCard(radius: 8)
            let s = NSStackView(views: [PillBadgeView(text: "提醒", tint: .systemOrange), PanelUI.makeCaption(w)])
            s.orientation = .horizontal; s.spacing = 6
            PanelUI.pin(s, inside: row, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(row, to: specStack)
        }

        let releases = store.allReleases()
        if !releases.isEmpty {
            let title = PanelUI.makeSectionTitle("最近排期与发布记录", size: 12.5)
            PanelUI.addFullWidthRow(title, to: specStack)
            for rel in releases.prefix(10) {
                let plat = rel["platform"] as? String ?? ""
                let st = PanelUI.statusPresentation(rel["status"] as? String ?? "")
                let rawSched = rel["scheduledAt"] as? String ?? ""
                let when = rawSched.isEmpty ? "未排期" : CalendarMonthView.formatMonthDayMinute(rawSched)
                let ep = store.items.first(where: { $0.id == (rel["episodeId"] as? String ?? "") })?.title ?? (rel["episodeId"] as? String ?? "")
                let pathSuffix = (rel["stagingPath"] as? String).flatMap { $0.isEmpty ? nil : " · \($0)" } ?? ""
                let r = NSStackView(views: [PillBadgeView(text: plat, tint: PanelUI.platformColor(plat)), PillBadgeView(text: st.label, tint: st.color), PanelUI.makeCaption("\(when) · \(ep)\(pathSuffix)")])
                r.orientation = .horizontal; r.spacing = 6
                PanelUI.addFullWidthRow(r, to: specStack)
            }
        }
    }

    @objc private func prevMonthTapped() {
        displayedMonth = Calendar.current.date(byAdding: .month, value: -1, to: displayedMonth) ?? displayedMonth
        reload()
    }

    @objc private func nextMonthTapped() {
        displayedMonth = Calendar.current.date(byAdding: .month, value: 1, to: displayedMonth) ?? displayedMonth
        reload()
    }

    @objc private func platformChanged() {
        commitPendingEdits()
        guard let item = store.selectedItem else { return }
        loadVariantFields(itemID: item.id, platform: platformPopup.titleOfSelectedItem ?? "小红书")
    }

    var isItemActionEnabled: Bool { varBodyView.isEditable && itemControls.allSatisfy(\.isEnabled) }
    var currentCalendarView: CalendarMonthView { calendarView }
    var currentStagingFeedback: String? { lastStagingFeedback?.text }

    func setMonthAndSelectionForTest(displayedMonth: Date, selectedDate: Date, time: Date? = nil) {
        self.displayedMonth = displayedMonth
        self.selectedDate = selectedDate
        if let time { scheduleTimePicker.dateValue = time }
        reload()
    }

    func selectPlatformForTest(_ platform: String) {
        platformPopup.selectItem(withTitle: platform)
        platformChanged()
    }

    func triggerScheduleForTest() { scheduleTapped() }
    func triggerClearScheduleForTest() { clearScheduleTapped() }
    func triggerStageForTest() { stageTapped() }

    @objc private func saveVariantTapped() {
        guard let item = store.selectedItem else { return }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        let tags = parsedTags()
        _ = store.upsertPlatformVariant(itemID: item.id, platform: platform, title: varTitleField.stringValue, body: varBodyView.string, tags: tags)
        variantDirty = false
        refreshSpecCheck(itemID: item.id, platform: platform, titleCount: varTitleField.stringValue.count, tagCount: tags.count)
        onMutated?()
    }

    @objc private func scheduleTapped() {
        commitPendingEdits()
        guard let item = store.selectedItem else { return }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        let cal = Calendar.current
        var dayComps = cal.dateComponents([.year, .month, .day], from: selectedDate)
        let timeComps = cal.dateComponents([.hour, .minute], from: scheduleTimePicker.dateValue)
        dayComps.hour = timeComps.hour ?? 18
        dayComps.minute = timeComps.minute ?? 0
        dayComps.second = 0
        let combined = cal.date(from: dayComps) ?? selectedDate
        selectedDate = combined
        _ = store.scheduleRelease(itemID: item.id, platform: platform, scheduledAt: ISO8601DateFormatter().string(from: combined))
        onMutated?()
        reload()
    }

    @objc private func clearScheduleTapped() {
        commitPendingEdits()
        guard let item = store.selectedItem else { return }
        _ = store.scheduleRelease(itemID: item.id, platform: platformPopup.titleOfSelectedItem ?? "小红书", scheduledAt: nil)
        onMutated?()
        reload()
    }

    @objc private func stageTapped() {
        saveVariantTapped()
        guard let item = store.selectedItem else { return }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        let result = store.stageRelease(itemID: item.id, platform: platform)
        let isOk = result.hasPrefix("已准备") || result.contains("duplicate")
        lastStagingFeedback = (isError: !isOk, text: result)
        refreshSpecCheck(itemID: item.id, platform: platform, titleCount: varTitleField.stringValue.count, tagCount: parsedTags().count)
        onMutated?()
    }
}

