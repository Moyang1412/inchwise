import AppKit
import Foundation

// MARK: - Detail Workspace Host

final class WorkspaceDetailController: NSViewController {
    private let store: WorkspaceStore
    private let heroCover = CoverThumbnailView()
    private let titleLabel = PanelUI.makeSectionTitle("工作区", size: 19)
    private var modeViewConstraints: [WorkspaceMode: [NSLayoutConstraint]] = [:]
    private let subtitleLabel = PanelUI.makeCaption("", size: 12)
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
    private var draftCount = 0
    var onRestoreDrafts: (() -> Void)?
    var onDiscardDrafts: (() -> Void)?
    var beforeCreatingFollowUp: ((@escaping () -> Void) -> Void)? {
        didSet { insightsView.beforeCreatingFollowUp = beforeCreatingFollowUp }
    }
    var draftBannerText: String? { draftBannerBox.isHidden ? nil : draftLabel.stringValue }
    private let itemPill = PillBadgeView(text: "就绪", tint: .controlAccentColor)
    private lazy var heroCoverBtn = PanelUI.makeActionButton("更换封面…", target: self, action: #selector(uploadHeroCoverTapped))
    private lazy var sourceReviewButton = PanelUI.makeActionButton("返回来源复盘", target: self, action: #selector(openSourceReview))
    private let toastBanner = ToastBannerView()
    private var lastToastText = ""
    private let host = NSView()

    private let inboxView: InboxDashboardView
    let studioView: StudioWorkspaceView
    private let reviewView: MediaReviewWorkspaceView
    private let scheduleView: SchedulePublishWorkspaceView
    private let insightsView: InsightsRulesWorkspaceView
    private let postReviewOverview: PostReviewOverviewView
    private lazy var followers = FollowerDashboard(store: store)
    private var comparingWorks = false
    private var loadedMode: WorkspaceMode = .inbox
    private let postReviewHost = NSView()
    private(set) var showsPostReviewDetail = false
    let accountsView: AccountsWorkspaceView

    var onJumpItemAndMode: ((String, WorkspaceMode) -> Void)?
    var onSelectMode: ((WorkspaceMode) -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onBrowseReviewItems: (() -> Void)?
    var onPickManualReviewItem: (() -> Void)?
    var onBindReviewRelease: (() -> Void)?
    var onMutated: (() -> Void)?

    init(store: WorkspaceStore) {
        self.store = store
        self.inboxView = InboxDashboardView(store: store)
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
        let root = ThemedPaneBackgroundView()

        heroCover.cornerRadius = 8
        heroCover.widthAnchor.constraint(equalToConstant: 56).isActive = true
        heroCover.heightAnchor.constraint(equalToConstant: 42).isActive = true
        heroCover.onClick = { [weak self] in self?.uploadHeroCoverTapped() }
        heroCover.onDropFileURL = { [weak self] url in
            guard let self, let item = self.store.selectedItem else { return }
            _ = self.store.setCoverImage(itemID: item.id, from: url)
            self.onMutated?()
        }

        let titleRow = NSStackView(views: [titleLabel, itemPill, NSView(), sourceReviewButton, heroCoverBtn])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 10

        draftBanner.spacing = 8
        draftBanner.alignment = .centerY
        draftBanner.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        draftBannerBox.cornerRadiusValue = 8
        draftBannerBox.dynamicBackgroundProvider = { NSColor.systemOrange.withAlphaComponent(0.14) }
        PanelUI.pinFill(draftBanner, inside: draftBannerBox)
        draftLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        draftLabel.textColor = .labelColor
        draftBannerBox.isHidden = true
        let textCol = NSStackView(views: [titleRow, draftBannerBox, subtitleLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 3
        titleRow.widthAnchor.constraint(equalTo: textCol.widthAnchor).isActive = true

        let headerBar = NSStackView(views: [heroCover, textCol])
        headerBar.orientation = .horizontal
        headerBar.alignment = .centerY
        headerBar.spacing = 12
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        host.translatesAutoresizingMaskIntoConstraints = false

        let pairs: [(WorkspaceMode, NSView)] = [
            (.inbox, inboxView),
            (.studio, studioView),
            (.review, reviewView),
            (.schedule, scheduleView),
            (.insights, postReviewHost),
            (.accounts, accountsView),
        ]
        for (m, v) in pairs {
            v.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(v)
            modeViewConstraints[m] = [
                v.topAnchor.constraint(equalTo: host.topAnchor),
                v.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(modeViewConstraints[.inbox] ?? [])
        PanelUI.pinFill(postReviewOverview, inside: postReviewHost)
        PanelUI.pinFill(followers, inside: postReviewHost)
        followers.browse = { [weak self] in self?.comparingWorks = true; self?.reload(mode: .insights) }
        followers.manage = { [weak self] in self?.onSelectMode?(.accounts) }
        accountsView.onAddPlatform = { [weak self] in self?.onSelectMode?(.insights); self?.followers.searchPrompt() }
        PanelUI.pinFill(insightsView, inside: postReviewHost)

        inboxView.onSelectItem = { [weak self] id, mode in self?.onJumpItemAndMode?(id, mode) }
        inboxView.onSelectAccount = { [weak self] accountID in
            guard let self else { return }
            if !accountID.isEmpty {
                self.store.selectedAccountID = accountID
            }
            self.onSelectMode?(.accounts)
        }
        inboxView.onNewIdea = { [weak self] in self?.onNewIdea?() }
        inboxView.onQuickCapture = { [weak self] in self?.onQuickCapture?() }
        inboxView.onScanDirectory = { [weak self] in self?.onScanDirectory?() }
        inboxView.onMutated = { [weak self] in self?.onMutated?() }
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
        accountsView.onMutated = { [weak self] in self?.onMutated?() }

        root.addSubview(headerBar)
        root.addSubview(host)
        root.addSubview(toastBanner)
        let dismissTap = NSClickGestureRecognizer(target: self, action: #selector(dismissToastTapped))
        toastBanner.addGestureRecognizer(dismissTap)
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            toastBanner.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            toastBanner.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),

            host.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 10),
            host.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            host.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            host.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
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
            ("平台粉丝与作品…", #selector(openFollowerDashboard)),
        ]
        for (title, selector) in actions {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        if showsPostReviewDetail, store.selectedItem != nil {
            menu.addItem(.separator())
            menu.addItem(withTitle: "补充发布时间／账号…", action: #selector(bindReviewRelease), keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.minY - 3), in: anchor)
    }

    @objc private func importReviewWorks() { insightsView.importCSVTapped() }
    @objc private func openFollowerDashboard() { onSelectMode?(.insights) }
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

    func reload(mode: WorkspaceMode) {
        loadedMode = mode
        draftBannerBox.isHidden = mode != .inbox || draftCount == 0
        sourceReviewButton.isHidden = mode != .studio || store.selectedID.flatMap { store.postReviewSourceID(itemID: $0) } == nil
        if let err = store.errorMessage, !err.isEmpty {
            if err != lastToastText { showSaveFailure(err) }
        } else if !store.statusMessage.isEmpty, store.statusMessage != lastToastText {
            lastToastText = store.statusMessage
            toastBanner.show(message: store.statusMessage, symbol: "checkmark.circle.fill", tint: ThemeTokens.brandBlue)
        }

        if mode == .inbox {
            heroCover.isHidden = true
            heroCoverBtn.isHidden = true
            titleLabel.stringValue = "今天 · 工作台总览"
            itemPill.update(text: "\(store.items.count) 条内容", tint: .controlAccentColor)
        } else if mode == .accounts {
            heroCover.isHidden = true
            heroCoverBtn.isHidden = true
            titleLabel.stringValue = "账号 · 粉丝与平台数据"
            let enabledCount = store.accounts.filter(\.enabled).count
            itemPill.update(text: "\(enabledCount)/\(store.accounts.count) 个启用账号", tint: .controlAccentColor)
        } else if mode == .insights && !showsPostReviewDetail {
            heroCover.isHidden = true
            heroCoverBtn.isHidden = true
            titleLabel.stringValue = comparingWorks ? "历史作品复盘" : "账号复盘"
            itemPill.update(text: "发布后数据", tint: .controlAccentColor)
        } else if let item = store.selectedItem {
            heroCover.isHidden = false
            heroCoverBtn.isHidden = false
            heroCover.configure(item: item, image: store.coverImage(for: item), compact: true)
            titleLabel.stringValue = "\(mode.title) — \(item.title)"
            let st = PanelUI.statusPresentation(item.status)
            itemPill.update(text: "\(st.label)\(item.platform.map { " · \($0)" } ?? "")", tint: st.color)
        } else {
            heroCover.isHidden = true
            heroCoverBtn.isHidden = true
            titleLabel.stringValue = mode.title
            itemPill.update(text: "无选中条目", tint: .secondaryLabelColor)
        }
        subtitleLabel.stringValue = mode == .insights && !showsPostReviewDetail
            ? "看各平台粉丝变化，记下下一条想试什么" : mode.subtitle

        if mode != .review {
            reviewView.stopPlayback()
        }
        for (m, constraints) in modeViewConstraints where m != mode {
            NSLayoutConstraint.deactivate(constraints)
        }
        inboxView.isHidden = (mode != .inbox)
        studioView.isHidden = (mode != .studio)
        reviewView.isHidden = (mode != .review)
        scheduleView.isHidden = (mode != .schedule)
        postReviewHost.isHidden = (mode != .insights)
        postReviewOverview.isHidden = showsPostReviewDetail || !comparingWorks
        followers.isHidden = showsPostReviewDetail || comparingWorks
        insightsView.isHidden = mode != .insights || !showsPostReviewDetail
        if insightsView.isHidden { insightsView.cancelCohortReview() }
        accountsView.isHidden = (mode != .accounts)
        NSLayoutConstraint.activate(modeViewConstraints[mode] ?? [])

        switch mode {
        case .inbox: inboxView.reload()
        case .studio: studioView.reload()
        case .review: reviewView.reload()
        case .schedule: scheduleView.reload()
        case .insights:
            if showsPostReviewDetail { insightsView.reload() } else if comparingWorks { postReviewOverview.reload() } else { followers.reload() }
        case .accounts: accountsView.reload()
        }
    }

    @objc private func dismissToastTapped() {
        toastBanner.hide()
    }

    @objc private func uploadHeroCoverTapped() {
        guard let item = store.selectedItem else { return }
        let panel = NSOpenPanel()
        panel.title = "为当前视频上传封面图或从视频取帧"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            _ = store.setCoverImage(itemID: item.id, from: url)
            onMutated?()
        }
    }

    @discardableResult
    func commitActiveEdits() -> Bool {
        reviewView.noteDrafts.flush()
        followers.noteDrafts.flush()
        switch loadedMode {
        case .studio: return studioView.commitAllEdits()
        case .schedule: return scheduleView.commitPendingEdits()
        case .insights: return showsPostReviewDetail ? insightsView.commitPendingEdits() : true
        default: return true
        }
    }

    func discardPendingEdits(itemID: String?) {
        studioView.discardPendingEdits()
        scheduleView.discardPendingEdits()
        insightsView.discardStyleEdits()
        if let itemID { reviewView.discardNote(itemID: itemID) }
    }

    func showSaveFailure(_ message: String) {
        lastToastText = message
        toastBanner.show(message: message, symbol: "exclamationmark.triangle.fill", tint: .systemRed)
    }

    func showSaveWarning(_ message: String) {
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

    @objc private func restoreDraftsTapped() { onRestoreDrafts?() }
    @objc private func discardDraftsTapped() { onDiscardDrafts?() }
}

