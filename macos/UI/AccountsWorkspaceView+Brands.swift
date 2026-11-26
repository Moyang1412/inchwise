import AppKit

/// 账号 page, account-first (docs/design/workspace-redesign.md): an 账号 is a brand/person (墨点实验室, 莫扬);
/// its 平台 (B站, 小红书 …) hang under it. `AccountRecord` stays one row per platform; this groups by `brand`.
struct AccountPlatformStat: Equatable {
    let followers: Int?
    let weekDelta: Int?
    let todayDelta: Int?
    let latestDate: String?
    let connected: Bool
    let canConnect: Bool
}

extension AccountsWorkspaceView {
    var brandOrder: [String] {
        var order: [String] = []
        for account in store.accounts where !order.contains(account.brand) { order.append(account.brand) }
        return order
    }

    /// The brand whose detail is shown: the selected platform's brand, else the first brand.
    var selectedBrand: String? {
        if let id = store.selectedAccountID, let account = store.account(byID: id) { return account.brand }
        return brandOrder.first
    }

    func platformStats() -> [String: AccountPlatformStat] {
        let day = FollowerAPI.day()
        var stats: [String: AccountPlatformStat] = [:]
        for account in store.accounts {
            let trend = store.followerTrend(accountID: account.id, days: 7, endingOn: day)
            stats[account.id] = AccountPlatformStat(
                followers: trend.latestFollowers, weekDelta: trend.periodDelta, todayDelta: trend.todayDelta,
                latestDate: trend.latestDate, connected: FollowerRefreshCoordinator.binding(for: account, in: store) != nil,
                canConnect: FollowerAPI.platforms.contains(account.platform))
        }
        return stats
    }

    static func sum(_ values: [Int?]) -> Int? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    static func signed(_ value: Int?) -> String {
        value.map { ($0 > 0 ? "+" : "") + PanelUI.formatMetricNumber($0) } ?? "—"
    }

    // MARK: Left: one card per 账号

    func reloadBrandList(stats: [String: AccountPlatformStat]) {
        leftListStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        brandCards.removeAll()
        guard !store.accounts.isEmpty else {
            let empty = PanelUI.makeEmptyState(
                symbol: "person.crop.circle.badge.plus", brand: .accounts,
                title: "还没有账号",
                subtitle: "一个账号是一个品牌或一个人，下面挂它在各平台的主页。",
                actionTitle: "新增账号…", target: self, action: #selector(newBrandTapped))
            PanelUI.addFullWidthRow(empty, to: leftListStack)
            return
        }
        let selected = selectedBrand
        for brand in brandOrder {
            let card = makeBrandCard(brand, stats: stats, selected: brand == selected)
            brandCards[brand] = card
            PanelUI.addFullWidthRow(card, to: leftListStack)
        }
    }

    private func makeBrandCard(_ brand: String, stats: [String: AccountPlatformStat], selected: Bool) -> NSView {
        let accounts = store.accounts.filter { $0.brand == brand }
        let enabled = accounts.filter(\.enabled)
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.identifier = NSUserInterfaceItemIdentifier("accounts.brand.\(brand)")
        card.isSelectedCard = selected

        let avatar = BrandAvatarView.forBrand(brand, store: store, diameter: 34)
        let name = NSTextField(labelWithString: brand)
        name.font = ThemeTokens.Typography.listTitle
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let total = Self.sum(enabled.map { stats[$0.id]?.followers })
        let today = Self.sum(enabled.map { stats[$0.id]?.todayDelta })
        var metaText = total.map { FollowerStatusItemController.compact($0) + "粉丝" } ?? "还没有数据"
        if let today { metaText += " · 今天 " + Self.signed(today) }
        let meta = Self.oneLine(metaText, font: ThemeTokens.Typography.secondaryDigits, color: .secondaryLabelColor)

        let dots = NSStackView(views: accounts.map { PlatformDotView(platform: $0.platform, hollow: !$0.enabled) })
        dots.spacing = 4
        let text = NSStackView(views: [name, meta, dots])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        for label in [name, meta] { label.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true }
        let row = NSStackView(views: [avatar, text])
        row.alignment = .top
        row.spacing = ThemeTokens.Spacing.md
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))

