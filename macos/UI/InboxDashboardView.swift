import AppKit

// MARK: - 1. Inbox Dashboard View (今天)

final class InboxDashboardView: NSView {
    private let store: WorkspaceStore
    var onSelectItem: ((String, WorkspaceMode) -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onMutated: (() -> Void)?

    private weak var leftCardView: NSView?
    private weak var mutCardView: NSView?
    private var agentLayoutConstraints: [NSLayoutConstraint] = []
    private weak var uploadCoverBtn: NSButton?
    private weak var syncCoversBtn: NSButton?

    private let metricPending = MetricCardView(title: "待审 Agent 提案")
    private let metricBlockers = MetricCardView(title: "阻塞 / 未闭环")
    private let metricReleases = MetricCardView(title: "排期与发布")
    private let metricReach = MetricCardView(title: "累计播放与互动")

    private let proposalsScroll: NSScrollView
    private let proposalsStack: NSStackView
    private let diffScroll: NSScrollView
    private let diffTextView: NSTextView
    private let queueScroll: NSScrollView
    private let queueStack: NSStackView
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
        st.spacing = 12
        st.translatesAutoresizingMaskIntoConstraints = false
        return st
    }()

    private var proposals: [PendingInboxProposal] = []
    private var selectedProposalIndex: Int = 0

