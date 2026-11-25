import AppKit

/// 今天 › click a platform card: a small card with each account on that platform — photo, name, followers and how
/// they moved, a 30-day line, and its latest videos. Click the same card, press Esc, click anywhere else or leave
/// the app to close it; clicking another platform card moves it there and swaps the content in place.
@MainActor
final class PlatformPeekController: NSObject, NSPopoverDelegate {
    var onOpenAccount: ((AccountRecord) -> Void)?
    var onOpenWork: ((String) -> Void)?
    /// The platform whose card the peek is attached to (nil once it closes) — the card draws its active ring from it.
    var onActiveChange: ((String?) -> Void)?
    var onHidePlatform: ((String) -> Void)?
    /// The brand 今天 is narrowed to (「全部账号 ▾」); nil shows every account on the platform.
    var brand: String?

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let popover = NSPopover()
    private weak var anchor: NSView?
    private(set) var platform: String?
    private var monitors: [Any] = []
    private var resignObserver: NSObjectProtocol?

    init(store: WorkspaceStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        super.init()
        // Closing is ours (see installMonitors): AppKit's transient modes close on the very click that should move
        // the peek to another card, which is what made it flicker and reopen.
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
    }

    var isShown: Bool { popover.isShown }
    private var shownView: PlatformPeekView?
    var contentForTest: PlatformPeekView? { shownView }

    func toggle(platform: String, anchor: NSView) {
        if popover.isShown, self.platform == platform { close(); return }
        show(platform: platform, anchor: anchor)
    }

    func show(platform: String, anchor: NSView) {
        // Already open — another card, or this card's content refreshed after 取作品: swap in place.
        let switching = popover.isShown
        let view = PlatformPeekView(platform: platform, store: store, defaults: defaults, brand: brand)
        view.onOpenAccount = { [weak self] account in self?.close(); self?.onOpenAccount?(account) }
        view.onOpenWork = { [weak self] id in self?.close(); self?.onOpenWork?(id) }
        view.onFetchWorks = { [weak self] account in self?.fetchWorks(account) }
        view.onHidePlatform = { [weak self] in self?.close(); self?.onHidePlatform?(platform) }
        let (controller, size) = Self.container(for: view, room: PopoverPlacement.roomBelow(of: anchor))
        shownView = view
        self.platform = platform
        self.anchor = anchor
        if switching {
            // Moving to another card: AppKit's own move-and-resize animation slides the old bubble across the page
            // while the new rows arrive — two motions fighting. Jump instead, then let the new content fade up once.
            popover.animates = false
            popover.contentViewController = controller
            popover.contentSize = size
            PopoverPlacement.showBelow(popover, of: anchor)
            popover.animates = true
        } else {
            popover.contentViewController = controller
            popover.contentSize = size
            PopoverPlacement.showBelow(popover, of: anchor)
        }
        view.animateIn(switching: switching)
        installMonitors()
        onActiveChange?(platform)
    }

    /// 取作品 from inside the card: one works request for that account, then the card refreshes in place.
    private func fetchWorks(_ account: AccountRecord) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await AccountWorksRefresher.refresh(store: self.store, accountIDs: [account.id])
            guard self.popover.isShown, self.platform == account.platform, let anchor = self.anchor else { return }
            self.show(platform: account.platform, anchor: anchor)
        }
    }

    func reanchor(_ anchor: NSView) {
        guard popover.isShown, anchor.window != nil else { close(); return }
        self.anchor = anchor
        PopoverPlacement.showBelow(popover, of: anchor)
    }

    /// The card at its natural height when that fits under the anchor; otherwise capped there and scrolling, so it
    /// always opens downward instead of jumping above or beside the card.
    /// Tall enough for one full row of account columns (header, line, two works, button) on a small screen.
    static let minimumHeight: CGFloat = 420

    static func container(for view: PlatformPeekView, room: CGFloat) -> (NSViewController, NSSize) {
        let controller = NSViewController()
        view.layoutSubtreeIfNeeded()
        let natural = view.fittingSize
        let height = min(natural.height, max(minimumHeight, room))
        guard height < natural.height else {
            controller.view = view
            return (controller, natural)
        }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: natural.width, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let document = PeekScrollDocument(frame: NSRect(origin: .zero, size: natural))
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = document.bounds
        view.autoresizingMask = [.width]
        document.addSubview(view)
        scroll.documentView = document
        controller.view = scroll
        return (controller, NSSize(width: natural.width, height: height))
    }

    func close() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let click = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            let peekWindow = self.popover.contentViewController?.view.window
            if event.window === peekWindow { return event }
            // A click on a platform card is the card's to handle (toggle or move); anything else closes.
            if let anchor = self.anchor, let window = anchor.window, event.window === window,
               let hit = window.contentView?.hitTest(event.locationInWindow), hit is FollowerPlatformCard { return event }
            self.close()
            return event
        }) { monitors.append(click) }
        if let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.popover.isShown, event.keyCode == 53 else { return event }
            self.close()
            return nil
        }) { monitors.append(key) }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    func popoverDidClose(_ notification: Notification) {
        removeMonitors()
        platform = nil
        onActiveChange?(nil)
    }
}

