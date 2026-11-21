import AppKit

final class InboxDashboardView: NSView {
    let store: WorkspaceStore
    var onSelectItem: ((String, WorkspaceMode) -> Void)?
    var onPipelineAction: ((String, PipelineAction) -> Void)?
    var onSelectScheduleDay: ((Date) -> Void)?
    var onBrowseAll: (() -> Void)?
    var onSelectFollowerPlatform: ((String) -> Void)?
    var onOpenWork: ((String) -> Void)?
    var onManageAccounts: (() -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onMutated: (() -> Void)?

    let followerDashboard: InboxFollowerDashboardView
    let insightsView = FollowerInsightsView()
    let healthBar = SystemHealthBar()
    let latestEpisode: LatestEpisodeCard
    private(set) lazy var recentWorks = RecentWorksSection(store: store)
    /// Creation-side pieces (新建选题, 本周节奏, 接着做…) shown only with 设置 › 高级 › 显示创作台与审片.
    private(set) var legacyOnlyViews: [NSView] = []
    /// "followers" | "tikhub" | "sidecar" | "pending" — where to go is the detail controller's call.
    var onHealthSignal: ((String) -> Void)?
    private let defaults: UserDefaults
    private let tracksOnboardingCompletion: Bool
    private var onboardingWorkspace: String?
    private var completedOnboarding = false

    private let weeklyRhythm: InboxWeeklyRhythmView
    private let queueStack = NSStackView()
    private let headerDate = PanelUI.makeInlineCaption("", size: 12)
    private var displayedActions: [String: PipelineAction] = [:]
    private(set) var visibleQueueItemIDs: [String] = []
    var visibleWeekDates: [Date] { weeklyRhythm.dates }
    private(set) var onboardingChecks: [Bool] = []

    private let proposalsScroll: NSScrollView
    private let proposalsStack: NSStackView
    private let diffScroll: NSScrollView
    private let diffTextView: NSTextView
    private let mutationsScroll: NSScrollView
    private let mutationsStack: NSStackView
    private weak var agentRowView: NSView?
    private weak var leftCardView: NSView?
    private weak var mutCardView: NSView?
    private var agentLayoutConstraints: [NSLayoutConstraint] = []
    private var renderedContent: (generation: Int, hash: String, today: Date)?
    private var proposals: [PendingInboxProposal] = []
    private var selectedProposalIndex = 0

    private static let onboardingWorkspaceKey = "CutLoom.creatorPipeline.onboardingWorkspace"
    private static let onboardingDoneKey = "CutLoom.creatorPipeline.onboardingCompleted"
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    init(store: WorkspaceStore, defaults: UserDefaults = .standard, tracksOnboardingCompletion: Bool = false) {
        self.store = store
        self.defaults = defaults
        followerDashboard = InboxFollowerDashboardView(store: store, defaults: defaults)
        weeklyRhythm = InboxWeeklyRhythmView(defaults: defaults)
        latestEpisode = LatestEpisodeCard(defaults: defaults)
        self.tracksOnboardingCompletion = tracksOnboardingCompletion
        if tracksOnboardingCompletion {
            onboardingWorkspace = defaults.string(forKey: Self.onboardingWorkspaceKey)
            completedOnboarding = defaults.bool(forKey: Self.onboardingDoneKey)
        }
        (proposalsScroll, proposalsStack) = PanelUI.makeScrollStack(spacing: 8)
        (diffScroll, diffTextView) = PanelUI.makeTextView(editable: false)
        (mutationsScroll, mutationsStack) = PanelUI.makeScrollStack(spacing: 6)
        super.init(frame: .zero)
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(calendarDayChanged),
                                               name: .NSCalendarDayChanged, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let newIdea = PanelUI.makeActionButton("新建选题", target: self, action: #selector(newIdeaTapped), prominent: true)
        newIdea.controlSize = .large
        let moreItems = [
            NSMenuItem(title: "快速记一笔", action: #selector(quickCaptureTapped), keyEquivalent: "N"),
            NSMenuItem(title: "导入目录…", action: #selector(scanDirTapped), keyEquivalent: ""),
        ]
        moreItems[0].keyEquivalentModifierMask = [.command, .shift]
        for item in moreItems { item.target = self }
        let heading = NSTextField(labelWithString: "今天")
        heading.font = ThemeTokens.Typography.overviewTitle
        healthBar.onActivate = { [weak self] id in self?.onHealthSignal?(id) }
        let dateLine = NSStackView(views: [headerDate, healthBar])
        dateLine.alignment = .centerY
        dateLine.spacing = ThemeTokens.Spacing.lg
        let headingColumn = NSStackView(views: [heading, dateLine])
        headingColumn.orientation = .vertical
        headingColumn.alignment = .leading
        headingColumn.spacing = ThemeTokens.Spacing.xs
        let moreButton = PanelUI.makeMoreMenuButton(moreItems)
        let quickBar = NSStackView(views: [headingColumn, NSView(), newIdea, moreButton])
        quickBar.alignment = .centerY
        quickBar.spacing = ThemeTokens.Spacing.sm

        weeklyRhythm.onSelectDay = { [weak self] date in self?.onSelectScheduleDay?(date) }

        queueStack.orientation = .vertical
        queueStack.alignment = .leading
        queueStack.spacing = 0
        let queueSection = NSStackView()
        queueSection.orientation = .vertical
        queueSection.alignment = .leading
        queueSection.spacing = ThemeTokens.Spacing.sm
        queueSection.addArrangedSubview(PanelUI.makeSectionTitle("接着做"))
        let queueGroup = PanelUI.makeCard()
        PanelUI.pin(queueStack, inside: queueGroup, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
        PanelUI.addFullWidthRow(queueGroup, to: queueSection)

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

        let (bodyScroll, bodyStack) = PanelUI.makeScrollStack(spacing: ThemeTokens.Spacing.xl, insets: PanelUI.overviewInsets,
                                                             maximumWidth: PanelUI.overviewWidth)
        bodyStack.detachesHiddenViews = true
        PanelUI.addFullWidthRow(quickBar, to: bodyStack)
        followerDashboard.onSelectPlatform = { [weak self] platform in self?.onSelectFollowerPlatform?(platform) }
        followerDashboard.onManageAccounts = { [weak self] in self?.onManageAccounts?() }
        followerDashboard.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        PanelUI.addFullWidthRow(followerDashboard, to: bodyStack)
        PanelUI.addFullWidthRow(insightsView, to: bodyStack)
        recentWorks.onOpenWork = { [weak self] id in self?.onOpenWork?(id) }
        recentWorks.onOpenSchedule = { [weak self] in self?.onSelectScheduleDay?(Date()) }
        latestEpisode.onOpen = { [weak self] id in self?.onSelectItem?(id, .insights) }
        PanelUI.addFullWidthRow(latestEpisode, to: bodyStack)
        PanelUI.addFullWidthRow(weeklyRhythm, to: bodyStack)
        PanelUI.addFullWidthRow(queueSection, to: bodyStack)
        PanelUI.addFullWidthRow(recentWorks, to: bodyStack)
        PanelUI.addFullWidthRow(agentRow, to: bodyStack)
        legacyOnlyViews = [newIdea, moreButton, latestEpisode, weeklyRhythm, queueSection]
        PanelUI.pinFill(bodyScroll, inside: self)
    }

    func reload(now: Date = Date()) {
        proposals = store.listInboxProposals()
        if selectedProposalIndex >= proposals.count { selectedProposalIndex = 0 }
        followerDashboard.reload(endingOn: FollowerAPI.day(now))
        insightsView.update(store.followerInsights(days: 7, endingOn: FollowerAPI.day(now)))
        // Only the older creation layout shows it; worked out for nothing otherwise.
        if AppFeatures.showsLegacyCreation { latestEpisode.update(store.latestEpisodeSummary(endingOn: FollowerAPI.day(now))) }
        healthBar.showsOnlyAttention = !AppFeatures.showsLegacyCreation
        healthBar.update(store.systemHealth(now: now))
        reloadAgentSections()
        let legacy = AppFeatures.showsLegacyCreation
        legacyOnlyViews.forEach { $0.isHidden = !legacy }
        recentWorks.isHidden = legacy
        if !legacy { recentWorks.reload(now: now) }

        let calendar = Calendar.autoupdatingCurrent
        let today = calendar.startOfDay(for: now)
        if let renderedContent, renderedContent.generation == store.itemsGeneration,
           renderedContent.hash == store.snapshot.hash, renderedContent.today == today { return }
        renderedContent = (store.itemsGeneration, store.snapshot.hash, today)
        headerDate.stringValue = Self.dateFormatter.string(from: now)
        let pipeline = store.contentPipeline
        let titles = Dictionary(store.items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let scheduled = weeklyRhythm.reload(schedules: pipeline.schedules, titles: titles, today: today, calendar: calendar)

        visibleQueueItemIDs = []
        displayedActions.removeAll(keepingCapacity: true)
        onboardingChecks = []
        queueStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let active = store.items.filter { $0.status != "archived" }
        if reloadOnboarding(items: active, pipeline: pipeline, hasScheduleThisWeek: scheduled.thisWeek > 0) { return }
        reloadQueue(items: active, pipeline: pipeline, scheduledToday: scheduled.today, now: now)
    }

    private func reloadQueue(items: [ContentItem], pipeline: ContentPipeline, scheduledToday: Set<String>, now: Date) {
        let recentCutoff = now.addingTimeInterval(-7 * 86_400)
        let queue = items.enumerated().compactMap { index, item -> QueueEntry? in
            let stage = pipeline.stage(of: item)
            guard stage < .published else { return nil }
            let stalled = pipeline.stalledDays(item, now: now).flatMap { $0 > 7 ? $0 : nil }
            let modified = pipeline.modifiedAt(for: item)
            let priority: Int
            if scheduledToday.contains(item.id) { priority = 0 }
            else if stalled != nil { priority = 1 }
            else if let modified, modified >= recentCutoff && modified <= now { priority = 2 }
            else { priority = 3 }
            return QueueEntry(item: item, stage: stage, stalled: stalled, modified: modified, priority: priority, index: index)
        }.sorted(by: QueueEntry.ranksBefore)
        let displayed = queue.prefix(8)
        visibleQueueItemIDs = displayed.map(\.item.id)
        for (index, entry) in displayed.enumerated() {
            if index > 0 { addQueueSeparator() }
            let action = pipeline.nextAction(for: entry.item, now: now)
            displayedActions[entry.item.id] = action
            PanelUI.addFullWidthRow(makeQueueRow(entry, action: action), to: queueStack)
        }
        if queue.count > displayed.count {
            addQueueSeparator()
            let browse = PanelUI.makeInlineButton("查看全部 →", target: self, action: #selector(browseAll))
            browse.toolTip = "打开内容列表的全部阶段"
            queueStack.addArrangedSubview(browse)
        }
        if queue.isEmpty {
            let empty = PanelUI.makeCaption("暂无待推进内容", size: 12)
            let row = NSView()
            PanelUI.pin(empty, inside: row, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
            PanelUI.addFullWidthRow(row, to: queueStack)
        }
    }

    private func addQueueSeparator() {
        let row = NSView()
        let line = NSBox()
        line.boxType = .separator
        PanelUI.pin(line, inside: row, insets: NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 8))
        row.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        PanelUI.addFullWidthRow(row, to: queueStack)
    }

    private func makeQueueRow(_ entry: QueueEntry, action: PipelineAction) -> NSView {
        let item = entry.item
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.onActivate = { [weak self] in self?.onSelectItem?(item.id, action.workspaceMode) }
        card.toolTip = "\(entry.stage.title) · \(item.title)"
        let title = PanelUI.makeInlineCaption(item.title, size: 13, horizontalCompression: .defaultLow)
        title.font = ThemeTokens.Typography.listTitle
        title.textColor = .labelColor
        title.toolTip = item.title
        let titleBox = NSView()
        PanelUI.pinFill(title, inside: titleBox)
        let titleRow = NSStackView(views: [titleBox])
        titleRow.alignment = .centerY
        titleRow.spacing = ThemeTokens.Spacing.sm
        if let stalled = entry.stalled {
            titleRow.addArrangedSubview(PanelUI.makeInlineCaption("停在\(entry.stage.title) \(stalled) 天"))
        }
        // 「写稿 · 昨天改过」: when it was last touched, in relative words (full time in the tooltip).
        let touched = entry.stalled == nil ? entry.modified : nil
        let nextText = touched.map { date -> String in
            let when = RelativeDateText.string(for: date)
            return "\(action.title) · \(when)\(when.last?.isNumber == true ? " " : "")改过"
        } ?? action.title
        let next = PanelUI.makeInlineCaption(nextText, size: 12, horizontalCompression: .defaultLow)
        next.font = ThemeTokens.Typography.secondaryDigits
        next.toolTip = [action.detail ?? action.title, touched.map { "最后修改 " + RelativeDateText.tooltip(for: $0) }]
            .compactMap { $0 }.joined(separator: "\n")
        let content = NSStackView(views: [titleRow, next])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = ThemeTokens.Spacing.xs
        titleRow.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor).isActive = true
        next.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor).isActive = true

        let button = PanelUI.makeInlineButton(action.title, target: self, action: #selector(runPipelineAction(_:)))
        button.identifier = NSUserInterfaceItemIdentifier(item.id)
        button.tag = action.workspaceMode.rawValue
        button.toolTip = action.detail ?? action.title
        button.setAccessibilityLabel("\(item.title) · \(action.title)")
        card.revealOnHover([button])
        let dot = makePipelineDot(color: entry.stage.dotColor, size: 7)
        dot.toolTip = entry.stage.title
        let row = NSStackView(views: [dot, content, NSView(), button])
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8))
        card.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return card
    }

    private func reloadOnboarding(items: [ContentItem], pipeline: ContentPipeline, hasScheduleThisWeek: Bool) -> Bool {
        guard !completedOnboarding else { return false }
        let workspaceID = store.snapshot.stateID
        if items.isEmpty && onboardingWorkspace != workspaceID {
            onboardingWorkspace = workspaceID
            if tracksOnboardingCompletion { defaults.set(workspaceID, forKey: Self.onboardingWorkspaceKey) }
        }
        guard onboardingWorkspace == workspaceID else { return false }
        let hookItem = items.first(where: pipeline.hasHook(for:))
        let checks = [!items.isEmpty, hookItem != nil, hasScheduleThisWeek]
        if checks.allSatisfy({ $0 }) {
            completedOnboarding = true
            if tracksOnboardingCompletion {
                defaults.set(true, forKey: Self.onboardingDoneKey)
                defaults.removeObject(forKey: Self.onboardingWorkspaceKey)
            }
            return false
        }

        onboardingChecks = checks
        let steps = ["记下一个想法（⇧⌘N）", "写好前 5 秒钩子", "排进这周"]
        let pending = checks.firstIndex(of: false)
        for (index, step) in steps.enumerated() {
            let complete = checks[index]
            let mark = PanelUI.makeSymbolImageView(
                complete ? "checkmark.circle" : "\(index + 1).circle",
                description: complete ? "已完成" : "第 \(index + 1) 步",
                tint: complete ? .systemGreen : .secondaryLabelColor
            )
            let text: NSView
            if pending == index, index == 0 {
                text = PanelUI.makeInlineButton(step, target: self, action: #selector(quickCaptureTapped))
            } else if pending == index, let item = hookItem ?? items.first {
                let button = PanelUI.makeInlineButton(step, target: self, action: #selector(jumpToItemTapped(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(item.id)
                button.tag = (index == 1 ? WorkspaceMode.studio : .schedule).rawValue
                text = button
            } else {
                text = PanelUI.makeInlineCaption(step, size: 12)
            }
            let row = NSStackView(views: [mark, text, NSView()])
            row.alignment = .centerY
            row.spacing = ThemeTokens.Spacing.xs
            let container = NSView()
            PanelUI.pin(row, inside: container, insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            PanelUI.addFullWidthRow(container, to: queueStack)
        }
        return true
    }

    @objc private func runPipelineAction(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let action = displayedActions[id] else { return }
        if let onPipelineAction { onPipelineAction(id, action) }
        else { onSelectItem?(id, action.workspaceMode) }
    }

    @objc private func browseAll() { onBrowseAll?() }

    @objc private func calendarDayChanged() {
        if window != nil && !isHidden { reload() }
    }

    private func reloadAgentSections() {
        let showAgent = !proposals.isEmpty && AppFeatures.showsLegacyCreation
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
        let card = PanelUI.makeCard(filled: false)
        card.isSelectedCard = (index == selectedProposalIndex)
        let col = NSStackView()
        col.orientation = .vertical
        col.spacing = 6
        col.alignment = .leading

        let statusColor: NSColor = p.status == "ready" ? .systemGreen : (p.status == "conflict" ? .systemOrange : .systemRed)
        let badge = StatusDotLabel(text: p.status.uppercased(), tint: statusColor)
        let title = NSTextField(labelWithString: "\(p.action) · \(p.actorID)")
        title.font = ThemeTokens.Typography.listTitle
        let hdr = NSStackView(views: [badge, title, NSView()])
        hdr.orientation = .horizontal
        hdr.spacing = 6

        let msg = PanelUI.makeCaption("\(p.summary)（\(p.statusMessage)）")

        let btns = NSStackView()
        btns.orientation = .horizontal
        btns.spacing = 6
        let previewBtn = PanelUI.makeInlineButton("查看差异", target: self, action: #selector(previewProposalTapped(_:)))
        previewBtn.tag = index
        let approveBtn = PanelUI.makeInlineButton("批准应用", target: self, action: #selector(approveProposalTapped(_:)))
        approveBtn.tag = index
        approveBtn.isEnabled = (p.status == "ready")
        let rejectBtn = PanelUI.makeInlineButton("退回修改", target: self, action: #selector(rejectProposalTapped(_:)))
        rejectBtn.tag = index
        btns.addArrangedSubview(previewBtn)
        btns.addArrangedSubview(approveBtn)
        btns.addArrangedSubview(rejectBtn)
        card.revealOnHover([previewBtn, approveBtn, rejectBtn])

        col.addArrangedSubview(hdr)
        col.addArrangedSubview(msg)
        col.addArrangedSubview(btns)
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        return card
    }

    private func makeMutationRow(_ m: [String: Any], index: Int) -> NSView {
        let card = PanelUI.makeCard(filled: false)
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        let actor = m["actorId"] as? String ?? "AI"
        let action = m["action"] as? String ?? "修改"
        let rev = (m["afterRevision"] as? NSNumber)?.intValue ?? 0
        let label = NSTextField(labelWithString: "\(action) · \(actor)")
        label.font = ThemeTokens.Typography.secondary
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = "\(action) · \(actor) · 修订 \(rev)"

        let undoBtn = PanelUI.makeInlineButton("选择性撤销", target: self, action: #selector(undoMutationTapped(_:)))
        undoBtn.tag = index
        row.addArrangedSubview(label)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(undoBtn)
        card.revealOnHover([undoBtn])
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
        // Applied only as shown: a file rewritten since says so, and the reload shows its new content.
        let shown = proposals[sender.tag]
        let message = store.acceptProposal(at: shown.url, shown: shown.raw)
        if message == WorkspaceStore.proposalChangedMessage { store.errorMessage = message }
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

    var isAgentPanelsHidden: Bool {
        (leftCardView?.isHidden ?? false) && (mutCardView?.isHidden ?? false)
    }
}

private struct QueueEntry {
    let item: ContentItem
    let stage: PipelineStage
    let stalled: Int?
    let modified: Date?
    let priority: Int
    let index: Int

    static func ranksBefore(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
        if lhs.stalled != rhs.stalled { return (lhs.stalled ?? 0) > (rhs.stalled ?? 0) }
        if lhs.modified != rhs.modified { return (lhs.modified ?? .distantPast) > (rhs.modified ?? .distantPast) }
        return lhs.index < rhs.index
    }
}
