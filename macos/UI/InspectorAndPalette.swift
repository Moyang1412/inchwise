import AppKit

// MARK: - Collapsible Right Inspector (⌘I)

final class InspectorPanelView: ThemedPaneBackgroundView {
    private let store: WorkspaceStore
    var onMutated: (() -> Void)?

    private let stackScroll: NSScrollView
    private let stack: NSStackView

    let titleField = SoftTextField()
    let statusPopup = SoftPopupButton()
    let platformPopup = SoftPopupButton()
    let tagsField = SoftTextField()
    let enableScheduleCheck = NSButton(checkboxWithTitle: "启用排期", target: nil, action: nil)
    let schedulePicker = NSDatePicker()
    private let schedStatusBadge = PillBadgeView(text: "未排期", tint: .secondaryLabelColor)
    private let coverPreview = CoverThumbnailView()
    private let assetsSummaryLabel = PanelUI.makeCaption("")
    private let provenanceLabel = PanelUI.makeCaption("", size: 10.5)
    private let receiptsLabel = PanelUI.makeCaption("", size: 10.5)

    private var lastLoadedItemID: String?
    private var scheduleDirty = false
    private var itemControls: [NSControl] = []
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

        // Card 1: Core Attributes
        let attrCard = PanelUI.makeCard(radius: 10)
        titleField.placeholderString = "条目标题"
        for st in statusOptions {
            statusPopup.addItem(withTitle: "\(PanelUI.statusPresentation(st).label) (\(st))")
        }
        platformPopup.addItems(withTitles: ["未指定"] + PlatformSpecRegistry.supportedPlatforms)
        tagsField.placeholderString = "标签（逗号分隔）"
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

