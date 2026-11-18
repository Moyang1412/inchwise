import AppKit

final class AccountsWorkspaceView: NSView {
    let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var onAddPlatform: (() -> Void)?

    let headerCard = PanelUI.makeCard(radius: 12)
    let headerActionsStack = NSStackView()
    let leftListScroll: NSScrollView
    let leftListStack: NSStackView
    private var accountSelectionButtons: [String: NSButton] = [:]
    let rightScroll: NSScrollView
    let rightStack: NSStackView

    let brandSummaryHost = NSStackView()
    let pendingReviewHost = NSStackView()
    let detailHeaderCard = PanelUI.makeCard(radius: 12)
    let detailTitleLabel = PanelUI.makeSectionTitle("请选择账号", size: 15)
    let detailSubtitleLabel = PanelUI.makeCaption("支持 1.2万 / 12,345 / 1.2w 格式；解析失败不会写入 0", size: 11.5)
    let accountManagement = NSStackView()

    let manualFormCard = PanelUI.makeCard(radius: 12)
    let accountPopup = SoftPopupButton()
    let dateField = SoftTextField()
    let followersField = SoftTextField()
    let viewsField = SoftTextField()
    let likesField = SoftTextField()
    let worksField = SoftTextField()
    let formErrorLabel = NSTextField(labelWithString: "")
    let editingNoteLabel = PanelUI.makeCaption("", size: 11)
    let submitButton: NSButton
    let trendChartView = AccountTrendChartView()
    var editingSnapshotID: String?

    let chartHost = NSStackView()
    let snapshotsHost = NSStackView()
    let sidecarHost = NSStackView()
    let sidecarStatusLabel = PanelUI.makeCaption("", size: 11)
    var sidecarExpanded = false
    weak var sidecarDetails: NSStackView?

    init(store: WorkspaceStore) {
        self.store = store
        (leftListScroll, leftListStack) = PanelUI.makeScrollStack(spacing: 8)
        (rightScroll, rightStack) = PanelUI.makeScrollStack(spacing: 12)
        self.submitButton = AccentButton(title: "录入快照", target: nil, action: nil)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        configureHeaderCard()
        configureManualFormCard()
        configureRightStack()

        headerCard.translatesAutoresizingMaskIntoConstraints = false
        leftListScroll.translatesAutoresizingMaskIntoConstraints = false
        rightScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerCard)
        addSubview(leftListScroll)
        addSubview(rightScroll)

