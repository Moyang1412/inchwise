import AppKit
import Foundation

@MainActor
final class PublishScheduleSheet: NSObject, NSTextFieldDelegate {
    struct Prefill: Equatable {
        var title: String
        var platforms: [String]
        var notes: String
        var benchmarkVideoID: String?
    }

    enum Mode: Equatable {
        case create(defaultDay: String, defaultBrand: String?, prefill: Prefill?)
        case edit(PublishScheduleRecord)
    }

    let store: WorkspaceStore
    let mode: Mode
    let sheetWindow: NSWindow

    var onSaved: ((PublishScheduleRecord) -> Void)?
    var onDeleted: ((String) -> Void)?

    let headerTitleLabel = NSTextField(labelWithString: "")
    let headerSubtitleLabel = PanelUI.makeCaption("", size: 12)
    let titleField = SoftTextField()
    let brandPopup = SoftPopupButton()
    let brandField = SoftTextField()
    var platformButtons: [String: NSButton] = [:]
    let datePicker = NSDatePicker()
    let statusControl: NSSegmentedControl
    let notesScroll: NSScrollView
    let notesTextView: NSTextView
    let reconciledLabel = PanelUI.makeCaption("", size: 11)
    let statusLabel = PanelUI.makeCaption("", size: 11)
    let deleteButton: QuietButton
    let cancelButton: QuietButton
    let confirmButton: AccentButton

    private var creatingNewBrand = false

    init(store: WorkspaceStore, mode: Mode) {
        self.store = store
        self.mode = mode
        self.sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 550),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        self.sheetWindow.isReleasedWhenClosed = false
        self.statusControl = NSSegmentedControl(
            labels: PublishScheduleStatus.allCases.map(\.rawValue),
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        (self.notesScroll, self.notesTextView) = PanelUI.makeTextView(
            inset: NSSize(width: 8, height: 8),
            lineSpacing: 4,
            paragraphSpacing: 6
        )
        self.deleteButton = QuietButton(title: "删除排期", target: nil, action: nil)
        self.cancelButton = QuietButton(title: "取消", target: nil, action: nil)
        self.confirmButton = AccentButton(title: "保存排期", target: nil, action: nil)
        super.init()
        buildUI()
        configureInitialState()
    }

    func present(in parentWindow: NSWindow?, completion: (() -> Void)? = nil) {
        guard let parentWindow else {
            sheetWindow.makeKeyAndOrderFront(nil)
            return
        }
        parentWindow.beginSheet(sheetWindow) { _ in
            completion?()
        }
    }