        card.onActivate = { [weak self] in self?.selectBrand(brand) }
        card.menu = makeBrandMenu(brand)
        card.setAccessibilityLabel("\(brand)，\(metaText)，\(accounts.count) 个平台")
        return card
    }

    func selectBrand(_ brand: String) {
        guard selectedBrand != brand || store.selectedAccountID == nil else { return }
        store.selectedAccountID = store.accounts.first { $0.brand == brand && $0.enabled }?.id
            ?? store.accounts.first { $0.brand == brand }?.id
        reload()
    }

    func remainingPlatforms(for brand: String) -> [String] {
        let used = Set(store.accounts.filter { $0.brand == brand }.map(\.platform))
        return AccountRecord.supportedPlatforms.filter { !used.contains($0) }
    }

    func makeBrandMenu(_ brand: String) -> NSMenu {
        let menu = NSMenu(title: brand)
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, _ symbol: String, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = brand
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add("添加平台…", #selector(addPlatformTapped(_:)), "plus", enabled: !remainingPlatforms(for: brand).isEmpty)
        add("重命名账号…", #selector(renameBrandTapped(_:)), "pencil")
        menu.addItem(.separator())
        add("删除账号…", #selector(deleteBrandTapped(_:)), "trash")
        return menu
    }

    // MARK: Right: the selected 账号 and its 平台

    func reloadBrandDetail(stats: [String: AccountPlatformStat]) {
        brandHeaderHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        platformTableHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        platformRows.removeAll()
        guard let brand = selectedBrand else {
            brandHeaderHost.isHidden = true
            platformTableHost.isHidden = true
            return
        }
        brandHeaderHost.isHidden = false
        platformTableHost.isHidden = false
        let accounts = store.accounts.filter { $0.brand == brand }
        let enabled = accounts.filter(\.enabled)

        let avatar = BrandAvatarView.forBrand(brand, store: store, diameter: 44)
        let title = NSTextField(labelWithString: brand)
        title.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let total = Self.sum(enabled.map { stats[$0.id]?.followers })
        let week = Self.sum(enabled.map { stats[$0.id]?.weekDelta })
        var parts = [total.map { PanelUI.formatMetricNumber($0) + " 粉丝" } ?? "还没有粉丝数据", "\(accounts.count) 个平台"]
        if let week { parts.insert("近 7 天 " + Self.signed(week), at: 1) }
        let subtitle = Self.oneLine(parts.joined(separator: " · "), font: ThemeTokens.Typography.secondaryDigits, color: .secondaryLabelColor)
        let titleColumn = NSStackView(views: [title, subtitle])
        titleColumn.orientation = .vertical
        titleColumn.alignment = .leading
        titleColumn.spacing = 2
        let add = PanelUI.makePillButton("添加平台…", symbol: "plus", target: self, action: #selector(addPlatformTapped(_:)), style: .quiet)
        add.identifier = NSUserInterfaceItemIdentifier(brand)
        let hasFreePlatforms = !remainingPlatforms(for: brand).isEmpty
        add.isEnabled = hasFreePlatforms
        add.toolTip = hasFreePlatforms ? "给「\(brand)」添加一个还没有的平台" : "已添加全部支持的平台"
        let more = PanelUI.makeMoreMenuButton(Self.detachedItems(makeBrandMenu(brand)).filter { $0.action != #selector(addPlatformTapped(_:)) && !$0.isSeparatorItem })
        titleColumn.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [avatar, titleColumn, spacer, add, more])
        header.alignment = .centerY
        header.spacing = ThemeTokens.Spacing.md
        PanelUI.addFullWidthRow(header, to: brandHeaderHost)

        // Column header, then one row per platform.
        PanelUI.addFullWidthRow(Self.platformColumns([
            PanelUI.makeCaption("平台", size: 11), PanelUI.makeCaption("主页名称", size: 11),
            Self.rightCaption("粉丝"), Self.rightCaption("近 7 天"), PanelUI.makeCaption("更新", size: 11), NSView(),
        ], insetsLeft: 10), to: platformTableHost)
        for account in accounts {
            let row = makePlatformRow(account, stat: stats[account.id])
            platformRows[account.id] = row
            PanelUI.addFullWidthRow(row, to: platformTableHost)
        }
    }

    private static func rightCaption(_ text: String) -> NSTextField {
        let label = PanelUI.makeCaption(text, size: 11)
        label.alignment = .right
        return label
    }

    /// An NSMenuItem lives in one menu at a time; take a fresh menu's items out before reusing them elsewhere.
    static func detachedItems(_ menu: NSMenu) -> [NSMenuItem] {
        let items = menu.items
        menu.removeAllItems()
        return items
    }

    /// Fixed column widths so rows line up like a table: 平台 96 · 名称 flex · 粉丝 76 · 7 天 64 · 更新 130 · ⋯ 28.
    /// 更新 says how the count arrives and how fresh it is in one cell (「● 今天 20:00」 green when fetched today, orange
    /// when behind; 「连接…」; 「手动 · 11月19日」). When the page is narrow the name keeps 72 pt and the side columns drop
    /// out — 近 7 天 first, then 更新 — the same way in the header and every row because their widths are identical.
    static let platformNameMinWidth: CGFloat = 72

    static func platformColumns(_ views: [NSView], insetsLeft: CGFloat = 0) -> NSStackView {
        let widths: [CGFloat?] = [96, nil, 76, 64, 130, 28]
        let visibility: [Float] = [1000, 1000, 1000, 850, 870, 1000]
        for (view, width) in zip(views, widths) {
            if let width { view.widthAnchor.constraint(equalToConstant: width).isActive = true }
            else {
                view.setContentHuggingPriority(.init(1), for: .horizontal)
                view.setContentCompressionResistancePriority(.init(249), for: .horizontal)
                view.widthAnchor.constraint(greaterThanOrEqualToConstant: platformNameMinWidth).isActive = true
            }
        }
        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.md
        row.edgeInsets = NSEdgeInsets(top: 0, left: insetsLeft, bottom: 0, right: 10)
        for (view, priority) in zip(views, visibility) where priority < 1000 {
            row.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: priority), for: view)
        }
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        return row
    }

    private func makePlatformRow(_ account: AccountRecord, stat: AccountPlatformStat?) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.identifier = NSUserInterfaceItemIdentifier("accounts.platform.\(account.id)")
        card.isSelectedCard = store.selectedAccountID == account.id

        // The platform cell leads with that account's own photo (platform badge on it), so 4 rows read as 4 accounts.
        let platformName = NSTextField(labelWithString: PanelUI.displayPlatformName(account.platform))
        platformName.font = ThemeTokens.Typography.listTitle
        platformName.lineBreakMode = .byTruncatingTail
        platformName.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let platform = NSStackView(views: [BrandAvatarView.forAccount(account, store: store, diameter: 24), platformName])
        platform.spacing = 7
        platform.alignment = .centerY
        let name = NSTextField(labelWithString: account.displayName.isEmpty ? "—" : account.displayName)
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = [account.displayName, account.url, account.notes].filter { !$0.isEmpty }.joined(separator: "\n")
        name.textColor = account.enabled ? .labelColor : .tertiaryLabelColor
        let followers = NSTextField(labelWithString: stat?.followers.map { PanelUI.formatMetricNumber($0) } ?? "—")
        followers.font = ThemeTokens.Typography.bodyDigits
        followers.alignment = .right
        let week = NSTextField(labelWithString: Self.signed(stat?.weekDelta))
        week.font = ThemeTokens.Typography.secondaryDigits
        week.alignment = .right
        week.textColor = stat?.weekDelta.map { FollowerTrendAppearance.deltaColor($0) } ?? .tertiaryLabelColor

        let source: NSView
        if !account.enabled {
            source = StatusDotLabel(text: "已停用", tint: .tertiaryLabelColor, dotSize: 6)
        } else if stat?.connected == true {
            if account.platform == "视频号", (stat?.followers ?? 0) == 0 {
                let scan = PanelUI.makeInlineButton("扫码采粉丝…", target: self, action: #selector(sidecarScanPlatformTapped(_:)))
                scan.alignment = .left
                scan.identifier = NSUserInterfaceItemIdentifier(account.id)
                scan.toolTip = "微信视频号公开主页隐藏粉丝数（作品已自动同步）；点此打开视频号助手扫码采集精确粉丝与 30 天走势"
                source = scan
            } else {
                let today = stat?.latestDate == FollowerAPI.day()
                let captured = FollowerFreshness.lastCaptured(accountID: account.id, in: store)
                let when = today ? "今天" + (captured.map { " " + FollowerFreshness.text($0) } ?? "")
                    : stat?.latestDate.map(Self.shortDay) ?? "还没取到"
                let label = StatusDotLabel(text: when, tint: today ? .systemGreen : .systemOrange, dotSize: 6)
                label.toolTip = account.platform == "视频号"
                    ? "视频号粉丝由浏览器助手或手动更新（作品列表每天自动更新）"
                    : "每天自动更新" + (today ? "" : "；今天还没取到，显示的是最近一次的数")
                source = label
            }
        } else if stat?.canConnect == true {
            let isWeChat = account.platform == "视频号"
            let connect = PanelUI.makeInlineButton(isWeChat ? "绑定 / 扫码…" : "连接…", target: self, action: #selector(connectPlatformTapped(_:)))
            connect.alignment = .left
            connect.identifier = NSUserInterfaceItemIdentifier(account.id)
            connect.toolTip = isWeChat
                ? "粘贴视频号作品链接绑定，或扫码登录视频号助手"
                : "用 TikHub 找到这个平台上的主页，之后每天自动更新粉丝数"
            source = connect
        } else {
            source = StatusDotLabel(text: "手动" + (stat?.latestDate.map { " · " + Self.shortDay($0) } ?? ""), tint: .secondaryLabelColor, dotSize: 6)
            source.toolTip = "可在下方浏览器助手登录采集，或手动录入粉丝数" + (stat?.latestDate.map { "；最近一条：\($0)" } ?? "")
        }
        let more = PanelUI.makeMoreMenuButton(Self.detachedItems(makeAccountMenu(for: account)))
        more.identifier = NSUserInterfaceItemIdentifier("accounts.platform-menu.\(account.id)")

        let row = Self.platformColumns([platform, name, followers, week, source, more])
        PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 9, left: 10, bottom: 9, right: 0))
        card.onActivate = { [weak self] in
            guard let self, self.store.selectedAccountID != account.id else { return }
            self.store.selectedAccountID = account.id
            self.reload()
        }
        card.menu = makeAccountMenu(for: account)
        card.setAccessibilityLabel("\(PanelUI.displayPlatformName(account.platform))，\(account.displayName)，粉丝 \(followers.stringValue)，近 7 天 \(week.stringValue)")
        return card
    }

    /// A single-line, truncating label (captions from PanelUI wrap, which turned narrow cards into one character per line).
    static func oneLine(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.toolTip = text
        // Below buttons (750) so actions never get squeezed, but above stack hugging (250) so the text shows in full
        // whenever there is room — at 249 the gravity-area stacks shrank it to the name's width.
        label.setContentCompressionResistancePriority(.init(740), for: .horizontal)
        return label
    }

    static func shortDay(_ day: String) -> String {
        if day == FollowerAPI.day() { return "今天" }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let date = Int(parts[2]) else { return day }
        return "\(month)月\(date)日"
    }

    // MARK: Actions

    static func brand(from sender: Any?) -> String? {
        if let item = sender as? NSMenuItem { return item.representedObject as? String }
        return (sender as? NSView)?.identifier?.rawValue
    }

    @objc func newBrandTapped() { onNewAccount?(nil) }

    @objc func addPlatformTapped(_ sender: Any?) {
        onNewAccount?(Self.brand(from: sender) ?? selectedBrand)
    }

    @objc func connectPlatformTapped(_ sender: Any?) {
        guard let id = (sender as? NSView)?.identifier?.rawValue, let account = store.account(byID: id) else { return }
        store.selectedAccountID = id
        onConnectAccount?(account)
    }

    @objc func sidecarScanPlatformTapped(_ sender: Any?) {
        guard let id = (sender as? NSView)?.identifier?.rawValue, let account = store.account(byID: id) else { return }
        store.selectedAccountID = id
        openSidecarLogin(for: account)
    }

    @objc func renameBrandTapped(_ sender: Any?) {
        guard let brand = Self.brand(from: sender) else { return }
        let alert = NSAlert()
        alert.messageText = "重命名账号「\(brand)」"
        alert.informativeText = "它下面的所有平台会一起改名。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = brand
        alert.accessoryView = field
        alert.addButton(withTitle: "重命名")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            _ = self.renameBrand(brand, to: field.stringValue)
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    /// One store write for every platform under the 账号, and one ⌘Z to put the old name back.
    @discardableResult
    func renameBrand(_ brand: String, to newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != brand else { return false }
        guard store.renameBrand(from: brand, to: name) else {
            store.errorMessage = store.accounts.contains(where: { $0.brand == name }) ? "已经有叫「\(name)」的账号了" : "改名没有保存成功"
            reload(); onMutated?()
            return false
        }
        if let undo = window?.undoManager {
            undo.registerUndo(withTarget: self) { view in view.renameBrand(name, to: brand) }
            undo.setActionName("重命名账号")
        }
        reload()
        onMutated?()
        return true
    }

    @objc func deleteBrandTapped(_ sender: Any?) {
        guard let brand = Self.brand(from: sender) else { return }
        let ids = store.accounts.filter { $0.brand == brand }.map(\.id)
        let snapshots = ids.reduce(0) { $0 + (store.accountSnapshotIndex.activeByAccount[$1]?.count ?? 0) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除账号「\(brand)」？"
        alert.informativeText = "它下面的 \(ids.count) 个平台" + (snapshots > 0 ? "和 \(snapshots) 条粉丝快照" : "") + "会一起删除。删错了可以用 ⌘Z 撤销。"
        alert.addButton(withTitle: "取消")
        let delete = alert.addButton(withTitle: "删除")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            if let onDeleteBrand = self.onDeleteBrand { onDeleteBrand(ids) }
            else { ids.forEach { _ = self.store.deleteAccount(id: $0) }; self.reload(); self.onMutated?() }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
}

/// The platform's 12 pt tile; faded for a disabled platform.
final class PlatformDotView: NSView {
    let platform: String
    let hollow: Bool

    init(platform: String, hollow: Bool) {
        self.platform = platform
        self.hollow = hollow
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 12).isActive = true
        heightAnchor.constraint(equalToConstant: 12).isActive = true
        toolTip = PanelUI.displayPlatformName(platform) + (hollow ? "（已停用）" : "")
        setAccessibilityElement(true)
        setAccessibilityLabel(toolTip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        PlatformLogo.image(for: platform, size: 12).draw(in: bounds, from: .zero, operation: .sourceOver, fraction: hollow ? 0.35 : 1)
    }
}
