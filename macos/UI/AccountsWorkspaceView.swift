import AppKit

final class AccountsWorkspaceView: NSView {
    let store: WorkspaceStore
    var onMutated: (() -> Void)?
    var onAddPlatform: (() -> Void)?
    /// Undoable delete (⌘Z), owned by the window so the undo survives page switches.
    var onDeleteAccount: ((String) -> Void)?
    /// Deletes a whole 账号 (all its platform rows) as one undo step.
    var onDeleteBrand: (([String]) -> Void)?
    /// 「连接…」 on a platform row: find the profile through TikHub (lives with the follower search for now).
    var onConnectAccount: ((AccountRecord) -> Void)?

    let headerCard = NSView()
    let summaryLabel = PanelUI.makeCaption("", size: 13)
    let headerActionsStack = NSStackView()
    let brandHeaderHost = NSStackView()
    let platformTableHost = NSStackView()
    var brandCards: [String: NSView] = [:]
    var platformRows: [String: NSView] = [:]
    let moreFieldsRow = NSStackView()
    let leftListScroll: NSScrollView
    let leftListStack: NSStackView
    private var accountSelectionButtons: [String: NSButton] = [:]
    private var renderedAccountList: (accounts: [AccountRecord], selectedID: String?, activeCounts: [String: Int])?
    let rightScroll: NSScrollView
    let rightStack: NSStackView

    let brandSummaryHost = NSStackView()
    let pendingReviewHost = NSStackView()
    let detailHeaderCard = PanelUI.makeCard(filled: false)
    let detailTitleLabel = PanelUI.makeSectionTitle("请选择账号")
    let detailSubtitleLabel = PanelUI.makeCaption("支持 1.2万 / 12,345 / 1.2w 格式；解析失败不会写入 0", size: 12)
    let accountManagement = NSStackView()
    let detailLogo = NSImageView()

