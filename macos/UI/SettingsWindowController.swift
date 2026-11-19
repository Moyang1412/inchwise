import AppKit

/// ⌘, — system-settings-style toolbar tabs: 通用 · 外观 · 账号与连接 · 高级.
/// One column per page; labels trailing-aligned, controls leading-aligned (Mac form convention).
/// Everything here is a front for preferences that already exist elsewhere; nothing new is stored.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let tabTitles = ["通用", "外观", "账号与连接", "高级"]
    static let connectionsTab = 2
    private static let tabSymbols = ["gearshape", "paintpalette", "key", "wrench.and.screwdriver"]
    private static let selectedTabKey = "CutLoom.settings.selectedTab"
    static let contentWidth: CGFloat = 540

    struct Hooks {
        var store: WorkspaceStore
        var isMenuBarFollowersOn: () -> Bool
        var setMenuBarFollowers: (Bool) -> Void
        var trendColorsChanged: () -> Void
        var showsTimeMarks: () -> Bool
        var toggleTimeMarks: () -> Void
        var calendarModeChanged: (CalendarDisplayMode) -> Void
        var typewriterChanged: () -> Void
        var scriptFont: (_ step: Int) -> Void          // -1 smaller, 0 reset, +1 larger
        var openAccounts: () -> Void
        var backup: () -> Void
        var restore: () -> Void
    }

    private let hooks: Hooks
    private let tabs = SettingsTabViewController()

    init(hooks: Hooks) {
        self.hooks = hooks
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self
        tabs.tabStyle = .toolbar
        tabs.onSelect = { [weak self] index in self?.didSelectTab(index) }
        for (index, title) in Self.tabTitles.enumerated() {
            let controller = NSViewController()
            controller.view = NSView()
            install(makePage(index), in: controller.view)
            let item = NSTabViewItem(viewController: controller)
            item.label = title
            item.image = NSImage(systemSymbolName: Self.tabSymbols[index], accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        window.contentViewController = tabs
        let saved = UserDefaults.standard.integer(forKey: Self.selectedTabKey)
        tabs.selectedTabViewItemIndex = Self.tabTitles.indices.contains(saved) ? saved : 0
        didSelectTab(tabs.selectedTabViewItemIndex, animated: false)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var selectedTabIndex: Int { tabs.selectedTabViewItemIndex }

    func showTab(_ index: Int) {
        guard Self.tabTitles.indices.contains(index) else { return }
        tabs.selectedTabViewItemIndex = index
        didSelectTab(index, animated: false)
    }

    /// Re-reads every control from its source of truth (the menu may have changed something meanwhile).
    func refresh() {
        targets.removeAll()
        for (index, item) in tabs.tabViewItems.enumerated() {
            if let container = item.viewController?.view { install(makePage(index), in: container) }
        }
        didSelectTab(tabs.selectedTabViewItemIndex, animated: false)
    }

    /// Pages live inside a fixed container per tab, so a refresh swaps content without NSTabView noticing.
    private func install(_ page: NSView, in container: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        page.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: container.topAnchor),
            page.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    private func didSelectTab(_ index: Int, animated: Bool = true) {
        guard let window, tabs.tabViewItems.indices.contains(index) else { return }
        UserDefaults.standard.set(index, forKey: Self.selectedTabKey)
        window.title = Self.tabTitles[index]
        guard let page = tabs.tabViewItems[index].viewController?.view else { return }
        page.layoutSubtreeIfNeeded()
        let contentHeight = max(160, page.fittingSize.height)
        let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: contentHeight))
        var frame = window.frame
        frame.origin.y += frame.height - target.height
        frame.size = target.size
        let duration = animated ? Motion.duration(Motion.reveal) : 0
        if duration > 0 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    // MARK: Pages

    private func makePage(_ index: Int) -> NSView {
        let rows: [(String, NSView)]
        switch index {
        case 0: rows = generalRows()
        case 1: rows = appearanceRows()
        case 2: rows = connectionRows()
        default: rows = advancedRows()
        }
        return Self.form(rows)
    }

    private func generalRows() -> [(String, NSView)] {
        let menuBar = checkbox("在菜单栏显示今天涨粉", on: hooks.isMenuBarFollowersOn()) { [hooks] on in hooks.setMenuBarFollowers(on) }
        let menuBarNote = Self.note("点开可看每个平台的粉丝和 30 天走势，不联网。")
        let calendar = NSPopUpButton()
        calendar.addItems(withTitles: ["月", "周"])
        calendar.selectItem(at: UserDefaults.standard.integer(forKey: "CutLoom.schedule.calendarMode") == 1 ? 1 : 0)
        let calendarTarget = ClosureTarget { [hooks] sender in
            guard let popup = sender as? NSPopUpButton else { return }
            hooks.calendarModeChanged(popup.indexOfSelectedItem == 1 ? .week : .month)
        }
        calendar.target = calendarTarget
        calendar.action = #selector(ClosureTarget.fire(_:))
        retain(calendarTarget, on: calendar)
        let typewriter = checkbox("专注写作时打字机滚动", on: StudioScriptTextView.typewriterPreferred) { [hooks] on in
            StudioScriptTextView.typewriterPreferred = on
            hooks.typewriterChanged()
        }
        let typewriterNote = Self.note("⌃⌘F 进入专注写作：当前行停在窗口约 40% 高处，其余段落变淡。")
        return [("菜单栏：", Self.stack([menuBar, menuBarNote])),
                ("排期日历：", Self.stack([calendar, Self.note("打开「排期」时默认显示月视图或周视图。")])),
                ("写作：", Self.stack([typewriter, typewriterNote]))]
    }

    private func appearanceRows() -> [(String, NSView)] {
        let greenUp = FollowerTrendAppearance.gainsAreGreen(in: .standard)
        let redUp = radio("涨红跌绿", on: !greenUp, group: 1) { [hooks] in
            FollowerTrendAppearance.setGainsAreGreen(false, in: .standard)
            hooks.trendColorsChanged()
        }
        let greenUpButton = radio("涨绿跌红", on: greenUp, group: 1) { [hooks] in
            FollowerTrendAppearance.setGainsAreGreen(true, in: .standard)
            hooks.trendColorsChanged()
        }
        let marks = checkbox("在稿子左侧显示时间刻度", on: hooks.showsTimeMarks()) { [hooks] _ in hooks.toggleTimeMarks() }
        let smaller = button("A−", tip: "缩小正文字号 (⌘−)") { [hooks] in hooks.scriptFont(-1) }
        let reset = button("还原", tip: "还原正文字号 (⌘0)") { [hooks] in hooks.scriptFont(0) }
        let larger = button("A+", tip: "放大正文字号 (⌘+)") { [hooks] in hooks.scriptFont(1) }
        let fontRow = NSStackView(views: [smaller, reset, larger])
        fontRow.spacing = ThemeTokens.Spacing.sm
        return [("粉丝涨跌：", Self.stack([redUp, greenUpButton])),
                ("创作台：", Self.stack([marks])),
                ("正文字号：", Self.stack([fontRow])),
                ("侧栏图标：", Self.stack([Self.note("跟随「系统设置 › 外观 › 侧栏图标大小」。")]))]
    }

    private func connectionRows() -> [(String, NSView)] {
        let credentials = hooks.store.integrationCredentials
        var rows: [(String, NSView)] = IntegrationProvider.allCases.map { provider in
            let source = credentials.source(for: provider)
            let configured = source.hasPrefix("通过") || source.hasPrefix("已保存")
            let status = StatusDotLabel(text: source, tint: configured ? .systemGreen : .tertiaryLabelColor)
            return ("\(provider.rawValue)：", Self.stack([status]))
        }
        let change = button("更改密钥…", tip: "粘贴或移除 DeepSeek / TikHub 的 API 密钥（保存在登录钥匙串）") { [weak self] in
            guard let self, let window = self.window else { return }
            IntegrationSettings.present(over: window, credentials: credentials) { [weak self] in self?.refresh() }
        }
        change.isEnabled = credentials.usesKeychain
        rows.append(("", Self.stack([change, Self.note(credentials.usesKeychain
            ? "保存不会发起请求，也不会验证余额或权限。环境变量优先于钥匙串。"
            : "独立工作区不访问本机钥匙串，请用启动进程的环境变量配置。")])))
        let accounts = button("管理账号…", tip: "打开「账号」页") { [hooks] in hooks.openAccounts() }
        rows.append(("平台账号：", Self.stack([accounts, Self.note("添加账号、导入粉丝快照、登录采集都在「账号」页。")])))
        return rows
    }

    private func advancedRows() -> [(String, NSView)] {
        let backup = button("创建整库备份", tip: "把整个工作区打包到备份目录") { [hooks] in hooks.backup() }
        let restore = button("从最近备份恢复…", tip: "恢复前会再确认一次") { [hooks] in hooks.restore() }
        let backupRow = NSStackView(views: [backup, restore])
        backupRow.spacing = ThemeTokens.Spacing.sm
        let root = hooks.store.appRoot
        let path = NSTextField(labelWithString: (root.path as NSString).abbreviatingWithTildeInPath)
        path.font = ThemeTokens.Typography.mono
        path.textColor = .secondaryLabelColor
        path.lineBreakMode = .byTruncatingMiddle
        path.isSelectable = true
        path.widthAnchor.constraint(lessThanOrEqualToConstant: 340).isActive = true
        let reveal = button("在访达中显示", tip: root.path) { NSWorkspace.shared.activateFileViewerSelecting([root]) }
        let revision = NSTextField(labelWithString: "r\(hooks.store.snapshot.revision)")
        revision.font = ThemeTokens.Typography.mono
        revision.textColor = .secondaryLabelColor
        let legacy = checkbox("显示创作台与审片", on: AppFeatures.showsLegacyCreation) { on in
            UserDefaults.standard.set(on, forKey: AppFeatures.legacyCreationKey)
            NotificationCenter.default.post(name: .appFeaturesDidChange, object: nil)
        }
        legacy.identifier = NSUserInterfaceItemIdentifier("settings.legacy-creation")
        return [("页面：", Self.stack([legacy, Self.note("默认只留 今天 · 排期 · 复盘 · 账号。打开后侧栏会多出写稿用的创作台、审片，排期和复盘也换回按条目管理的旧版。")])),
                ("备份：", Self.stack([backupRow])),
                ("数据位置：", Self.stack([path, reveal])),
                ("工作区修订：", Self.stack([revision]))]
    }

    // MARK: Building blocks

    private static func form(_ rows: [(String, NSView)]) -> NSView {
        let grid = NSGridView(views: rows.map { label, control in
            let title = NSTextField(labelWithString: label)
            title.font = ThemeTokens.Typography.body
            title.alignment = .right
            return [title, control]
        })
        grid.rowSpacing = 18
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 150
        grid.column(at: 1).xPlacement = .leading
        for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .top }
        grid.rowAlignment = .firstBaseline
        grid.translatesAutoresizingMaskIntoConstraints = false
        let page = NSView()
        page.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: page.topAnchor, constant: 24),
            grid.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -28),
            page.widthAnchor.constraint(equalToConstant: contentWidth),
        ])
        return page
    }

    private static func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    private static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = ThemeTokens.Typography.secondary
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 330
        return label
    }

    private var targets: [ClosureTarget] = []
    private func retain(_ target: ClosureTarget, on _: NSControl) { targets.append(target) }

    private func checkbox(_ title: String, on: Bool, _ action: @escaping (Bool) -> Void) -> NSButton {
        let target = ClosureTarget { sender in action((sender as? NSButton)?.state == .on) }
        let box = NSButton(checkboxWithTitle: title, target: target, action: #selector(ClosureTarget.fire(_:)))
        box.state = on ? .on : .off
        retain(target, on: box)
        return box
    }

    private func radio(_ title: String, on: Bool, group: Int, _ action: @escaping () -> Void) -> NSButton {
        let target = ClosureTarget { _ in action() }
        let button = NSButton(radioButtonWithTitle: title, target: target, action: #selector(ClosureTarget.fire(_:)))
        button.state = on ? .on : .off
        button.tag = group
        retain(target, on: button)
        return button
    }

    private func button(_ title: String, tip: String, _ action: @escaping () -> Void) -> NSButton {
        let target = ClosureTarget { _ in action() }
        let button = NSButton(title: title, target: target, action: #selector(ClosureTarget.fire(_:)))
        button.bezelStyle = .push
        button.toolTip = tip
        retain(target, on: button)
        return button
    }

    /// Test hook: control titles on a page, in order (labels, checkboxes, buttons).
    func controlTitlesForTest(tab index: Int) -> [String] {
        guard let view = tabs.tabViewItems[safeIndex: index]?.viewController?.view else { return [] }
        var titles: [String] = []
        func walk(_ v: NSView) {
            if let b = v as? NSButton { titles.append(b.title) }
            else if let t = v as? NSTextField, !t.isEditable { titles.append(t.stringValue) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return titles
    }
}

private final class SettingsTabViewController: NSTabViewController {
    var onSelect: ((Int) -> Void)?
    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onSelect?(selectedTabViewItemIndex)
    }
}

/// Lets AppKit controls call a Swift closure (target/action is weak, so the owner keeps these alive).
final class ClosureTarget: NSObject {
    private let handler: (Any?) -> Void
    init(_ handler: @escaping (Any?) -> Void) { self.handler = handler }
    @objc func fire(_ sender: Any?) { handler(sender) }
}

private extension Array {
    subscript(safeIndex index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