    func dismiss() {
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            sheetWindow.close()
        }
    }

    var existingBrands: [String] {
        var seen = Set<String>()
        return store.accounts.compactMap { acc in
            let brand = acc.brand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !brand.isEmpty, seen.insert(brand).inserted else { return nil }
            return brand
        }
    }

    var currentBrandName: String {
        if creatingNewBrand || existingBrands.isEmpty {
            return brandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (brandPopup.selectedItem?.representedObject as? String) ?? ""
    }

    var selectedPlatforms: [String] {
        AccountRecord.supportedPlatforms.filter { platformButtons[$0]?.state == .on }
    }

    var selectedDayString: String {
        FollowerAPI.day(datePicker.dateValue)
    }

    var selectedStatus: String {
        let index = statusControl.selectedSegment
        let cases = PublishScheduleStatus.allCases
        return cases.indices.contains(index) ? cases[index].rawValue : PublishScheduleStatus.scheduled.rawValue
    }

    func setScheduledDay(_ day: String) {
        if let date = ReleaseEvidence.civilDay(day) {
            datePicker.dateValue = date
        }
    }

    func selectPlatforms(_ platforms: [String]) {
        let wanted = Set(platforms.map { PanelUI.displayPlatformName($0) })
        for (platform, button) in platformButtons {
            button.state = wanted.contains(platform) ? .on : .off
        }
    }

    private func buildUI() {
        let root = ThemedPaneBackgroundView()
        sheetWindow.contentView = root
        sheetWindow.minSize = NSSize(width: 520, height: 510)

        headerTitleLabel.font = ThemeTokens.Typography.pageTitle
        headerTitleLabel.textColor = .labelColor
        headerSubtitleLabel.maximumNumberOfLines = 2

        titleField.placeholderString = "输入这期视频或选题的标题"
        titleField.delegate = self
        titleField.setAccessibilityLabel("选题标题")

        brandPopup.target = self
        brandPopup.action = #selector(brandPopupChanged)
        brandPopup.setAccessibilityLabel("所属品牌")
        brandField.placeholderString = "输入品牌名称"
        brandField.setAccessibilityLabel("自定义品牌名称")

        let brandRow = NSStackView(views: [brandPopup, brandField])
        brandRow.orientation = .horizontal
        brandRow.alignment = .centerY
        brandRow.spacing = 8
        brandRow.detachesHiddenViews = true
        brandPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true

        let platformGrid = NSStackView()
        platformGrid.orientation = .vertical
        platformGrid.alignment = .leading
        platformGrid.spacing = 6
        let allPlatforms = AccountRecord.supportedPlatforms
        for rowIndex in 0..<2 {
            let start = rowIndex * 4
            let slice = allPlatforms[start..<min(start + 4, allPlatforms.count)]
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for platform in slice {
                let button = NSButton(checkboxWithTitle: PanelUI.displayPlatformName(platform), target: self, action: #selector(platformToggleChanged))
                button.font = ThemeTokens.Typography.secondary
                button.identifier = NSUserInterfaceItemIdentifier("schedule-sheet.platform.\(platform)")
                platformButtons[platform] = button
                row.addArrangedSubview(button)
            }
            platformGrid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: platformGrid.widthAnchor).isActive = true
        }

        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = .yearMonthDay
        datePicker.calendar = Calendar(identifier: .gregorian)
        datePicker.locale = Locale(identifier: "zh_CN")
        datePicker.setAccessibilityLabel("预计发布日期")

        statusControl.controlSize = .regular
        statusControl.setAccessibilityLabel("排期状态")

        let dateStatusRow = NSStackView(views: [
            PanelUI.makeFormField(label: "预计发布日期", control: datePicker),
            PanelUI.makeFormField(label: "当前状态", control: statusControl),
        ])
        dateStatusRow.orientation = .horizontal
        dateStatusRow.distribution = .fillEqually
        dateStatusRow.spacing = 12

        notesScroll.drawsBackground = false
        notesTextView.setAccessibilityLabel("选题备注")
        let notesBox = ThemedLayerView()
        notesBox.dynamicBackgroundProvider = { SketchStyle.cardPaper }
        notesBox.dynamicBorderProvider = { SketchStyle.inkBorder }
        notesBox.borderWidthValue = 1
        notesBox.cornerRadiusValue = 8
        notesScroll.translatesAutoresizingMaskIntoConstraints = false
        notesBox.addSubview(notesScroll)
        NSLayoutConstraint.activate([
            notesBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 108),
            notesScroll.topAnchor.constraint(equalTo: notesBox.topAnchor, constant: 1),
            notesScroll.leadingAnchor.constraint(equalTo: notesBox.leadingAnchor, constant: 1),
            notesScroll.trailingAnchor.constraint(equalTo: notesBox.trailingAnchor, constant: -1),
            notesScroll.bottomAnchor.constraint(equalTo: notesBox.bottomAnchor, constant: -1),
        ])

        reconciledLabel.textColor = .systemGreen
        reconciledLabel.isHidden = true
        statusLabel.maximumNumberOfLines = 2
        statusLabel.isHidden = true

        deleteButton.contentTintColor = .systemRed
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)
        deleteButton.identifier = NSUserInterfaceItemIdentifier("schedule-sheet.delete")
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)
        confirmButton.keyEquivalent = "\r"
        confirmButton.identifier = NSUserInterfaceItemIdentifier("schedule-sheet.confirm")

        let footer = NSStackView(views: [deleteButton, statusLabel, NSView(), cancelButton, confirmButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.detachesHiddenViews = true

        let titleFieldBox = PanelUI.makeFormField(label: "选题标题", control: titleField)
        let brandFieldBox = PanelUI.makeFormField(label: "所属品牌", control: brandRow)
        let platformFieldBox = PanelUI.makeFormField(label: "发布平台（可多选）", control: platformGrid)
        let notesFieldBox = PanelUI.makeFormField(label: "选题备注（可选）", control: notesBox)
        brandRow.widthAnchor.constraint(equalTo: brandFieldBox.widthAnchor).isActive = true
        platformGrid.widthAnchor.constraint(equalTo: platformFieldBox.widthAnchor).isActive = true
        notesBox.widthAnchor.constraint(equalTo: notesFieldBox.widthAnchor).isActive = true

        let body = NSStackView(views: [
            headerTitleLabel, headerSubtitleLabel, titleFieldBox, brandFieldBox,
            platformFieldBox, dateStatusRow, notesFieldBox, reconciledLabel, footer,
        ])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 11
        body.detachesHiddenViews = true
        for row in [headerSubtitleLabel, titleFieldBox, brandFieldBox, platformFieldBox, dateStatusRow, notesFieldBox, reconciledLabel, footer] {
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        PanelUI.pin(body, inside: root, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
    }

    private func configureInitialState() {
        brandPopup.removeAllItems()
        for brand in existingBrands {
            brandPopup.addItem(withTitle: brand)
            brandPopup.lastItem?.representedObject = brand
        }
        brandPopup.addItem(withTitle: "＋ 新建品牌…")
        brandPopup.lastItem?.representedObject = "__new__"

        switch mode {
        case .create(let defaultDay, let defaultBrand, let prefill):
            headerTitleLabel.stringValue = "新建排期"
            headerSubtitleLabel.stringValue = "先占好发布位，写稿、制作、排期进度一目了然；作品发布后会自动核销。"
            confirmButton.title = "创建排期"
            deleteButton.isHidden = true
            setScheduledDay(defaultDay)
            selectBrand(defaultBrand)
            titleField.stringValue = prefill?.title ?? ""
            let initialPlatforms = prefill?.platforms ?? [defaultInitialPlatform()]
            selectPlatforms(initialPlatforms)
            statusControl.selectedSegment = PublishScheduleStatus.allCases.firstIndex(of: .drafting) ?? 0
            notesTextView.string = prefill?.notes ?? ""
            reconciledLabel.isHidden = true

        case .edit(let record):
            headerTitleLabel.stringValue = "编辑排期"
            headerSubtitleLabel.stringValue = "修改选题标题、目标平台或预计日期；保存后日历会立即更新。"
            confirmButton.title = "保存修改"
            deleteButton.isHidden = false
            setScheduledDay(record.scheduledDay)
            selectBrand(record.brand)
            titleField.stringValue = record.title
            selectPlatforms(record.platforms)
            let statusIdx = PublishScheduleStatus.allCases.firstIndex(of: record.statusEnum) ?? 2
            statusControl.selectedSegment = statusIdx
            notesTextView.string = record.notes
            let matched = store.reconciledWorks(for: record)
            if matched.isEmpty {
                reconciledLabel.isHidden = true
            } else {
                let summary = matched.keys.sorted().compactMap { platform in
                    matched[platform].map { "\(PanelUI.displayPlatformName(platform)) 已关联《\($0.title)》" }
                }.joined(separator: " · ")
                reconciledLabel.stringValue = "已自动关联已发布作品：" + summary
                reconciledLabel.isHidden = false
            }
        }
        sheetWindow.title = headerTitleLabel.stringValue
        refreshBrandControls()
    }

    private func defaultInitialPlatform() -> String {
        let brand = currentBrandName
        if !brand.isEmpty,
           let first = store.accounts.first(where: { $0.brand == brand && $0.enabled })?.platform {
            return first
        }
        return store.accounts.first(where: \.enabled)?.platform ?? "B站"
    }

    private func selectBrand(_ preferred: String?) {
        let clean = preferred?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !clean.isEmpty, let idx = existingBrands.firstIndex(of: clean) {
            brandPopup.selectItem(at: idx)
            creatingNewBrand = false
            brandField.stringValue = clean
        } else if !clean.isEmpty {
            let newIdx = brandPopup.indexOfItem(withRepresentedObject: "__new__")
            if newIdx >= 0 { brandPopup.selectItem(at: newIdx) }
            creatingNewBrand = true
            brandField.stringValue = clean
        } else if !existingBrands.isEmpty {
            brandPopup.selectItem(at: 0)
            creatingNewBrand = false
            brandField.stringValue = existingBrands[0]
        } else {
            creatingNewBrand = true
            brandField.stringValue = ""
        }
    }

    private func refreshBrandControls() {
        brandPopup.isHidden = existingBrands.isEmpty
        brandField.isHidden = !creatingNewBrand && !existingBrands.isEmpty
    }

    @objc private func brandPopupChanged() {
        let isNew = (brandPopup.selectedItem?.representedObject as? String) == "__new__"
        creatingNewBrand = isNew
        if !isNew, let chosen = brandPopup.selectedItem?.representedObject as? String {
            brandField.stringValue = chosen
        }
        refreshBrandControls()
        if isNew { sheetWindow.makeFirstResponder(brandField) }
    }

    @objc private func platformToggleChanged() {
        statusLabel.isHidden = true
    }

    @objc func confirmTapped() {
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let brand = currentBrandName
        let platforms = selectedPlatforms
        let day = selectedDayString
        let status = selectedStatus
        let notes = notesTextView.string

        do {
            let saved: PublishScheduleRecord
            switch mode {
            case .create(_, _, let prefill):
                saved = try store.createPublishSchedule(
                    title: title,
                    brand: brand,
                    platforms: platforms,
                    scheduledDay: day,
                    status: status,
                    notes: notes,
                    benchmarkVideoID: prefill?.benchmarkVideoID
                )
            case .edit(let record):
                saved = try store.updatePublishSchedule(id: record.id) { item in
                    item.title = title
                    item.brand = brand
                    item.platforms = platforms
                    item.scheduledDay = day
                    item.status = status
                    item.notes = notes
                }
            }
            dismiss()
            onSaved?(saved)
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc func deleteTapped() {
        guard case .edit(let record) = mode else { return }
        do {
            try store.deletePublishSchedule(id: record.id)
            dismiss()
            onDeleted?(record.id)
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc func cancelTapped() { dismiss() }

    private func showError(_ message: String) {
        statusLabel.stringValue = message
        statusLabel.textColor = .systemRed
        statusLabel.isHidden = message.isEmpty
    }
}