final class PlatformPeekView: ThemedLayerView {
    static let width: CGFloat = 348
    /// One account's column. Accounts sit side by side (up to three a row) so a platform with two accounts shows
    /// both at once instead of a tall stack that only fits one under the card.
    static let columnWidth: CGFloat = 320

    static func columns(for accounts: Int) -> Int { accounts <= 3 ? max(1, accounts) : 2 }

    static func width(forColumns columns: Int) -> CGFloat {
        columns <= 1 ? width : 28 + CGFloat(columns) * columnWidth + CGFloat(columns - 1) * 28.5
    }
    var onOpenAccount: ((AccountRecord) -> Void)?
    var onOpenWork: ((String) -> Void)?
    var onFetchWorks: ((AccountRecord) -> Void)?
    var onHidePlatform: (() -> Void)?
    private let content = NSStackView()
    private(set) var accountIDs: [String] = []
    private(set) var workRows: [PublishedWorkRow] = []
    private var charts: [NSView] = []
    private var avatars: [NSView] = []

    init(platform: String, store: WorkspaceStore, defaults: UserDefaults, brand: String? = nil) {
        let accounts = store.accounts.filter { $0.platform == platform && $0.enabled && (brand == nil || $0.brand == brand) }
        let shown = Array(accounts.prefix(4))
        let columns = Self.columns(for: shown.count)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width(forColumns: columns), height: 200))
        identifier = NSUserInterfaceItemIdentifier("today.platform-peek.\(platform)")
        dynamicBackgroundProvider = { SketchStyle.paper }
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: Self.width(forColumns: columns)),
        ])

        accountIDs = accounts.map(\.id)
        addPlatformHeader(platform, accounts: accounts.count, store: store, brand: brand)
        if accounts.isEmpty {
            add(PanelUI.makeCaption("这个平台还没有启用的账号。", size: 12))
        }
        let platformFollowers = shown.count > 1 ? store.followerTrend(platform: platform, days: 7, brand: brand).currentFollowers : nil
        let rows = stride(from: 0, to: shown.count, by: columns).map { Array(shown[$0..<min($0 + columns, shown.count)]) }
        for (rowIndex, rowAccounts) in rows.enumerated() {
            if rowIndex > 0 { add(Self.hairline()) }
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 14
            for (index, account) in rowAccounts.enumerated() {
                if index > 0 {
                    let divider = ThemedLayerView()
                    divider.dynamicBackgroundProvider = { SketchStyle.inkFaint }
                    row.addArrangedSubview(divider)
                    divider.widthAnchor.constraint(equalToConstant: 0.75).isActive = true
                    divider.heightAnchor.constraint(equalTo: row.heightAnchor).isActive = true
                }
                let column = NSStackView()
                column.orientation = .vertical
                column.alignment = .leading
                column.spacing = 12
                column.widthAnchor.constraint(equalToConstant: columns <= 1 ? Self.width - 28 : Self.columnWidth).isActive = true
                addAccount(account, into: column, compact: columns > 1, platformFollowers: platformFollowers,
                           store: store, defaults: defaults)
                row.addArrangedSubview(column)
                columnsForTest.append(column)
            }
            row.addArrangedSubview(NSView())
            add(row)
        }
        if accounts.count > 4 {
            add(PanelUI.makeInlineCaption("还有 \(accounts.count - 4) 个账号，在账号页查看", size: 11))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private(set) var columnsForTest: [NSStackView] = []

    private func add(_ view: NSView, to stack: NSStackView? = nil) {
        let target = stack ?? content
        target.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: target.widthAnchor, constant: -(target.edgeInsets.left + target.edgeInsets.right)).isActive = true
    }

    private static func hairline() -> NSView {
        let line = ThemedLayerView()
        line.dynamicBackgroundProvider = { SketchStyle.inkFaint }
        line.heightAnchor.constraint(equalToConstant: 0.75).isActive = true
        return line
    }

    /// Which card this is, at a glance: platform dot + name, how many accounts, their followers together.
    private func addPlatformHeader(_ platform: String, accounts: Int, store: WorkspaceStore, brand: String?) {
        let dot = StatusDotLabel.platform(platform)
        let total = store.followerTrend(platform: platform, days: 7, brand: brand).currentFollowers
        var parts = ["\(accounts) 个账号"]
        if let total { parts.append("共 \(PanelUI.formatMetricNumber(total, compact: true)) 粉丝") }
        let caption = PanelUI.makeInlineCaption(parts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        let hide = PanelUI.makeInlineButton("隐藏", target: self, action: #selector(hidePlatformTapped))
        hide.toolTip = "在今天隐藏这个平台的卡片（账号和数据都保留，可在今天底部恢复）"
        hide.controlSize = .small
        let row = NSStackView(views: [dot, NSView(), caption, hide])
        row.distribution = .fill
        row.alignment = .centerY
        add(row)
        add(Self.hairline())
    }

    /// `compact` (side-by-side columns): a lower line and the two latest works, so the card fits under the cards.
    private func addAccount(_ account: AccountRecord, into column: NSStackView, compact: Bool, platformFollowers: Int?,
                            store: WorkspaceStore, defaults: UserDefaults) {
        func add(_ view: NSView) { self.add(view, to: column) }
        let trend = store.followerTrend(accountID: account.id, days: 30)
        let avatar = BrandAvatarView.forAccount(account, store: store, diameter: 44)
        avatars.append(avatar)
        let name = NSTextField(labelWithString: account.displayName.isEmpty ? account.brand : account.displayName)
        name.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        // Under the name: what the header doesn't already say — the account's share of the platform's followers when
        // there are several, and the brand when it differs from the name (never 「B站 · 名字」 again).
        var subParts: [String] = []
        if let platformFollowers, platformFollowers > 0, let own = trend.latestFollowers {
            subParts.append("占这个平台 \(Int((Double(own) / Double(platformFollowers) * 100).rounded()))% 粉丝")
        }
        if !account.brand.isEmpty, account.brand != name.stringValue { subParts.append(account.brand) }
        let sub = PanelUI.makeInlineCaption(subParts.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        sub.isHidden = subParts.isEmpty
        let nameColumn = NSStackView(views: [name, sub])
        nameColumn.orientation = .vertical
        nameColumn.alignment = .leading
        nameColumn.spacing = 2
        nameColumn.setContentHuggingPriority(.init(1), for: .horizontal)

        let followers = NSTextField(labelWithString: trend.latestFollowers.map { PanelUI.formatMetricNumber($0) } ?? "—")
        followers.font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        followers.alignment = .right
        let followerCaption = PanelUI.makeInlineCaption("粉丝", size: 10)
        followerCaption.alignment = .right
        let numberColumn = NSStackView(views: [followers, followerCaption])
        numberColumn.orientation = .vertical
        numberColumn.alignment = .trailing
        numberColumn.spacing = 0
        let header = NSStackView(views: [avatar, nameColumn, numberColumn])
        header.alignment = .centerY
        header.distribution = .fill
        header.spacing = 10
        add(header)
        // The photo and name open the account, like 「在账号页查看」.
        header.toolTip = "在账号页查看"
        header.identifier = NSUserInterfaceItemIdentifier(account.id)
        header.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(headerClicked(_:))))
        headers.append(header)

        let today = Self.pill("今天", trend.todayDelta, defaults: defaults)
        // 30 天 when there's a point that far back; otherwise the span the history actually covers.
        let known = trend.points.enumerated().filter { $0.element.followers != nil }
        let span = known.count >= 2 ? (known.last?.offset ?? 0) - (known.first?.offset ?? 0) : 0
        let spanDelta = known.count >= 2 ? (known.last?.element.followers ?? 0) - (known.first?.element.followers ?? 0) : nil
        let week = trend.periodDelta != nil || span == 0
            ? Self.pill("30 天", trend.periodDelta, defaults: defaults)
            : Self.pill("近 \(span) 天", spanDelta, defaults: defaults)
        let works = store.publishedWorks(accountID: account.id)
        var pills: [NSView] = [today, week]
        if !works.isEmpty {
            let total = works.compactMap(\.views).reduce(0, +)
            let caption = PanelUI.makeInlineCaption("\(works.count) 条作品" + (total > 0 ? " · \(PanelUI.formatMetricNumber(total, compact: true)) 播放" : ""),
                                                    size: 11, horizontalCompression: .defaultLow)
            pills += [NSView(), caption]
        }
        let pillRow = NSStackView(views: pills)
        pillRow.distribution = .fill
        pillRow.spacing = 6
        pillRow.alignment = .centerY
        add(pillRow)

        if trend.points.contains(where: { $0.followers != nil }) {
            let chart = FollowerTrendView(points: trend.points, dailyDeltas: trend.dailyDeltas, defaults: defaults, usesOwnFocus: false)
            chart.tint = PanelUI.platformColor(account.platform)
            chart.heightAnchor.constraint(equalToConstant: compact ? 60 : 72).isActive = true
            add(chart)
            charts.append(chart)
        }

        if works.isEmpty, FollowerRefreshCoordinator.binding(for: account, in: store) != nil {
            let note = PanelUI.makeInlineCaption("还没取过这个账号的作品", size: 11, horizontalCompression: .defaultLow)
            let fetch = PanelUI.makeInlineButton("取作品（翻页拉全，每页 1 次额度）", target: self, action: #selector(fetchWorksTapped(_:)))
            fetch.identifier = NSUserInterfaceItemIdentifier(account.id)
            let row = NSStackView(views: [note, NSView(), fetch])
            row.distribution = .fill
            row.alignment = .centerY
            add(row)
        }
        if !works.isEmpty {
            let title = PanelUI.makeSectionTitle("最近作品", size: 11)
            title.textColor = .secondaryLabelColor
            add(title)
            column.setCustomSpacing(4, after: title)
            for work in works.prefix(compact ? 2 : 3) {
                let row = PublishedWorkRow(work: work, compact: true)
                row.onActivate = { [weak self] in self?.onOpenWork?(work.id) }
                workRows.append(row)
                add(row)
                column.setCustomSpacing(0, after: row)
            }
        }

        let openAccount = PanelUI.makeActionButton("在账号页查看", target: self, action: #selector(openAccountTapped(_:)))
        openAccount.identifier = NSUserInterfaceItemIdentifier(account.id)
        openAccount.controlSize = .small
        var buttons: [NSView] = [openAccount, NSView()]
        if let url = URL(string: account.url), ["https", "http"].contains(url.scheme ?? "") {
            let profile = PanelUI.makeInlineButton("打开主页 ↗", target: self, action: #selector(openProfileTapped(_:)))
            profile.identifier = NSUserInterfaceItemIdentifier(account.url)
            buttons.append(profile)
        }
        let footer = NSStackView(views: buttons)
        footer.distribution = .fill
        footer.alignment = .centerY
        add(footer)
        column.setCustomSpacing(14, after: column.arrangedSubviews[column.arrangedSubviews.count - 2])
        accountsByID[account.id] = account
    }

    private var accountsByID: [String: AccountRecord] = [:]
    private var headers: [NSView] = []

    override func resetCursorRects() {
        super.resetCursorRects()
        for header in headers where !header.isHidden {
            addCursorRect(convert(header.bounds, from: header), cursor: .pointingHand)
        }
    }

    @objc private func headerClicked(_ recognizer: NSClickGestureRecognizer) {
        guard let id = recognizer.view?.identifier?.rawValue, let account = accountsByID[id] else { return }
        onOpenAccount?(account)
    }

    private static func pill(_ label: String, _ value: Int?, defaults: UserDefaults) -> PillLabel {
        let amount = value.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—"
        let tint = value.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? .secondaryLabelColor
        return PillLabel(text: "\(label) \(amount)", tint: tint, digits: true)
    }

    @objc private func openAccountTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let account = accountsByID[id] else { return }
        onOpenAccount?(account)
    }

    @objc private func hidePlatformTapped() { onHidePlatform?() }

    @objc private func fetchWorksTapped(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let account = accountsByID[id] else { return }
        sender.isEnabled = false
        sender.title = "正在取…"
        onFetchWorks?(account)
    }

    @objc private func openProfileTapped(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Opening: rows fade in and rise one after another (30 ms apart, capped so the last lands within ~0.3 s),
    /// each avatar springs in, and each 30-day line draws from left to right. Moving to another platform card
    /// replays it tighter, so the swap reads as a quick refresh rather than a new window.
    func animateIn(switching: Bool) {
        layoutSubtreeIfNeeded()
        if switching {
            // One piece, quick: the whole card fades up 4 pt, and only the lines redraw.
            Motion.enter(content, offset: 4)
            for (index, chart) in charts.enumerated() { Motion.drawIn(chart, delay: 0.05 + Double(index) * 0.06, duration: 0.45) }
            return
        }
        for (index, view) in content.arrangedSubviews.enumerated() {
            Motion.enter(view, delay: Double(min(index, 9)) * 0.03, offset: 8)
        }
        for (index, avatar) in avatars.enumerated() { Motion.pop(avatar, delay: 0.04 + Double(index) * 0.08) }
        for (index, chart) in charts.enumerated() { Motion.drawIn(chart, delay: 0.1 + Double(index) * 0.08) }
    }
}

/// Flipped so a scrolling card starts at its top.
private final class PeekScrollDocument: NSView {
    override var isFlipped: Bool { true }
}
