import AppKit

/// 账号 › 作品: every video the selected platform account has published, with its numbers. Newest first or most
/// played; the first 8 show, the rest one click away. A row opens that video in 复盘.
final class AccountWorksSection: NSView {
    static let initialRows = 8
    private static let sortKey = "CutLoom.accountWorks.sort"

    var onOpenWork: ((String) -> Void)?
    var onConnect: ((AccountRecord) -> Void)?

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let stack = NSStackView()
    private let titleLabel = PanelUI.makeSectionTitle("作品", size: 15)
    private let metaLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private lazy var sortControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["最新", "播放最多"], trackingMode: .selectOne, target: self, action: #selector(sortChanged))
        control.controlSize = .small
        control.segmentStyle = .roundRect
        control.selectedSegment = defaults.integer(forKey: Self.sortKey) == 1 ? 1 : 0
        control.setAccessibilityLabel("作品排序")
        return control
    }()
    private lazy var refreshButton = PanelUI.makeActionButton("刷新作品", target: self, action: #selector(refreshTapped))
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
        refreshButton.controlSize = .small
        refreshButton.toolTip = "从平台取最新的作品和数据（每页 1 次接口额度；第一次会往前翻页拉全）"
        let header = NSStackView(views: [titleLabel, metaLabel, NSView(), sortControl, refreshButton])
        header.alignment = .firstBaseline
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
        return works.sorted { ($0.views ?? -1) > ($1.views ?? -1) }
    }

    private func render() {
        rowsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        guard let account else { isHidden = true; return }
        isHidden = false
        titleLabel.stringValue = "\(PanelUI.displayPlatformName(account.platform)) 作品"
        let works = sorted
        let bound = isBound(account)
        refreshButton.isHidden = !bound
        sortControl.isHidden = works.count < 2
        if works.isEmpty {
            metaLabel.stringValue = ""
            let caption: String, button: NSButton?
            if bound {
                caption = "还没有取过这个账号的作品"
                button = PanelUI.makeActionButton("取一次作品", target: self, action: #selector(refreshTapped), prominent: true)
            } else {
                caption = "连接这个平台的主页后，这里会列出它发过的视频和每条的数据"
                button = PanelUI.makeActionButton("连接…", target: self, action: #selector(connectTapped), prominent: true)
            }
            let label = PanelUI.makeInlineCaption(caption, size: 12, horizontalCompression: .defaultLow)
            let empty = NSStackView(views: [label, NSView()] + [button].compactMap { $0 })
            empty.alignment = .centerY
            empty.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true)
            PanelUI.pin(empty, inside: card, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0))
            PanelUI.addFullWidthRow(card, to: rowsHost)
            return
        }
        let total = works.compactMap(\.views).reduce(0, +)
        var meta = "\(works.count) 条" + (total > 0 ? " · 共 \(PanelUI.formatMetricNumber(total, compact: true)) 播放" : "")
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
        if works.count > visible.count {
            let more = PanelUI.makeInlineButton("显示全部 \(works.count) 条", target: self, action: #selector(showAll))
            PanelUI.addFullWidthRow(NSStackView(views: [more, NSView()]), to: rowsHost)
        }
    }

    private func isBound(_ account: AccountRecord) -> Bool {
        (store.rawState["platformBindings"] as? [String: Any])?[account.id] != nil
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
        render()
    }

    @objc private func showAll() { expanded = true; render() }
    @objc private func mediaChanged() { if !isHiddenOrHasHiddenAncestor, window != nil { render() } }
    @objc private func connectTapped() { if let account { onConnect?(account) } }

    @objc private func refreshTapped() {
        guard let account else { return }
        refreshButton.isEnabled = false
        let original = refreshButton.title
        refreshButton.title = "正在取…"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await AccountWorksRefresher.refresh(store: self.store, accountIDs: [account.id])
            self.refreshButton.title = original
            self.refreshButton.isEnabled = true
            self.store.statusMessage = summary
            self.render()
        }
    }
}
