import AppKit

/// ⌘, — system-settings-style toolbar tabs: 通用 · 外观 · 账号与连接 · 高级.
/// One column per page; labels trailing-aligned, controls leading-aligned (Mac form convention).
/// Everything here is a front for preferences owned elsewhere (DailyRefreshScheduler, AppLifetime, the status item…).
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
        var openAccounts: () -> Void
        var backup: () -> Void
        var restore: () -> Void
        /// 每天自动刷新 settings changed: check right away (turning it on after the set time refreshes now).
        var dailyRefreshChanged: () -> Void = {}
        /// nil: 登录时打开 isn't offered (an isolated `--root` workspace, snapshots, self-tests).
        var opensAtLogin: (() -> Bool)? = nil
        var setOpensAtLogin: (Bool) -> String? = { _ in nil }
        var preferences: UserDefaults = .standard
        var budgetSupportDirectory: URL? = nil
        var tikHubTransport: IntegrationHTTP.Transport = IntegrationHTTP.production
        var deepSeekTransport: IntegrationHTTP.Transport = IntegrationHTTP.production
        var environmentChecker: @Sendable () async -> LocalEnvironmentCheck.Report = { await LocalEnvironmentCheck.run() }
        var credentialOverride: (@Sendable (IntegrationProvider) -> String?)? = nil
    }

    enum ConnectionTestFeedback: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    let hooks: Hooks
    private let tabs = SettingsTabViewController()
    var targets: [ClosureTarget] = []
    var connectionTestResults: [IntegrationProvider: ConnectionTestFeedback] = [:]
    var environmentReport: LocalEnvironmentCheck.Report?
    var isCheckingEnvironment = false
    var environmentGeneration: UInt64 = 0
    var connectionTasks: [IntegrationProvider: Task<Void, Never>] = [:]
    var connectionGenerations: [IntegrationProvider: UInt64] = [:]
    var environmentTask: Task<Void, Never>?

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

    func windowWillClose(_ notification: Notification) {
        connectionTasks.values.forEach { $0.cancel() }
        connectionTasks.removeAll()
        for provider in IntegrationProvider.allCases {
            connectionGenerations[provider, default: 0] &+= 1
            if connectionTestResults[provider] == .testing {
                connectionTestResults[provider] = .idle
            }
        }
        environmentTask?.cancel()
        environmentTask = nil
        environmentGeneration &+= 1
        isCheckingEnvironment = false
    }

    /// After a control's action returns: a rebuild inside the action would free the control and its target mid-call.
    func refreshSoon() {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    private func didSelectTab(_ index: Int, animated: Bool = true) {
        guard let window, tabs.tabViewItems.indices.contains(index) else { return }
        UserDefaults.standard.set(index, forKey: Self.selectedTabKey)
        window.title = Self.tabTitles[index]
        if index == Self.connectionsTab {
            triggerEnvironmentCheckIfNeeded()
        }
        guard let page = tabs.tabViewItems[index].viewController?.view else { return }
        page.layoutSubtreeIfNeeded()
        let contentHeight = max(160, page.fittingSize.height)
        let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: contentHeight))
        var frame = window.frame
        frame.origin.y += frame.height - target.height
        frame.size = target.size
        let duration = animated ? Motion.duration(Motion.reveal) : 0
        if duration > 0 {
            Motion.crossfade(page, duration: Motion.quick, key: "settings.tab")
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = Motion.easeOut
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
        return [("自动刷新：", dailyRefreshControls()),
                ("菜单栏：", Self.stack([menuBar, menuBarNote])),
                ("后台：", backgroundControls())]
    }

    /// 每天 [09:00] 自动刷新粉丝数 · 同时刷新作品列表, with what the last run did.
    private func dailyRefreshControls() -> NSView {
        let defaults = hooks.preferences
        let settings = DailyRefreshScheduler.settings(in: defaults)
        let available = hooks.store.integrationCredentials.usesKeychain
        let update: ((inout DailyRefreshScheduler.Settings) -> Void) -> Void = { [weak self, hooks] change in
            var next = DailyRefreshScheduler.settings(in: defaults)
            change(&next)
            DailyRefreshScheduler.save(next, in: defaults)
            hooks.dailyRefreshChanged()
            self?.refreshSoon()
        }
        let enabled = checkbox("每天定时刷新粉丝数", on: settings.enabled) { on in update { $0.enabled = on } }
        enabled.isEnabled = available
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.dateValue = DailyRefreshScheduler.date(atMinute: settings.minuteOfDay, on: Date())
        picker.isEnabled = available && settings.enabled
        picker.setAccessibilityLabel("每天自动刷新的时间")
        let pickTarget = ClosureTarget { sender in
            guard let date = (sender as? NSDatePicker)?.dateValue else { return }
            update { $0.minuteOfDay = DailyRefreshScheduler.minuteOfDay(date) }
        }
        picker.target = pickTarget
        picker.action = #selector(ClosureTarget.fire(_:))
        retain(pickTarget, on: picker)
        let timeLabel = NSTextField(labelWithString: "时间")
        timeLabel.font = ThemeTokens.Typography.body
        timeLabel.textColor = available && settings.enabled ? .labelColor : .disabledControlTextColor
        let timeRow = NSStackView(views: [timeLabel, picker])
        timeRow.spacing = ThemeTokens.Spacing.sm
        timeRow.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)   // under the checkbox's words
        let works = checkbox("同时刷新作品列表", on: settings.includeWorks) { on in update { $0.includeWorks = on } }
        works.isEnabled = available && settings.enabled
        let benchmarks = checkbox("同时刷新对标账号", on: settings.includeBenchmarks) { on in update { $0.includeBenchmarks = on } }
        benchmarks.isEnabled = available && settings.enabled
        let status = available ? DailyRefreshScheduler.statusText(settings: settings, record: DailyRefreshScheduler.record(in: defaults))
            : "独立工作区不会自动刷新，只在你点「刷新」时联网。"
        return Self.stack([enabled, timeRow, works, benchmarks,
                           Self.note("粉丝每个账号 1 次 TikHub 额度；作品每个账号至少 1 次，还没取全的历史会多翻几页，YouTube 另取 Shorts；"
                                    + "对标账号每个 2 次。"
                                    + "只在积微运行时刷新；到点时没开，下次打开会补上。"),
                           Self.note(status)])
    }

    private func backgroundControls() -> NSView {
        let defaults = hooks.preferences
        let keep = checkbox("关闭窗口后继续在后台运行", on: AppLifetime.keepsRunning(in: defaults)) { [weak self] on in
            AppLifetime.setKeepsRunning(on, in: defaults)
            self?.refreshSoon()
        }
        var views: [NSView] = [keep, Self.note("按 ⌘Q 才会退出；点程序坞或菜单栏图标重新打开窗口。")]
        if let opensAtLogin = hooks.opensAtLogin {
            let login = checkbox("登录 Mac 时在后台打开积微", on: opensAtLogin()) { [weak self, hooks] on in
                let problem = hooks.setOpensAtLogin(on)
                self?.refreshSoon()
                if let problem, let window = self?.window {
                    let alert = NSAlert()
                    alert.messageText = on ? "没能加入登录项" : "没能移出登录项"
                    alert.informativeText = problem
                    alert.beginSheetModal(for: window)
                }
            }
            views.append(login)
            if AppLifetime.loginItemNeedsApproval {
                views.append(Self.note("需要在「系统设置 › 通用 › 登录项」里允许积微。"))
            }
        }
        return Self.stack(views)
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
        return [("粉丝涨跌：", Self.stack([redUp, greenUpButton])),
                ("侧栏图标：", Self.stack([Self.note("跟随「系统设置 › 外观 › 侧栏图标大小」。")]))]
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
        return [("备份：", Self.stack([backupRow])),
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

    static func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        return stack
    }

    static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = ThemeTokens.Typography.secondary
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 330
        return label
    }

    func retain(_ target: ClosureTarget, on _: NSControl) { targets.append(target) }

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

    func button(_ title: String, tip: String, _ action: @escaping () -> Void) -> NSButton {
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
