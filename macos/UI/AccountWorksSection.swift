import AppKit

/// 账号 › 作品: every video the selected platform account has published, with its numbers. Newest first or most
/// played; the first 8 show, the rest one click away. A row opens that video in 复盘.
final class AccountWorksSection: NSView {
    static let initialRows = 8
    private static let sortKey = "CutLoom.accountWorks.sort"

    var onOpenWork: ((String) -> Void)?
    var onConnect: ((AccountRecord) -> Void)?
    var onOpenSidecarLogin: ((AccountRecord) -> Void)?
    var onFocusManualEntry: ((AccountRecord) -> Void)?

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let stack = NSStackView()
    /// A part of the platform above it (「B站 · 墨点实验室」), so it isn't a fourth bold heading on the page.
    private let titleLabel: NSTextField = {
        let label = PanelUI.makeSectionTitle("作品")
        label.font = ThemeTokens.Typography.listTitle
        return label
    }()
    private let metaLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private lazy var sortControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["最新", "播放最多"], trackingMode: .selectOne, target: self, action: #selector(sortChanged))
        control.controlSize = .small
        control.segmentStyle = .roundRect
        control.selectedSegment = defaults.integer(forKey: Self.sortKey) == 1 ? 1 : 0
        control.setAccessibilityLabel("作品排序")
        return control
    }()
    private lazy var refreshButton = PanelUI.makePillButton("刷新作品", symbol: "arrow.clockwise", target: self, action: #selector(refreshTapped), style: .quiet)
    private var fetching = false
    /// Rows rise in once, right after a fetch (not on every redraw).
    private var animateRows = false
    private let rowsHost = NSStackView()
    private var account: AccountRecord?
    private var expanded = false
    private(set) var rows: [PublishedWorkRow] = []

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("accounts.works")
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        PanelUI.pinFill(stack, inside: self)
        refreshButton.toolTip = "从平台取最新的作品和数据（每页 1 次接口额度；第一次会往前翻页拉全）"
        let header = NSStackView(views: [titleLabel, metaLabel, NSView(), sortControl, refreshButton])
        header.alignment = .centerY
        header.spacing = ThemeTokens.Spacing.sm
        metaLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        PanelUI.addFullWidthRow(header, to: stack)
        rowsHost.orientation = .vertical
        rowsHost.alignment = .width
        rowsHost.spacing = 2
        PanelUI.addFullWidthRow(rowsHost, to: stack)
        NotificationCenter.default.addObserver(self, selector: #selector(mediaChanged), name: .accountAvatarsDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    func show(account: AccountRecord?) {
        if account?.id != self.account?.id { expanded = false }
        self.account = account
        render()
    }

    private var sorted: [PublishedWork] {
        guard let account else { return [] }
        let works = store.publishedWorks(accountID: account.id)
        guard sortControl.selectedSegment == 1 else { return works }
        return works.sorted { ($0.reviewBasis.value ?? -1) > ($1.reviewBasis.value ?? -1) }
    }

    private func render() {
        rowsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        guard let account else { isHidden = true; return }
        isHidden = false
        // The platform is named in the header above (账号 › the selected platform).
        titleLabel.stringValue = "作品"
        let privatePlays = PublishedWork.platformsWithoutPublicPlays.contains(account.platform)
        sortControl.setLabel(privatePlays ? "赞最多" : "播放最多", forSegment: 1)
        let works = sorted
        let bound = isBound(account)
        refreshButton.isHidden = !bound
        sortControl.isHidden = works.count < 2
        if works.isEmpty {
            metaLabel.stringValue = ""
            let caption: String
            var buttons: [NSButton] = []
            if bound {
                caption = fetching ? "正在一页页取这个账号的作品…" : "还没有取过这个账号的作品"
                let btn = PanelUI.makePillButton(fetching ? "正在取…" : "取一次作品", symbol: "arrow.down.circle", target: self, action: #selector(refreshTapped))
                btn.isEnabled = !fetching
                buttons = [btn]
            } else if account.platform == "视频号" {
                caption = "粘贴一条自己的视频号作品链接即可自动绑定并拉取作品，或打开浏览器助手扫码登录视频号助手采集粉丝"
                let linkBtn = PanelUI.makePillButton("粘贴作品链接绑定…", symbol: "link", target: self, action: #selector(connectTapped))
                let qrBtn = PanelUI.makeInlineButton("扫码登录视频号助手…", target: self, action: #selector(sidecarLoginTapped))
                buttons = [linkBtn, qrBtn]
            } else if FollowerAPI.platforms.contains(account.platform) {
                caption = "连接这个平台的主页后，这里会列出它发过的视频和每条的数据"
                buttons = [PanelUI.makePillButton("连接…", symbol: "link", target: self, action: #selector(connectTapped))]
            } else {
                caption = "此平台暂不支持自动拉取作品列表。可在下方「浏览器助手」登录采集粉丝数，或直接手动录入快照。"
                let browserBtn = PanelUI.makePillButton("打开浏览器助手登录…", symbol: "globe", target: self, action: #selector(sidecarLoginTapped), style: .quiet)
                let manualBtn = PanelUI.makeInlineButton("去录入快照", target: self, action: #selector(manualEntryTapped))
                buttons = [browserBtn, manualBtn]
            }
            let label = PanelUI.makeInlineCaption(caption, size: 12, horizontalCompression: .defaultLow)
            let art = LineArtView(fetching ? .fetching : .works, tint: BrandGlyphs.gradient(for: .accounts).0, size: CGSize(width: 84, height: 60))
            let buttonRow = NSStackView(views: buttons)
            buttonRow.orientation = .horizontal
            buttonRow.alignment = .centerY
            buttonRow.spacing = 10
            let words = NSStackView(views: [label, buttonRow])
            words.orientation = .vertical
            words.alignment = .leading
            words.spacing = 8
            let empty = NSStackView(views: [art, words, NSView()])
            empty.alignment = .centerY
            empty.spacing = ThemeTokens.Spacing.md
            empty.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true)
            PanelUI.pin(empty, inside: card, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
            PanelUI.addFullWidthRow(card, to: rowsHost)
            return
        }
        let total = works.compactMap(\.views).reduce(0, +)
        let likesTotal = works.compactMap(\.likes).reduce(0, +)
        let metricSummary = total > 0 ? " · 共 \(PanelUI.formatMetricNumber(total, compact: true)) 播放"
            : (privatePlays && likesTotal > 0 ? " · 共 \(PanelUI.formatMetricNumber(likesTotal, compact: true)) 赞" : "")
        var meta = "\(works.count) 条" + metricSummary
        if let fetched = works.compactMap(\.fetchedAt).max() { meta += " · " + Self.relative(fetched) + "更新" }
        metaLabel.stringValue = meta
        PanelUI.addFullWidthRow(PublishedWorkRow.header(leading: 72), to: rowsHost)
        let visible = expanded ? works : Array(works.prefix(Self.initialRows))
        for work in visible {
            let row = PublishedWorkRow(work: work)
            row.onActivate = { [weak self] in self?.onOpenWork?(work.id) }
            rows.append(row)
            PanelUI.addFullWidthRow(row, to: rowsHost)
        }
        if animateRows {
            animateRows = false
            layoutSubtreeIfNeeded()
            for (index, row) in rows.enumerated() { Motion.enter(row, delay: Double(index) * 0.035, offset: 10) }
        }
        if works.count > visible.count {
            let more = PanelUI.makeInlineButton("显示全部 \(works.count) 条", target: self, action: #selector(showAll))
            PanelUI.addFullWidthRow(NSStackView(views: [more, NSView()]), to: rowsHost)
        }
    }

    private func isBound(_ account: AccountRecord) -> Bool {
        // The same test the refresh uses: a built-in default counts, a binding left from another platform doesn't.
        FollowerRefreshCoordinator.binding(for: account, in: store) != nil
    }

    static func relative(_ date: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        if minutes < 24 * 60 { return "\(minutes / 60) 小时前" }
        return PublishedWorkFormat.day(date)
    }

    @objc private func sortChanged() {
        defaults.set(sortControl.selectedSegment, forKey: Self.sortKey)
        if window != nil { Motion.crossfade(rowsHost, duration: Motion.quick, key: "works.sort") }
        render()
    }

    @objc private func showAll() {
        expanded = true
        if window != nil { Motion.crossfade(rowsHost, duration: Motion.reveal, key: "works.expand") }
        render()
    }
    @objc private func mediaChanged() { if !isHiddenOrHasHiddenAncestor, window != nil { render() } }
    @objc private func connectTapped() { if let account { onConnect?(account) } }
    @objc private func sidecarLoginTapped() { if let account { onOpenSidecarLogin?(account) } }
    @objc private func manualEntryTapped() { if let account { onFocusManualEntry?(account) } }

    @objc private func refreshTapped() {
        guard let account, !fetching else { return }
        refreshButton.isEnabled = false
        let original = refreshButton.title
        refreshButton.title = "正在取…"
        fetching = true
        render()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await AccountWorksRefresher.refresh(store: self.store, accountIDs: [account.id])
            self.refreshButton.title = original
            self.refreshButton.isEnabled = true
            self.fetching = false
            self.animateRows = true
            self.store.statusMessage = summary
            self.render()
        }
    }
}
