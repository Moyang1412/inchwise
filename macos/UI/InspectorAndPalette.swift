import AppKit

// MARK: - Collapsible Right Inspector (⌘I)

final class InspectorPanelView: ThemedPaneBackgroundView, NSTextFieldDelegate {
    private let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var beforeSelectionMutation: ((@escaping () -> Void) -> Void)?

    private let stackScroll: NSScrollView
    private let stack: NSStackView
    private lazy var emptySelectionCard = PanelUI.makeEmptyState(
        symbol: "sidebar.right",
        title: "尚未选中内容",
        subtitle: "用 ⌘L 显示内容列表并选中一条作品；也可用 ⌘N 新建选题。"
    )

    let titleField = SoftTextField()
    let statusPopup = SoftPopupButton()
    let platformPopup = SoftPopupButton()
    let tagsField = SoftTextField()
    let enableScheduleCheck = NSButton(checkboxWithTitle: "启用排期", target: nil, action: nil)
    let schedulePicker = NSDatePicker()
    private let schedStatusBadge = PillBadgeView(text: "未排期", tint: .secondaryLabelColor)
    private let coverPreview = CoverThumbnailView()
    private let assetsSummaryLabel = PanelUI.makeCaption("")
    private let speedSummaryLabel = PanelUI.makeCaption("", size: 11.5)
    private lazy var provenanceToggleBtn = PanelUI.makeActionButton("技术溯源 ▸", target: self, action: #selector(toggleProvenanceTapped))
    private let provenanceLabel = PanelUI.makeCaption("", size: 10.5)
    private let receiptsLabel = PanelUI.makeCaption("", size: 10.5)

    private var showTechnicalDetails = false
    private var lastLoadedItemID: String?
    private var metadataDirty = false
    private let saveFeedback = NSTextField(wrappingLabelWithString: "")
    private var scheduleDirty = false
    private var itemControls: [NSControl] = []
    private var itemCards: [NSView] = []
    private let statusOptions = ["idea", "draft", "review", "ready", "scheduled", "published"]

    init(store: WorkspaceStore) {
        self.store = store
        (stackScroll, stack) = PanelUI.makeScrollStack(spacing: 12, insets: NSEdgeInsets(top: 12, left: 10, bottom: 16, right: 10))
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        PanelUI.pinFill(stackScroll, inside: self)
        PanelUI.addFullWidthRow(emptySelectionCard, to: stack)
        emptySelectionCard.isHidden = true

        // Card 1: Core Attributes
        let attrCard = PanelUI.makeCard(radius: 10)
        titleField.placeholderString = "条目标题"
        for st in statusOptions {
            statusPopup.addItem(withTitle: PanelUI.statusPresentation(st).label)
        }
        platformPopup.addItems(withTitles: ["未指定"] + PlatformSpecRegistry.supportedPlatforms)
        tagsField.placeholderString = "标签（逗号分隔）"
        titleField.delegate = self
        tagsField.delegate = self
        for popup in [statusPopup, platformPopup] {
            popup.target = self
            popup.action = #selector(metadataChanged)
        }
        enableScheduleCheck.target = self
        enableScheduleCheck.action = #selector(scheduleToggleChanged)
        schedulePicker.datePickerStyle = .textFieldAndStepper
        schedulePicker.datePickerElements = [.yearMonthDay, .hourMinute]
        schedulePicker.target = self
        schedulePicker.action = #selector(schedulePickerChanged)

        let saveMetaBtn = PanelUI.makeActionButton("应用属性改动", target: self, action: #selector(saveMetaTapped), prominent: true)
        let clearSchedBtn = PanelUI.makeActionButton("清除排期", target: self, action: #selector(clearScheduleTapped))
        schedStatusBadge.setContentHuggingPriority(.required, for: .horizontal)
        let schedToggleRow = NSStackView(views: [enableScheduleCheck, NSView(), schedStatusBadge])
        schedToggleRow.orientation = .horizontal
        schedToggleRow.alignment = .centerY
        schedToggleRow.spacing = 6
        let schedMetaRow = NSStackView(views: [clearSchedBtn, NSView()])
        schedMetaRow.orientation = .horizontal
        schedMetaRow.alignment = .centerY
        schedMetaRow.spacing = 6
        let schedRow = NSStackView(views: [schedToggleRow, schedulePicker, schedMetaRow])
        schedRow.orientation = .vertical
        schedRow.alignment = .leading
        schedRow.spacing = 6
        schedToggleRow.widthAnchor.constraint(equalTo: schedRow.widthAnchor).isActive = true
        schedulePicker.widthAnchor.constraint(equalTo: schedRow.widthAnchor).isActive = true
        schedMetaRow.widthAnchor.constraint(equalTo: schedRow.widthAnchor).isActive = true

        let attrCol = NSStackView(views: [
            PanelUI.makeSectionTitle("条目属性", size: 13),
            PanelUI.makeFormField(label: "标题", control: titleField),
            PanelUI.makeFormField(label: "工作流状态", control: statusPopup),
            PanelUI.makeFormField(label: "目标平台", control: platformPopup),
            PanelUI.makeFormField(label: "标签", control: tagsField),
            PanelUI.makeFormField(label: "排期时间", control: schedRow),
            saveMetaBtn,
            saveFeedback,
        ])
        attrCol.orientation = .vertical
        attrCol.alignment = .leading
        attrCol.spacing = 8
        attrCol.arrangedSubviews.forEach { view in
            if !(view is NSTextField || view is NSButton) {
                view.widthAnchor.constraint(equalTo: attrCol.widthAnchor).isActive = true
            }
        }
        saveMetaBtn.widthAnchor.constraint(equalTo: attrCol.widthAnchor).isActive = true
        saveFeedback.widthAnchor.constraint(equalTo: attrCol.widthAnchor).isActive = true
        saveFeedback.isHidden = true
        PanelUI.pin(attrCol, inside: attrCard, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        PanelUI.addFullWidthRow(attrCard, to: stack)

        // Card 2: Cover, Assets & Exports
        let exportCard = PanelUI.makeCard(radius: 14)
        coverPreview.cornerRadius = 10
        coverPreview.widthAnchor.constraint(equalToConstant: 74).isActive = true
        coverPreview.heightAnchor.constraint(equalToConstant: 98).isActive = true
        coverPreview.onClick = { [weak self] in self?.uploadCoverTapped() }
        coverPreview.onDropFileURL = { [weak self] url in
            guard let self, let item = self.store.selectedItem else { return }
            _ = self.store.setCoverImage(itemID: item.id, from: url)
            self.onMutated?()
            self.reload()
        }

        let upCoverBtn = PanelUI.makeActionButton("上传封面…", target: self, action: #selector(uploadCoverTapped))
        let syncCoverBtn = PanelUI.makeActionButton("拉取封面", target: self, action: #selector(syncCoverTapped))
        let coverBtns = NSStackView(views: [upCoverBtn, syncCoverBtn])
        coverBtns.orientation = .vertical
        coverBtns.alignment = .leading
        coverBtns.spacing = 6
        upCoverBtn.widthAnchor.constraint(equalTo: coverBtns.widthAnchor).isActive = true
        syncCoverBtn.widthAnchor.constraint(equalTo: coverBtns.widthAnchor).isActive = true

        let coverRow = NSStackView(views: [coverPreview, coverBtns])
        coverRow.orientation = .horizontal
        coverRow.alignment = .centerY
        coverRow.spacing = 10

        let expMdBtn = PanelUI.makeActionButton("导出脚本 MD", target: self, action: #selector(exportMdTapped))
        let expJsonBtn = PanelUI.makeActionButton("导出数据包", target: self, action: #selector(exportJsonTapped))
        [expMdBtn, expJsonBtn].forEach { $0.controlSize = .small }
        let expRow = NSStackView(views: [expMdBtn, expJsonBtn])
        expRow.orientation = .horizontal
        expRow.distribution = .fillEqually
        expRow.spacing = 6
        let bindBtn = PanelUI.makeActionButton("绑定发布链接/ID…", target: self, action: #selector(bindReleaseTapped))
        let dupBtn = PanelUI.makeActionButton("复制条目", target: self, action: #selector(duplicateItemTapped))
        let delBtn = PanelUI.makeActionButton("删除条目…", target: self, action: #selector(deleteItemTapped))
        [bindBtn, dupBtn, delBtn].forEach { $0.controlSize = .small }
        let itemOpsRow = NSStackView(views: [dupBtn, delBtn])
        itemOpsRow.orientation = .horizontal
        itemOpsRow.distribution = .fillEqually
        itemOpsRow.spacing = 6
        let expCol = NSStackView(views: [
            PanelUI.makeSectionTitle("封面、素材与发布绑定", size: 13),
            coverRow,
            assetsSummaryLabel,
            bindBtn,
            expRow,
            itemOpsRow,
        ])
        expCol.orientation = .vertical
        expCol.alignment = .leading
        expCol.spacing = 8
        coverRow.widthAnchor.constraint(equalTo: expCol.widthAnchor).isActive = true
        assetsSummaryLabel.widthAnchor.constraint(equalTo: expCol.widthAnchor).isActive = true
        bindBtn.widthAnchor.constraint(equalTo: expCol.widthAnchor).isActive = true
        expRow.widthAnchor.constraint(equalTo: expCol.widthAnchor).isActive = true
        itemOpsRow.widthAnchor.constraint(equalTo: expCol.widthAnchor).isActive = true
        PanelUI.pin(expCol, inside: exportCard, insets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
        PanelUI.addFullWidthRow(exportCard, to: stack)

        // Card 3: Low-emphasis Collapsible Technical Provenance
        let provCard = PanelUI.makeCard(radius: 10, borderAlpha: 0.25)
        speedSummaryLabel.textColor = .secondaryLabelColor
        provenanceLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        provenanceLabel.textColor = .tertiaryLabelColor
        provenanceLabel.isHidden = true
        receiptsLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        receiptsLabel.textColor = .tertiaryLabelColor
        receiptsLabel.isHidden = true
        provenanceToggleBtn.controlSize = .small
        let provHeader = NSStackView(views: [PanelUI.makeInlineCaption("版本与语速", size: 11.5), NSView(), provenanceToggleBtn])
        provHeader.orientation = .horizontal
        provHeader.alignment = .centerY
        provHeader.spacing = 6
        let provCol = NSStackView(views: [
            provHeader,
            speedSummaryLabel,
            provenanceLabel,
            receiptsLabel,
        ])
        provCol.orientation = .vertical
        provCol.alignment = .leading
        provCol.spacing = 6
        provHeader.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        speedSummaryLabel.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        provenanceLabel.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        receiptsLabel.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        PanelUI.pin(provCol, inside: provCard, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        PanelUI.addFullWidthRow(provCard, to: stack)
        itemCards = [attrCard, exportCard, provCard]
        itemControls = [titleField, statusPopup, platformPopup, tagsField, enableScheduleCheck, saveMetaBtn, clearSchedBtn, upCoverBtn, syncCoverBtn, expMdBtn, expJsonBtn, bindBtn, dupBtn, delBtn]
    }

    var isItemActionEnabled: Bool { itemControls.allSatisfy(\.isEnabled) }

    func reload() {
        let receipts = store.recentReceipts(limit: 4).map { r -> String in
            let act = r["action"] as? String ?? r["kind"] as? String ?? "receipt"
            let rev = (r["revision"] as? NSNumber)?.intValue ?? 0
            return "• r\(rev) \(act)"
        }
        receiptsLabel.stringValue = receipts.isEmpty ? "暂无提交凭证" : "最近凭证：\n" + receipts.joined(separator: "\n")

        itemCards.forEach { $0.isHidden = store.selectedItem == nil }
        guard let item = store.selectedItem else {
            lastLoadedItemID = nil
            scheduleDirty = false
            emptySelectionCard.isHidden = false
            titleField.stringValue = ""
            tagsField.stringValue = ""
            enableScheduleCheck.state = .off
            schedulePicker.isEnabled = false
            schedStatusBadge.update(text: "未选中", tint: .secondaryLabelColor)
            coverPreview.configureEmpty()
            assetsSummaryLabel.stringValue = "未选中条目 · 请先在左侧选择或新建内容"
            speedSummaryLabel.stringValue = "工作区已就绪"
            provenanceLabel.stringValue = "state: \(store.snapshot.stateID)\nrev: r\(store.snapshot.revision) | \(store.snapshot.hash.prefix(18))…"
            PanelUI.setItemControls(itemControls, hasSelection: false)
            return
        }
        emptySelectionCard.isHidden = true
        PanelUI.setItemControls(itemControls, hasSelection: true)
        let itemSwitched = (lastLoadedItemID != item.id)
        if itemSwitched { metadataDirty = false; saveFeedback.isHidden = true }
        if itemSwitched { scheduleDirty = false }
        lastLoadedItemID = item.id

        if itemSwitched || (!metadataDirty && !PanelUI.isEditing(titleField)) {
            titleField.stringValue = item.title
        }
        if !metadataDirty {
            if let idx = statusOptions.firstIndex(of: item.status) { statusPopup.selectItem(at: idx) }
            if let plat = item.platform, PlatformSpecRegistry.supportedPlatforms.contains(plat) {
                platformPopup.selectItem(withTitle: plat)
            } else {
                platformPopup.selectItem(at: 0)
            }
        }
        if itemSwitched || (!metadataDirty && !PanelUI.isEditing(tagsField)) {
            tagsField.stringValue = item.tags.joined(separator: ", ")
        }
        if !scheduleDirty {
            if let iso = item.scheduledAt, !iso.isEmpty, let date = ISO8601DateFormatter().date(from: iso) {
                enableScheduleCheck.state = .on
                schedulePicker.dateValue = date
                schedulePicker.isEnabled = true
                schedStatusBadge.update(text: "已排期", tint: ThemeTokens.brandBlue)
            } else {
                enableScheduleCheck.state = .off
                schedulePicker.dateValue = Date()
                schedulePicker.isEnabled = false
                schedStatusBadge.update(text: "未排期", tint: .secondaryLabelColor)
            }
        }

        let assets = store.linkedAssets(for: item.id)
        coverPreview.configure(item: item, image: store.coverImage(for: item), compact: false)
        let releases = store.releaseRecords(for: item.id)
        let boundRel = releases.first(where: { ($0["publishedUrl"] as? String)?.isEmpty == false || ($0["platformPostId"] as? String)?.isEmpty == false })
        let bindLine: String
        if let rel = boundRel {
            let plat = rel["platform"] as? String ?? (item.platform ?? "平台")
            let pid = (rel["platformPostId"] as? String) ?? "-"
            let u = (rel["publishedUrl"] as? String) ?? ""
            bindLine = u.isEmpty ? "已绑定 \(plat) ID: \(pid)" : "已绑定 \(plat): \(pid)\n\(u)"
        } else {
            bindLine = "发布绑定: 尚未绑定外部链接/作品 ID"
        }
        let assetText = assets.isEmpty
            ? "关联素材 0 个 · 目录：\(item.sourceDirectory ?? "工作台内置")"
            : "关联素材 \(assets.count) 个 (\(store.formatBytes(item.totalBytes)))\n目录：\(item.sourceDirectory ?? "工作台内置")"
        assetsSummaryLabel.stringValue = "\(assetText)\n\(bindLine)"

        speedSummaryLabel.stringValue = "第 \(item.objectRevision) 版 · 约 \(item.estimatedDurationSeconds) 秒（\(item.wordsPerMinute) 字/分）"
        provenanceLabel.stringValue = "条目 ID: \(item.id)\nstoreRev: r\(store.snapshot.revision) | hash: \(store.snapshot.hash.prefix(20))…"
    }

    @objc private func toggleProvenanceTapped() {
        showTechnicalDetails.toggle()
        provenanceLabel.isHidden = !showTechnicalDetails
        receiptsLabel.isHidden = !showTechnicalDetails
        provenanceToggleBtn.title = showTechnicalDetails ? "收起技术溯源 ▾" : "技术溯源 ▸"
    }


    @discardableResult
    func commitPendingEdits() -> Bool {
        guard let targetID = lastLoadedItemID,
              var item = store.items.first(where: { $0.id == targetID }) else { return true }
        let editedTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTitle = editedTitle.isEmpty ? item.title : editedTitle
        let idx = statusPopup.indexOfSelectedItem
        let newStatus = (idx >= 0 && idx < statusOptions.count) ? statusOptions[idx] : item.status
        let plat = platformPopup.titleOfSelectedItem
        let newPlatform: String? = (plat == "未指定") ? nil : plat
        let newTags = tagsField.stringValue
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let nextScheduledAt: String?
        if enableScheduleCheck.state == .on {
            if scheduleDirty || (item.scheduledAt ?? "").isEmpty {
                nextScheduledAt = ISO8601DateFormatter().string(from: schedulePicker.dateValue)
            } else {
                nextScheduledAt = item.scheduledAt
            }
        } else {
            nextScheduledAt = nil
        }
        if newTitle == item.title && newStatus == item.status && newPlatform == item.platform && newTags == item.tags && nextScheduledAt == item.scheduledAt {
            scheduleDirty = false
            metadataDirty = false
            return true
        }
        item.title = newTitle
        item.status = newStatus
        item.platform = newPlatform
        item.tags = newTags
        item.scheduledAt = nextScheduledAt
        return reportMetadataSave(store.update(item: item))
    }

    @discardableResult
    private func reportMetadataSave(_ success: Bool) -> Bool {
        metadataDirty = !success
        if success { scheduleDirty = false }
        EditDrafts.showResult(success, store: store, on: saveFeedback)
        saveFeedback.isHidden = false
        return success
    }

    func discardPendingEdits() {
        lastLoadedItemID = nil
        reload()
    }

    @objc private func metadataChanged() { metadataDirty = true }

    func controlTextDidChange(_ notification: Notification) { metadataChanged() }

    @objc private func scheduleToggleChanged() {
        scheduleDirty = true
        schedulePicker.isEnabled = (enableScheduleCheck.state == .on)
    }

    @objc private func schedulePickerChanged() {
        scheduleDirty = true
    }

    @objc func saveMetaTapped() {
        guard var item = store.selectedItem else { return }
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { item.title = title }
        let idx = statusPopup.indexOfSelectedItem
        if idx >= 0, idx < statusOptions.count { item.status = statusOptions[idx] }
        let plat = platformPopup.titleOfSelectedItem
        item.platform = (plat == "未指定") ? nil : plat
        item.tags = tagsField.stringValue
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        item.scheduledAt = (enableScheduleCheck.state == .on)
            ? ISO8601DateFormatter().string(from: schedulePicker.dateValue)
            : nil
        scheduleDirty = true
        guard reportMetadataSave(store.update(item: item)) else { return }
        onMutated?()
        reload()
    }

    @objc private func clearScheduleTapped() {
        guard var item = store.selectedItem else { return }
        scheduleDirty = true
        enableScheduleCheck.state = .off
        schedulePicker.isEnabled = false
        item.scheduledAt = nil
        guard reportMetadataSave(store.update(item: item)) else { return }
        onMutated?()
        reload()
    }

    @objc private func exportMdTapped() {
        showExportSheet(title: "导出脚本与属性", defaultFilename: "script.md", content: store.exportHandoffText(target: "md", itemID: store.selectedID))
    }

    @objc private func exportJsonTapped() {
        showExportSheet(title: "导出结构化交接数据", defaultFilename: "handoff.json", content: store.exportHandoffText(target: "json", itemID: store.selectedID))
    }

    @objc private func uploadCoverTapped() {
        guard let item = store.selectedItem else { return }
        let panel = NSOpenPanel()
        panel.title = "上传视频封面图或从视频取帧"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.setCoverImage(itemID: item.id, from: url)
            onMutated?()
            reload()
        }
    }

    @objc private func syncCoverTapped() {
        guard let item = store.selectedItem else { return }
        if let urlStr = item.sourceURL, !urlStr.isEmpty {
            MediaToolchainService.shared.extractURLMetadata(urlString: urlStr) { [weak self] meta in
                guard let self, var current = self.store.selectedItem, current.id == item.id, let meta else { return }
                var changed = false
                if current.platform == nil, let plat = meta.platform {
                    current.platform = plat
                    changed = true
                }
                if current.tags.isEmpty, !meta.tags.isEmpty {
                    current.tags = Array(meta.tags.prefix(5))
                    changed = true
                }
                if changed {
                    let success = self.store.update(item: current)
                    EditDrafts.showResult(success, store: self.store, on: self.saveFeedback)
                    self.saveFeedback.isHidden = false
                    guard success else { return }
                    self.onMutated?()
                    self.reload()
                }
            }
        }
        store.syncRemoteCover(itemID: item.id) { [weak self] _ in
            self?.onMutated?()
            self?.reload()
        }
    }

    @objc private func duplicateItemTapped() {
        guard let item = store.selectedItem else { return }
        mutateSelection { _ = self.store.duplicateItem(id: item.id) }
    }

    @objc private func deleteItemTapped() {
        guard let item = store.selectedItem else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除「\(item.title)」？"
        alert.informativeText = "将从内容队列与本地索引中移除此条目。没有单条撤销；「文件 → 从最近备份恢复整库…」也会回退其他改动。"
        alert.addButton(withTitle: "确认删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            mutateSelection { _ = self.store.deleteItem(id: item.id) }
        }
    }

    private func mutateSelection(_ mutation: @escaping () -> Void) {
        let apply = { [self] in mutation(); onMutated?(); reload() }
        if let beforeSelectionMutation { beforeSelectionMutation(apply) } else { apply() }
    }

    @objc func bindReleaseTapped() {
        guard let item = store.selectedItem else { return }
        let alert = NSAlert()
        alert.messageText = "绑定已发布视频链接 / 作品 ID"
        alert.informativeText = "绑定后，后续导入平台 CSV 或 JSON 数据包会自动精确归属到这条内容。"
        alert.addButton(withTitle: "保存绑定")
        alert.addButton(withTitle: "取消")

        let rel = store.releaseRecords(for: item.id).first
        let platField = SoftTextField(frame: NSRect(x: 0, y: 58, width: 320, height: 24))
        platField.placeholderString = "平台（如 B站 / YouTube / 抖音 / 小红书）"
        platField.stringValue = (rel?["platform"] as? String) ?? item.platform ?? "抖音"
        let pidField = SoftTextField(frame: NSRect(x: 0, y: 29, width: 320, height: 24))
        pidField.placeholderString = "平台作品 ID（如 BV号 / aweme_id / video_id）"
        pidField.stringValue = (rel?["platformPostId"] as? String) ?? ""
        let urlField = SoftTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        urlField.placeholderString = "发布链接 URL（https://...）"
        urlField.stringValue = (rel?["publishedUrl"] as? String) ?? item.sourceURL ?? ""

        let publishedAt = NSDatePicker()
        publishedAt.datePickerElements = [.yearMonthDay, .hourMinute]
        publishedAt.datePickerStyle = .textFieldAndStepper
        publishedAt.dateValue = CohortReviewEngine.parseFlexibleDate(rel?["publishedAt"] as? String) ?? Date()
        let accounts = NSPopUpButton()
        accounts.addItem(withTitle: "不新增／修改关联账号")
        for account in store.accounts.filter(\.enabled) {
            let entry = NSMenuItem(title: "\(account.platform) · \(account.brand) · \(account.displayName)", action: nil, keyEquivalent: "")
            entry.representedObject = account.id
            accounts.menu?.addItem(entry)
            if rel?["accountId"] as? String == account.id { accounts.select(entry) }
        }
        let fields = [("平台", platField), ("平台作品 ID", pidField), ("发布链接", urlField)].map { PanelUI.makeFormField(label: $0.0, control: $0.1) }
        let layout = NSStackView(views: fields + [PanelUI.makeFormField(label: "实际发布时间（本地时间）", control: publishedAt),
                                                  PanelUI.makeFormField(label: "关联账号（选填）", control: accounts)])
        layout.orientation = .vertical
        layout.alignment = .width
        layout.spacing = 8
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 280))
        PanelUI.pinFill(layout, inside: container)
        alert.accessoryView = container

        while alert.runModal() == .alertFirstButtonReturn {
            let platform = platField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let accountID = accounts.selectedItem?.representedObject as? String
            guard !platform.isEmpty, publishedAt.dateValue <= Date(),
                  accountID == nil || store.accounts.contains(where: { $0.id == accountID && $0.platform == platform }) else {
                alert.informativeText = "请填写平台和实际发布时间；所选账号必须与平台一致。"
                continue
            }
            let result = store.bindPublishedRelease(
                itemID: item.id,
                platform: platform,
                platformPostId: pidField.stringValue,
                url: urlField.stringValue,
                publishedAt: ISO8601DateFormatter().string(from: publishedAt.dateValue),
                accountID: accountID
            )
            guard result.hasPrefix("已绑定") else { alert.informativeText = result; continue }
            onMutated?()
            reload()
            return
        }
    }

    private func showExportSheet(title: String, defaultFilename: String, content: String) {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = defaultFilename
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
