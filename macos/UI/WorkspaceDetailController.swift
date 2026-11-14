import AppKit
import Foundation

// MARK: - Detail Workspace Host

final class WorkspaceDetailController: NSViewController {
    private let store: WorkspaceStore
    private let heroCover = CoverThumbnailView()
    private let titleLabel = PanelUI.makeSectionTitle("工作区", size: 19)
    private var modeViewConstraints: [WorkspaceMode: [NSLayoutConstraint]] = [:]
    private let subtitleLabel = PanelUI.makeCaption("", size: 12)
    private let itemPill = PillBadgeView(text: "就绪", tint: .controlAccentColor)
    private lazy var heroCoverBtn = PanelUI.makeActionButton("更换封面…", target: self, action: #selector(uploadHeroCoverTapped))
    private let toastBanner = ToastBannerView()
    private var lastToastText = ""
    private let host = NSView()

    private let inboxView: InboxDashboardView
    private let studioView: StudioWorkspaceView
    private let reviewView: MediaReviewWorkspaceView
    private let scheduleView: SchedulePublishWorkspaceView
    private let insightsView: InsightsRulesWorkspaceView
    let accountsView: AccountsWorkspaceView

    var onJumpItemAndMode: ((String, WorkspaceMode) -> Void)?
    var onSelectMode: ((WorkspaceMode) -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    var onScanDirectory: (() -> Void)?
    var onPickOrCreateItem: (() -> Void)?
    var onMutated: (() -> Void)?

    init(store: WorkspaceStore) {
        self.store = store
        self.inboxView = InboxDashboardView(store: store)
        self.studioView = StudioWorkspaceView(store: store)
        self.reviewView = MediaReviewWorkspaceView(store: store)
        self.scheduleView = SchedulePublishWorkspaceView(store: store)
        self.insightsView = InsightsRulesWorkspaceView(store: store)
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

        let titleRow = NSStackView(views: [titleLabel, itemPill, NSView(), heroCoverBtn])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 10

        let textCol = NSStackView(views: [titleRow, subtitleLabel])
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
            (.insights, insightsView),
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
        reviewView.onRequestScanDirectory = { [weak self] in self?.onScanDirectory?() }
        reviewView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        reviewView.onMutated = { [weak self] in self?.onMutated?() }
        scheduleView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        scheduleView.onMutated = { [weak self] in self?.onMutated?() }
        insightsView.onPickOrCreateItem = { [weak self] in self?.onPickOrCreateItem?() }
        insightsView.onMutated = { [weak self] in self?.onMutated?() }
        insightsView.onOpenAccounts = { [weak self] in self?.onSelectMode?(.accounts) }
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

    func reload(mode: WorkspaceMode) {
        if let err = store.errorMessage, !err.isEmpty, err != lastToastText {
            lastToastText = err
            toastBanner.show(message: err, symbol: "exclamationmark.triangle.fill", tint: ThemeTokens.brandCoral)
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
        subtitleLabel.stringValue = mode.subtitle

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
        insightsView.isHidden = (mode != .insights)
        accountsView.isHidden = (mode != .accounts)
        NSLayoutConstraint.activate(modeViewConstraints[mode] ?? [])

        switch mode {
        case .inbox: inboxView.reload()
        case .studio: studioView.reload()
        case .review: reviewView.reload()
        case .schedule: scheduleView.reload()
        case .insights: insightsView.reload()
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

    func commitActiveEdits() {
        studioView.commitAllEdits()
        scheduleView.commitPendingEdits()
        insightsView.commitPendingEdits()
    }
}

