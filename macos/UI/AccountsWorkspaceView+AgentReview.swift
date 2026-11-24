import AppKit

extension AccountsWorkspaceView {
    // MARK: - Pending Agent Review Queue & Inbox Rejection Banner (ACC-6)

    func reloadPendingReviewSection() {
        pendingReviewHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let pending = store.pendingAccountSnapshots
        let rejectedFiles = store.listRejectedAccountInboxFiles()

        guard !pending.isEmpty || !rejectedFiles.isEmpty else {
            pendingReviewHost.isHidden = true
            return
        }
        pendingReviewHost.isHidden = false

        if !rejectedFiles.isEmpty {
            PanelUI.addFullWidthRow(makeRejectedInboxCard(rejectedFiles), to: pendingReviewHost)
        }
        if !pending.isEmpty {
            PanelUI.addFullWidthRow(makePendingQueueCard(pending), to: pendingReviewHost)
        }
    }

    private func makeRejectedInboxCard(_ rejectedFiles: [AccountInboxRejectedFile]) -> NSView {
        let card = PanelUI.makeCard(radius: 12)
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 6

        let badge = PillBadgeView(text: "投递校验失败", tint: .systemRed)
        let titleLbl = PanelUI.makeSectionTitle("inbox/rejected/（\(rejectedFiles.count) 个文件）", size: 13)
        titleLbl.font = ThemeTokens.Typography.body
        let clearBtn = PanelUI.makeActionButton("清理拒绝记录", target: self, action: #selector(clearRejectedInboxTapped))
        let hdrRow = NSStackView(views: [badge, titleLbl, NSView(), clearBtn])
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 8
        col.addArrangedSubview(hdrRow)
        hdrRow.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true

        for file in rejectedFiles {
            let lbl = PanelUI.makeCaption("• \(file.fileName)：\(file.reason)", size: 12)
            lbl.textColor = .systemRed
            lbl.maximumNumberOfLines = 3
            col.addArrangedSubview(lbl)
        }

        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
        return card
    }

    private func makePendingQueueCard(_ pending: [AccountSnapshotRecord]) -> NSView {
        let card = PanelUI.makeCard(radius: 12)
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 8

        let badge = PillBadgeView(text: "待确认 \(pending.count) 条", tint: .systemOrange, attention: true)
        let titleLbl = PanelUI.makeSectionTitle("待确认的 Agent 账号数据")
        titleLbl.font = ThemeTokens.Typography.listTitle
        let approveAllBtn = QuietButton(title: "全部采纳", target: self, action: #selector(approveAllPendingTapped))
        let rejectAllBtn = PanelUI.makeActionButton("全部拒绝", target: self, action: #selector(rejectAllPendingTapped))

        let hdrRow = NSStackView(views: [badge, titleLbl, NSView(), rejectAllBtn, approveAllBtn])
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 8
        col.addArrangedSubview(hdrRow)
        hdrRow.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true

        let noteLbl = PanelUI.makeCaption(
            "待确认条目不会计入粉丝总数、趋势图与今天总览卡片；点击「采纳」生效，点击「拒绝」丢弃。",
            size: 11
        )
        col.addArrangedSubview(noteLbl)

        for snap in pending {
            let rowView = makePendingRowCard(snap)
            col.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        }

        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
        return card
    }

    private func makePendingRowCard(_ snap: AccountSnapshotRecord) -> NSView {
        let rowCard = PanelUI.makeCard(filled: false)
        let acc = store.account(byID: snap.accountId)
        let accLabel = acc.map { "\($0.brand) · \(PanelUI.displayPlatformName($0.platform))（\($0.displayName)）" } ?? snap.accountId
        let agentName = snap.submittedBy.isEmpty ? PanelUI.displayDataSource(snap.source) : snap.submittedBy
        let submittedTime = formatSubmittedTimestamp(snap.submittedAt.isEmpty ? snap.capturedAt : snap.submittedAt)

        let platTint = PanelUI.platformColor(acc?.platform ?? "")
        let accBadge = StatusDotLabel(text: accLabel, tint: platTint, dotSize: 6)
        let agentBadge = PillBadgeView(text: agentName, tint: NSColor.systemPurple)
        let timeLbl = PanelUI.makeCaption("提交时间：\(submittedTime)", size: 11)

        let approveBtn = PanelUI.makeInlineButton("采纳", target: self, action: #selector(approveOnePendingTapped(_:)))
        approveBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)
        let rejectBtn = PanelUI.makeInlineButton("拒绝", target: self, action: #selector(rejectOnePendingTapped(_:)))
        rowCard.revealOnHover([approveBtn, rejectBtn])
        rejectBtn.identifier = NSUserInterfaceItemIdentifier(snap.id)

        let topRow = NSStackView(views: [accBadge, agentBadge, timeLbl, NSView(), rejectBtn, approveBtn])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 6

        var extras: [String] = []
        if let v = snap.views { extras.append("播放 \(ChineseNumberParser.format(v))") }
        if let l = snap.likes { extras.append("获赞 \(ChineseNumberParser.format(l))") }
        if let w = snap.works { extras.append("作品 \(ChineseNumberParser.format(w))") }
        let extraSuffix = extras.isEmpty ? "" : "（" + extras.joined(separator: " / ") + "）"

        let previewText: String
        let isOverwrite: Bool
        if let existing = store.existingActiveSnapshot(accountId: snap.accountId, date: snap.date) {
            isOverwrite = true
            previewText = "将覆盖 \(snap.date) 已有生效数据：粉丝 \(ChineseNumberParser.format(existing.followers)) → \(ChineseNumberParser.format(snap.followers))\(extraSuffix)（原来源：\(PanelUI.displayDataSource(existing.source))）"
        } else {
            isOverwrite = false
            previewText = "将新增 \(snap.date) 快照：粉丝 \(ChineseNumberParser.format(snap.followers))\(extraSuffix)"
        }

        let actionBadge = PillBadgeView(
            text: isOverwrite ? "将覆盖" : "将新增",
            tint: isOverwrite ? .systemOrange : NSColor.controlAccentColor
        )
        let previewLbl = PanelUI.makeCaption(previewText, size: 12)
        previewLbl.textColor = .labelColor
        previewLbl.maximumNumberOfLines = 2
        let previewRow = NSStackView(views: [actionBadge, previewLbl, NSView()])
        previewRow.orientation = .horizontal
        previewRow.alignment = .centerY
        previewRow.spacing = 6

        let col = NSStackView(views: [topRow, previewRow])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 5
        topRow.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        previewRow.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        PanelUI.pin(col, inside: rowCard, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        return rowCard
    }

    private func formatSubmittedTimestamp(_ raw: String) -> String {
        guard !raw.isEmpty else { return "未知时间" }
        let iso = ISO8601DateFormatter()
        if let dt = iso.date(from: raw) {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "zh_CN")
            fmt.dateFormat = "yyyy-MM-dd HH:mm"
            return fmt.string(from: dt)
        }
        return raw
    }

    // MARK: - Actions

    @objc func scanAgentInboxTapped() {
        let report = store.scanAgentAccountInbox(notifyOnEmpty: true)
        if report.acceptedFiles == 0 && report.rejectedFiles.isEmpty {
            sidecarStatusLabel.stringValue = "投递目录暂无新文件（\(store.accountsInboxDirectory.path)）"
            store.statusMessage = "投递目录暂无新文件"
        }
        reload()
        onMutated?()
    }

    @objc private func approveOnePendingTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        _ = store.approvePendingAccountSnapshots(ids: [id])
        reload()
        onMutated?()
    }

    @objc private func rejectOnePendingTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        _ = store.rejectPendingAccountSnapshots(ids: [id])
        reload()
        onMutated?()
    }

    @objc private func approveAllPendingTapped() {
        let ids = store.pendingAccountSnapshots.map(\.id)
        guard !ids.isEmpty else { return }
        _ = store.approvePendingAccountSnapshots(ids: ids)
        reload()
        onMutated?()
    }

    @objc private func rejectAllPendingTapped() {
        let ids = store.pendingAccountSnapshots.map(\.id)
        guard !ids.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确认拒绝全部 \(ids.count) 条待确认数据？"
        alert.informativeText = "拒绝后条目将标为「已拒绝」并从待确认队列移除，不会影响当前生效数据。"
        alert.addButton(withTitle: "取消")
        let reject = alert.addButton(withTitle: "全部拒绝")
        reject.hasDestructiveAction = true
        reject.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            _ = self.store.rejectPendingAccountSnapshots(ids: ids)
            self.reload()
            self.onMutated?()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    @objc private func clearRejectedInboxTapped() {
        store.clearRejectedAccountInboxFiles()
        reload()
    }
}
