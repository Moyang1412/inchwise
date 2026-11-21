import AppKit
import Foundation

// MARK: - Detail Workspace Host

final class WorkspaceDetailController: NSViewController {
    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private var modeViewConstraints: [WorkspaceMode: [NSLayoutConstraint]] = [:]
    private var pageViews: [WorkspaceMode: NSView] = [:]
    private let draftLabel = PanelUI.makeCaption("", size: 12)
    private let draftIcon: NSImageView = {
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "未保存的文字") ?? NSImage())
        icon.contentTintColor = .systemOrange
        return icon
    }()
    private lazy var draftBanner = NSStackView(views: [draftIcon, draftLabel,
        PanelUI.makeActionButton("恢复", target: self, action: #selector(restoreDraftsTapped), prominent: true),
        PanelUI.makeActionButton("丢弃", target: self, action: #selector(discardDraftsTapped))])
    private let draftBannerBox = ThemedLayerView()
    private let recoveryLabel = NSTextField(wrappingLabelWithString: "")
    private lazy var recoveryRow = NSStackView(views: [recoveryLabel,
        PanelUI.makeActionButton("关闭", target: self, action: #selector(closeStartupRecovery))])
    private var draftCount = 0
    var onRestoreDrafts: (() -> Void)?
    var onDiscardDrafts: (() -> Void)?
    var beforeCreatingFollowUp: ((@escaping () -> Void) -> Void)? {
        didSet { insightsView.beforeCreatingFollowUp = beforeCreatingFollowUp }
    }
    var draftBannerText: String? { draftBannerBox.isHidden ? nil : draftLabel.stringValue }
    private let toastBanner = ToastBannerView()
    private var lastToastText = ""
    private var toastExpiry: DispatchSourceTimer?
    private let host = NSView()
    let pipelineBar = ContentPipelineBar()
    private var writingFocused = false

    let inboxView: InboxDashboardView
    let studioView: StudioWorkspaceView
    private let reviewView: MediaReviewWorkspaceView
    private let scheduleView: SchedulePublishWorkspaceView
    private let insightsView: InsightsRulesWorkspaceView
    private let postReviewOverview: PostReviewOverviewView
    lazy var followers = FollowerDashboard(store: store, defaults: defaults)   // account search / claim, shown in a sheet
    private lazy var worksView = WorksReviewView(store: store, defaults: defaults)
    lazy var workReview = WorkReviewView(store: store, defaults: defaults)
    lazy var publishCalendar = PublishCalendarView(store: store, defaults: defaults)
    /// The canvas under every page, with the page's own colour glowing across the top.
    let backdrop = PageBackdropView()
    private let scheduleHost = NSView()
    private var comparingWorks = false
    private var loadedMode: WorkspaceMode = .inbox
    private let postReviewHost = NSView()
    private(set) var showsPostReviewDetail = false
    let accountsView: AccountsWorkspaceView

    var onJumpItemAndMode: ((String, WorkspaceMode) -> Void)?
    var onSelectMode: ((WorkspaceMode) -> Void)?
    var onSelectFollowerPlatform: ((String) -> Void)?
    var onPipelineAction: ((String, PipelineAction) -> Void)?
    var onSelectScheduleDay: ((Date) -> Void)?
    var onBrowseAll: (() -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onBrowseReviewItems: (() -> Void)?
    var onPickManualReviewItem: (() -> Void)?
    var onBindReviewRelease: (() -> Void)?
    var onMutated: (() -> Void)?

    init(store: WorkspaceStore, defaults: UserDefaults = .standard, tracksOnboardingCompletion: Bool = false) {
        self.store = store
        self.defaults = defaults
        self.inboxView = InboxDashboardView(store: store, defaults: defaults, tracksOnboardingCompletion: tracksOnboardingCompletion)
        self.studioView = StudioWorkspaceView(store: store)
        self.reviewView = MediaReviewWorkspaceView(store: store)
        self.scheduleView = SchedulePublishWorkspaceView(store: store)
        self.insightsView = InsightsRulesWorkspaceView(store: store)
        self.postReviewOverview = PostReviewOverviewView(store: store)
        self.accountsView = AccountsWorkspaceView(store: store)
        self.lastToastText = store.statusMessage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = backdrop

        draftBanner.spacing = 8
        draftBanner.alignment = .centerY
        draftBanner.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        draftBannerBox.cornerRadiusValue = 8
        draftBannerBox.dynamicBackgroundProvider = { NSColor.systemOrange.withAlphaComponent(0.14) }
        PanelUI.pinFill(draftBanner, inside: draftBannerBox)
        draftLabel.font = ThemeTokens.Typography.secondary
        draftLabel.textColor = .labelColor
        draftBannerBox.isHidden = true
        recoveryRow.alignment = .centerY
        recoveryRow.spacing = 8
        recoveryRow.isHidden = true
        pipelineBar.isHidden = true
        let mainColumn = NSStackView(views: [pipelineBar, recoveryRow, draftBannerBox, host])
        mainColumn.orientation = .vertical
        mainColumn.alignment = .leading
        mainColumn.spacing = 8
        mainColumn.detachesHiddenViews = true
        recoveryRow.setContentHuggingPriority(.required, for: .vertical)
        draftBannerBox.setContentHuggingPriority(.required, for: .vertical)
        host.widthAnchor.constraint(equalTo: mainColumn.widthAnchor).isActive = true
        pipelineBar.widthAnchor.constraint(equalTo: mainColumn.widthAnchor).isActive = true
        host.translatesAutoresizingMaskIntoConstraints = false

        let pairs: [(WorkspaceMode, NSView)] = [
            (.inbox, inboxView),
            (.studio, studioView),
            (.review, reviewView),
            (.schedule, scheduleHost),
            (.insights, postReviewHost),
            (.accounts, accountsView),
        ]
        // A page joins the window the first time it's shown (attachPage): hidden pages still take part in every
        // layout of the window, and laying out all six at once was most of the wait before the window appeared.
        for (m, v) in pairs {
            v.translatesAutoresizingMaskIntoConstraints = false
            pageViews[m] = v
            modeViewConstraints[m] = [
                v.topAnchor.constraint(equalTo: host.topAnchor),
                v.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ]
        }
        attachPage(.inbox)
        NSLayoutConstraint.activate(modeViewConstraints[.inbox] ?? [])
        // 化繁为简: 排期 and 复盘 show the account-based pages; the item-based ones stay behind 设置 › 高级.
        PanelUI.pinFill(scheduleView, inside: scheduleHost)
        PanelUI.pinFill(publishCalendar, inside: scheduleHost)
        PanelUI.pinFill(workReview, inside: postReviewHost)
        publishCalendar.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        publishCalendar.onOpenItem = { [weak self] id in
            guard AppFeatures.showsLegacyCreation else { return }
            self?.onJumpItemAndMode?(id, .studio)
        }
        workReview.onOpenAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
        accountsView.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        inboxView.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        PanelUI.pinFill(postReviewOverview, inside: postReviewHost)
        PanelUI.pinFill(worksView, inside: postReviewHost)
        worksView.onOpenItem = { [weak self] id in self?.onJumpItemAndMode?(id, .insights) }
        worksView.onRecord = { [weak self] anchor in self?.showRecordDataMenu(from: anchor) }
        worksView.onCompareCohort = { [weak self] in self?.comparingWorks = true; self?.reload(mode: .insights) }
        worksView.onBrowseAll = { [weak self] in self?.onBrowseReviewItems?() }
        followers.browse = { [weak self] in self?.comparingWorks = true; self?.reload(mode: .insights) }
        followers.manage = { [weak self] in self?.dismissAccountConnection() }
        // Account search / claim stays on 账号: the prompt is modal, so there's no reason to jump pages.
        accountsView.onAddPlatform = { [weak self] in self?.presentAccountConnection(nil) }
        accountsView.onConnectAccount = { [weak self] account in self?.presentAccountConnection(account) }
        PanelUI.pinFill(insightsView, inside: postReviewHost)

        inboxView.onSelectItem = { [weak self] id, mode in self?.onJumpItemAndMode?(id, mode) }
        inboxView.onSelectFollowerPlatform = { [weak self] platform in self?.onSelectFollowerPlatform?(platform) }
        inboxView.onManageAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
        inboxView.onHealthSignal = { [weak self] id in
            switch id {
            case "tikhub": (NSApp.delegate as? AppDelegate)?.openSettings(tab: SettingsWindowController.connectionsTab)
            case "followers": self?.onSelectMode?(.accounts)
            default: self?.onSelectMode?(.accounts)   // 侧车 / 待审 both live on 账号
            }
        }
        inboxView.onNewIdea = { [weak self] in self?.onNewIdea?() }
        inboxView.onQuickCapture = { [weak self] in self?.onQuickCapture?() }
        inboxView.onScanDirectory = { [weak self] in self?.onScanDirectory?() }
        inboxView.onMutated = { [weak self] in self?.onMutated?() }
        inboxView.onSelectScheduleDay = { [weak self] date in self?.onSelectScheduleDay?(date) }
        inboxView.onBrowseAll = { [weak self] in self?.onBrowseAll?() }
        inboxView.onPipelineAction = { [weak self] id, action in self?.onPipelineAction?(id, action) }
        pipelineBar.onSelectStage = { [weak self] stage in
            guard let self, let id = self.store.selectedID else { return }
            self.onJumpItemAndMode?(id, stage.workspaceMode)
        }
        pipelineBar.onNextAction = { [weak self] action in
            guard let self, let id = self.store.selectedID else { return }
            self.onPipelineAction?(id, action)
        }
        studioView.onMutated = { [weak self] in self?.onMutated?() }
        studioView.onNewIdea = { [weak self] in self?.onNewIdea?() }
        reviewView.onRequestScanDirectory = { [weak self] in self?.onScanDirectory?() }
        reviewView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        reviewView.onMutated = { [weak self] in self?.onMutated?() }
        scheduleView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        scheduleView.onMutated = { [weak self] in self?.onMutated?() }
        insightsView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        insightsView.onMutated = { [weak self] in self?.onMutated?() }
        insightsView.onOpenAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
        insightsView.onBackToOverview = { [weak self] in
            self?.onSelectMode?(.insights)
        }
        insightsView.onRecordData = { [weak self] anchor in self?.showRecordDataMenu(from: anchor) }
        insightsView.onOpenFollowUp = { [weak self] id in self?.onJumpItemAndMode?(id, .studio) }
        postReviewOverview.onOpenItem = { [weak self] id in self?.onJumpItemAndMode?(id, .insights) }
        postReviewOverview.onOpenList = { [weak self] in self?.onBrowseReviewItems?() }
        postReviewOverview.onOpenAccounts = { [weak self] id in
            if let id { self?.store.selectedAccountID = id }
            self?.onSelectMode?(.accounts)
        }
        postReviewOverview.onRecord = { [weak self] anchor in self?.showRecordDataMenu(from: anchor) }
        // 账号 has already redrawn itself when it reports a change: the app-wide pass that follows leaves it alone.
        accountsView.onMutated = { [weak self] in
            self?.pageJustReloaded = .accounts
            self?.onMutated?()
            self?.pageJustReloaded = nil
        }

        mainColumn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(mainColumn)
        root.addSubview(toastBanner)
        let dismissTap = NSClickGestureRecognizer(target: self, action: #selector(dismissToastTapped))
        toastBanner.addGestureRecognizer(dismissTap)
        NSLayoutConstraint.activate([
            mainColumn.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 12),
            mainColumn.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            mainColumn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            mainColumn.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            toastBanner.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            toastBanner.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
        ])
        view = root
    }

    var isReviewPlayerActive: Bool { reviewView.hasActivePlayer }

    func setPostReviewDetail(_ visible: Bool) {
        showsPostReviewDetail = visible
        comparingWorks = false
    }

    private func showRecordDataMenu(from anchor: NSView) {
        let menu = NSMenu()
        let actions: [(String, Selector)] = [
            ("账号粉丝数据…", #selector(openFollowerDashboard)),
        ]
        for (title, selector) in actions {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        if showsPostReviewDetail, store.selectedItem != nil {
            menu.addItem(.separator())
            menu.addItem(withTitle: "补充发布时间或账号…", action: #selector(bindReviewRelease), keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.minY - 3), in: anchor)
    }

    @objc private func importReviewWorks() { insightsView.importCSVTapped() }
    @objc private func openFollowerDashboard() { onSelectMode?(.accounts) }
    @objc private func bindReviewRelease() { onBindReviewRelease?() }

    @objc private func recordReviewWork() {
        if showsPostReviewDetail && store.selectedItem != nil {
            insightsView.focusManualMetricEntry()
        } else {
            onPickManualReviewItem?()
        }
    }

    @objc private func openSourceReview() {
        guard let itemID = store.selectedID, let sourceID = store.postReviewSourceID(itemID: itemID) else { return }
        onJumpItemAndMode?(sourceID, .insights)
    }

    func focusManualReviewEntry() { insightsView.focusManualMetricEntry() }

    @objc private func importReviewAccounts() {
        let controller = AccountCSVImportPanelController(store: store)
        if controller.runModal(over: view.window) { onMutated?() }
    }

    @objc private func recordReviewAccount() {
        onSelectMode?(.accounts)
        accountsView.manualFormCard.scrollToVisible(accountsView.manualFormCard.bounds)
        accountsView.focusManualSnapshotFormTapped()
    }

    /// 今天 › a platform card: that platform's row in 账号 (the first enabled account on it).
    /// Any published video, from 账号 / 排期 / 今天: show it in 复盘.
    func openWorkReview(_ workID: String) {
        workReview.selectedWorkID = workID
        onSelectMode?(.insights)
        workReview.select(workID: workID)
    }

    func focusFollowerPlatform(_ platform: String) {
        if store.selectedAccountID.flatMap(store.account(byID:))?.platform == platform { accountsView.reload(); return }
        if let account = store.accounts.first(where: { $0.platform == platform && $0.enabled }) ?? store.accounts.first(where: { $0.platform == platform }) {
            store.selectedAccountID = account.id
        }
        accountsView.reload()
    }

    func refreshFollowerTrendColors() { inboxView.followerDashboard.refreshColors() }

    private func attachPage(_ mode: WorkspaceMode) {
        guard let page = pageViews[mode], page.superview == nil else { return }
        host.addSubview(page)
    }

    /// The page last shown, so only a move to another page plays its entrance.
    private var shownMode: WorkspaceMode?

    /// The page that redrew itself just before asking for the app-wide reload (see accountsView.onMutated).
    private var pageJustReloaded: WorkspaceMode?

    func reload(mode: WorkspaceMode) {
        studioView.reconcileGenerationActivities()
        recoveryRow.isHidden = mode != .inbox || recoveryLabel.stringValue.isEmpty
        loadedMode = mode
        refreshPipelineBar()
        let conflict = store.errorMessage?.contains("另一个窗口改了同一条内容，你的修改已留作草稿") == true
        draftBannerBox.isHidden = draftCount == 0 || (mode != .inbox && !conflict)
        if conflict { draftLabel.stringValue = "另一个窗口改了同一条内容，你的修改已留作草稿" }
        if let err = store.errorMessage, !err.isEmpty {
            if err != lastToastText { showSaveFailure(err) }
        } else if !store.statusMessage.isEmpty, store.statusMessage != lastToastText {
            lastToastText = store.statusMessage
            toastBanner.show(message: store.statusMessage, symbol: "checkmark.circle.fill", tint: .systemGreen)
            toastExpiry?.cancel()
            toastExpiry = PanelUI.feedbackTimer(after: .seconds(4)) { [weak self] in self?.toastBanner.hide() }
        }

        if mode != .review {
            reviewView.stopPlayback()
        }
        for (m, constraints) in modeViewConstraints where m != mode {
            NSLayoutConstraint.deactivate(constraints)
        }
        backdrop.mode = mode
        inboxView.isHidden = (mode != .inbox)
        studioView.isHidden = (mode != .studio)
        reviewView.isHidden = (mode != .review)
        let legacy = AppFeatures.showsLegacyCreation
        scheduleHost.isHidden = (mode != .schedule)
        scheduleView.isHidden = (mode != .schedule) || !legacy
        publishCalendar.isHidden = (mode != .schedule) || legacy
        postReviewHost.isHidden = (mode != .insights)
        postReviewOverview.isHidden = showsPostReviewDetail || !comparingWorks
        worksView.isHidden = showsPostReviewDetail || comparingWorks || !legacy
        workReview.isHidden = showsPostReviewDetail || comparingWorks || legacy
        if mode != .insights || workReview.isHidden { workReview.commitNotes(); workReview.stage.stop() }
        insightsView.isHidden = mode != .insights || !showsPostReviewDetail
        if insightsView.isHidden { insightsView.cancelCohortReview() }
        accountsView.isHidden = (mode != .accounts)
        attachPage(mode)
        NSLayoutConstraint.activate(modeViewConstraints[mode] ?? [])
        // Moving to another page: it rises into place (not at launch, and not on a reload of the same page).
        if let shown = shownMode, shown != mode, view.window?.isVisible == true, let page = pageViews[mode] { Motion.pageEnter(page) }
        shownMode = mode

        switch mode {
        case .inbox: inboxView.reload()
        case .studio: studioView.reload()
        case .review: reviewView.reload()
        case .schedule: if legacy { scheduleView.reload() } else { publishCalendar.reload() }
        case .insights:
            if showsPostReviewDetail { insightsView.reload() } else if comparingWorks { postReviewOverview.reload() }
            else if legacy { worksView.reload() } else { workReview.reload() }
        case .accounts:
            // Skipped only when 账号 asked for this pass right after redrawing itself, with nothing changed since
            // (a failed save reloads the workspace from disk without 账号 redrawing).
            if pageJustReloaded != .accounts || accountsView.reloadedAtNotice != store.notifyCount { accountsView.reload() }
        }
    }

    @objc private func dismissToastTapped() {
        toastBanner.hide()
    }

    func selectedItemCommands() -> [NSMenuItem] {
        guard let item = store.selectedItem, loadedMode != .inbox, loadedMode != .accounts,
              loadedMode != .insights || showsPostReviewDetail else { return [] }
        let statusItem = NSMenuItem(title: "变更状态", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: statusItem.title)
        for status in ["idea", "draft", "review", "ready", "scheduled", "published"] {
            let entry = NSMenuItem(title: PanelUI.statusPresentation(status).label, action: #selector(changeItemStatus(_:)), keyEquivalent: "")
            entry.target = self
            entry.state = status == item.status ? .on : .off
            entry.representedObject = status
            menu.addItem(entry)
        }
        statusItem.submenu = menu
        let replaceCover = NSMenuItem(title: "更换封面…", action: #selector(uploadHeroCoverTapped), keyEquivalent: "")
        replaceCover.target = self
        var commands = [statusItem, replaceCover]
        if loadedMode == .studio, store.postReviewSourceID(itemID: item.id) != nil {
            let sourceReview = NSMenuItem(title: "返回来源复盘", action: #selector(openSourceReview), keyEquivalent: "")
            sourceReview.target = self
            commands.append(sourceReview)
        }
        return commands
    }

    @objc private func changeItemStatus(_ sender: NSMenuItem) {
        guard let id = store.selectedID, let status = sender.representedObject as? String else { return }
        let apply = { [weak self] in
            guard let self, var item = self.store.items.first(where: { $0.id == id }), item.status != status else { return }
            item.status = status
            _ = self.store.update(item: item)
            self.onMutated?()
        }
        if let beforeCreatingFollowUp { beforeCreatingFollowUp(apply) } else { apply() }
    }

    @objc private func uploadHeroCoverTapped() {
        guard let item = store.selectedItem else { return }
        let panel = NSOpenPanel()
        panel.title = "为当前视频上传封面图或从视频取帧"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            let apply = { [weak self] in
                guard let self else { return }
                let activity = PanelActivity.begin("读取封面")
                self.store.setCoverImageAsync(itemID: item.id, from: url, loading: {}) { [weak self] _ in
                    PanelActivity.end(activity)
                    self?.onMutated?()
                }
            }
            if let beforeCreatingFollowUp { beforeCreatingFollowUp(apply) } else { apply() }
        }
    }

    @discardableResult
    func commitActiveEdits() -> Bool {
        reviewView.noteDrafts.flush()
        followers.noteDrafts.flush()
        switch loadedMode {
        case .studio: return studioView.commitAllEdits()
        case .schedule: return scheduleView.commitPendingEdits()
        // Not the per-item review: the 复盘 page, whose notes may still be on their 0.8 s save timer.
        case .insights: return showsPostReviewDetail ? insightsView.commitPendingEdits() : workReview.commitNotes()
        default: return true
        }
    }

    func discardPendingEdits(itemID: String?) {
        studioView.discardPendingEdits()
        scheduleView.discardPendingEdits()
        insightsView.discardStyleEdits()
        if loadedMode == .insights, !showsPostReviewDetail { workReview.discardPendingNotes() }
        if let itemID { reviewView.discardNote(itemID: itemID) }
    }

    func showSaveFailure(_ message: String) {
        toastExpiry?.cancel()
        lastToastText = message
        toastBanner.show(message: message, symbol: "exclamationmark.triangle.fill", tint: .systemRed)
    }

    func showSaveWarning(_ message: String) {
        toastExpiry?.cancel()
        toastBanner.show(message: message, symbol: "exclamationmark.triangle.fill", tint: .systemOrange)
    }

    func setDraftCount(_ count: Int) {
        draftCount = count
        draftLabel.stringValue = "发现 \(count) 处上次没保存的文字"
    }

    func restoreNoteDraft(_ draft: DraftBuffer) {
        if draft.key.hasPrefix("review-note:") {
            reviewView.restoreNote(itemID: String(draft.key.dropFirst("review-note:".count)), text: draft.text)
        } else if draft.key.hasPrefix("follower-note:") {
            followers.restoreNote(scope: String(draft.key.dropFirst("follower-note:".count)), text: draft.text)
        }
    }

    func refreshStudioAfterRecovery() { studioView.reload() }

    func showStartupRecovery(_ message: String) {
        recoveryLabel.stringValue = message
        recoveryLabel.font = ThemeTokens.Typography.caption
        recoveryRow.isHidden = false
    }

    @objc private func closeStartupRecovery() {
        recoveryLabel.stringValue = ""
        recoveryRow.isHidden = true
    }

    private func refreshPipelineBar() {
        guard AppFeatures.showsLegacyCreation, !writingFocused, loadedMode == .studio || loadedMode == .review || loadedMode == .schedule,
              let item = store.selectedItem else {
            pipelineBar.isHidden = true
            return
        }
        let pipeline = store.contentPipeline
        pipelineBar.update(stage: pipeline.stage(of: item), action: pipeline.nextAction(for: item, now: Date()),
                           reviewDetail: pipeline.reviewDetail(for: item), itemID: item.id)
        pipelineBar.isHidden = false
    }

    var showsTimeMarks: Bool { studioView.showsTimeMarks }
    func toggleTimeMarks() { studioView.toggleTimeMarks() }

    func setWritingFocus(_ focused: Bool) {
        writingFocused = focused
        studioView.setWritingFocus(focused)
        refreshPipelineBar()
    }

    func selectCalendarDay(_ day: Date) { scheduleView.selectCalendarDay(day) }
    func applyCalendarMode(_ mode: CalendarDisplayMode) { scheduleView.applyCalendarMode(mode) }

    func focusPipelineAction(_ kind: PipelineAction.Kind) {
        switch kind {
        case .writeHook: studioView.focusPipelineHook()
        case .writeScript: focusScript()
        case .linkMedia: reviewView.importVideoTapped()
        case .resolveNotes: reviewView.focusPipelineReview(openNote: true)
        case .reviewMedia: reviewView.focusPipelineReview(openNote: false)
        case .schedule: scheduleView.focusScheduleTime()
        case .recordMetrics: focusManualReviewEntry()
        case .writeConclusion: insightsView.editPostReviewConclusion()
        case .publish, .viewRetro: break
        }
    }

    func focusScript() {
        studioView.seg.selectedSegment = 0
        studioView.showActiveTab()
        view.window?.makeFirstResponder(studioView.scriptTextView)
    }

    @objc private func restoreDraftsTapped() { onRestoreDrafts?() }
    @objc private func discardDraftsTapped() { onDiscardDrafts?() }
}