    init(store: WorkspaceStore) {
        self.store = store
        (proposalsScroll, proposalsStack) = PanelUI.makeScrollStack(spacing: 8)
        (diffScroll, diffTextView) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 11.5, weight: .regular))
        (queueScroll, queueStack) = PanelUI.makeScrollStack(spacing: 8)
        (mutationsScroll, mutationsStack) = PanelUI.makeScrollStack(spacing: 8)
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let quickHint = PanelUI.makeCaption("快速开始：", size: 12)
        let newIdeaBtn = PanelUI.makeActionButton("+ 新建选题", target: self, action: #selector(newIdeaTapped), prominent: true)
        let captureBtn = PanelUI.makeActionButton("快速捕获 (⇧⌘N)", target: self, action: #selector(quickCaptureTapped))
        let scanBtn = PanelUI.makeActionButton("扫描 / 导入目录…", target: self, action: #selector(scanDirTapped))
        let quickBar = NSStackView(views: [quickHint, newIdeaBtn, captureBtn, scanBtn, NSView()])
        quickBar.orientation = .horizontal
        quickBar.alignment = .centerY
        quickBar.spacing = 8
        quickBar.translatesAutoresizingMaskIntoConstraints = false

        let metricsRow = NSStackView(views: [metricPending, metricBlockers, metricReleases, metricReach])
        metricsRow.orientation = .horizontal
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = 12
        metricsRow.translatesAutoresizingMaskIntoConstraints = false

        // Left column: Inbox proposals (top) + Diff preview (bottom)
        let leftCard = PanelUI.makeCard()
        let propHeaderLbl = PanelUI.makeSectionTitle("Agent Handoff Inbox 提案")
        let refreshBtn = PanelUI.makeActionButton("刷新 Inbox", target: self, action: #selector(refreshTapped))
        let propHeader = NSStackView(views: [propHeaderLbl, NSView(), refreshBtn])
        propHeader.orientation = .horizontal
        propHeader.alignment = .centerY
        propHeader.translatesAutoresizingMaskIntoConstraints = false

        let diffLabel = PanelUI.makeCaption("提案行级 Diff 预览")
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

            proposalsScroll.topAnchor.constraint(equalTo: propHeader.bottomAnchor, constant: 10),
            proposalsScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            proposalsScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),

            diffLabel.topAnchor.constraint(equalTo: proposalsScroll.bottomAnchor, constant: 10),
            diffLabel.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            diffLabel.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),

            diffScroll.topAnchor.constraint(equalTo: diffLabel.bottomAnchor, constant: 6),
            diffScroll.leadingAnchor.constraint(equalTo: leftCard.leadingAnchor, constant: 14),
            diffScroll.trailingAnchor.constraint(equalTo: leftCard.trailingAnchor, constant: -14),
            diffScroll.bottomAnchor.constraint(equalTo: leftCard.bottomAnchor, constant: -14),
            diffScroll.heightAnchor.constraint(equalTo: proposalsScroll.heightAnchor, multiplier: 0.72),
        ])

        // Right column top: Production Queue
        let queueCard = PanelUI.makeCard()
        let queueTitle = PanelUI.makeSectionTitle("今日待推进与阻塞队列")
        queueTitle.translatesAutoresizingMaskIntoConstraints = false
        queueScroll.translatesAutoresizingMaskIntoConstraints = false
        queueCard.addSubview(queueTitle)
        queueCard.addSubview(queueScroll)
        NSLayoutConstraint.activate([
            queueTitle.topAnchor.constraint(equalTo: queueCard.topAnchor, constant: 12),
            queueTitle.leadingAnchor.constraint(equalTo: queueCard.leadingAnchor, constant: 14),
            queueTitle.trailingAnchor.constraint(equalTo: queueCard.trailingAnchor, constant: -14),
            queueScroll.topAnchor.constraint(equalTo: queueTitle.bottomAnchor, constant: 8),
            queueScroll.leadingAnchor.constraint(equalTo: queueCard.leadingAnchor, constant: 14),
            queueScroll.trailingAnchor.constraint(equalTo: queueCard.trailingAnchor, constant: -14),
            queueScroll.bottomAnchor.constraint(equalTo: queueCard.bottomAnchor, constant: -12),
        ])

        // Right column bottom: 3-way partial undo
        let mutCard = PanelUI.makeCard()
        let mutTitle = PanelUI.makeSectionTitle("最近 Agent 变更（3-Way 选择性回滚）")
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

        let rightCol = NSStackView(views: [queueCard, mutCard])
        rightCol.orientation = .vertical
        rightCol.alignment = .leading
        rightCol.spacing = 12
        rightCol.detachesHiddenViews = true
        rightCol.translatesAutoresizingMaskIntoConstraints = false
        queueCard.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true
        mutCard.widthAnchor.constraint(equalTo: rightCol.widthAnchor).isActive = true

        let mutMinH = mutCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 168)
        let queueRatioH = queueCard.heightAnchor.constraint(equalTo: mutCard.heightAnchor, multiplier: 1.15)

        let coverShelfCard = PanelUI.makeCard()
        let shelfTitle = PanelUI.makeSectionTitle("各期视频封面墙 · 点击直达")
        let upCoverBtn = PanelUI.makeActionButton("上传封面…", target: self, action: #selector(uploadSelectedCoverTapped))
        let syncCoversBtn = PanelUI.makeActionButton("同步链接封面", target: self, action: #selector(syncBatchCoversTapped))
        self.uploadCoverBtn = upCoverBtn
        self.syncCoversBtn = syncCoversBtn
        let shelfHdr = NSStackView(views: [shelfTitle, NSView(), upCoverBtn, syncCoversBtn])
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

        let lowerRow = NSStackView(views: [leftCard, rightCol])
        lowerRow.orientation = .horizontal
        lowerRow.alignment = .top
        lowerRow.spacing = 12
        lowerRow.detachesHiddenViews = true
        lowerRow.translatesAutoresizingMaskIntoConstraints = false
        leftCard.heightAnchor.constraint(equalTo: lowerRow.heightAnchor).isActive = true
        rightCol.heightAnchor.constraint(equalTo: lowerRow.heightAnchor).isActive = true
        let leftRatioW = leftCard.widthAnchor.constraint(equalTo: rightCol.widthAnchor, multiplier: 1.08)

        self.leftCardView = leftCard
        self.mutCardView = mutCard
        self.agentLayoutConstraints = [mutMinH, queueRatioH, leftRatioW]

        addSubview(quickBar)
        addSubview(metricsRow)
        addSubview(coverShelfCard)
        addSubview(lowerRow)
        NSLayoutConstraint.activate([
            quickBar.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            quickBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            quickBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            quickBar.heightAnchor.constraint(equalToConstant: 32),

            metricsRow.topAnchor.constraint(equalTo: quickBar.bottomAnchor, constant: 8),
            metricsRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            metricsRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            metricsRow.heightAnchor.constraint(equalToConstant: 92),

            coverShelfCard.topAnchor.constraint(equalTo: metricsRow.bottomAnchor, constant: 10),
            coverShelfCard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            coverShelfCard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            coverShelfCard.heightAnchor.constraint(equalToConstant: 180),

            lowerRow.topAnchor.constraint(equalTo: coverShelfCard.bottomAnchor, constant: 10),
            lowerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            lowerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            lowerRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    func reload() {
        proposals = store.listInboxProposals()
        if selectedProposalIndex >= proposals.count { selectedProposalIndex = 0 }

        let unresolvedNotes = store.items.reduce(0) { $0 + $1.reviewNotes.filter { !$0.resolved }.count }
        let blockedImports = store.items.reduce(0) { $0 + $1.unresolvedCount }
        let publishedCount = store.items.filter { $0.status == "published" }.count
        let scheduledCount = store.items.filter { !($0.scheduledAt ?? "").isEmpty }.count
        let rows = store.metricsRows(for: nil)
        let totalViews = rows.compactMap { (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue }.reduce(0, +)
        let totalLikes = rows.compactMap { (($0["values"] as? [String: Any])?["likes"] as? NSNumber)?.intValue }.reduce(0, +)
        let mutations = store.recentAgentMutations()

        metricPending.update(value: "\(proposals.count)", caption: proposals.isEmpty ? "Inbox 暂无待审提案" : "等待审阅后写入工作台")
        metricBlockers.update(value: "\(unresolvedNotes + blockedImports)", caption: "批注 \(unresolvedNotes) • 未确认文件 \(blockedImports)")
        metricReleases.update(value: "\(scheduledCount)", caption: "已发布 \(publishedCount) • 总条目 \(store.items.count)")
        metricReach.update(value: "\(totalViews)", caption: "赞 \(totalLikes) • 来自 \(rows.count) 条平台快照")

        let showAgent = !proposals.isEmpty
        if !showAgent {
            agentLayoutConstraints.forEach { $0.isActive = false }
        }
        leftCardView?.isHidden = !showAgent
        mutCardView?.isHidden = !showAgent
        if showAgent {
            agentLayoutConstraints.forEach { $0.isActive = true }
        }
        uploadCoverBtn?.isEnabled = !store.items.isEmpty
        syncCoversBtn?.isEnabled = !store.items.isEmpty

        coverStripStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if store.items.isEmpty {
            coverStripStack.addArrangedSubview(PanelUI.makeEmptyState(symbol: "photo.on.rectangle.angled", title: "暂无封面墙内容", subtitle: "点击顶部「+ 新建选题」或「快速捕获」创建第一条视频", actionTitle: "+ 新建选题", target: self, action: #selector(newIdeaTapped)))
        } else {
            for item in store.items.prefix(20) {
                coverStripStack.addArrangedSubview(makeCoverPosterCard(item))
            }
        }

        proposalsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if proposals.isEmpty {
            let empty = PanelUI.makeEmptyState(
                symbol: "tray",
                title: "Inbox 当前没有待审批提案",
                subtitle: "当外部 Agent 将 handoff.v1 / handoff.v2 提案写入 handoff/inbox/ 时，这里会自动显示差异并等待你的批准。"
            )
            PanelUI.addFullWidthRow(empty, to: proposalsStack)
            diffTextView.string = "选中 Inbox 提案后，此处将展示逐行红/绿对比差异。"
        } else {
            for (idx, p) in proposals.enumerated() {
                PanelUI.addFullWidthRow(makeProposalRow(p, index: idx), to: proposalsStack)
            }
            updateSelectedDiffPreview()
        }

        mutationsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if mutations.isEmpty {
            let empty = PanelUI.makeEmptyState(
                symbol: "arrow.uturn.backward.circle",
                title: "暂无 Agent 写入记录",
                subtitle: "批准 Agent 提案后会生成可回滚快照，支持仅撤销 Agent 字段并保留你的手动润色。"
            )
            PanelUI.addFullWidthRow(empty, to: mutationsStack)
        } else {
            for (idx, m) in mutations.prefix(12).enumerated() {
                PanelUI.addFullWidthRow(makeMutationRow(m, index: idx), to: mutationsStack)
            }
        }

        queueStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let activeItems = store.items.filter { $0.status != "published" }
        let attentionItems = activeItems.filter { item in
            let openNotes = item.reviewNotes.filter { !$0.resolved }.count
            return openNotes > 0 || item.unresolvedCount > 0 || item.status != "ready"
        }
        let displayItems = attentionItems.isEmpty ? activeItems : attentionItems
        if displayItems.isEmpty {
            let title = store.items.isEmpty ? "工作台暂无内容" : "今日待办已清空"
            let subtitle = store.items.isEmpty ? "点击顶部「+ 新建选题」、快速捕获（⇧⌘N）或扫描本地项目目录开始。" : "当前条目均已发布；新建下一期选题即可继续排产。"
            let empty = PanelUI.makeEmptyState(symbol: "sparkles", title: title, subtitle: subtitle, actionTitle: "+ 新建选题", target: self, action: #selector(newIdeaTapped))
            PanelUI.addFullWidthRow(empty, to: queueStack)
        } else {
            for item in displayItems.prefix(15) {
                PanelUI.addFullWidthRow(makeQueueRow(item), to: queueStack)
            }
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
        let previewBtn = PanelUI.makeActionButton("看 Diff", target: self, action: #selector(previewProposalTapped(_:)))
        previewBtn.tag = index
        let approveBtn = PanelUI.makeActionButton("批准并应用", target: self, action: #selector(approveProposalTapped(_:)), prominent: p.status == "ready")
        approveBtn.tag = index
        approveBtn.isEnabled = (p.status == "ready")
        let rejectBtn = PanelUI.makeActionButton("拒绝写回 Outbox", target: self, action: #selector(rejectProposalTapped(_:)))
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
        let card = PanelUI.makeCard(radius: 9)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        let actor = m["actorId"] as? String ?? "agent"
        let action = m["action"] as? String ?? "mutation"
        let rev = (m["afterRevision"] as? NSNumber)?.intValue ?? 0
        let badge = PillBadgeView(text: "r\(rev)", tint: .systemIndigo)
        let label = NSTextField(labelWithString: "\(action) • \(actor)")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle

        let undoBtn = PanelUI.makeActionButton("3-Way 回滚", target: self, action: #selector(undoMutationTapped(_:)))
        undoBtn.tag = index
        row.addArrangedSubview(badge)
        row.addArrangedSubview(label)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(undoBtn)
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
        return card
    }

    private func makeCoverPosterCard(_ item: ContentItem) -> NSView {
        let wrap = PanelUI.makeCard(radius: 10)
        wrap.isSelectedCard = (item.id == store.selectedID)

        let thumb = CoverThumbnailView()
        thumb.cornerRadius = 8
        thumb.configure(item: item, image: store.coverImage(for: item), compact: false)
        thumb.widthAnchor.constraint(equalToConstant: 124).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 74).isActive = true
        thumb.onClick = { [weak self] in
            let mode: WorkspaceMode = (item.status == "published") ? .insights : .studio
            self?.onSelectItem?(item.id, mode)
        }
        thumb.onDropFileURL = { [weak self] url in
            _ = self?.store.setCoverImage(itemID: item.id, from: url)
            self?.onMutated?()
        }

        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .labelColor
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingTail

        let viewsCount = store.metricsRows(for: item.id).compactMap { (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue }.reduce(0, +)
        let subStr = viewsCount > 0 ? "\(item.platform ?? "视频") • \(viewsCount) 播放" : (item.platform ?? PanelUI.statusPresentation(item.status).label)
        let sub = NSTextField(labelWithString: subStr)
        sub.font = .systemFont(ofSize: 10)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail

        let col = NSStackView(views: [thumb, title, sub])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 4
        col.translatesAutoresizingMaskIntoConstraints = false
        title.widthAnchor.constraint(equalToConstant: 124).isActive = true
        sub.widthAnchor.constraint(equalToConstant: 124).isActive = true
        PanelUI.pin(col, inside: wrap, insets: NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6))
        wrap.widthAnchor.constraint(equalToConstant: 136).isActive = true
        return wrap
    }

    private func makeQueueRow(_ item: ContentItem) -> NSView {
        let card = PanelUI.makeCard(radius: 10, borderAlpha: 0.06)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10

        let thumb = CoverThumbnailView()
        thumb.cornerRadius = 6
        thumb.configure(item: item, image: store.coverImage(for: item), compact: true)
        thumb.widthAnchor.constraint(equalToConstant: 50).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 38).isActive = true

        let st = PanelUI.statusPresentation(item.status)
        let stBadge = PillBadgeView(text: st.label, tint: st.color)
        let platName = item.platform ?? "未定平台"
        let platBadge = PillBadgeView(text: platName, tint: PanelUI.platformColor(item.platform))

        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail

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
            let extra = NSTextField(labelWithString: notes.joined(separator: " • "))
            extra.font = .systemFont(ofSize: 11)
            extra.textColor = .secondaryLabelColor
            metaRow.addArrangedSubview(extra)
        }

        let textCol = NSStackView(views: [title, metaRow])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 4

        let targetMode: WorkspaceMode = (openNotes > 0 || item.unresolvedCount > 0) ? .review : (item.status == "published" ? .insights : .studio)
        let goTitle = targetMode == .review ? "审片" : (targetMode == .insights ? "复盘" : "创作")
        let goBtn = PanelUI.makeActionButton(goTitle, target: self, action: #selector(jumpToItemTapped(_:)))
        goBtn.identifier = NSUserInterfaceItemIdentifier(item.id)
        goBtn.tag = targetMode.rawValue

        row.addArrangedSubview(thumb)
        row.addArrangedSubview(textCol)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(goBtn)
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10))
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
        alert.messageText = "拒绝 Agent 提案并写入 Outbox"
        alert.informativeText = "请填写拒绝或修改要求，方便下游 Agent 根据 outbox 反馈重写："
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "例如：开头 3 秒不够反常识，且字数超出平台限制"
        alert.accessoryView = field
        alert.addButton(withTitle: "写入 Outbox 并移除提案")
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
        let targetID = store.selectedID ?? store.items.first?.id
        guard let targetID else { return }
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

