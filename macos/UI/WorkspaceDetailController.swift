import AppKit
import Foundation

// MARK: - Page host: 今天 · 排期 · 复盘 · 账号 · 对标

final class WorkspaceDetailController: NSViewController {
    let store: WorkspaceStore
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
    var draftBannerText: String? { draftBannerBox.isHidden ? nil : draftLabel.stringValue }
    private let toastBanner = ToastBannerView()
    private var lastToastText = ""
    private var toastExpiry: DispatchSourceTimer?
    private let host = NSView()

    let inboxView: InboxDashboardView
    var accountConnectSheet: AccountConnectSheet?
    var publishScheduleSheet: PublishScheduleSheet?
    lazy var workReview = WorkReviewView(store: store, defaults: defaults)
    lazy var publishCalendar = PublishCalendarView(store: store, defaults: defaults)
    lazy var benchmarkStudio = BenchmarkWorkspaceView(store: store, defaults: defaults)
    let accountsView: AccountsWorkspaceView
    /// The canvas under every page, with the page's own colour glowing across the top.
    let backdrop = PageBackdropView()
    private var loadedMode: WorkspaceMode = .inbox

    var onSelectMode: ((WorkspaceMode) -> Void)?
    var onSelectFollowerPlatform: ((String) -> Void)?
    var onSelectScheduleDay: ((Date) -> Void)?
    var onMutated: (() -> Void)?

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        self.inboxView = InboxDashboardView(store: store, defaults: defaults)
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
        let mainColumn = NSStackView(views: [recoveryRow, draftBannerBox, host])
        mainColumn.orientation = .vertical
        mainColumn.alignment = .leading
        mainColumn.spacing = 8
        mainColumn.detachesHiddenViews = true
        recoveryRow.setContentHuggingPriority(.required, for: .vertical)
        draftBannerBox.setContentHuggingPriority(.required, for: .vertical)
        host.widthAnchor.constraint(equalTo: mainColumn.widthAnchor).isActive = true
        host.translatesAutoresizingMaskIntoConstraints = false

        let pairs: [(WorkspaceMode, NSView)] = [
            (.inbox, inboxView),
            (.schedule, publishCalendar),
            (.insights, workReview),
            (.accounts, accountsView),
            (.benchmarks, benchmarkStudio),
        ]
        // A page joins the window the first time it's shown (attachPage): hidden pages still take part in every
        // layout of the window.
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
        wirePages()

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

    func showWeeklyReport() {
        InsightWindows.shared.showWeeklyReport(store: store) { [weak self] id in self?.openFromInsight(id) }
    }

    func showReviewPatterns() {
        InsightWindows.shared.showPatterns(store: store) { [weak self] id in self?.openFromInsight(id) }
    }

    /// A video clicked in 周报 / 复盘规律: the main window comes forward on it.
    private func openFromInsight(_ workID: String) {
        view.window?.makeKeyAndOrderFront(nil)
        openWorkReview(workID)
    }

    private func wirePages() {
        publishCalendar.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        publishCalendar.onCreateSchedule = { [weak self] day in self?.presentPublishScheduleSheet(defaultDay: day) }
        publishCalendar.onEditSchedule = { [weak self] id in
            guard let record = self?.store.publishSchedule(id: id) else { return }
            self?.presentPublishScheduleSheet(editing: record)
        }
        publishCalendar.onDeleteSchedule = { [weak self] id in self?.deletePublishScheduleWithConfirmation(id: id) }
        workReview.onOpenAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
        workReview.onOpenWeeklyReport = { [weak self] in self?.showWeeklyReport() }
        workReview.onOpenPatterns = { [weak self] in self?.showReviewPatterns() }
        accountsView.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        inboxView.onOpenWork = { [weak self] id in self?.openWorkReview(id) }
        accountsView.onNewAccount = { [weak self] brand in self?.presentAccountConnectSheet(brand: brand) }
        accountsView.onEditAccount = { [weak self] account in self?.presentAccountConnectSheet(editing: account) }
        accountsView.onConnectAccount = { [weak self] account in self?.presentAccountConnectSheet(account: account) }
        accountsView.onOpenSidecarLogin = { [weak self] account in
            self?.accountsView.openSidecarLogin(for: account)
        }
        inboxView.onSelectFollowerPlatform = { [weak self] platform in self?.onSelectFollowerPlatform?(platform) }
        inboxView.onManageAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
        inboxView.onHealthSignal = { [weak self] id in
            switch id {
            case "tikhub": (NSApp.delegate as? AppDelegate)?.openSettings(tab: SettingsWindowController.connectionsTab)
            default: self?.onSelectMode?(.accounts)   // 粉丝数据 / 侧车 / 待审 all live on 账号
            }
        }
        inboxView.onMutated = { [weak self] in self?.onMutated?() }
        inboxView.onSelectScheduleDay = { [weak self] date in self?.onSelectScheduleDay?(date) }
        benchmarkStudio.onConvertToSchedule = { [weak self] video in
            self?.convertBenchmarkToSchedule(video)
        }
        benchmarkStudio.onMutated = { [weak self] in
            self?.pageJustReloaded = .benchmarks
            self?.onMutated?()
            self?.pageJustReloaded = nil
        }
        // 账号 has already redrawn itself when it reports a change: the app-wide pass that follows leaves it alone.
        accountsView.onMutated = { [weak self] in
            self?.pageJustReloaded = .accounts
            self?.onMutated?()
            self?.pageJustReloaded = nil
        }
    }

