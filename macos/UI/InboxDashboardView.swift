import AppKit

// MARK: - 1. Inbox Dashboard View (今天)

final class InboxDashboardView: NSView {
    let store: WorkspaceStore
    var onSelectItem: ((String, WorkspaceMode) -> Void)?
    var onSelectAccount: ((String) -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onMutated: (() -> Void)?

    let accountOverviewSection = InboxAccountOverviewSection()

    private weak var agentRowView: NSView?
    private weak var leftCardView: NSView?
    private weak var mutCardView: NSView?
    private var agentLayoutConstraints: [NSLayoutConstraint] = []
    private var queueHeightConstraint: NSLayoutConstraint?
    private var renderedContent: (generation: Int, hash: String)?
    private weak var uploadCoverBtn: NSButton?
    private weak var syncCoversBtn: NSButton?
    private let summaryBadge = PillBadgeView(text: "在制 0 · 已排期 0", tint: ThemeTokens.brandBlue)

    private let proposalsScroll: NSScrollView
    private let proposalsStack: NSStackView
    private let diffScroll: NSScrollView
    private let diffTextView: NSTextView
    private let queueScroll: NSScrollView
    private let queueStack: NSStackView
    private let queueMetaLabel = PanelUI.makeCaption("", size: 11)
    private let mutationsScroll: NSScrollView
    private let mutationsStack: NSStackView
    private let coverScroll: NSScrollView = {
        let s = NSScrollView()
        s.hasHorizontalScroller = true
        s.hasVerticalScroller = false
        s.autohidesScrollers = true
        s.scrollerStyle = .overlay
        s.drawsBackground = false
        s.borderType = .noBorder
        return s
    }()
    private let coverStripStack: NSStackView = {
        let st = NSStackView()
        st.orientation = .horizontal
        st.alignment = .top
        st.spacing = 10
        st.translatesAutoresizingMaskIntoConstraints = false
        return st
    }()

    private var proposals: [PendingInboxProposal] = []
    private var selectedProposalIndex: Int = 0

    init(store: WorkspaceStore) {
        self.store = store
        (proposalsScroll, proposalsStack) = PanelUI.makeScrollStack(spacing: 8)
        (diffScroll, diffTextView) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 11.5, weight: .regular))
        (queueScroll, queueStack) = PanelUI.makeScrollStack(spacing: 6)
        (mutationsScroll, mutationsStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let newIdeaBtn = PanelUI.makeActionButton("新建选题", target: self, action: #selector(newIdeaTapped), prominent: true)
        let captureBtn = PanelUI.makeActionButton("快速记一笔", target: self, action: #selector(quickCaptureTapped))
        captureBtn.toolTip = "快速记一笔 (⇧⌘N)"
        let scanBtn = PanelUI.makeActionButton("导入目录…", target: self, action: #selector(scanDirTapped))
        let quickBar = NSStackView(views: [newIdeaBtn, captureBtn, scanBtn, NSView(), summaryBadge])
        quickBar.orientation = .horizontal
        quickBar.alignment = .centerY
        quickBar.spacing = ThemeTokens.Spacing.sm
        quickBar.translatesAutoresizingMaskIntoConstraints = false

        // Tier 2: Today's Todo Queue (primary workspace focus, excludes published)
        let queueCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let queueTitle = PanelUI.makeSectionTitle("今日待办")
        let queueHeader = NSStackView(views: [queueTitle, queueMetaLabel, NSView()])
        queueHeader.orientation = .horizontal
        queueHeader.alignment = .centerY
        queueHeader.spacing = ThemeTokens.Spacing.sm
        queueHeader.translatesAutoresizingMaskIntoConstraints = false
        queueScroll.translatesAutoresizingMaskIntoConstraints = false
        queueCard.addSubview(queueHeader)
        queueCard.addSubview(queueScroll)
        let qHeight = queueCard.heightAnchor.constraint(equalToConstant: 210)
        self.queueHeightConstraint = qHeight
        NSLayoutConstraint.activate([
            qHeight,
            queueHeader.topAnchor.constraint(equalTo: queueCard.topAnchor, constant: 12),
            queueHeader.leadingAnchor.constraint(equalTo: queueCard.leadingAnchor, constant: 14),
            queueHeader.trailingAnchor.constraint(equalTo: queueCard.trailingAnchor, constant: -14),
            queueScroll.topAnchor.constraint(equalTo: queueHeader.bottomAnchor, constant: 8),
            queueScroll.leadingAnchor.constraint(equalTo: queueCard.leadingAnchor, constant: 12),
            queueScroll.trailingAnchor.constraint(equalTo: queueCard.trailingAnchor, constant: -12),
            queueScroll.bottomAnchor.constraint(equalTo: queueCard.bottomAnchor, constant: -12),
        ])

        // Tier 4: Unified 16:9 Cover Wall
        let coverShelfCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let shelfTitle = PanelUI.makeSectionTitle("封面墙")
        let shelfSub = PanelUI.makeCaption("统一 16:9 比例，点击跳转创作或复盘，支持拖入图片更换封面", size: 11)
        let upCoverBtn = PanelUI.makeActionButton("上传封面…", target: self, action: #selector(uploadSelectedCoverTapped))
        let syncCoversBtn = PanelUI.makeActionButton("同步链接封面", target: self, action: #selector(syncBatchCoversTapped))
        self.uploadCoverBtn = upCoverBtn
        self.syncCoversBtn = syncCoversBtn
        let shelfHdr = NSStackView(views: [shelfTitle, shelfSub, NSView(), upCoverBtn, syncCoversBtn])
        shelfHdr.orientation = .horizontal
        shelfHdr.alignment = .centerY
        shelfHdr.spacing = 8
        shelfHdr.translatesAutoresizingMaskIntoConstraints = false

        let coverDoc = FlippedView()
        coverDoc.translatesAutoresizingMaskIntoConstraints = false
        coverDoc.addSubview(coverStripStack)
        coverScroll.documentView = coverDoc
        coverScroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            coverDoc.heightAnchor.constraint(equalTo: coverScroll.contentView.heightAnchor),
            coverStripStack.topAnchor.constraint(equalTo: coverDoc.topAnchor, constant: 2),
            coverStripStack.leadingAnchor.constraint(equalTo: coverDoc.leadingAnchor, constant: 2),
            coverStripStack.trailingAnchor.constraint(equalTo: coverDoc.trailingAnchor, constant: -2),
            coverStripStack.bottomAnchor.constraint(equalTo: coverDoc.bottomAnchor, constant: -2),
        ])

        coverShelfCard.addSubview(shelfHdr)
        coverShelfCard.addSubview(coverScroll)
        NSLayoutConstraint.activate([
            shelfHdr.topAnchor.constraint(equalTo: coverShelfCard.topAnchor, constant: 10),
            shelfHdr.leadingAnchor.constraint(equalTo: coverShelfCard.leadingAnchor, constant: 14),
            shelfHdr.trailingAnchor.constraint(equalTo: coverShelfCard.trailingAnchor, constant: -14),
            coverScroll.topAnchor.constraint(equalTo: shelfHdr.bottomAnchor, constant: 8),
            coverScroll.leadingAnchor.constraint(equalTo: coverShelfCard.leadingAnchor, constant: 12),
            coverScroll.trailingAnchor.constraint(equalTo: coverShelfCard.trailingAnchor, constant: -12),
            coverScroll.bottomAnchor.constraint(equalTo: coverShelfCard.bottomAnchor, constant: -10),
        ])

        // Collapsible Agent Proposals & Selective Rollback (hidden when no pending proposals)
        let leftCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let propHeaderLbl = PanelUI.makeSectionTitle("待审 AI 提案")
        let refreshBtn = PanelUI.makeActionButton("刷新", target: self, action: #selector(refreshTapped))
        let propHeader = NSStackView(views: [propHeaderLbl, NSView(), refreshBtn])
        propHeader.orientation = .horizontal
        propHeader.alignment = .centerY
        propHeader.translatesAutoresizingMaskIntoConstraints = false

        let diffLabel = PanelUI.makeCaption("变更内容对比预览")
        diffLabel.translatesAutoresizingMaskIntoConstraints = false
        proposalsScroll.translatesAutoresizingMaskIntoConstraints = false
        diffScroll.translatesAutoresizingMaskIntoConstraints = false
        leftCard.addSubview(propHeader)
        leftCard.addSubview(proposalsScroll)
        leftCard.addSubview(diffLabel)
        leftCard.addSubview(diffScroll)
        NSLayoutConstraint.activate([
            propHeader.topAnchor.constraint(equalTo: leftCard.topAnchor, constant: 12),
            propHeader.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            propHeader.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),
            proposalsScroll.topAnchor.constraint(equalTo: propHeader.bottomAnchor, constant: 8),
            proposalsScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            proposalsScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),
            diffLabel.topAnchor.constraint(equalTo: proposalsScroll.bottomAnchor, constant: 8),
            diffLabel.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            diffLabel.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),
            diffScroll.topAnchor.constraint(equalTo: diffLabel.bottomAnchor, constant: 6),
            diffScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            diffScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),
            diffScroll.bottomAnchor.constraint(equalTo: leftCard.bottomAnchor, constant: -12),
            diffScroll.heightAnchor.constraint(equalTo: proposalsScroll.heightAnchor, multiplier: 0.72),
        ])

        let mutCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let mutTitle = PanelUI.makeSectionTitle("最近 AI 变更记录（选择性撤销）")
        mutTitle.translatesAutoresizingMaskIntoConstraints = false
        mutationsScroll.translatesAutoresizingMaskIntoConstraints = false
        mutCard.addSubview(mutTitle)
        mutCard.addSubview(mutationsScroll)
        NSLayoutConstraint.activate([
            mutTitle.topAnchor.constraint(equalTo: mutCard.topAnchor, constant: 12),
            mutTitle.leadingAnchor.constraint(equalTo: mutCard.leadingAnchor, constant: 14),
            mutTitle.trailingAnchor.constraint(equalTo: mutCard.trailingAnchor, constant: -14),
            mutationsScroll.topAnchor.constraint(equalTo: mutTitle.bottomAnchor, constant: 8),
            mutationsScroll.leadingAnchor.constraint(equalTo: mutCard.leadingAnchor, constant: 14),
            mutationsScroll.trailingAnchor.constraint(equalTo: mutCard.trailingAnchor, constant: -14),
            mutationsScroll.bottomAnchor.constraint(equalTo: mutCard.bottomAnchor, constant: -12),
        ])

        let agentRow = NSStackView(views: [leftCard, mutCard])
        agentRow.orientation = .horizontal
        agentRow.alignment = .top
        agentRow.spacing = ThemeTokens.Spacing.md
        agentRow.detachesHiddenViews = true
        agentRow.translatesAutoresizingMaskIntoConstraints = false
        let leftH = leftCard.heightAnchor.constraint(equalTo: agentRow.heightAnchor)
        let mutH = mutCard.heightAnchor.constraint(equalTo: agentRow.heightAnchor)
        let ratioW = leftCard.widthAnchor.constraint(equalTo: mutCard.widthAnchor, multiplier: 1.25)
        let minH = agentRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 260)