        NSLayoutConstraint.activate([
            headerCard.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            headerCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            headerCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            leftListScroll.topAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: 10),
            leftListScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            leftListScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            leftListScroll.widthAnchor.constraint(equalToConstant: 268),

            rightScroll.topAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: 10),
            rightScroll.leadingAnchor.constraint(equalTo: leftListScroll.trailingAnchor, constant: 12),
            rightScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            rightScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])

        reload()
    }

    private func configureHeaderCard() {
        let titleLabel = PanelUI.makeSectionTitle("分账号数据与台账", size: 15)
        let subLabel = PanelUI.makeCaption("管理已有档案与历史快照；新增账号只需名称或主页链接。", size: 11.5)
        let titleCol = NSStackView(views: [titleLabel, subLabel])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2
        titleCol.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        let addAccountBtn = PanelUI.makeActionButton("新增账号…", target: self, action: #selector(addAccountTapped))
        addAccountBtn.controlSize = .small
        headerActionsStack.orientation = .horizontal
        headerActionsStack.alignment = .centerY
        headerActionsStack.spacing = 8
        headerActionsStack.addArrangedSubview(addAccountBtn)
        headerActionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let row = NSStackView(views: [titleCol, spacer, headerActionsStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        PanelUI.pin(row, inside: headerCard, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
    }

    private func configureManualFormCard() {
        let formTitle = PanelUI.makeSectionTitle("手动录入单日快照", size: 13.5)

        dateField.placeholderString = "YYYY-MM-DD（如 2026-11-14）"
        dateField.stringValue = Self.todayDateString()
        followersField.placeholderString = "必填：如 1.2万 / 12,345 / 1.2w"
        viewsField.placeholderString = "选填：累计播放/阅读"
        likesField.placeholderString = "选填：累计获赞"
        worksField.placeholderString = "选填：作品数"

        accountPopup.target = self
        accountPopup.action = #selector(accountPopupChanged)
        accountPopup.lineBreakMode = .byTruncatingTail
        accountPopup.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        for field in [dateField, followersField, viewsField, likesField, worksField] {
            field.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        }

        let row1 = NSStackView(views: [
            PanelUI.makeFormField(label: "目标账号", control: accountPopup),
            PanelUI.makeFormField(label: "快照日期*", control: dateField),
            PanelUI.makeFormField(label: "粉丝数*（必填）", control: followersField),
        ])
        row1.orientation = .horizontal
        row1.distribution = .fillEqually
        row1.alignment = .top
        row1.spacing = 10

        let row2 = NSStackView(views: [
            PanelUI.makeFormField(label: "累计播放/阅读", control: viewsField),
            PanelUI.makeFormField(label: "累计获赞", control: likesField),
            PanelUI.makeFormField(label: "作品数", control: worksField),
        ])
        row2.orientation = .horizontal
        row2.distribution = .fillEqually
        row2.alignment = .top
        row2.spacing = 10

        submitButton.target = self
        submitButton.action = #selector(recordSnapshotTapped)
        let clearBtn = PanelUI.makeActionButton("清空数值", target: self, action: #selector(clearFormTapped))

        formErrorLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        formErrorLabel.textColor = ThemeTokens.brandCoral
        formErrorLabel.lineBreakMode = .byWordWrapping
        formErrorLabel.maximumNumberOfLines = 2
        formErrorLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        formErrorLabel.isHidden = true

        editingNoteLabel.isHidden = true

        let btnRow = NSStackView(views: [submitButton, clearBtn, formErrorLabel, NSView()])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 10

        let formCol = NSStackView(views: [formTitle, row1, row2, editingNoteLabel, btnRow])
        formCol.orientation = .vertical
        formCol.alignment = .leading
        formCol.spacing = 10
        [row1, row2, editingNoteLabel, btnRow].forEach { $0.widthAnchor.constraint(equalTo: formCol.widthAnchor).isActive = true }
        PanelUI.pin(formCol, inside: manualFormCard, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
    }

    private func configureRightStack() {
        for host in [brandSummaryHost, pendingReviewHost, sidecarHost, chartHost, snapshotsHost] {
            host.orientation = .vertical
            host.alignment = .leading
            host.spacing = 8
        }

        detailTitleLabel.lineBreakMode = .byTruncatingTail
        detailTitleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        accountManagement.orientation = .horizontal
        accountManagement.alignment = .centerY
        accountManagement.spacing = 6
        let detailCol = NSStackView(views: [detailTitleLabel, detailSubtitleLabel, accountManagement])
        detailCol.orientation = .vertical
        detailCol.alignment = .leading
        detailCol.spacing = 3
        PanelUI.pin(detailCol, inside: detailHeaderCard, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))

        PanelUI.addFullWidthRow(brandSummaryHost, to: rightStack)
        PanelUI.addFullWidthRow(pendingReviewHost, to: rightStack)
        PanelUI.addFullWidthRow(detailHeaderCard, to: rightStack)
        PanelUI.addFullWidthRow(chartHost, to: rightStack)
        PanelUI.addFullWidthRow(sidecarHost, to: rightStack)
        PanelUI.addFullWidthRow(snapshotsHost, to: rightStack)
    }

    func reload() {
        reloadAccountPopup()
        reloadAccountList()
        reloadBrandSummaryCards()
        reloadPendingReviewSection()
        buildSidecarControlSection()
        reloadDetailHeader()
        reloadChartAndSnapshotsTable()
        let hasAccounts = !store.accounts.isEmpty
        submitButton.isEnabled = hasAccounts
        followersField.isEnabled = hasAccounts
        dateField.isEnabled = hasAccounts
        viewsField.isEnabled = hasAccounts
        likesField.isEnabled = hasAccounts
        worksField.isEnabled = hasAccounts
    }

    private func reloadAccountPopup() {
        accountPopup.removeAllItems()
        for acc in store.accounts {
            let statusTag = acc.enabled ? "" : "（已停用）"
            accountPopup.addItem(withTitle: "\(acc.brand) · \(acc.platform)（\(acc.displayName)）\(statusTag)")
            accountPopup.lastItem?.representedObject = acc.id
        }
        if let selectedID = store.selectedAccountID,
           let idx = store.accounts.firstIndex(where: { $0.id == selectedID }) {
            accountPopup.selectItem(at: idx)
        }
    }

    private func reloadAccountList() {
        let focusedID = accountSelectionButtons.first(where: { $0.value === window?.firstResponder })?.key
        accountSelectionButtons.removeAll()
        leftListStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !store.accounts.isEmpty else {
            let empty = PanelUI.makeEmptyState(
                symbol: "person.crop.circle.badge.plus",
                title: "还没有配置账号",
                subtitle: "点击上方「新增账号…」创建品牌与平台账号。",
                actionTitle: "新增账号…",
                target: self,
                action: #selector(addAccountTapped)
            )
            PanelUI.addFullWidthRow(empty, to: leftListStack)
            return
        }

        var brandOrder: [String] = []
        for acc in store.accounts where !brandOrder.contains(acc.brand) {
            brandOrder.append(acc.brand)
        }
        for brand in brandOrder {
            let groupAccounts = store.accounts.filter { $0.brand == brand }
            let hdr = PanelUI.makeSectionTitle("\(brand)（\(groupAccounts.count)）", size: 12.5)
            leftListStack.addArrangedSubview(hdr)
            for acc in groupAccounts {
                PanelUI.addFullWidthRow(makeAccountCard(acc), to: leftListStack)
            }
        }
        if let focusedID, let button = accountSelectionButtons[focusedID] {
            window?.makeFirstResponder(button)
        }
    }

    private func makeAccountCard(_ acc: AccountRecord) -> NSView {
        let card = PanelUI.makeCard(radius: 10)
        let isSelected = (store.selectedAccountID == acc.id)
        card.isSelectedCard = isSelected

        let platBadge = PillBadgeView(text: acc.platform, tint: PanelUI.platformColor(acc.platform))
        let nameLbl = NSTextField(labelWithString: acc.displayName)
        nameLbl.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLbl.lineBreakMode = .byTruncatingTail
        nameLbl.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let statusBadge = PillBadgeView(
            text: acc.enabled ? "启用" : "停用",
            tint: acc.enabled ? .systemGreen : .secondaryLabelColor
        )
        let topRow = NSStackView(views: [platBadge, nameLbl, NSView(), statusBadge])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6

        var subParts: [String] = []
        if !acc.notes.isEmpty { subParts.append(acc.notes) }
        if !acc.url.isEmpty { subParts.append(acc.url) }
        let snapCount = store.accountSnapshots.filter { $0.accountId == acc.id && $0.status == AccountSnapshotStatus.active.rawValue }.count
        subParts.append("\(snapCount) 条生效快照")
        let subLbl = PanelUI.makeCaption(subParts.joined(separator: " · "), size: 11)
        subLbl.maximumNumberOfLines = 2

        let selectBtn = PanelUI.makeActionButton(isSelected ? "正在查看" : "查看数据", target: self, action: #selector(selectAccountTapped(_:)))
        selectBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        accountSelectionButtons[acc.id] = selectBtn
        selectBtn.setAccessibilityLabel("\(selectBtn.title)：\(acc.displayName)")
        selectBtn.controlSize = .small
        let btnRow = NSStackView(views: [selectBtn, NSView()])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        let col = NSStackView(views: [topRow, subLbl, btnRow])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 6
        [topRow, subLbl, btnRow].forEach { $0.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true }
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 9, left: 11, bottom: 9, right: 11))
        return card
    }

    private func reloadAccountManagement(_ acc: AccountRecord) {
        let toggleBtn = PanelUI.makeActionButton(acc.enabled ? "停用" : "启用", target: self, action: #selector(toggleAccountEnabledTapped(_:)))
        toggleBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        let editBtn = PanelUI.makeActionButton("编辑", target: self, action: #selector(editAccountTapped(_:)))
        editBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        let delBtn = PanelUI.makeActionButton("删除", target: self, action: #selector(deleteAccountTapped(_:)))
        delBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        accountManagement.addArrangedSubview(PanelUI.makeCaption("账号管理", size: 11))
        for button in [toggleBtn, editBtn, delBtn] {
            button.controlSize = .small
            accountManagement.addArrangedSubview(button)
        }
    }

    private func reloadDetailHeader() {
        accountManagement.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let selectedID = store.selectedAccountID,
              let acc = store.account(byID: selectedID) else {
            detailTitleLabel.stringValue = "请先选择一个账号"
            detailSubtitleLabel.stringValue = "可在左侧选择已有账号或点击「新增账号…」"
            return
        }
        detailTitleLabel.stringValue = "\(acc.brand) · \(PanelUI.displayPlatformName(acc.platform))（\(acc.displayName)）"
        var meta: [String] = [acc.enabled ? "已启用" : "已停用"]
        if !acc.notes.isEmpty { meta.append("备注：\(acc.notes)") }
        if !acc.url.isEmpty { meta.append(acc.url) }
        detailSubtitleLabel.stringValue = meta.joined(separator: " · ")
        reloadAccountManagement(acc)
    }

    @discardableResult
    func submitManualSnapshotForm() -> Bool {
        let selectedID = (accountPopup.selectedItem?.representedObject as? String) ?? store.selectedAccountID ?? ""
        guard !selectedID.isEmpty else {
            showFormError("请先选择一个目标账号")
            return false
        }
        let dateStr: String
        switch ChineseNumberParser.normalizeDate(dateField.stringValue) {
        case .success(let value): dateStr = value
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        }
        let followers: Int
        switch ChineseNumberParser.parseInt(followersField.stringValue, fieldName: "粉丝数") {
        case .success(let value): followers = value
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        }
        let views: Int?
        switch ChineseNumberParser.parseOptionalInt(viewsField.stringValue, fieldName: "累计播放/阅读") {
        case .success(let value): views = value
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        }
        let likes: Int?
        switch ChineseNumberParser.parseOptionalInt(likesField.stringValue, fieldName: "累计获赞") {
        case .success(let value): likes = value
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        }
        let works: Int?
        switch ChineseNumberParser.parseOptionalInt(worksField.stringValue, fieldName: "作品数") {
        case .success(let value): works = value
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        }

        switch store.recordAccountSnapshot(
            accountId: selectedID,
            date: dateStr,
            followers: followers,
            views: views,
            likes: likes,
            works: works,
            source: "manual"
        ) {
        case .failure(let err):
            showFormError(err.localizedDescription)
            return false
        case .success:
            if let editID = editingSnapshotID,
               let oldSnap = store.accountSnapshots.first(where: { $0.id == editID }),
               oldSnap.accountId == selectedID,
               oldSnap.date != dateStr {
                _ = store.deleteAccountSnapshot(id: editID)
            }
            editingSnapshotID = nil
            formErrorLabel.stringValue = ""
            formErrorLabel.isHidden = true
            editingNoteLabel.isHidden = true
            followersField.stringValue = ""
            viewsField.stringValue = ""
            likesField.stringValue = ""
            worksField.stringValue = ""
            store.selectedAccountID = selectedID
            reload()
            onMutated?()
            return true
        }
    }

    private func showFormError(_ message: String) {
        formErrorLabel.stringValue = message
        formErrorLabel.isHidden = false
        store.errorMessage = message
        onMutated?()
    }

    @objc private func accountPopupChanged() {
        if let id = accountPopup.selectedItem?.representedObject as? String {
            store.selectedAccountID = id
            reload()
        }
    }

    @objc private func recordSnapshotTapped() {
        _ = submitManualSnapshotForm()
    }

    @objc private func clearFormTapped() {
        editingSnapshotID = nil
        dateField.stringValue = Self.todayDateString()
        followersField.stringValue = ""
        viewsField.stringValue = ""
        likesField.stringValue = ""
        worksField.stringValue = ""
        formErrorLabel.stringValue = ""
        formErrorLabel.isHidden = true
        editingNoteLabel.isHidden = true
    }

    @objc private func selectAccountTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        store.selectedAccountID = id
        reload()
    }

    @objc private func toggleAccountEnabledTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let acc = store.account(byID: id) else { return }
        _ = store.setAccountEnabled(id: id, enabled: !acc.enabled)
        reload()
        onMutated?()
    }

    @objc func seedExtendedAccountsTapped() {
        _ = store.seedExtendedPresetAccounts()
        reload()
        onMutated?()
    }

    @objc private func addAccountTapped() {
        onAddPlatform?()
    }

    @objc private func editAccountTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let acc = store.account(byID: id) else { return }
        presentAccountModal(existing: acc)
    }

    @objc private func deleteAccountTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let acc = store.account(byID: id) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定删除账号「\(acc.brand) · \(acc.platform)」？"
        alert.informativeText = "该账号下的全部历史快照也会一并移除，此操作不可撤销。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            _ = store.deleteAccount(id: id)
            reload()
            onMutated?()
        }
    }

    private func presentAccountModal(existing: AccountRecord?) {
        let alert = NSAlert()
        alert.messageText = existing == nil ? "新增账号" : "编辑账号"
        alert.informativeText = "填写账号所属品牌、平台与显示名称："

        let brandField = NSTextField(frame: NSRect(x: 0, y: 152, width: 340, height: 24))
        brandField.placeholderString = "品牌（如 墨点实验室 / 莫扬）"
        brandField.stringValue = existing?.brand ?? ""

        let platformCombo = NSComboBox(frame: NSRect(x: 0, y: 118, width: 340, height: 26))
        platformCombo.addItems(withObjectValues: AccountRecord.supportedPlatforms)
        platformCombo.stringValue = existing?.platform ?? "B站"

        let displayField = NSTextField(frame: NSRect(x: 0, y: 84, width: 340, height: 24))
        displayField.placeholderString = "显示名"
        displayField.stringValue = existing?.displayName ?? ""

        let urlField = NSTextField(frame: NSRect(x: 0, y: 50, width: 340, height: 24))
        urlField.placeholderString = "主页链接（可选）"
        urlField.stringValue = existing?.url ?? ""

        let notesField = NSTextField(frame: NSRect(x: 0, y: 18, width: 220, height: 24))
        notesField.placeholderString = "备注（可选）"
        notesField.stringValue = existing?.notes ?? ""

        let enabledCheck = NSButton(checkboxWithTitle: "启用该账号", target: nil, action: nil)
        enabledCheck.frame = NSRect(x: 230, y: 20, width: 110, height: 20)
        enabledCheck.state = (existing?.enabled ?? true) ? .on : .off

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 184))
        [brandField, platformCombo, displayField, urlField, notesField, enabledCheck].forEach { box.addSubview($0) }
        alert.accessoryView = box
        alert.addButton(withTitle: existing == nil ? "创建" : "保存")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if var target = existing {
            target.brand = brandField.stringValue
            target.platform = platformCombo.stringValue
            target.displayName = displayField.stringValue
            target.url = urlField.stringValue
            target.notes = notesField.stringValue
            target.enabled = (enabledCheck.state == .on)
            switch store.updateAccount(target) {
            case .success: break
            case .failure(let err): store.errorMessage = err.localizedDescription
            }
        } else {
            switch store.createAccount(
                brand: brandField.stringValue,
                platform: platformCombo.stringValue,
                displayName: displayField.stringValue,
                url: urlField.stringValue,
                enabled: (enabledCheck.state == .on),
                notes: notesField.stringValue
            ) {
            case .success: break
            case .failure(let err): store.errorMessage = err.localizedDescription
            }
        }
        reload()
        onMutated?()
    }

    static func todayDateString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