    let manualFormCard = PanelUI.makeCard(radius: 12, raised: true)
    let accountPopup = SoftPopupButton()
    let dateField = SoftTextField()
    let followersField = SoftTextField()
    let viewsField = SoftTextField()
    let likesField = SoftTextField()
    let worksField = SoftTextField()
    let formErrorLabel = NSTextField(labelWithString: "")
    let editingNoteLabel = PanelUI.makeCaption("", size: 11)
    let submitButton: NSButton
    lazy var moreFieldsButton = PanelUI.makeInlineButton("更多字段", target: self, action: #selector(toggleMoreFieldsTapped(_:)))
    lazy var cancelEditButton = PanelUI.makeInlineButton("取消编辑", target: self, action: #selector(clearFormTapped))
    let trendChartView = AccountTrendChartView()
    var editingSnapshotID: String?

    let chartHost = NSStackView()
    lazy var worksSection = AccountWorksSection(store: store)
    lazy var benchmarkSection = BenchmarkSection(store: store)
    var onOpenWork: ((String) -> Void)?
    let snapshotsHost = NSStackView()
    var renderedAccountHistory: (account: AccountRecord, snapshots: [AccountSnapshotRecord])?
    /// 历史快照 lists the newest two weeks unless 「显示全部」 was clicked (90 days of rows made 账号 the heaviest page
    /// in the window, even while another page showed). Back to two weeks for another account.
    var showsAllSnapshots = false
    /// The store's change count when this page last redrew (the window skips redrawing it again for the same).
    private(set) var reloadedAtNotice = -1
    var renderedBrandSummaries: [BrandAccountSummary]?
    let sidecarHost = NSStackView()
    let sidecarStatusLabel = PanelUI.makeCaption("", size: 11)
    var sidecarExpanded = false
    weak var sidecarDetails: NSStackView?
    /// What the 侧车 card was last built from; reload() skips rebuilding it when nothing it shows has changed.
    var sidecarRenderKey: String?

    init(store: WorkspaceStore) {
        self.store = store
        (leftListScroll, leftListStack) = PanelUI.makeScrollStack(spacing: 8)
        (rightScroll, rightStack) = PanelUI.makeScrollStack(spacing: 12)
        self.submitButton = AccentButton(title: "录入快照", target: nil, action: nil)
        super.init(frame: .zero)
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(avatarsChanged), name: .accountAvatarsDidChange, object: nil)
    }

    /// A photo arrived: redraw the 账号 list and table (their cache keys don't include avatars).
    @objc private func avatarsChanged() {
        renderedAccountList = nil
        // Off screen (another page is showing): the next visit redraws with the new photos.
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        configureHeaderCard()
        configureManualFormCard()
        configureRightStack()

        let content = NSView()
        PanelUI.pin(content, inside: self, insets: PanelUI.overviewInsets, maximumWidth: PanelUI.overviewWidth)
        let metrics = summaryLabel
        metrics.font = ThemeTokens.Typography.secondaryDigits
        for view in [headerCard, metrics, leftListScroll, rightScroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }

        NSLayoutConstraint.activate([
            headerCard.topAnchor.constraint(equalTo: content.topAnchor),
            headerCard.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            headerCard.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            metrics.topAnchor.constraint(equalTo: headerCard.bottomAnchor, constant: ThemeTokens.Spacing.xs),
            metrics.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            metrics.trailingAnchor.constraint(equalTo: content.trailingAnchor),

            leftListScroll.topAnchor.constraint(equalTo: metrics.bottomAnchor, constant: ThemeTokens.Spacing.lg),
            leftListScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            leftListScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            leftListScroll.widthAnchor.constraint(equalToConstant: 248),

            rightScroll.topAnchor.constraint(equalTo: leftListScroll.topAnchor),
            rightScroll.leadingAnchor.constraint(equalTo: leftListScroll.trailingAnchor, constant: ThemeTokens.Spacing.lg),
            rightScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rightScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        reload()
    }

    private func configureHeaderCard() {
        let addAccountBtn = PanelUI.makePillButton("新增账号…", symbol: "plus", target: self, action: #selector(newBrandTapped))
        addAccountBtn.toolTip = "一个账号是一个品牌或一个人；建好后在右侧给它添加平台"
        headerActionsStack.orientation = .horizontal
        headerActionsStack.alignment = .centerY
        headerActionsStack.spacing = ThemeTokens.Spacing.sm
        headerActionsStack.addArrangedSubview(addAccountBtn)
        headerActionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [PanelUI.overviewTitle("账号"), NSView(), headerActionsStack])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pinFill(row, inside: headerCard)
    }

    private func configureManualFormCard() {
        let formTitle = PanelUI.makeSectionTitle("录入数据")
        formTitle.font = ThemeTokens.Typography.listTitle   // part of the platform above, like 「作品」

        dateField.placeholderString = "YYYY-MM-DD（如 2026-11-14）"
        dateField.stringValue = Self.todayDateString()
        dateField.delegate = self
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

        // The target is the selected platform row; the popup stays (hidden) as the submit source of truth.
        accountPopup.isHidden = true
        addSubview(accountPopup)
        let row1 = NSStackView(views: [
            PanelUI.makeFormField(label: "日期", control: dateField),
            PanelUI.makeFormField(label: "粉丝数", control: followersField),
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
        row2.isHidden = true
        moreFieldsRow.addArrangedSubview(row2)

        submitButton.target = self
        submitButton.action = #selector(recordSnapshotTapped)
        moreFieldsButton.toolTip = "累计播放、获赞、作品数（选填）"
        cancelEditButton.isHidden = true

        formErrorLabel.font = ThemeTokens.Typography.attention
        formErrorLabel.textColor = .systemRed
        formErrorLabel.lineBreakMode = .byWordWrapping
        formErrorLabel.maximumNumberOfLines = 2
        formErrorLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        formErrorLabel.isHidden = true

        editingNoteLabel.isHidden = true

        let btnRow = NSStackView(views: [submitButton, cancelEditButton, moreFieldsButton, formErrorLabel, NSView()])
        btnRow.orientation = .horizontal
        btnRow.alignment = .centerY
        btnRow.spacing = 10

        let formCol = NSStackView(views: [formTitle, row1, row2, editingNoteLabel, btnRow])
        formCol.detachesHiddenViews = true
        formCol.orientation = .vertical
        formCol.alignment = .leading
        formCol.spacing = 10
        [row1, row2, editingNoteLabel, btnRow].forEach { $0.widthAnchor.constraint(equalTo: formCol.widthAnchor).isActive = true }
        PanelUI.pin(formCol, inside: manualFormCard, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
    }

    private func configureRightStack() {
        for host in [brandSummaryHost, pendingReviewHost, sidecarHost, chartHost, snapshotsHost, brandHeaderHost, platformTableHost] {
            host.orientation = .vertical
            host.alignment = .leading
            host.spacing = 8
        }

        detailTitleLabel.lineBreakMode = .byTruncatingTail
        detailTitleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        detailTitleLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        detailLogo.imageScaling = .scaleNone
        detailLogo.setContentHuggingPriority(.required, for: .horizontal)

        accountManagement.orientation = .horizontal
        accountManagement.alignment = .centerY
        accountManagement.spacing = 6
        // The selected platform as the heading of everything under it (作品, 趋势, 录入): logo, name, its actions.
        let titles = NSStackView(views: [detailTitleLabel, detailSubtitleLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 1
        let detailRow = NSStackView(views: [detailLogo, titles, NSView(), accountManagement])
        detailRow.alignment = .centerY
        detailRow.spacing = 10
        PanelUI.pin(detailRow, inside: detailHeaderCard, insets: NSEdgeInsets(top: 4, left: 2, bottom: 0, right: 2))

        platformTableHost.spacing = 4
        brandHeaderHost.spacing = 0
        rightStack.spacing = ThemeTokens.Spacing.lg
        rightStack.detachesHiddenViews = true
        // 待审 banner → 账号 header → 平台 table → the selected platform: header, chart, entry, history → 高级.
        PanelUI.addFullWidthRow(pendingReviewHost, to: rightStack)
        PanelUI.addFullWidthRow(brandHeaderHost, to: rightStack)
        PanelUI.addFullWidthRow(platformTableHost, to: rightStack)
        // The selected platform's heading, then 作品 right under it: what this account published and how each video
        // did is the first question.
        PanelUI.addFullWidthRow(detailHeaderCard, to: rightStack)
        PanelUI.addFullWidthRow(worksSection, to: rightStack)
        worksSection.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        worksSection.onConnect = { [weak self] account in self?.onConnectAccount?(account) }
        // Other people's accounts on the same platform, right after this one's own videos.
        PanelUI.addFullWidthRow(benchmarkSection, to: rightStack)
        PanelUI.addFullWidthRow(chartHost, to: rightStack)
        PanelUI.addFullWidthRow(manualFormCard, to: rightStack)
        PanelUI.addFullWidthRow(snapshotsHost, to: rightStack)
        PanelUI.addFullWidthRow(sidecarHost, to: rightStack)
    }

    func reload() {
        reloadedAtNotice = store.notifyCount
        if let id = store.selectedAccountID, store.account(byID: id) == nil { store.selectedAccountID = nil }
        if store.selectedAccountID == nil, let first = store.accounts.first(where: \.enabled) ?? store.accounts.first {
            store.selectedAccountID = first.id
        }
        let enabled = store.accounts.filter(\.enabled)
        let activeCounts = store.accountSnapshotIndex.activeByAccount.mapValues(\.count)
        let stats = platformStats()
        let total = Self.sum(enabled.map { stats[$0.id]?.followers })
        summaryLabel.stringValue = store.accounts.isEmpty ? "一个账号是一个品牌或一个人，下面挂它在各平台的主页" :
            "\(brandOrder.count) 个账号 · \(Set(store.accounts.map(\.platform)).count) 个平台" + (total.map { " · 共 " + FollowerStatusItemController.compact($0) + "粉丝" } ?? "")
        let selection = store.selectedAccountID
        if let editID = editingSnapshotID {
            let editSnap = store.accountSnapshots.first { $0.id == editID }
            if editSnap == nil || editSnap?.accountId != selection { clearFormTapped() }
        }
        let accounts = store.accounts
        if renderedAccountList?.accounts != accounts || renderedAccountList?.selectedID != selection {
            reloadAccountPopup()
            reloadDetailHeader()
        }
        if renderedAccountList?.accounts != accounts || renderedAccountList?.selectedID != selection
            || renderedAccountList?.activeCounts != activeCounts {
            reloadBrandList(stats: stats)
            reloadBrandDetail(stats: stats)
        }
        renderedAccountList = (accounts, selection, activeCounts)
        detailHeaderCard.isHidden = selection == nil
        manualFormCard.isHidden = selection == nil
        reloadPendingReviewSection()
        let sidecarKey = "\(sidecarExpanded) \(SidecarBridgeService.shared.isWidgetServerRunning) "
            + (sidecarExpanded ? enabled.map { $0.brand + "/" + $0.platform }.joined(separator: ",") : "")
        if sidecarKey != sidecarRenderKey {
            sidecarRenderKey = sidecarKey
            buildSidecarControlSection()
        }
        reloadChartAndSnapshotsTable()
        worksSection.show(account: selection.flatMap(store.account(byID:)))
        benchmarkSection.show(account: selection.flatMap(store.account(byID:)))
        let hasAccounts = !store.accounts.isEmpty
        submitButton.isEnabled = hasAccounts
        followersField.isEnabled = hasAccounts
        dateField.isEnabled = hasAccounts
        viewsField.isEnabled = hasAccounts
        likesField.isEnabled = hasAccounts
        worksField.isEnabled = hasAccounts
        updateDateOverwriteHint()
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

    private func reloadAccountManagement(_ acc: AccountRecord) {
        let editBtn = PanelUI.makePillButton("编辑", symbol: "pencil", target: self, action: #selector(editAccountTapped(_:)), style: .quiet)
        editBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        let toggleBtn = PanelUI.makePillButton(acc.enabled ? "停用" : "启用", symbol: acc.enabled ? "pause.circle" : "play.circle",
                                               target: self, action: #selector(toggleAccountEnabledTapped(_:)), style: .quiet)
        toggleBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        let delBtn = PanelUI.makePillButton("删除平台…", symbol: "trash", target: self, action: #selector(deleteAccountTapped(_:)), tint: .systemRed)
        delBtn.toolTip = "从这个账号里删除该平台和它的全部快照（可用 ⌘Z 撤销）。也可以在平台行上右键，或选中后按 Delete。"
        delBtn.identifier = NSUserInterfaceItemIdentifier(acc.id)
        for button in [editBtn, toggleBtn, delBtn] { accountManagement.addArrangedSubview(button) }
    }

    private func reloadDetailHeader() {
        accountManagement.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let selectedID = store.selectedAccountID,
              let acc = store.account(byID: selectedID) else {
            detailTitleLabel.stringValue = "选一个平台"
            detailLogo.image = nil
            detailSubtitleLabel.stringValue = "在上面的平台列表里点一行，查看它的走势、录入数据"
            detailSubtitleLabel.isHidden = false
            return
        }
        detailTitleLabel.stringValue = "\(PanelUI.displayPlatformName(acc.platform)) · \(acc.displayName)"
        detailLogo.image = PlatformLogo.image(for: acc.platform, size: 26)
        var meta: [String] = acc.enabled ? [] : ["已停用"]
        if !acc.notes.isEmpty { meta.append("备注：\(acc.notes)") }
        if !acc.url.isEmpty { meta.append(acc.url) }
        detailSubtitleLabel.stringValue = meta.joined(separator: " · ")
        detailSubtitleLabel.isHidden = meta.isEmpty
        reloadAccountManagement(acc)
    }

    @discardableResult
    func submitManualSnapshotForm() -> Bool {
        let selectedID = (accountPopup.selectedItem?.representedObject as? String) ?? store.selectedAccountID ?? ""
        guard !selectedID.isEmpty else {
            showFormError("请先选择一个目标账号")
            return false
        }
        if let editID = editingSnapshotID,
           let oldSnap = store.accountSnapshots.first(where: { $0.id == editID }),
           oldSnap.accountId != selectedID {
            clearFormTapped()
            showFormError("已切换到其他平台，请重新选择要编辑的快照")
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
            submitButton.title = "录入快照"
            cancelEditButton.isHidden = true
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

    @objc func clearFormTapped() {
        editingSnapshotID = nil
        submitButton.title = "录入快照"
        cancelEditButton.isHidden = true
        dateField.stringValue = Self.todayDateString()
        followersField.stringValue = ""
        viewsField.stringValue = ""
        likesField.stringValue = ""
        worksField.stringValue = ""
        formErrorLabel.stringValue = ""
        formErrorLabel.isHidden = true
        updateDateOverwriteHint()
    }

    @objc private func selectAccountTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        store.selectedAccountID = id
        reload()
    }

    @objc func seedExtendedAccountsTapped() {
        _ = store.seedExtendedPresetAccounts()
        reload()
        onMutated?()
    }

    @objc private func toggleMoreFieldsTapped(_ sender: NSButton) {
        guard let row = moreFieldsRow.arrangedSubviews.first else { return }
        let willShow = row.isHidden
        Motion.setRevealed(row, shown: willShow, in: manualFormCard)
        sender.title = willShow ? "收起" : "更多字段"
    }

    /// New 账号 (`brand == nil`, `existing == nil`), a new 平台 under `brand`, or editing one platform row.
    func presentAccountModal(existing: AccountRecord?, brand: String? = nil) {
        if existing == nil, let brand, remainingPlatforms(for: brand).isEmpty {
            store.statusMessage = "「\(brand)」已添加全部支持的平台"
            onMutated?()
            return
        }
        let alert = NSAlert()
        if let existing {
            alert.messageText = "编辑「\(existing.brand)」的 \(PanelUI.displayPlatformName(existing.platform))"
        } else if let brand {
            alert.messageText = "给「\(brand)」添加平台"
        } else {
            alert.messageText = "新增账号"
        }
        alert.informativeText = existing == nil && brand == nil
            ? "账号是一个品牌或一个人。先填名字和第一个平台，之后可以继续添加平台。"
            : "填写这个平台上的主页名称；链接和备注可以不填。"

        let brandField = NSTextField(frame: NSRect(x: 0, y: 152, width: 340, height: 24))
        brandField.placeholderString = "账号名（如 墨点实验室 / 莫扬）"
        brandField.stringValue = existing?.brand ?? brand ?? ""

        let platformCombo = NSComboBox(frame: NSRect(x: 0, y: 118, width: 340, height: 26))
        platformCombo.addItems(withObjectValues: AccountRecord.supportedPlatforms)
        platformCombo.stringValue = existing?.platform ?? "B站"

        let displayField = NSTextField(frame: NSRect(x: 0, y: 84, width: 340, height: 24))
        displayField.placeholderString = "这个平台上的主页名称（不填则用账号名）"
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
        if let existing {
            let used = Set(store.accounts.filter { $0.brand == existing.brand && $0.id != existing.id }.map(\.platform))
            platformCombo.removeAllItems()
            platformCombo.addItems(withObjectValues: AccountRecord.supportedPlatforms.filter { !used.contains($0) })
        } else if let brand {
            // Offer only the platforms this 账号 does not have yet.
            let used = Set(store.accounts.filter { $0.brand == brand }.map(\.platform))
            let free = AccountRecord.supportedPlatforms.filter { !used.contains($0) }
            platformCombo.removeAllItems()
            platformCombo.addItems(withObjectValues: free)
            platformCombo.stringValue = free.first ?? ""
        }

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
            let display = displayField.stringValue.trimmingCharacters(in: .whitespaces)
            switch store.createAccount(
                brand: brandField.stringValue,
                platform: platformCombo.stringValue,
                displayName: display.isEmpty ? brandField.stringValue : display,
                url: urlField.stringValue,
                enabled: (enabledCheck.state == .on),
                notes: notesField.stringValue
            ) {
            case .success(let created): store.selectedAccountID = created.id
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
