import AppKit
import UniformTypeIdentifiers

@MainActor
final class AccountCSVImportPanelController: NSObject, NSWindowDelegate {
    private let store: WorkspaceStore
    private var table: DelimitedTable.Table?
    private var reading = UUID()
    private var readingTimer: Timer?
    private var fileName: String = ""
    private var headers: [String] = []
    private var currentPreview: AccountCSVImportPreview?

    let panel: NSWindow
    private let accountPopup = SoftPopupButton()
    private let fileBtn: NSButton
    private let fileLabel = PanelUI.makeCaption("未选择 CSV 文件", size: 12)
    private let savedMappingPopup = SoftPopupButton()
    private let mappingNameField = SoftTextField()
    private let saveMappingBtn: NSButton

    private let datePopup = SoftPopupButton()
    private let followersPopup = SoftPopupButton()
    private let viewsPopup = SoftPopupButton()
    private let likesPopup = SoftPopupButton()
    private let worksPopup = SoftPopupButton()

    private let previewBtn: NSButton
    private let commitBtn: NSButton
    private let cancelBtn: NSButton
    private let previewScroll: NSScrollView
    private let previewTextView: NSTextView
    private var importedSuccess = false
    private let options = NSStackView()
    private let disclosure = NSButton(checkboxWithTitle: "调整列对应与模板", target: nil, action: nil)