        self.agentRowView = agentRow
        self.leftCardView = leftCard
        self.mutCardView = mutCard
        self.agentLayoutConstraints = [leftH, mutH, ratioW, minH]

        let (bodyScroll, bodyStack) = PanelUI.makeScrollStack(spacing: 12, insets: NSEdgeInsets(top: 2, left: 2, bottom: 10, right: 2))
        bodyScroll.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.detachesHiddenViews = true

        PanelUI.addFullWidthRow(queueCard, to: bodyStack)

        accountOverviewSection.onSelectAccount = { [weak self] accountID in
            self?.onSelectAccount?(accountID)
        }
        PanelUI.addFullWidthRow(accountOverviewSection, to: bodyStack)

        PanelUI.addFullWidthRow(coverShelfCard, to: bodyStack)
        coverShelfCard.heightAnchor.constraint(equalToConstant: 204).isActive = true

        PanelUI.addFullWidthRow(agentRow, to: bodyStack)

        addSubview(quickBar)
        addSubview(bodyScroll)
        NSLayoutConstraint.activate([
            quickBar.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            quickBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            quickBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            quickBar.heightAnchor.constraint(equalToConstant: 34),

            bodyScroll.topAnchor.constraint(equalTo: quickBar.bottomAnchor, constant: 8),
            bodyScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            bodyScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            bodyScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    func reload() {
        proposals = store.listInboxProposals()
        if selectedProposalIndex >= proposals.count { selectedProposalIndex = 0 }
        accountOverviewSection.reload(store: store)
        reloadAgentSections()
        uploadCoverBtn?.isEnabled = store.selectedItem != nil
        uploadCoverBtn?.toolTip = store.selectedItem == nil ? "先在左侧选一条内容" : nil
        syncCoversBtn?.isEnabled = !store.items.isEmpty
        syncCoversBtn?.toolTip = store.items.isEmpty ? "先新建选题并绑定作品链接" : "从已绑定的作品链接为缺少封面的选题补图"
        if let renderedContent, renderedContent.generation == store.itemsGeneration, renderedContent.hash == store.snapshot.hash { return }
        renderedContent = (store.itemsGeneration, store.snapshot.hash)

        let unresolvedNotes = store.items.reduce(0) { $0 + $1.reviewNotes.filter { !$0.resolved }.count }
        let blockedImports = store.items.reduce(0) { $0 + $1.unresolvedCount }
        let publishedCount = store.items.filter { $0.status == "published" }.count
        let activeCount = store.items.count - publishedCount
        let scheduledCount = store.items.filter { !($0.scheduledAt ?? "").isEmpty }.count
        let blockerTotal = unresolvedNotes + blockedImports

        let sumText = blockerTotal > 0
            ? "在制 \(activeCount) · 已排期 \(scheduledCount) · 阻塞 \(blockerTotal) · 已发 \(publishedCount)"
            : "在制 \(activeCount) · 已排期 \(scheduledCount) · 已发 \(publishedCount)"
        summaryBadge.update(text: sumText, tint: blockerTotal > 0 ? .systemOrange : ThemeTokens.brandBlue)

        coverStripStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if store.items.isEmpty {
            coverStripStack.addArrangedSubview(PanelUI.makeEmptyState(symbol: "photo.on.rectangle.angled", title: "暂无封面内容", subtitle: "添加作品封面后会显示在这里。"))
        } else {
            for item in store.items.prefix(20) {
                coverStripStack.addArrangedSubview(makeCoverPosterCard(item))
            }
        }

        queueStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let activeItems = store.items.filter { $0.status != "published" }
        let attentionItems = activeItems.filter { item in
            let openNotes = item.reviewNotes.filter { !$0.resolved }.count
            return openNotes > 0 || item.unresolvedCount > 0 || item.status != "ready"
        }
        let displayItems = attentionItems.isEmpty ? activeItems : attentionItems
        queueMetaLabel.stringValue = displayItems.isEmpty
            ? "已清空"
            : (displayItems.count > 3 ? "共 \(displayItems.count) 条未发布待推进（可滚动查看全部）" : "共 \(displayItems.count) 条未发布待推进")
        let visibleSlots = min(displayItems.count, 3)
        queueHeightConstraint?.constant = displayItems.isEmpty ? 148 : CGFloat(visibleSlots * 57 + 44)

        if displayItems.isEmpty {
            let title = store.items.isEmpty ? "工作台暂无内容" : "今日待办已全部完成"
            let subtitle = store.items.isEmpty ? "点击上方「新建选题」「快速记一笔」（⇧⌘N）或导入本地目录开始创作。" : "当前条目均已发布；新建下一期选题即可继续排产。"
            let empty = PanelUI.makeEmptyState(symbol: "sparkles", title: title, subtitle: subtitle)
            PanelUI.addFullWidthRow(empty, to: queueStack)
        } else {
            for item in displayItems.prefix(15) {
                PanelUI.addFullWidthRow(makeQueueRow(item), to: queueStack)
            }
        }
    }

    private func reloadAgentSections() {
        let showAgent = !proposals.isEmpty
        if !showAgent { NSLayoutConstraint.deactivate(agentLayoutConstraints) }
        leftCardView?.isHidden = !showAgent
        mutCardView?.isHidden = !showAgent
        agentRowView?.isHidden = !showAgent
        guard showAgent else { return }
        NSLayoutConstraint.activate(agentLayoutConstraints)
        proposalsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, proposal) in proposals.enumerated() {
            PanelUI.addFullWidthRow(makeProposalRow(proposal, index: index), to: proposalsStack)
        }
        updateSelectedDiffPreview()
        mutationsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, mutation) in store.recentAgentMutations().prefix(12).enumerated() {
            PanelUI.addFullWidthRow(makeMutationRow(mutation, index: index), to: mutationsStack)
        }
    }

