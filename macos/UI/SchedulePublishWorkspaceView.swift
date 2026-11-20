import AppKit

final class SchedulePublishWorkspaceView: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    let store: WorkspaceStore
    var onPickOrCreateItem: (() -> Void)?
    var onMutated: (() -> Void)?

    let monthLabel = NSTextField(labelWithString: "")
    let calendarView = CalendarMonthView()
    static let calendarModeKey = "CutLoom.schedule.calendarMode"
    let modeControl = NSSegmentedControl(labels: ["月", "周"], trackingMode: .selectOne, target: nil, action: nil)
    private let legendBar = SchedulePlatformLegend()
    let stateLegend = ReleaseStateLegend()
    var displayedMonth: Date = Date()
    var selectedDate: Date = Date()
    private var lastLoadedItemID: String?
    private var lastLoadedPlatform: String?
    private var variantDirty = false
    private var variantSaveTimer: DispatchSourceTimer?
    private let variantStatus = PanelUI.makeCaption("已保存")
    lazy var schedBtn = PanelUI.makeActionButton("排期此平台", target: self, action: #selector(scheduleTapped), prominent: true)
    private var itemControls: [NSControl] = []
    private var lastStagingFeedback: (isError: Bool, text: String)?
    weak var selectedItemArea: NSView?
    weak var emptyItemHint: NSView?
    let inspectorTitle = NSTextField(labelWithString: "")
    let inspectorMeta = PanelUI.makeInlineCaption("", size: 12)
    private weak var publishingOptions: NSStackView?

    let scheduleTimePicker = NSDatePicker()
    private let platformPopup = SoftPopupButton()
    let sidecarBrandPopup = SoftPopupButton()
    private let counterLabel = NSTextField(labelWithString: "")
    private let varTitleField = SoftTextField()
    private let varTagsField = SoftTextField()
    private let varScroll: NSScrollView
    private let varBodyView: NSTextView
    private let specScroll: NSScrollView
    private let specStack: NSStackView
    private func cancelVariantTimer() { variantSaveTimer?.cancel(); variantSaveTimer = nil }

    init(store: WorkspaceStore) {
        self.store = store
        (varScroll, varBodyView) = PanelUI.makeTextView(inset: NSSize(width: 2, height: 6), lineSpacing: 4, paragraphSpacing: 6)
        (specScroll, specStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let calendarSection = NSView()
        calendarSection.translatesAutoresizingMaskIntoConstraints = false
        let prevBtn = PanelUI.makeIconButton("chevron.left", title: "上月", target: self, action: #selector(prevMonthTapped))
        let todayBtn = PanelUI.makeInlineButton("回到今天", target: self, action: #selector(todayTapped))
        let nextBtn = PanelUI.makeIconButton("chevron.right", title: "下月", target: self, action: #selector(nextMonthTapped))
        monthLabel.font = ThemeTokens.Typography.sectionTitle
        monthLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        scheduleTimePicker.datePickerStyle = .textFieldAndStepper
        scheduleTimePicker.datePickerElements = [.hourMinute]
        scheduleTimePicker.font = ThemeTokens.Typography.secondaryDigits
        scheduleTimePicker.target = self
        scheduleTimePicker.action = #selector(refreshScheduleTitle)
        let clearSchedBtn = PanelUI.makeActionButton("取消排期", target: self, action: #selector(clearScheduleTapped))
        [prevBtn, todayBtn, nextBtn, schedBtn, clearSchedBtn].forEach { $0.controlSize = .small }

        modeControl.target = self
        modeControl.action = #selector(calendarModeChanged)
        modeControl.controlSize = .small
        modeControl.segmentStyle = .rounded
        modeControl.setWidth(36, forSegment: 0)
        modeControl.setWidth(36, forSegment: 1)
        modeControl.setAccessibilityLabel("日历视图")
        modeControl.toolTip = "按月或按周看排期（周视图按小时排，拖到哪个小时就排到哪个小时）"
        let savedMode = CalendarDisplayMode(rawValue: UserDefaults.standard.integer(forKey: Self.calendarModeKey)) ?? .month
        calendarView.displayMode = savedMode
        modeControl.selectedSegment = savedMode.rawValue
        let calHdr = NSStackView(views: [prevBtn, monthLabel, nextBtn, NSView(), todayBtn, modeControl])
        calHdr.orientation = .horizontal
        calHdr.alignment = .centerY
        calHdr.spacing = 6
        calHdr.translatesAutoresizingMaskIntoConstraints = false
        let calendarContext = NSStackView(views: [legendBar, NSView()])
        calendarContext.orientation = .horizontal
        calendarContext.alignment = .centerY
        calendarContext.spacing = ThemeTokens.Spacing.sm
        calendarContext.translatesAutoresizingMaskIntoConstraints = false

        calendarView.translatesAutoresizingMaskIntoConstraints = false
        calendarView.onSelectDate = { [weak self] d in
            self?.selectedDate = d
            self?.refreshScheduleTitle()
        }
        calendarView.onRescheduleEntry = { [weak self] itemID, platform, newDate in
            guard let self, self.commitPendingEdits() else { return }
            self.selectedDate = newDate
            _ = self.store.scheduleRelease(itemID: itemID, platform: platform, scheduledAt: ISO8601DateFormatter().string(from: newDate))
            self.onMutated?()
            self.reload()
        }
        calendarView.onScheduleItem = { [weak self] id, date in self?.scheduleItem(id, on: date) ?? false }
        calendarView.releaseInfoProvider = { [weak self] itemID, platform in
            self?.store.releaseCalendarInfo(itemID: itemID, platform: platform) ?? ReleaseCalendarInfo(state: .scheduled, views: nil)
        }

        calendarSection.addSubview(calHdr)
        calendarSection.addSubview(calendarContext)
        calendarSection.addSubview(calendarView)
        calendarSection.addSubview(stateLegend)
        NSLayoutConstraint.activate([
            calendarSection.heightAnchor.constraint(greaterThanOrEqualToConstant: 376),
            calHdr.topAnchor.constraint(equalTo: calendarSection.topAnchor, constant: 8),
            calHdr.leadingAnchor.constraint(equalTo: calendarSection.leadingAnchor, constant: 12),
            calHdr.trailingAnchor.constraint(equalTo: calendarSection.trailingAnchor, constant: -12),
            calendarContext.topAnchor.constraint(equalTo: calHdr.bottomAnchor, constant: 4),
            calendarContext.leadingAnchor.constraint(equalTo: calHdr.leadingAnchor),
            calendarContext.trailingAnchor.constraint(equalTo: calHdr.trailingAnchor),
            calendarView.topAnchor.constraint(equalTo: calendarContext.bottomAnchor, constant: 4),
            calendarView.leadingAnchor.constraint(equalTo: calendarSection.leadingAnchor, constant: 8),
            calendarView.trailingAnchor.constraint(equalTo: calendarSection.trailingAnchor, constant: -8),
            calendarView.bottomAnchor.constraint(equalTo: stateLegend.topAnchor, constant: -6),
            stateLegend.leadingAnchor.constraint(equalTo: calendarView.leadingAnchor, constant: 4),
            stateLegend.trailingAnchor.constraint(lessThanOrEqualTo: calendarView.trailingAnchor),
            stateLegend.bottomAnchor.constraint(equalTo: calendarSection.bottomAnchor, constant: -8),
        ])

        let variantSection = NSView()
        platformPopup.addItems(withTitles: PlatformSpecRegistry.supportedPlatforms)
        platformPopup.target = self
        platformPopup.action = #selector(platformChanged)
        varTitleField.placeholderString = "平台专属标题"
        varTagsField.placeholderString = "标签（逗号分隔）"
        varTitleField.delegate = self
        varTagsField.delegate = self
        varBodyView.delegate = self
        counterLabel.font = ThemeTokens.Typography.mono
        counterLabel.textColor = .secondaryLabelColor

        let varTitle = PanelUI.makeSectionTitle("多平台文案变体")
        varTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        platformPopup.controlSize = .small
        platformPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        let topVarRow1 = NSStackView(views: [varTitle, NSView(), platformPopup])
        topVarRow1.orientation = .horizontal
        topVarRow1.alignment = .centerY
        topVarRow1.spacing = 6

        let saveVarBtn = PanelUI.makeActionButton("保存变体", target: self, action: #selector(saveVariantTapped))
        saveVarBtn.controlSize = .small
        let stageBtn = PanelUI.makeActionButton("生成发布包", target: self, action: #selector(stageTapped))
        stageBtn.controlSize = .small
        let topVarRow2 = NSStackView(views: [NSView(), variantStatus, saveVarBtn, stageBtn])
        topVarRow2.orientation = .horizontal
        topVarRow2.alignment = .centerY
        topVarRow2.spacing = 6

        let topVar = NSStackView(views: [topVarRow1, topVarRow2])
        topVar.orientation = .vertical
        topVar.alignment = .leading
        topVar.spacing = 6
        topVar.translatesAutoresizingMaskIntoConstraints = false
        topVarRow1.widthAnchor.constraint(equalTo: topVar.widthAnchor).isActive = true
        topVarRow2.widthAnchor.constraint(equalTo: topVar.widthAnchor).isActive = true

        let metaRow = NSStackView(views: [
            PanelUI.makeFormField(label: "平台标题", control: varTitleField),
            PanelUI.makeFormField(label: "平台标签", control: varTagsField),
        ])
        metaRow.orientation = .vertical
        metaRow.alignment = .width
        metaRow.spacing = 8
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        counterLabel.translatesAutoresizingMaskIntoConstraints = false
        varScroll.translatesAutoresizingMaskIntoConstraints = false

        variantSection.addSubview(topVar)
        variantSection.addSubview(metaRow)
        variantSection.addSubview(counterLabel)
        // The body reads as a field like 平台标题 / 平台标签 above it: outlined, text aligned with theirs.
        let bodyField = ThemedLayerView()
        bodyField.dynamicBackgroundProvider = { .textBackgroundColor }
        bodyField.dynamicBorderProvider = { ThemeTokens.hairlineBorder }
        bodyField.borderWidthValue = 1
        bodyField.cornerRadiusValue = 6
        bodyField.layer?.masksToBounds = true
        bodyField.translatesAutoresizingMaskIntoConstraints = false
        varScroll.drawsBackground = false
        PanelUI.pin(varScroll, inside: bodyField, insets: NSEdgeInsets(top: 1, left: 1, bottom: 1, right: 1))
        variantSection.addSubview(bodyField)
        NSLayoutConstraint.activate([
            topVar.topAnchor.constraint(equalTo: variantSection.topAnchor, constant: 12),
            topVar.leadingAnchor.constraint(equalTo: variantSection.leadingAnchor, constant: 12),
            topVar.trailingAnchor.constraint(equalTo: variantSection.trailingAnchor, constant: -12),
            metaRow.topAnchor.constraint(equalTo: topVar.bottomAnchor, constant: 8),
            metaRow.leadingAnchor.constraint(equalTo: variantSection.leadingAnchor, constant: 12),
            metaRow.trailingAnchor.constraint(equalTo: variantSection.trailingAnchor, constant: -12),
            counterLabel.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 6),
            counterLabel.leadingAnchor.constraint(equalTo: metaRow.leadingAnchor),
            counterLabel.trailingAnchor.constraint(lessThanOrEqualTo: metaRow.trailingAnchor),
            bodyField.topAnchor.constraint(equalTo: counterLabel.bottomAnchor, constant: 6),
            bodyField.leadingAnchor.constraint(equalTo: variantSection.leadingAnchor, constant: 12),
            bodyField.trailingAnchor.constraint(equalTo: variantSection.trailingAnchor, constant: -12),
            bodyField.bottomAnchor.constraint(equalTo: variantSection.bottomAnchor, constant: -12),
        ])

        let specSection = NSView()
        let specTitle = PanelUI.makeSectionTitle("发布规格检查与排期清单")
        specTitle.translatesAutoresizingMaskIntoConstraints = false
        sidecarBrandPopup.addItems(withTitles: ["自动匹配品牌", "墨点实验室", "莫扬"])
        sidecarBrandPopup.controlSize = .small
        sidecarBrandPopup.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let exportSidecarBtn = PanelUI.makeActionButton("导出发布包", target: self, action: #selector(exportPublishBundleTapped))
        let runSidecarBtn = PanelUI.makeActionButton("Chrome 填表", target: self, action: #selector(exportAndRunSidecarTapped))
        let syncSidecarBtn = PanelUI.makeActionButton("回读链接", target: self, action: #selector(syncSidecarTapped))
        [exportSidecarBtn, runSidecarBtn, syncSidecarBtn].forEach { $0.controlSize = .small }
        [exportSidecarBtn, runSidecarBtn, syncSidecarBtn].forEach {
            $0.setContentCompressionResistancePriority(.init(490), for: .horizontal)
        }
        let sidecarRow1 = NSStackView(views: [sidecarBrandPopup, exportSidecarBtn, NSView()])
        sidecarRow1.orientation = .horizontal
        sidecarRow1.alignment = .centerY
        sidecarRow1.spacing = 6
        let sidecarRow2 = NSStackView(views: [runSidecarBtn, syncSidecarBtn, NSView()])
        sidecarRow2.orientation = .horizontal
        sidecarRow2.alignment = .centerY
        sidecarRow2.spacing = 6
        let options = NSStackView(views: [sidecarRow1, sidecarRow2])
        options.orientation = .vertical
        options.alignment = .width
        options.spacing = 6
        options.isHidden = true
        publishingOptions = options
        let disclosure = PanelUI.makeInlineButton("展开发布包与填表…", target: self, action: #selector(togglePublishingOptions(_:)))
        let disclosureRow = NSStackView(views: [disclosure, NSView()])
        let sidecarBar = NSStackView(views: [disclosureRow, options])
        sidecarBar.orientation = .vertical
        sidecarBar.alignment = .width
        sidecarBar.spacing = 6
        sidecarBar.translatesAutoresizingMaskIntoConstraints = false
        specScroll.translatesAutoresizingMaskIntoConstraints = false
        specSection.addSubview(specTitle)
        specSection.addSubview(sidecarBar)
        specSection.addSubview(specScroll)
        NSLayoutConstraint.activate([
            specTitle.topAnchor.constraint(equalTo: specSection.topAnchor, constant: 12),
            specTitle.leadingAnchor.constraint(equalTo: specSection.leadingAnchor, constant: 12),
            specTitle.trailingAnchor.constraint(equalTo: specSection.trailingAnchor, constant: -12),
            sidecarBar.topAnchor.constraint(equalTo: specTitle.bottomAnchor, constant: 8),
            sidecarBar.leadingAnchor.constraint(equalTo: specSection.leadingAnchor, constant: 12),
            sidecarBar.trailingAnchor.constraint(equalTo: specSection.trailingAnchor, constant: -12),
            specScroll.topAnchor.constraint(equalTo: sidecarBar.bottomAnchor, constant: 8),
            specScroll.leadingAnchor.constraint(equalTo: specSection.leadingAnchor, constant: 12),
            specScroll.trailingAnchor.constraint(equalTo: specSection.trailingAnchor, constant: -12),
            specScroll.bottomAnchor.constraint(equalTo: specSection.bottomAnchor, constant: -12),
        ])

        assembleCalendarAndInspector(calendarSection: calendarSection, variantSection: variantSection,
                                     specSection: specSection, clearButton: clearSchedBtn)
        itemControls = [schedBtn, clearSchedBtn, scheduleTimePicker, platformPopup, sidecarBrandPopup, varTitleField, varTagsField, saveVarBtn, stageBtn, exportSidecarBtn, runSidecarBtn, syncSidecarBtn]
    }

    private func buildCalendarEntries() -> [CalendarScheduleEntry] {
        var titleByID: [String: String]?
        var entries: [CalendarScheduleEntry] = []
        var seenPairs = Set<String>()
        for rel in store.allReleases() {
            guard let iso = rel["scheduledAt"] as? String, !iso.isEmpty,
                  let itemID = rel["episodeId"] as? String,
                  let platform = rel["platform"] as? String else { continue }
            if titleByID == nil {
                titleByID = Dictionary(store.items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            }
            seenPairs.insert("\(itemID)::\(platform)")
            entries.append(CalendarScheduleEntry(itemID: itemID, title: titleByID?[itemID] ?? itemID, platform: platform, scheduledAt: iso))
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
        refreshScheduleTitle()
        legendBar.reload(accounts: store.accounts)
        calendarView.displayedMonth = displayedMonth
        calendarView.selectedDate = selectedDate
        updateCalendarTitle()
        calendarView.scheduleEntries = buildCalendarEntries()
        let selected = store.selectedItem
        selectedItemArea?.isHidden = selected == nil
        emptyItemHint?.isHidden = selected != nil
        updateInspectorHeader(selected)

        if let item = selected {
            PanelUI.setItemControls(itemControls, hasSelection: true)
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
            PanelUI.setItemControls(itemControls, hasSelection: false)
        }
    }

    @objc func pickOrCreateItemTapped() {
        onPickOrCreateItem?()
    }

    @objc private func togglePublishingOptions(_ sender: NSButton) {
        guard let publishingOptions else { return }
        publishingOptions.isHidden.toggle()
        sender.title = publishingOptions.isHidden ? "展开发布包与填表…" : "收起发布包与填表"
    }

    private func loadVariantFields(itemID: String, platform: String) {
        let data = store.platformVariantData(for: itemID, platform: platform)
        let release = store.scheduledRelease(for: itemID, platform: platform)
        let contextChanged = (lastLoadedItemID != itemID || lastLoadedPlatform != platform)
        lastLoadedItemID = itemID
        lastLoadedPlatform = platform
        if contextChanged {
            lastStagingFeedback = nil
            if let iso = release?["scheduledAt"] as? String,
               let parsedDate = CalendarMonthView.parseISO8601(iso) {
                scheduleTimePicker.dateValue = parsedDate
                selectedDate = parsedDate
                calendarView.selectedDate = parsedDate
                refreshScheduleTitle()
            }
        }
        if contextChanged || !variantDirty {
            varTitleField.stringValue = data.title
            varTagsField.stringValue = data.tags.joined(separator: ", ")
            varBodyView.string = data.body
            variantDirty = false
        }
        refreshSpecCheck(itemID: itemID, platform: platform, release: release)
    }

    private func parsedTags() -> [String] {
        varTagsField.stringValue
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func controlTextDidChange(_ obj: Notification) {
        queueVariantSave()
    }

    func textDidChange(_ notification: Notification) {
        queueVariantSave()
    }

    private func queueVariantSave() {
        variantDirty = true
        variantStatus.stringValue = "正在保存…"
        cancelVariantTimer()
        variantSaveTimer = PanelUI.feedbackTimer(after: .milliseconds(650)) { [weak self] in
            guard let self else { return }
            if (self.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { self.queueVariantSave() }
            else { self.saveVariantTapped() }
        }
    }

    @discardableResult
    func commitPendingEdits() -> Bool {
        cancelVariantTimer()
        guard variantDirty,
              let itemID = lastLoadedItemID,
              let platform = lastLoadedPlatform,
              store.items.contains(where: { $0.id == itemID }) else { return true }
        let existing = store.platformVariantData(for: itemID, platform: platform)
        let newTitle = varTitleField.stringValue
        let newBody = varBodyView.string
        let newTags = parsedTags()
        if newTitle != existing.title || newBody != existing.body || newTags != existing.tags {
            let result = store.upsertPlatformVariant(itemID: itemID, platform: platform, title: newTitle, body: newBody, tags: newTags)
            guard result.hasPrefix("已保存 ") else { variantStatus.stringValue = "未保存：\(result)"; store.errorMessage = result; return false }
            store.errorMessage = nil
        }
        variantDirty = false
        variantStatus.stringValue = store.lastPersistWarning ?? "已保存"
        return true
    }

    func discardPendingEdits() {
        cancelVariantTimer()
        variantDirty = false
        variantStatus.stringValue = "已保存"
        reload()
    }

    private func refreshSpecCheck(itemID: String, platform: String, release: [String: Any]?) {
        let check = store.validatePlatformSpec(itemID: itemID, platform: platform)
        counterLabel.stringValue = "\(varTitleField.stringValue.count)/\(check.maxTitleChars) 字 · \(parsedTags().count)/\(check.maxTags) 标签"

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = specStack.spacing
        if !check.isValid {
            rows.addArrangedSubview(PillBadgeView(text: "禁止发布", tint: .systemRed, attention: true))
        }
        let specSummary = PanelUI.makeCaption("\(check.platform) · 推荐比例 \(check.recommendedRatio) · 正文上限 \(check.maxBodyChars) 字")
        PanelUI.addFullWidthRow(specSummary, to: rows)

        let feedback: (isError: Bool, text: String)? = lastStagingFeedback ?? (release?["stagingPath"] as? String).flatMap {
            $0.isEmpty ? nil : (false, "已生成 \(PanelUI.displayPlatformName(platform)) 本地发布包：exports/releases/\($0)")
        }
        if let feedback {
            let summary = PanelUI.makeCaption(feedback.text)
            summary.textColor = feedback.isError ? .systemRed : .secondaryLabelColor
            PanelUI.addFullWidthRow(summary, to: rows)
        }

        let itemReleases = store.allReleases().filter { record in
            guard let time = record["scheduledAt"] as? String, !time.isEmpty else { return false }
            return (record["episodeId"] as? String) == itemID
        }
        if !itemReleases.isEmpty {
            let schedTitle = PanelUI.makeInlineCaption("当前条目各平台独立排期", size: 12)
            PanelUI.addFullWidthRow(schedTitle, to: rows)
            for rel in itemReleases {
                let plat = rel["platform"] as? String ?? ""
                let when = CalendarMonthView.formatMonthDayMinute(rel["scheduledAt"] as? String ?? "")
                let r = NSStackView(views: [
                    StatusDotLabel(text: PanelUI.displayPlatformName(plat), tint: PanelUI.platformColor(plat), dotSize: 6),
                    PanelUI.makeCaption(when),
                    NSView(),
                ])
                r.orientation = .horizontal; r.spacing = 6
                PanelUI.addFullWidthRow(r, to: rows)
            }
        } else {
            let empty = PanelUI.makeCaption("当前条目尚未排期")
            empty.toolTip = "在日历选择日期、设置时间，再点排期按钮。"
            PanelUI.addFullWidthRow(empty, to: rows)
        }

        for b in check.blockers {
            let fixBtn = PanelUI.makeInlineButton("去修改", target: self, action: #selector(focusVariantFieldForFix(_:)))
            fixBtn.tag = b.contains("标题") ? 1 : 2
            let statusRow = NSStackView(views: [
                StatusDotLabel(text: "阻塞", tint: .systemRed),
                NSView(),
                fixBtn,
            ])
            statusRow.alignment = .centerY
            let row = NSStackView()
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = ThemeTokens.Spacing.xs
            PanelUI.addFullWidthRow(statusRow, to: row)
            PanelUI.addFullWidthRow(PanelUI.makeCaption(b), to: row)
            let issueRow = PanelUI.makeCard(filled: false)
            PanelUI.pinFill(row, inside: issueRow)
            issueRow.revealOnHover([fixBtn])
            PanelUI.addFullWidthRow(issueRow, to: rows)
        }
        for w in check.warnings {
            let row = NSStackView(views: [StatusDotLabel(text: "提醒", tint: .systemOrange)])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = ThemeTokens.Spacing.xs
            PanelUI.addFullWidthRow(PanelUI.makeCaption(w), to: row)
            PanelUI.addFullWidthRow(row, to: rows)
        }

        appendRecentReleaseRows(to: rows)
        appendSidecarGateRows(itemID: itemID, to: rows)
        specStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(rows, to: specStack)
    }

    func focusScheduleTime() {
        window?.makeFirstResponder(scheduleTimePicker)
    }

    @objc private func focusVariantFieldForFix(_ sender: NSButton) {
        if sender.tag == 1 {
            window?.makeFirstResponder(varTitleField)
        } else {
            window?.makeFirstResponder(varBodyView)
        }
    }

    @objc private func platformChanged() {
        guard commitPendingEdits() else {
            if let platform = lastLoadedPlatform { platformPopup.selectItem(withTitle: platform) }
            return
        }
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
        guard variantDirty, commitPendingEdits(), let item = store.selectedItem else { return }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        refreshSpecCheck(itemID: item.id, platform: platform, release: store.scheduledRelease(for: item.id, platform: platform))
    }

    @objc private func scheduleTapped() {
        if let id = store.selectedID { _ = scheduleItem(id, on: selectedDate) }
    }

    @objc func refreshScheduleTitle() { schedBtn.title = store.selectedID == nil ? "排期此平台" : CalendarMonthView.scheduleActionTitle(day: selectedDate, time: scheduleTimePicker.dateValue) }

    private func scheduleItem(_ id: String, on date: Date) -> Bool {
        guard store.items.contains(where: { $0.id == id }), commitPendingEdits() else { return false }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        let combined = CalendarMonthView.combine(day: date, time: scheduleTimePicker.dateValue)
        selectedDate = combined
        _ = store.scheduleRelease(itemID: id, platform: platform, scheduledAt: ISO8601DateFormatter().string(from: combined))
        onMutated?()
        reload()
        return store.errorMessage == nil
    }

    @objc private func clearScheduleTapped() {
        guard commitPendingEdits(), let item = store.selectedItem else { return }
        _ = store.scheduleRelease(itemID: item.id, platform: platformPopup.titleOfSelectedItem ?? "小红书", scheduledAt: nil)
        onMutated?()
        reload()
    }

    @objc private func stageTapped() {
        guard commitPendingEdits(), let item = store.selectedItem else { return }
        let platform = platformPopup.titleOfSelectedItem ?? "小红书"
        let result = store.stageRelease(itemID: item.id, platform: platform)
        let isOk = result.hasPrefix("已准备") || result.contains("duplicate")
        lastStagingFeedback = (isError: !isOk, text: result)
        refreshSpecCheck(itemID: item.id, platform: platform, release: store.scheduledRelease(for: item.id, platform: platform))
        onMutated?()
    }
}