    init(store: WorkspaceStore) {
        self.store = store
        self.panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        self.fileBtn = QuietButton(title: "选择 CSV 文件…", target: nil, action: nil)
        self.saveMappingBtn = QuietButton(title: "保存映射为模板", target: nil, action: nil)
        self.previewBtn = QuietButton(title: "生成导入预览", target: nil, action: nil)
        self.commitBtn = AccentButton(title: "确认写入", target: nil, action: nil)
        self.cancelBtn = QuietButton(title: "取消", target: nil, action: nil)
        (self.previewScroll, self.previewTextView) = PanelUI.makeTextView(editable: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        buildUI()
    }

    @MainActor
    func runModal(over parentWindow: NSWindow?) -> Bool {
        panel.title = "导入账号数据"
        if let parentWindow {
            panel.center()
            let frame = parentWindow.frame
            panel.setFrameOrigin(NSPoint(
                x: frame.midX - panel.frame.width / 2,
                y: frame.midY - panel.frame.height / 2
            ))
        } else {
            panel.center()
        }
        NSApp.runModal(for: panel)
        return importedSuccess
    }

    func windowWillClose(_ notification: Notification) {
        reading = UUID()
        readingTimer?.invalidate()
        NSApp.stopModal()
    }

    private func buildUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 560))
        panel.contentView = root

        fileBtn.target = self
        fileBtn.action = #selector(chooseFileTapped)
        saveMappingBtn.target = self
        saveMappingBtn.action = #selector(saveMappingTapped)
        previewBtn.target = self
        previewBtn.action = #selector(previewTapped)
        commitBtn.target = self
        commitBtn.action = #selector(commitTapped)
        cancelBtn.target = self
        cancelBtn.action = #selector(cancelTapped)

        accountPopup.target = self
        accountPopup.action = #selector(accountChanged)
        savedMappingPopup.target = self
        savedMappingPopup.action = #selector(savedMappingChanged)

        mappingNameField.placeholderString = "映射模板名（如 B站创作者后台）"
        commitBtn.isEnabled = false
        previewTextView.string = "选择账号和文件即可预览；确认前不会写入数据。"
        disclosure.target = self
        disclosure.action = #selector(toggleOptions)
        for popup in [datePopup, followersPopup, viewsPopup, likesPopup, worksPopup] {
            popup.target = self
            popup.action = #selector(columnChanged)
        }

        for acc in store.accounts {
            accountPopup.addItem(withTitle: "\(acc.brand) · \(acc.platform)（\(acc.displayName)）")
            accountPopup.lastItem?.representedObject = acc.id
        }
        if let selectedID = store.selectedAccountID,
           let idx = store.accounts.firstIndex(where: { $0.id == selectedID }) {
            accountPopup.selectItem(at: idx)
        }

        let topRow = NSStackView(views: [
            PanelUI.makeFormField(label: "目标账号", control: accountPopup),
        ])
        topRow.orientation = .horizontal
        topRow.distribution = .fillEqually
        topRow.spacing = 10

        let fileRow = NSStackView(views: [fileBtn, fileLabel, NSView()])
        fileRow.orientation = .horizontal
        fileRow.alignment = .centerY
        fileRow.spacing = 10

        let mapRow1 = NSStackView(views: [
            PanelUI.makeFormField(label: "日期列*", control: datePopup),
            PanelUI.makeFormField(label: "粉丝数列*", control: followersPopup),
            PanelUI.makeFormField(label: "累计播放列（可选）", control: viewsPopup),
        ])
        mapRow1.orientation = .horizontal
        mapRow1.distribution = .fillEqually
        mapRow1.spacing = 10

        let mapRow2 = NSStackView(views: [
            PanelUI.makeFormField(label: "累计获赞列（可选）", control: likesPopup),
            PanelUI.makeFormField(label: "作品数列（可选）", control: worksPopup),
            PanelUI.makeFormField(label: "模板名称（保存复用）", control: mappingNameField),
        ])
        mapRow2.orientation = .horizontal
        mapRow2.distribution = .fillEqually
        mapRow2.spacing = 10

        options.orientation = .vertical
        options.alignment = .leading
        for row in [PanelUI.makeFormField(label: "已保存的模板", control: savedMappingPopup), mapRow1, mapRow2, NSStackView(views: [saveMappingBtn, previewBtn])] {
            options.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: options.widthAnchor).isActive = true
        }
        options.isHidden = true
        let btnRow = NSStackView(views: [NSView(), cancelBtn, commitBtn])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 8

        let col = NSStackView(views: [topRow, fileRow, disclosure, options, previewScroll, btnRow])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 10
        [topRow, fileRow, options, previewScroll, btnRow].forEach {
            $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        }
        previewScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true

        PanelUI.pin(col, inside: root, insets: NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        reloadSavedMappingsForSelectedAccount()
        reloadColumnDropdowns(headers: [])
    }

    private func selectedAccount() -> AccountRecord? {
        guard let id = accountPopup.selectedItem?.representedObject as? String else { return nil }
        return store.account(byID: id)
    }

    private func reloadSavedMappingsForSelectedAccount() {
        savedMappingPopup.removeAllItems()
        savedMappingPopup.addItem(withTitle: "（不套用已保存映射）")
        guard let acc = selectedAccount() else { return }
        let list = store.accountCSVMappings(forPlatform: acc.platform)
        for item in list {
            savedMappingPopup.addItem(withTitle: "[\(item.platform)] \(item.name)")
            savedMappingPopup.lastItem?.representedObject = item.name
        }
        if let first = list.first {
            savedMappingPopup.selectItem(at: 1)
            mappingNameField.stringValue = first.name
            applyMappingSelection(first)
        } else {
            mappingNameField.stringValue = "\(acc.platform)默认映射"
        }
    }

    private func reloadColumnDropdowns(headers: [String]) {
        self.headers = headers
        for popup in [datePopup, followersPopup] {
            popup.removeAllItems()
            if headers.isEmpty {
                popup.addItem(withTitle: "请先选择 CSV 文件")
            } else {
                popup.addItem(withTitle: "请选择列")
                headers.forEach { popup.addItem(withTitle: $0) }
            }
        }
        for popup in [viewsPopup, likesPopup, worksPopup] {
            popup.removeAllItems()
            popup.addItem(withTitle: "（不导入）")
            headers.forEach { popup.addItem(withTitle: $0) }
        }
        for (popup, aliases) in [(datePopup, ["date", "日期", "统计日期", "快照日期"]), (followersPopup, ["followers", "粉丝数", "粉丝总数", "累计粉丝数"]), (viewsPopup, ["views", "累计播放", "累计播放量"]), (likesPopup, ["likes", "累计获赞", "累计获赞数"]), (worksPopup, ["works", "作品数", "作品数量"])] {
            let matches = headers.filter { aliases.contains($0.lowercased()) }
            if matches.count == 1 { popup.selectItem(withTitle: matches[0]) }
        }
        if let name = savedMappingPopup.selectedItem?.representedObject as? String,
           let acc = selectedAccount(),
           let saved = store.accountCSVMapping(named: name, platform: acc.platform) {
            applyMappingSelection(saved)
        }
    }

    private func applyMappingSelection(_ mapping: AccountCSVColumnMapping) {
        guard !headers.isEmpty else { return }
        if headers.contains(mapping.dateColumn) { datePopup.selectItem(withTitle: mapping.dateColumn) }
        if headers.contains(mapping.followersColumn) { followersPopup.selectItem(withTitle: mapping.followersColumn) }
        if !mapping.viewsColumn.isEmpty, headers.contains(mapping.viewsColumn) {
            viewsPopup.selectItem(withTitle: mapping.viewsColumn)
        } else {
            viewsPopup.selectItem(at: 0)
        }
        if !mapping.likesColumn.isEmpty, headers.contains(mapping.likesColumn) {
            likesPopup.selectItem(withTitle: mapping.likesColumn)
        } else {
            likesPopup.selectItem(at: 0)
        }
        if !mapping.worksColumn.isEmpty, headers.contains(mapping.worksColumn) {
            worksPopup.selectItem(withTitle: mapping.worksColumn)
        } else {
            worksPopup.selectItem(at: 0)
        }
    }

    private func currentMapping() -> AccountCSVColumnMapping? {
        guard let acc = selectedAccount(), datePopup.indexOfSelectedItem > 0, followersPopup.indexOfSelectedItem > 0 else { return nil }
        let viewsCol = viewsPopup.indexOfSelectedItem > 0 ? (viewsPopup.titleOfSelectedItem ?? "") : ""
        let likesCol = likesPopup.indexOfSelectedItem > 0 ? (likesPopup.titleOfSelectedItem ?? "") : ""
        let worksCol = worksPopup.indexOfSelectedItem > 0 ? (worksPopup.titleOfSelectedItem ?? "") : ""
        let name = mappingNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return AccountCSVColumnMapping(
            name: name.isEmpty ? "\(acc.platform)默认映射" : name,
            platform: acc.platform,
            dateColumn: datePopup.titleOfSelectedItem ?? "",
            followersColumn: followersPopup.titleOfSelectedItem ?? "",
            viewsColumn: viewsCol,
            likesColumn: likesCol,
            worksColumn: worksCol
        )
    }

    @objc private func accountChanged() {
        currentPreview = nil
        commitBtn.isEnabled = false
        reloadSavedMappingsForSelectedAccount()
        reloadColumnDropdowns(headers: headers)
        if table != nil { previewTapped() }
    }

    @objc private func toggleOptions() { options.isHidden = disclosure.state != .on }
    @objc private func columnChanged() { previewTapped() }

    @objc private func savedMappingChanged() {
        reloadColumnDropdowns(headers: headers)
        if table != nil { previewTapped() }
        guard let acc = selectedAccount(),
              let name = savedMappingPopup.selectedItem?.representedObject as? String,
              let saved = store.accountCSVMapping(named: name, platform: acc.platform) else { return }
        mappingNameField.stringValue = saved.name
        applyMappingSelection(saved)
    }

    @objc private func chooseFileTapped() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard openPanel.runModal() == .OK, let url = openPanel.url else { return }
        loadCSV(at: url)
    }

    func loadCSV(at url: URL) {
        let token = UUID()
        reading = token
        readingTimer?.invalidate()
        currentPreview = nil
        commitBtn.isEnabled = false
        table = nil
        reloadColumnDropdowns(headers: [])
        fileLabel.stringValue = url.lastPathComponent
        previewTextView.string = ""
        readingTimer = LocalFileRead.perform({ Result { try LocalFileRead.csv(url) } }, loading: { [weak self] in
            guard self?.reading == token else { return }
            self?.previewTextView.string = "正在读取…"
        }, completion: { [weak self] result in
            guard let self, self.reading == token else { return }
            self.previewTextView.string = ""
            switch result {
            case .failure(let error): self.previewTextView.string = "读取失败：\(error.localizedDescription)"
            case .success(let parsed):
                guard !parsed.headers.isEmpty else { self.previewTextView.string = "文件为空，请选择带表头的账号数据文件。"; return }
                self.table = parsed
                self.fileName = url.lastPathComponent
                self.reloadColumnDropdowns(headers: parsed.headers)
                self.previewTapped()
            }
        })
    }

    @objc private func saveMappingTapped() {
        guard let mapping = currentMapping() else {
            previewTextView.string = "请先选择账号和 CSV 文件后再保存列映射。"
            return
        }
        switch store.saveAccountCSVMapping(mapping) {
        case .success(let saved):
            reloadSavedMappingsForSelectedAccount()
            if let idx = store.accountCSVMappings(forPlatform: saved.platform).firstIndex(where: { $0.name == saved.name }) {
                savedMappingPopup.selectItem(at: idx + 1)
            }
            savedMappingChanged()
            previewTextView.string = "已保存模板「\(saved.name)」。\n" + previewTextView.string
        case .failure(let err):
            previewTextView.string = "保存映射失败：\(err.localizedDescription)"
        }
    }

    @objc private func previewTapped() {
        currentPreview = nil
        commitBtn.isEnabled = false
        guard let table else { return }
        let token = UUID()
        reading = token
        readingTimer?.invalidate()
        guard let acc = selectedAccount(), let mapping = currentMapping() else {
            disclosure.state = .on
            toggleOptions()
            previewTextView.string = selectedAccount() == nil ? "请先在账号看板创建一个账号。" : "请选择文件，并指定日期列和粉丝数列。"
            return
        }
        let snapshots = store.accountSnapshots
        let name = fileName
        readingTimer = LocalFileRead.perform({
            WorkspaceStore.makeAccountCSVPreview(table, account: acc, snapshots: snapshots, mapping: mapping, fileName: name)
                .map { ($0, Self.formatPreviewReport($0)) }
        }, loading: { [weak self] in
            guard self?.reading == token else { return }
            self?.previewTextView.string = "正在读取…"
        }, completion: { [weak self] result in
            guard let self, self.reading == token else { return }
            switch result {
            case .failure(let error): self.previewTextView.string = "预览失败：\(error.localizedDescription)"
            case .success(let (preview, text)):
                self.currentPreview = preview
                self.commitBtn.isEnabled = !preview.willInsert.isEmpty || !preview.willOverwrite.isEmpty
                self.previewTextView.string = "写入账号：\(acc.displayName) · 日期：\(mapping.dateColumn) · 粉丝：\(mapping.followersColumn)\n" + text
            }
        })
    }

    @objc private func commitTapped() {
        guard let preview = currentPreview else { return }
        switch store.commitAccountCSVImport(preview) {
        case .success:
            importedSuccess = true
            panel.close()
        case .failure(let err):
            previewTextView.string = "写入失败：\(err.localizedDescription)"
        }
    }

    @objc private func cancelTapped() {
        importedSuccess = false
        panel.close()
    }

    nonisolated static func formatPreviewReport(_ preview: AccountCSVImportPreview) -> String {
        var lines: [String] = []
        lines.append("导入预览（文件：\(preview.fileName) · 平台：\(preview.platform)）")
        lines.append("将新增：\(preview.willInsert.count) 天 · 将覆盖：\(preview.willOverwrite.count) 天 · 将跳过异常行：\(preview.invalidRows.count) 行")
        lines.append("")
        if !preview.willInsert.isEmpty {
            lines.append("【新增日期】")
            for r in preview.willInsert.prefix(30) {
                lines.append("  + 第 \(r.lineNumber) 行 \(r.date)：粉丝 \(ChineseNumberParser.format(r.followers))")
            }
            lines.append("")
        }
        if !preview.willOverwrite.isEmpty {
            lines.append("【覆盖已有日期（将保留原值备注）】")
            for r in preview.willOverwrite.prefix(30) {
                let oldText = r.existingFollowers.map(ChineseNumberParser.format) ?? "?"
                lines.append("  ~ 第 \(r.lineNumber) 行 \(r.date)：粉丝 \(oldText) -> \(ChineseNumberParser.format(r.followers))")
            }
            lines.append("")
        }
        if !preview.invalidRows.isEmpty {
            lines.append("【跳过异常行】")
            for bad in preview.invalidRows.prefix(30) {
                lines.append("  ! 第 \(bad.lineNumber) 行跳过：\(bad.reason)（内容：\(bad.rawSummary.prefix(160))）")
            }
        }
        if max(preview.willInsert.count, preview.willOverwrite.count, preview.invalidRows.count) > 30 {
            lines.append("每类最多预览 30 行；确认写入仍处理全部有效行。")
        }
        return lines.joined(separator: "\n")
    }
}

extension AccountsWorkspaceView {
    @objc func importAccountCSVTapped() {
        let controller = AccountCSVImportPanelController(store: store)
        if controller.runModal(over: window) {
            reload()
            onMutated?()
        }
    }
}