    private func makeProposalRow(_ p: PendingInboxProposal, index: Int) -> NSView {
        let card = PanelUI.makeCard(radius: 9)
        card.isSelectedCard = (index == selectedProposalIndex)
        let col = NSStackView()
        col.orientation = .vertical
        col.spacing = 6
        col.alignment = .leading

        let statusColor: NSColor = p.status == "ready" ? .systemGreen : (p.status == "conflict" ? .systemOrange : .systemRed)
        let badge = PillBadgeView(text: p.status.uppercased(), tint: statusColor)
        let title = NSTextField(labelWithString: "\(p.action) • \(p.actorID)")
        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        let hdr = NSStackView(views: [badge, title, NSView()])
        hdr.orientation = .horizontal
        hdr.spacing = 6

        let msg = PanelUI.makeCaption("\(p.summary)（\(p.statusMessage)）")

        let btns = NSStackView()
        btns.orientation = .horizontal
        btns.spacing = 6
        let previewBtn = PanelUI.makeActionButton("查看差异", target: self, action: #selector(previewProposalTapped(_:)))
        previewBtn.tag = index
        let approveBtn = PanelUI.makeActionButton("批准应用", target: self, action: #selector(approveProposalTapped(_:)), prominent: p.status == "ready")
        approveBtn.tag = index
        approveBtn.isEnabled = (p.status == "ready")
        let rejectBtn = PanelUI.makeActionButton("退回修改", target: self, action: #selector(rejectProposalTapped(_:)))
        rejectBtn.tag = index
        btns.addArrangedSubview(previewBtn)
        btns.addArrangedSubview(approveBtn)
        btns.addArrangedSubview(rejectBtn)

        col.addArrangedSubview(hdr)
        col.addArrangedSubview(msg)
        col.addArrangedSubview(btns)
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        return card
    }

    private func makeMutationRow(_ m: [String: Any], index: Int) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        let actor = m["actorId"] as? String ?? "AI"
        let action = m["action"] as? String ?? "修改"
        let rev = (m["afterRevision"] as? NSNumber)?.intValue ?? 0
        let badge = PillBadgeView(text: "r\(rev)", tint: .systemIndigo)
        let label = NSTextField(labelWithString: "\(action) · \(actor)")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle

        let undoBtn = PanelUI.makeActionButton("选择性撤销", target: self, action: #selector(undoMutationTapped(_:)))
        undoBtn.tag = index
        row.addArrangedSubview(badge)
        row.addArrangedSubview(label)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(undoBtn)
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        return card
    }

    private func makeQueueRow(_ item: ContentItem) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.sm, borderAlpha: 0.06)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10

        let thumb = CoverThumbnailView()
        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.configure(item: item, image: store.coverImage(for: item), compact: true)
        thumb.widthAnchor.constraint(equalToConstant: 56).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let st = PanelUI.statusPresentation(item.status)
        let stBadge = PillBadgeView(text: st.label, tint: st.color)
        let platName = PanelUI.displayPlatformName(item.platform)
        let platBadge = PillBadgeView(text: platName, tint: PanelUI.platformColor(item.platform))

        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let openNotes = item.reviewNotes.filter { !$0.resolved }.count
        var notes: [String] = []
        if let issue = PanelUI.extractIssueSummary(from: item.body) { notes.append(issue) }
        if openNotes > 0 { notes.append("\(openNotes) 条时间码批注") }
        if item.unresolvedCount > 0 { notes.append("\(item.unresolvedCount) 未确认素材") }
        if item.packagingOptions.isEmpty && item.status != "published" { notes.append("待补封面包装") }

        let metaRow = NSStackView(views: [stBadge, platBadge])
        metaRow.orientation = .horizontal
        metaRow.spacing = 5
        if !notes.isEmpty {
            let extra = NSTextField(labelWithString: notes.joined(separator: " · "))
            extra.font = .systemFont(ofSize: 11)
            extra.textColor = .secondaryLabelColor
            extra.lineBreakMode = .byTruncatingTail
            metaRow.addArrangedSubview(extra)
        }

        let textCol = NSStackView(views: [title, metaRow])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 3
        textCol.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.widthAnchor.constraint(lessThanOrEqualTo: textCol.widthAnchor).isActive = true

        let targetMode: WorkspaceMode = item.status == "published" ? .insights : (openNotes > 0 || item.unresolvedCount > 0) ? .review : .studio
        let goTitle = targetMode == .review ? "去审片" : (targetMode == .insights ? "去复盘" : "去写稿")
        let goBtn = PanelUI.makeActionButton(goTitle, target: self, action: #selector(jumpToItemTapped(_:)))
        goBtn.identifier = NSUserInterfaceItemIdentifier(item.id)
        goBtn.tag = targetMode.rawValue

        row.addArrangedSubview(thumb)
        row.addArrangedSubview(textCol)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(goBtn)
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10))
        return card
    }