    /// Any published video, from 账号 / 排期 / 今天: show it in 复盘.
    func openWorkReview(_ workID: String) {
        workReview.selectedWorkID = workID
        onSelectMode?(.insights)
        workReview.select(workID: workID)
    }

    /// Any saved benchmark video, from ⌘K palette: show it in 对标.
    func openBenchmarkVideo(_ videoID: String) {
        benchmarkStudio.selectedVideoID = videoID
        onSelectMode?(.benchmarks)
        benchmarkStudio.openVideo(videoID)
    }

    /// 今天 / 菜单栏 › a platform card: that platform's row in 账号 (scoped to `brand` when selected).
    func focusFollowerPlatform(_ platform: String, brand: String? = nil) {
        let matchesBrand: (AccountRecord) -> Bool = { account in
            guard let brand, !brand.isEmpty else { return true }
            return account.brand == brand
        }
        if let selected = store.selectedAccountID.flatMap(store.account(byID:)),
           selected.platform == platform, matchesBrand(selected) {
            accountsView.reload()
            return
        }
        if let account = store.accounts.first(where: { $0.platform == platform && $0.enabled && matchesBrand($0) })
            ?? store.accounts.first(where: { $0.platform == platform && matchesBrand($0) })
            ?? store.accounts.first(where: { $0.platform == platform && $0.enabled })
            ?? store.accounts.first(where: { $0.platform == platform }) {
            store.selectedAccountID = account.id
        }
        accountsView.reload()
    }

    /// 今天 › a day in the week: that day on 排期.
    func selectCalendarDay(_ day: Date) { publishCalendar.goTo(day: FollowerAPI.day(day)) }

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
        recoveryRow.isHidden = mode != .inbox || recoveryLabel.stringValue.isEmpty
        loadedMode = mode
        draftBannerBox.isHidden = draftCount == 0 || mode != .inbox
        if let err = store.errorMessage, !err.isEmpty {
            if err != lastToastText { showSaveFailure(err) }
        } else if !store.statusMessage.isEmpty, store.statusMessage != lastToastText {
            lastToastText = store.statusMessage
            toastBanner.show(message: store.statusMessage, symbol: "checkmark.circle.fill", tint: .systemGreen)
            toastExpiry?.cancel()
            toastExpiry = PanelUI.feedbackTimer(after: .seconds(4)) { [weak self] in self?.toastBanner.hide() }
        }

        for (m, constraints) in modeViewConstraints where m != mode {
            NSLayoutConstraint.deactivate(constraints)
        }
        backdrop.mode = mode
        for (m, page) in pageViews { page.isHidden = m != mode }
        if mode != .insights { _ = workReview.commitNotes(); workReview.stage.stop() }
        if mode != .benchmarks { _ = benchmarkStudio.commitNotes(); benchmarkStudio.videoStage.stop() }
        attachPage(mode)
        NSLayoutConstraint.activate(modeViewConstraints[mode] ?? [])
        // Moving to another page: it rises into place (not at launch, and not on a reload of the same page).
        if let shown = shownMode, shown != mode, view.window?.isVisible == true, let page = pageViews[mode] { Motion.pageEnter(page) }
        shownMode = mode

        switch mode {
        case .inbox: inboxView.reload()
        case .schedule: publishCalendar.reload()
        case .insights: workReview.reload()
        case .accounts:
            // Skipped only when 账号 asked for this pass right after redrawing itself, with nothing changed since
            // (a failed save reloads the workspace from disk without 账号 redrawing).
            if pageJustReloaded != .accounts || accountsView.reloadedAtNotice != store.notifyCount { accountsView.reload() }
        case .benchmarks:
            if pageJustReloaded != .benchmarks { benchmarkStudio.reload() }
        }
    }

    @objc private func dismissToastTapped() { toastBanner.hide() }

    /// 复盘's notes and 对标's breakdown notes: saved now.
    @discardableResult
    func commitActiveEdits() -> Bool {
        if loadedMode == .insights { return workReview.commitNotes() }
        if loadedMode == .benchmarks { return benchmarkStudio.commitNotes() }
        return true
    }

    func discardPendingEdits() {
        if loadedMode == .insights { workReview.discardPendingNotes() }
        if loadedMode == .benchmarks { benchmarkStudio.discardPendingNotes() }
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
        guard draft.key.hasPrefix("follower-note:") else { return }
        let scope = String(draft.key.dropFirst("follower-note:".count))
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            var notes = store.rawState["followerReviewNotes"] as? [[String: String]] ?? []
            let entry = ["scope": scope, "text": text, "date": FollowerAPI.day()]
            if !notes.contains(where: { $0["scope"] == scope && $0["text"] == text }) {
                notes.append(entry)
                store.rawState["followerReviewNotes"] = notes
                _ = try? store.persist(reason: "restore_follower_note")
            }
        }
        store.clearDraftBuffer(key: draft.key)
    }

    func showStartupRecovery(_ message: String) {
        recoveryLabel.stringValue = message
        recoveryLabel.font = ThemeTokens.Typography.caption
        recoveryRow.isHidden = false
    }

    @objc private func closeStartupRecovery() {
        recoveryLabel.stringValue = ""
        Motion.setRevealed(recoveryRow, shown: false)
    }

    @objc private func restoreDraftsTapped() { onRestoreDrafts?() }
    @objc private func discardDraftsTapped() { onDiscardDrafts?() }
}