        let expMdBtn = PanelUI.makeActionButton("导出 MD", target: self, action: #selector(exportMdTapped))
        let expJsonBtn = PanelUI.makeActionButton("导出 JSON", target: self, action: #selector(exportJsonTapped))
        let expRow = NSStackView(views: [expMdBtn, expJsonBtn])
        expRow.orientation = .horizontal
        expRow.distribution = .fillEqually
        expRow.spacing = 6
        let bindBtn = PanelUI.makeActionButton("绑定发布链接/ID…", target: self, action: #selector(bindReleaseTapped))
        let dupBtn = PanelUI.makeActionButton("复制条目", target: self, action: #selector(duplicateItemTapped))
        let delBtn = PanelUI.makeActionButton("删除条目…", target: self, action: #selector(deleteItemTapped))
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

        // Card 3: Low-emphasis Technical Provenance
        let provCard = PanelUI.makeCard(radius: 10, borderAlpha: 0.25)
        provenanceLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        provenanceLabel.textColor = .tertiaryLabelColor
        receiptsLabel.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        receiptsLabel.textColor = .tertiaryLabelColor
        let provCol = NSStackView(views: [
            PanelUI.makeCaption("内核版本与提交溯源", size: 11.5),
            provenanceLabel,
            receiptsLabel,
        ])
        provCol.orientation = .vertical
        provCol.alignment = .leading
        provCol.spacing = 6
        provenanceLabel.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        receiptsLabel.widthAnchor.constraint(equalTo: provCol.widthAnchor).isActive = true
        PanelUI.pin(provCol, inside: provCard, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        PanelUI.addFullWidthRow(provCard, to: stack)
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

        guard let item = store.selectedItem else {
            lastLoadedItemID = nil
            scheduleDirty = false
            titleField.stringValue = ""
            tagsField.stringValue = ""
            enableScheduleCheck.state = .off
            schedulePicker.isEnabled = false
            schedStatusBadge.update(text: "未选中", tint: .secondaryLabelColor)
            coverPreview.configureEmpty()
            assetsSummaryLabel.stringValue = "未选中条目 · 请先在左侧选择或新建内容"
            provenanceLabel.stringValue = "state: \(store.snapshot.stateID)\nrev: r\(store.snapshot.revision) | \(store.snapshot.hash.prefix(18))…"
            itemControls.forEach { $0.isEnabled = false }
            return
        }
        itemControls.forEach { $0.isEnabled = true }
        let itemSwitched = (lastLoadedItemID != item.id)
        if itemSwitched { scheduleDirty = false }
        lastLoadedItemID = item.id

        if itemSwitched || !PanelUI.isEditing(titleField) {
            titleField.stringValue = item.title
        }
        if let idx = statusOptions.firstIndex(of: item.status) {
            statusPopup.selectItem(at: idx)
        }
        if let plat = item.platform, PlatformSpecRegistry.supportedPlatforms.contains(plat) {
            platformPopup.selectItem(withTitle: plat)
        } else {
            platformPopup.selectItem(at: 0)
        }
        if itemSwitched || !PanelUI.isEditing(tagsField) {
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
        let firstHash = (assets.first?["sha256"] as? String)?.prefix(12) ?? "-"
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
        assetsSummaryLabel.stringValue = "关联素材 \(assets.count) 个 (\(store.formatBytes(item.totalBytes)))\n首素材摘要: \(firstHash)\n目录: \(item.sourceDirectory ?? "工作台内置")\n\(bindLine)"

        provenanceLabel.stringValue = "id: \(item.id)\nobjectRev: r\(item.objectRevision) | storeRev: r\(store.snapshot.revision)\nhash: \(store.snapshot.hash.prefix(20))…\n语速估算: \(item.estimatedDurationSeconds)s @ \(item.wordsPerMinute) 字/分"
    }

    func commitPendingEdits() {
        guard let targetID = lastLoadedItemID,
              var item = store.items.first(where: { $0.id == targetID }) else { return }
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
            return
        }
        item.title = newTitle
        item.status = newStatus
        item.platform = newPlatform
        item.tags = newTags
        item.scheduledAt = nextScheduledAt
        scheduleDirty = false
        store.update(item: item)
    }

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
        scheduleDirty = false
        store.update(item: item)
        onMutated?()
        reload()
    }

    @objc private func clearScheduleTapped() {
        guard var item = store.selectedItem else { return }
        scheduleDirty = false
        enableScheduleCheck.state = .off
        schedulePicker.isEnabled = false
        item.scheduledAt = nil
        store.update(item: item)
        onMutated?()
        reload()
    }

    @objc private func exportMdTapped() {
        showExportSheet(title: "Markdown 交接导出", content: store.exportHandoffText(target: "md", itemID: store.selectedID))
    }

    @objc private func exportJsonTapped() {
        showExportSheet(title: "JSON Handoff 导出", content: store.exportHandoffText(target: "json", itemID: store.selectedID))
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
                    self.store.update(item: current)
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
        _ = store.duplicateItem(id: item.id)
        onMutated?()
        reload()
    }

    @objc private func deleteItemTapped() {
        guard let item = store.selectedItem else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除「\(item.title)」？"
        alert.informativeText = "将从内容队列与本地 episodes 索引中移除此条目；你可以通过侧边栏「恢复最近快照」撤销。"
        alert.addButton(withTitle: "确认删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            _ = store.deleteItem(id: item.id)
            onMutated?()
            reload()
        }
    }

    @objc private func bindReleaseTapped() {
        guard let item = store.selectedItem else { return }
        let alert = NSAlert()
        alert.messageText = "绑定已发布视频链接 / 作品 ID"
        alert.informativeText = "绑定后，后续导入平台 CSV 或 JSON 数据包会自动精确归属到这条内容。"
        alert.addButton(withTitle: "保存绑定")
        alert.addButton(withTitle: "取消")

        let rel = store.releaseRecords(for: item.id).first
        let platField = SoftTextField(frame: NSRect(x: 0, y: 58, width: 320, height: 24))
        platField.placeholderString = "平台（如 B站 / 抖音 / TikTok / 小红书）"
        platField.stringValue = (rel?["platform"] as? String) ?? item.platform ?? "TikTok"
        let pidField = SoftTextField(frame: NSRect(x: 0, y: 29, width: 320, height: 24))
        pidField.placeholderString = "平台作品 ID（如 BV号 / aweme_id / video_id）"
        pidField.stringValue = (rel?["platformPostId"] as? String) ?? ""
        let urlField = SoftTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        urlField.placeholderString = "发布链接 URL（https://...）"
        urlField.stringValue = (rel?["publishedUrl"] as? String) ?? item.sourceURL ?? ""

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 86))
        container.addSubview(platField)
        container.addSubview(pidField)
        container.addSubview(urlField)
        alert.accessoryView = container

        if alert.runModal() == .alertFirstButtonReturn {
            _ = store.bindPublishedRelease(
                itemID: item.id,
                platform: platField.stringValue,
                platformPostId: pidField.stringValue,
                url: urlField.stringValue
            )
            onMutated?()
            reload()
        }
    }

    private func showExportSheet(title: String, content: String) {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = title.contains("JSON") ? "handoff.json" : "script.md"
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Command Palette (⌘K)

struct PaletteAction {
    let title: String
    let subtitle: String
    let shortcut: String
    let run: () -> Void
}

final class CommandPaletteController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private var allActions: [PaletteAction] = []
    private var filtered: [PaletteAction] = []

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "命令面板 (⌘K)"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.center()
        super.init(window: panel)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        searchField.placeholderString = "输入动作、工作区或内容标题… (Enter 执行)"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        col.title = "命令"
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(executeSelected)

        let scroll = NSScrollView()
        PanelUI.configureScrollView(scroll)
        scroll.documentView = tableView
        scroll.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(searchField)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    func present(over parentWindow: NSWindow?, actions: [PaletteAction]) {
        self.allActions = actions
        self.filtered = actions
        searchField.stringValue = ""
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        if let parentWindow, let win = window {
            let pf = parentWindow.frame
            win.setFrameOrigin(NSPoint(x: pf.midX - win.frame.width / 2, y: pf.midY - win.frame.height / 2 + 60))
        }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func controlTextDidChange(_ obj: Notification) {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? allActions : allActions.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { executeSelected(); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { window?.close(); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let next = min(filtered.count - 1, max(0, tableView.selectedRow + 1))
            if next >= 0 { tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false) }
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let prev = max(0, tableView.selectedRow - 1)
            if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false) }
            return true
        }
        return false
    }

    @objc private func executeSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let action = filtered[row]
        window?.close()
        action.run()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let action = filtered[row]
        let cell = NSTableCellView()
        let title = NSTextField(labelWithString: action.title)
        title.font = .systemFont(ofSize: 12.5, weight: .medium)
        let sub = NSTextField(labelWithString: action.subtitle)
        sub.font = .systemFont(ofSize: 10.5)
        sub.textColor = .secondaryLabelColor
        let sc = NSTextField(labelWithString: action.shortcut)
        sc.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        sc.textColor = .tertiaryLabelColor
        sc.alignment = .right
        sc.setContentHuggingPriority(.required, for: .horizontal)

        let left = NSStackView(views: [title, sub])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 1
        let rowStack = NSStackView(views: [left, NSView(), sc])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        PanelUI.pin(rowStack, inside: cell, insets: NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8))
        return cell
    }
}