    private func updateSelectedDiffPreview() {
        guard selectedProposalIndex < proposals.count else { return }
        let p = proposals[selectedProposalIndex]
        if let proposed = p.proposedText {
            diffTextView.textStorage?.setAttributedString(PanelUI.makeDiffAttributedString(old: p.currentText ?? "", new: proposed))
        } else {
            diffTextView.string = "提案载荷概览：\n\(p.raw)"
        }
    }

    @objc private func refreshTapped() { reload() }
    @objc private func newIdeaTapped() { onNewIdea?() }
    @objc private func quickCaptureTapped() { onQuickCapture?() }
    @objc private func scanDirTapped() { onScanDirectory?() }

    @objc private func previewProposalTapped(_ sender: NSButton) {
        selectedProposalIndex = sender.tag
        reload()
    }

    @objc private func approveProposalTapped(_ sender: NSButton) {
        guard sender.tag < proposals.count else { return }
        _ = store.acceptProposal(at: proposals[sender.tag].url)
        onMutated?()
        reload()
    }

    @objc private func rejectProposalTapped(_ sender: NSButton) {
        guard sender.tag < proposals.count else { return }
        let proposal = proposals[sender.tag]
        let alert = NSAlert()
        alert.messageText = "拒绝 AI 提案并退回修改"
        alert.informativeText = "请填写退回原因或修改意见，供协作者按要求重写："
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "例如：开头 3 秒不够反常识，且字数超出平台限制"
        alert.accessoryView = field
        alert.addButton(withTitle: "确认退回并移除提案")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            let reason = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = store.rejectProposal(at: proposal.url, reason: reason.isEmpty ? "Creator requested revisions" : reason)
            onMutated?()
            reload()
        }
    }

    @objc private func undoMutationTapped(_ sender: NSButton) {
        let mutations = store.recentAgentMutations()
        guard sender.tag < mutations.count, let id = mutations[sender.tag]["id"] as? String else { return }
        _ = store.undoAgentMutation(mutationID: id)
        onMutated?()
        reload()
    }

    @objc private func jumpToItemTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let mode = WorkspaceMode(rawValue: sender.tag) else { return }
        onSelectItem?(id, mode)
    }

    @objc private func uploadSelectedCoverTapped() {
        guard let targetID = store.selectedItem?.id else { return }
        let panel = NSOpenPanel()
        panel.title = "为当前选题上传封面图或视频帧"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.setCoverImage(itemID: targetID, from: url)
            onMutated?()
            reload()
        }
    }

    @objc private func syncBatchCoversTapped() {
        store.syncAllMissingCovers { [weak self] _ in
            self?.onMutated?()
            self?.reload()
        }
    }

    var isAgentPanelsHidden: Bool {
        (leftCardView?.isHidden ?? false) && (mutCardView?.isHidden ?? false)
    }

    var visibleQueueItemIDs: [String] {
        let activeItems = store.items.filter { $0.status != "published" }
        let attentionItems = activeItems.filter { item in
            let openNotes = item.reviewNotes.filter { !$0.resolved }.count
            return openNotes > 0 || item.unresolvedCount > 0 || item.status != "ready"
        }
        let displayItems = attentionItems.isEmpty ? activeItems : attentionItems
        return Array(displayItems.prefix(15).map(\.id))
    }
}

