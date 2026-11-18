import AppKit

// MARK: - 4. Schedule & Platform Variant Workspace (排期)

final class SchedulePublishWorkspaceView: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    let store: WorkspaceStore
    var onPickOrCreateItem: (() -> Void)?
    var onMutated: (() -> Void)?

    private let monthLabel = NSTextField(labelWithString: "")
    private let calendarView = CalendarMonthView()
    private let legendBar = SchedulePlatformLegend()
    private var displayedMonth: Date = Date()
    private var selectedDate: Date = Date()
    private var lastLoadedItemID: String?
    private var lastLoadedPlatform: String?
    private var variantDirty = false
    private var itemControls: [NSControl] = []
    private var lastStagingFeedback: (isError: Bool, text: String)?
    private weak var selectedItemArea: NSView?
    private weak var emptyItemHint: NSView?
    private weak var publishingOptions: NSStackView?

    private let scheduleTimePicker = NSDatePicker()
    private let platformPopup = SoftPopupButton()
    let sidecarBrandPopup = SoftPopupButton()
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
        let todayBtn = PanelUI.makeActionButton("回到今天", target: self, action: #selector(todayTapped))
        let nextBtn = PanelUI.makeActionButton("下月 ▶", target: self, action: #selector(nextMonthTapped))
        monthLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        monthLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        scheduleTimePicker.datePickerStyle = .textFieldAndStepper
        scheduleTimePicker.datePickerElements = [.hourMinute]
        scheduleTimePicker.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let schedBtn = PanelUI.makeActionButton("排期此平台", target: self, action: #selector(scheduleTapped), prominent: true)
        let clearSchedBtn = PanelUI.makeActionButton("取消排期", target: self, action: #selector(clearScheduleTapped))
        [prevBtn, todayBtn, nextBtn, schedBtn, clearSchedBtn].forEach { $0.controlSize = .small }

        let calHdr = NSStackView(views: [prevBtn, monthLabel, todayBtn, nextBtn, NSView(), scheduleTimePicker, schedBtn, clearSchedBtn])
        calHdr.orientation = .horizontal
        calHdr.alignment = .centerY
        calHdr.spacing = 8
        calHdr.translatesAutoresizingMaskIntoConstraints = false

        calendarView.translatesAutoresizingMaskIntoConstraints = false
        calendarView.onSelectDate = { [weak self] d in
            self?.selectedDate = d
        }
        calendarView.onRescheduleEntry = { [weak self] itemID, platform, newDate in
            guard let self else { return }
            self.selectedDate = newDate
            _ = self.store.scheduleRelease(itemID: itemID, platform: platform, scheduledAt: ISO8601DateFormatter().string(from: newDate))
            self.onMutated?()
            self.reload()
        }

        calCard.addSubview(calHdr)
        calCard.addSubview(legendBar)
        calCard.addSubview(calendarView)
        NSLayoutConstraint.activate([
            calCard.heightAnchor.constraint(equalToConstant: 356),
            calHdr.topAnchor.constraint(equalTo: calCard.topAnchor, constant: 12),
            calHdr.leadingAnchor.constraint(equalTo: calCard.leadingAnchor, constant: 14),
            calHdr.trailingAnchor.constraint(equalTo: calCard.trailingAnchor, constant: -14),
            legendBar.topAnchor.constraint(equalTo: calHdr.bottomAnchor, constant: 6),
            legendBar.leadingAnchor.constraint(equalTo: calCard.leadingAnchor, constant: 14),
            legendBar.trailingAnchor.constraint(equalTo: calCard.trailingAnchor, constant: -14),
            calendarView.topAnchor.constraint(equalTo: legendBar.bottomAnchor, constant: 6),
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

        let varTitle = PanelUI.makeSectionTitle("多平台文案变体")
        varTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        platformPopup.controlSize = .small
        platformPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        counterLabel.lineBreakMode = .byTruncatingTail
        counterLabel.maximumNumberOfLines = 1
        counterLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let topVarRow1 = NSStackView(views: [varTitle, NSView(), platformPopup])
        topVarRow1.orientation = .horizontal
        topVarRow1.alignment = .centerY
        topVarRow1.spacing = 6

        let saveVarBtn = PanelUI.makeActionButton("保存变体", target: self, action: #selector(saveVariantTapped), prominent: true)
        saveVarBtn.controlSize = .small
        let stageBtn = PanelUI.makeActionButton("生成发布包", target: self, action: #selector(stageTapped))
        stageBtn.controlSize = .small
        let topVarRow2 = NSStackView(views: [counterLabel, NSView(), saveVarBtn, stageBtn])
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
        let disclosure = PanelUI.makeActionButton("展开发布包与填表…", target: self, action: #selector(togglePublishingOptions(_:)))
        let disclosureRow = NSStackView(views: [disclosure, NSView()])
        let sidecarBar = NSStackView(views: [disclosureRow, options])
        sidecarBar.orientation = .vertical
        sidecarBar.alignment = .width
        sidecarBar.spacing = 6
        sidecarBar.translatesAutoresizingMaskIntoConstraints = false
        specScroll.translatesAutoresizingMaskIntoConstraints = false
        specCard.addSubview(specTitle)
        specCard.addSubview(sidecarBar)
        specCard.addSubview(specScroll)
        NSLayoutConstraint.activate([
            specTitle.topAnchor.constraint(equalTo: specCard.topAnchor, constant: 12),
            specTitle.leadingAnchor.constraint(equalTo: specCard.leadingAnchor, constant: 12),
            specTitle.trailingAnchor.constraint(equalTo: specCard.trailingAnchor, constant: -12),
            sidecarBar.topAnchor.constraint(equalTo: specTitle.bottomAnchor, constant: 8),
            sidecarBar.leadingAnchor.constraint(equalTo: specCard.leadingAnchor, constant: 12),
            sidecarBar.trailingAnchor.constraint(equalTo: specCard.trailingAnchor, constant: -12),
            specScroll.topAnchor.constraint(equalTo: sidecarBar.bottomAnchor, constant: 8),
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
            varCard.widthAnchor.constraint(equalTo: specCard.widthAnchor, multiplier: 1.0),
        ])

        let (pageScroll, pageStack) = PanelUI.makeScrollStack(spacing: 12, insets: NSEdgeInsets(top: 4, left: 4, bottom: 8, right: 4))
        pageScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pageScroll)
        PanelUI.addFullWidthRow(calCard, to: pageStack)
        PanelUI.addFullWidthRow(bottom, to: pageStack)
        selectedItemArea = bottom
        let empty = PanelUI.makeEmptyState(symbol: "calendar.badge.clock", title: "未选中内容条目", subtitle: "选中作品后可编辑平台文案、安排发布时间和生成发布包。", actionTitle: "选择或新建条目", target: self, action: #selector(pickOrCreateItemTapped))
        PanelUI.addFullWidthRow(empty, to: pageStack)
        emptyItemHint = empty
        bottom.heightAnchor.constraint(greaterThanOrEqualToConstant: 420).isActive = true
        NSLayoutConstraint.activate([
            pageScroll.topAnchor.constraint(equalTo: topAnchor),
            pageScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            pageScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            pageScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        itemControls = [schedBtn, clearSchedBtn, scheduleTimePicker, platformPopup, sidecarBrandPopup, varTitleField, varTagsField, saveVarBtn, stageBtn, exportSidecarBtn, runSidecarBtn, syncSidecarBtn]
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
        legendBar.reload(accounts: store.accounts)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy年 M月"
        monthLabel.stringValue = fmt.string(from: displayedMonth)
        calendarView.displayedMonth = displayedMonth
        calendarView.selectedDate = selectedDate
        calendarView.scheduleEntries = buildCalendarEntries()
        selectedItemArea?.isHidden = store.selectedItem == nil
        emptyItemHint?.isHidden = store.selectedItem != nil

        if let item = store.selectedItem {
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

    @objc private func pickOrCreateItemTapped() {
        onPickOrCreateItem?()
    }

    @objc private func togglePublishingOptions(_ sender: NSButton) {
        guard let publishingOptions else { return }
        publishingOptions.isHidden.toggle()
        sender.title = publishingOptions.isHidden ? "展开发布包与填表…" : "收起发布包与填表"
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

    @discardableResult
    func commitPendingEdits() -> Bool {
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
            guard result.hasPrefix("已保存 ") else { store.errorMessage = result; return false }
            store.errorMessage = nil
        }
        variantDirty = false
        return true
    }

    func discardPendingEdits() {
        variantDirty = false
        reload()
    }

    private func refreshSpecCheck(itemID: String, platform: String, titleCount: Int, tagCount: Int) {
        let check = store.validatePlatformSpec(itemID: itemID, platform: platform)
        counterLabel.stringValue = "\(titleCount)/\(check.maxTitleChars)字 • \(tagCount)/\(check.maxTags)标签 • \(check.recommendedRatio)"

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = specStack.spacing
        let bannerCard = PanelUI.makeCard(radius: 8)
        let bannerRow = NSStackView(views: [
            PillBadgeView(text: check.isValid ? "门禁通过" : "禁止发布", tint: check.isValid ? .systemGreen : .systemRed),
            PanelUI.makeCaption("\(check.platform) · 推荐比例 \(check.recommendedRatio) · 正文上限 \(check.maxBodyChars) 字"),
        ])
        bannerRow.orientation = .horizontal
        bannerRow.alignment = .centerY
        bannerRow.spacing = 8
        PanelUI.pin(bannerRow, inside: bannerCard, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        PanelUI.addFullWidthRow(bannerCard, to: rows)

        let existingRel = store.scheduledRelease(for: itemID, platform: platform)
        let feedback: (isError: Bool, text: String)? = lastStagingFeedback ?? (existingRel?["stagingPath"] as? String).flatMap {
            $0.isEmpty ? nil : (false, "已生成 \(PanelUI.displayPlatformName(platform)) 本地发布包：exports/releases/\($0)")
        }
        if let feedback {
            let fbCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
            let fbRow = NSStackView(views: [
                PillBadgeView(text: feedback.isError ? "发布包受阻" : "发布包归档", tint: feedback.isError ? .systemRed : .systemGreen),
                PanelUI.makeCaption(feedback.text),
            ])
            fbRow.orientation = .horizontal
            fbRow.spacing = 6
            PanelUI.pin(fbRow, inside: fbCard, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(fbCard, to: rows)
        }

        let itemReleases = store.scheduledReleases(for: itemID)
        if !itemReleases.isEmpty {
            let schedTitle = PanelUI.makeSectionTitle("当前条目各平台独立排期", size: 12)
            PanelUI.addFullWidthRow(schedTitle, to: rows)
            for rel in itemReleases {
                let plat = rel["platform"] as? String ?? ""
                let when = CalendarMonthView.formatMonthDayMinute(rel["scheduledAt"] as? String ?? "")
                let r = NSStackView(views: [PillBadgeView(text: PanelUI.displayPlatformName(plat), tint: PanelUI.platformColor(plat)), PanelUI.makeCaption(when)])
                r.orientation = .horizontal; r.spacing = 6
                PanelUI.addFullWidthRow(r, to: rows)
            }
        } else {
            let emptySched = PanelUI.makeCard(radius: ThemeTokens.Radius.md, borderAlpha: 0.25)
            let sRow = PanelUI.makeEmptyState(
                symbol: "calendar.badge.plus",
                title: "当前条目尚未排期",
                subtitle: "在上方日历选中发布日期并设定时间，点击即可为当前平台添加排期。",
                actionTitle: "按当前日期排期",
                target: self,
                action: #selector(scheduleTapped)
            )
            PanelUI.pin(sRow, inside: emptySched, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
            PanelUI.addFullWidthRow(emptySched, to: rows)
        }

        for b in check.blockers {
            let row = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
            let fixBtn = PanelUI.makeActionButton("去修改", target: self, action: #selector(focusVariantFieldForFix(_:)))
            fixBtn.tag = b.contains("标题") ? 1 : 2
            let s = NSStackView(views: [PillBadgeView(text: "阻塞", tint: .systemRed), PanelUI.makeCaption(b), NSView(), fixBtn])
            s.orientation = .horizontal; s.alignment = .centerY; s.spacing = 6
            PanelUI.pin(s, inside: row, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(row, to: rows)
        }
        for w in check.warnings {
            let row = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
            let s = NSStackView(views: [PillBadgeView(text: "提醒", tint: .systemOrange), PanelUI.makeCaption(w)])
            s.orientation = .horizontal; s.alignment = .centerY; s.spacing = 6
            PanelUI.pin(s, inside: row, insets: NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
            PanelUI.addFullWidthRow(row, to: rows)
        }

        let releases = store.allReleases()
        if !releases.isEmpty {
            let title = PanelUI.makeSectionTitle("最近排期与发布记录", size: 12.5)
            PanelUI.addFullWidthRow(title, to: rows)
            for rel in releases.prefix(10) {
                let plat = rel["platform"] as? String ?? ""
                let st = PanelUI.statusPresentation(rel["status"] as? String ?? "")
                let rawSched = rel["scheduledAt"] as? String ?? ""
                let when = rawSched.isEmpty ? "未排期" : CalendarMonthView.formatMonthDayMinute(rawSched)
                let ep = store.items.first(where: { $0.id == (rel["episodeId"] as? String ?? "") })?.title ?? (rel["episodeId"] as? String ?? "")
                let pathSuffix = (rel["stagingPath"] as? String).flatMap { $0.isEmpty ? nil : " · 归档：\($0)" } ?? ""
                let r = NSStackView(views: [
                    PillBadgeView(text: PanelUI.displayPlatformName(plat), tint: PanelUI.platformColor(plat)),
                    PillBadgeView(text: st.label, tint: st.color),
                    PanelUI.makeCaption("\(when) · \(ep)\(pathSuffix)"),
                ])
                r.orientation = .horizontal; r.spacing = 6
                PanelUI.addFullWidthRow(r, to: rows)
            }
        }
        appendSidecarGateRows(itemID: itemID, to: rows)
        specStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        PanelUI.addFullWidthRow(rows, to: specStack)
    }

    @objc private func prevMonthTapped() {
        displayedMonth = Calendar.current.date(byAdding: .month, value: -1, to: displayedMonth) ?? displayedMonth
        reload()
    }

    @objc func todayTapped() {
        let now = Date()
        displayedMonth = now
        selectedDate = now
        reload()
    }

    @objc private func focusVariantFieldForFix(_ sender: NSButton) {
        if sender.tag == 1 {
            window?.makeFirstResponder(varTitleField)
        } else {
            window?.makeFirstResponder(varBodyView)
        }
    }

    @objc private func nextMonthTapped() {
        displayedMonth = Calendar.current.date(byAdding: .month, value: 1, to: displayedMonth) ?? displayedMonth
        reload()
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

