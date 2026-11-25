import AppKit
import Foundation

/// The window and menus around the four pages: standard menus, the sidebar's width and collapse surviving a relaunch,
/// what 今天 / 账号 show (and keep out of sight), and 账号 switching without the window growing.
extension AppDelegate {
    @MainActor
    static func verifyUIPolishFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyInteractionFoundation(root: tmp.appendingPathComponent("interaction-foundation")) { return err }
        if let err = verifyMenusAndSidebarLayout(store: store) { return err }
        if let err = verifyAccountsPolish(store: store) { return err }
        if let err = verifyProgressiveDisclosure(root: tmp.appendingPathComponent("progressive-disclosure")) { return err }
        if let err = verifyFocusCleanup(root: tmp.appendingPathComponent("focus-cleanup")) { return err }
        return verifyAccountsSwitchWindowBounds()
    }

    @MainActor
    private static func verifyFocusCleanup(root: URL) -> String? {
        func visibleViews(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return [view] + view.subviews.flatMap { visibleViews(in: $0) }
        }
        func buttons(in view: NSView) -> [NSButton] { visibleViews(in: view).compactMap { $0 as? NSButton } }

        let store = WorkspaceStore(rootOverride: root)
        let sidebar = SidebarPaneController(store: store)
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 200, height: 600)
        sidebar.reload(activeMode: .inbox)
        sidebar.view.layoutSubtreeIfNeeded()
        let sidebarLabels = visibleViews(in: sidebar.view).compactMap { ($0 as? NSTextField)?.stringValue }
        guard sidebarLabels == WorkspaceMode.allCases.map(\.title) else {
            return "Focus: the sidebar lists exactly 今天 · 排期 · 复盘 · 账号 (\(sidebarLabels))"
        }

        let today = InboxDashboardView(store: store)
        today.reload()
        let overview = today.followerDashboard
        let overviewLabels = visibleViews(in: overview).compactMap { ($0 as? NSTextField)?.stringValue }
        let entryButtons = buttons(in: overview).filter { $0.title == "管理账号" }
        guard overview.visibleColumnCount == 0, entryButtons.count == 1,
              overviewLabels.count == 1, overviewLabels.first?.hasPrefix("还没有粉丝数据 ·") == true else {
            return "Focus: accounts without metrics must collapse into one summary row"
        }
        var openedAccounts = false
        today.onManageAccounts = { openedAccounts = true }
        entryButtons.first?.performClick(nil)
        guard openedAccounts else { return "Focus: empty account summary must open account management" }
        guard !buttons(in: today).contains(where: { ["新建选题", "上传封面…", "同步链接封面"].contains($0.title) }) else {
            return "Focus: creation actions are gone from 今天"
        }

        let connectSheet = AccountConnectSheet(store: store, mode: .create(preselectedBrand: nil))
        guard let sheetContent = connectSheet.sheetWindow.contentView else {
            return "Focus: AccountConnectSheet missing contentView"
        }
        sheetContent.layoutSubtreeIfNeeded()
        let sheetLabels = visibleViews(in: sheetContent).compactMap { ($0 as? NSTextField)?.stringValue }
        guard !sheetLabels.contains("复盘") else {
            return "Focus: AccountConnectSheet must not show legacy 复盘 heading"
        }
        return nil
    }

    @MainActor
    private static func verifyProgressiveDisclosure(root: URL) -> String? {
        func visibleButtons(in view: NSView) -> [NSButton] {
            guard !view.isHidden else { return [] }
            let button = (view as? NSButton).map { [$0] } ?? []
            return button + view.subviews.flatMap { visibleButtons(in: $0) }
        }
        func button(_ title: String, in view: NSView) -> NSButton? {
            visibleButtons(in: view).first { $0.title == title }
        }

        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let mainMenu = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
        guard mainMenu.first(where: { $0.title == "文件" })?.items.contains(where: { $0.title == "从最近备份恢复整库…" }) == true,
              mainMenu.first(where: { $0.title == "工作区" })?.items.contains(where: { $0.title == "命令面板" && $0.keyEquivalent == "k" }) == true else {
            return "disclosure: missing file/view menu actions"
        }
        let split = MainSplitViewController(store: store, persistLayout: false)
        let toolbar = split.makeToolbar()
        guard !split.toolbarDefaultItemIdentifiers(toolbar).contains(.init("palette")),
              split.toolbarAllowedItemIdentifiers(toolbar).contains(.init("palette")) else { return "disclosure: toolbar defaults removed customization" }

        guard case .success(let account) = store.createAccount(brand: "披露测试品牌", platform: "B站", displayName: "测试账号") else { return "disclosure: account fixture failed" }
        store.selectedAccountID = account.id
        let accounts = AccountsWorkspaceView(store: store)
        // 账号 → 平台: one card per 账号 on the left; the platform's actions live with its detail header.
        guard accounts.brandCards["披露测试品牌"] != nil,
              button("编辑", in: accounts.leftListStack) == nil,
              button("编辑", in: accounts.accountManagement) != nil,
              button("扫描投递", in: accounts) == nil,
              let collection = button("浏览器助手：从已登录的网页取数据…", in: accounts) else { return "disclosure: account actions not scoped" }
        collection.performClick(nil)
        // Expanded, 侧车 lists 积微's own account names (not the sidecar's hardcoded brands).
        func labels(in view: NSView) -> [String] {
            ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { labels(in: $0) }
        }
        let labels = labels(in: accounts.sidecarHost)
        guard button("扫描投递", in: accounts) != nil,
              button("补齐视频号 / X / Instagram", in: accounts) == nil,
              ["登录", "体检", "采集", "拉评论"].allSatisfy({ title in
                  button(title, in: accounts.sidecarHost)?.isEnabled == true
              }),
              labels.contains("披露测试品牌"),
              !labels.contains(where: { $0.contains("7 端") }) else { return "disclosure: account diagnostics not reachable" }
        return verifyNodeLocator()
    }

    @MainActor
    private static func verifyMenusAndSidebarLayout(store: WorkspaceStore) -> String? {
        // Standard Edit & Window menus, and no creation commands left over.
        let delegate = AppDelegate(rootOverride: nil)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        delegate.installMainMenuForTesting()
        guard let mainMenu = NSApp.mainMenu else { return "UI-1 mainMenu was not installed" }
        let titles = mainMenu.items.compactMap { $0.submenu?.title }
        guard titles.contains("编辑"), titles.contains("窗口"), !titles.contains("显示") else {
            return "UI-1 menus: \(titles)"
        }
        if let editMenu = mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "编辑" }) {
            let editActions = editMenu.items.map { $0.title }
            for required in ["撤销", "重做", "剪切", "复制", "粘贴", "全选"] where !editActions.contains(required) {
                return "UI-1 Edit menu missing item: \(required)"
            }
        }
        let everyTitle = mainMenu.items.compactMap(\.submenu).flatMap { $0.items.map(\.title) }
        if let leftover = everyTitle.first(where: { ["新建选题", "快速记一笔", "打开口播提词器", "专注写作", "显示 / 隐藏检查器"].contains($0) }) {
            return "UI-1 a creation command is still in the menus: \(leftover)"
        }
        let pages = mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "工作区" })?.items
            .filter { $0.action == #selector(AppDelegate.menuSwitchMode(_:)) }.map { "\($0.title)⌘\($0.keyEquivalent)" }
        guard pages == ["今天⌘1", "排期⌘2", "复盘⌘3", "账号⌘4", "对标⌘5"] else { return "UI-1 page shortcuts: \(pages ?? [])" }

        // The sidebar's default width, following the divider, and its collapse surviving a relaunch.
        let suiteName = SelfTestDefaults.suiteName("ui-polish")
        guard let testDefaults = UserDefaults(suiteName: suiteName) else { return "UI-1 failed to create test UserDefaults" }
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let split = MainSplitViewController(store: store, persistLayout: true, layoutDefaults: testDefaults)
        let win = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1360, height: 700))
        win.layoutIfNeeded()
        guard split.splitViewItems.count == 2, split.sidebarItem.minimumThickness == 180,
              abs(split.sidebarController.view.frame.width - 200) <= 1 else {
            win.close()
            return "UI-1 two panes, sidebar 180 min / 200 default (width=\(split.sidebarController.view.frame.width))"
        }
        split.splitView.setPosition(205, ofDividerAt: 0)
        win.layoutIfNeeded()
        guard abs(split.sidebarController.view.frame.width - 205) <= 1 else {
            win.close()
            return "UI-1 sidebar width did not follow the divider"
        }
        guard split.sidebarItem.canCollapse else {
            win.close()
            return "UI-1 sidebarItem must be collapsible"
        }
        split.setSidebarCollapsed(true)
        split.saveLayoutState()
        win.close()

        let splitReloaded = MainSplitViewController(store: store, persistLayout: true, layoutDefaults: testDefaults)
        let win2 = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        win2.contentViewController = splitReloaded
        win2.layoutIfNeeded()
        let restoredSidebarCollapsed = splitReloaded.sidebarItem.isCollapsed
        win2.close()
        guard restoredSidebarCollapsed else { return "UI-1 sidebar collapse did not persist across restart" }
        return nil
    }

    @MainActor
    private static func verifyAccountsPolish(store: WorkspaceStore) -> String? {
        guard PanelUI.formatMetricNumber(128_500) == "128,500",
              PanelUI.formatMetricNumber(15_000, compact: true) == "1.5万",
              PanelUI.formatMetricNumber(120_000, compact: true) == "12万" else {
            return "UI-6 PanelUI.formatMetricNumber formatting mismatch"
        }
        var labelTexts: [String] = []
        var buttonTitles: [String] = []
        func collectTexts(in root: NSView) {
            for sub in root.subviews {
                if let btn = sub as? NSButton { buttonTitles.append(btn.title) }
                if let tf = sub as? NSTextField { labelTexts.append(tf.stringValue) }
                collectTexts(in: sub)
            }
        }
        let sheet = AccountConnectSheet(store: store, mode: .create(preselectedBrand: nil))
        guard AccountConnectSheet.allTilePlatforms.count == 8,
              sheet.tileButtons["TikTok"]?.isEnabledTile == true else {
            return "AccountConnectSheet 8-tile grid or TikTok activation mismatch"
        }
        sheet.selectPlatform("视频号")
        collectTexts(in: sheet.sheetWindow.contentView ?? NSView())
        guard buttonTitles.contains("识别账号"), buttonTitles.contains("打开视频号助手扫码…") else {
            return "AccountConnectSheet WeChat Channels dual-channel buttons missing"
        }

        let worksSection = AccountWorksSection(store: store)
        worksSection.show(account: AccountRecord(id: "u_x", brand: "测试", platform: "X", displayName: "x_user"))
        buttonTitles.removeAll()
        collectTexts(in: worksSection)
        guard !buttonTitles.contains("连接…"), buttonTitles.contains("打开浏览器助手登录…"), buttonTitles.contains("去录入快照") else {
            return "AccountWorksSection X capability gating mismatch"
        }

        let trend = AccountTrendChartView(frame: NSRect(x: 0, y: 0, width: 640, height: 196))
        trend.points = [
            AccountTrendChartView.Point(date: "2026-11-01", followers: 120_000),
            AccountTrendChartView.Point(date: "2026-11-14", followers: 128_500),
        ]
        if let rep = trend.bitmapImageRepForCachingDisplay(in: trend.bounds) {
            trend.cacheDisplay(in: trend.bounds, to: rep)
        }
        return nil
    }

    /// 今天 → 账号 at the window's minimum size: quick, the window doesn't grow, and the trend chart keeps one height.
    @MainActor
    private static func verifyAccountsSwitchWindowBounds() -> String? {
        let isoRoot = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-acc-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: isoRoot) }
        let testStore = WorkspaceStore(rootOverride: isoRoot)
        testStore.load()
        if var bAcc = testStore.account(byID: "acct_modian_bilibili") {
            bAcc.notes = "uid 602666692 · 截至 2026-11-13 粉丝 13,454 (导入验证长备注测试)"
            bAcc.url = "https://space.bilibili.com/602666692"
            _ = testStore.updateAccount(bAcc)
        }
        _ = testStore.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-13", followers: 13_454, source: "manual")

        let split = MainSplitViewController(store: testStore, persistLayout: false)
        let win = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 1020, height: 660),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.minSize = NSSize(width: 1020, height: 660)
        win.contentViewController = split
        win.toolbar = split.makeToolbar()
        win.layoutIfNeeded()

        let t0 = CFAbsoluteTimeGetCurrent()
        split.switchMode(.accounts)
        win.layoutIfNeeded()
        let elapsed = CFAbsoluteTimeGetCurrent() - t0

        let accountsView = split.detailController.accountsView
        accountsView.reload()
        accountsView.reload()
        win.layoutIfNeeded()
        let heightLeaks = accountsView.trendChartView.constraints.filter {
            $0.firstAttribute == .height && $0.secondItem == nil && $0.isActive
        }.count
        let splitHeight = split.view.frame.height
        let layoutHeight = win.contentLayoutRect.height
        win.close()

        guard elapsed < 2.0 else { return "UI-9 today->accounts switch took too long: \(elapsed)s" }
        guard splitHeight <= layoutHeight + 1.0 else {
            return "UI-9 split.view overflowed contentLayoutRect: splitH=\(splitHeight) layoutH=\(layoutHeight)"
        }
        guard heightLeaks <= 1 else { return "UI-9 duplicate active height constraints leaked on trendChartView: \(heightLeaks)" }
        return nil
    }
}
