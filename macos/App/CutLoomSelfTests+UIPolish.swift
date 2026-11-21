import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyUIPolishFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyInteractionFoundation(root: tmp.appendingPathComponent("interaction-foundation")) { return err }
        if let err = verifyUI1FoundationLayoutAndMenus(store: store) { return err }
        if let err = verifyUI3StudioPolish(store: store) { return err }
        if let err = verifyUI4ReviewPlayerLifecycle(store: store, tmp: tmp) { return err }
        if let err = verifyUI5SchedulePolish(store: store) { return err }
        if let err = verifyUI6InsightsAndAccountsPolish(store: store) { return err }
        if let err = verifyUI7TeleprompterTimerCleanup() { return err }
        if let err = verifyUI8ConsistencyPolish(store: store) { return err }
        if let err = verifyCraftRound(store: store) { return err }
        if let err = verifyProgressiveDisclosure(root: tmp.appendingPathComponent("progressive-disclosure")) { return err }
        if let err = verifyFocusCleanup(root: tmp.appendingPathComponent("focus-cleanup")) { return err }
        return nil
    }

    @MainActor
    private static func verifyFocusCleanup(root: URL) -> String? {
        func visibleViews(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return [view] + view.subviews.flatMap { visibleViews(in: $0) }
        }
        func buttons(in view: NSView) -> [NSButton] { visibleViews(in: view).compactMap { $0 as? NSButton } }

        let store = WorkspaceStore(rootOverride: root)
        let studio = StudioWorkspaceView(store: store)
        studio.reload()
        var didRequestNewIdea = false
        studio.onNewIdea = { didRequestNewIdea = true }
        let emptyButtons = buttons(in: studio)
        guard emptyButtons.map(\.title) == ["新建选题"], emptyButtons.first is AccentButton else {
            return "Focus: empty studio must show only the new idea button, not Save"
        }
        emptyButtons.first?.performClick(nil)
        guard didRequestNewIdea else { return "Focus: empty studio action must request a new idea" }

        let sidebar = SidebarPaneController(store: store)
        sidebar.reload(activeMode: .inbox)
        let sidebarLabels = visibleViews(in: sidebar.view).compactMap { ($0 as? NSTextField)?.stringValue }
        guard !sidebarLabels.contains(where: { $0.hasPrefix("r") || $0.hasSuffix("条内容") }) else {
            return "Focus: sidebar exposes revision or the duplicate content count"
        }

        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.reload()
        // No item: the inspector shows one empty state instead of disabled schedule buttons.
        guard !buttons(in: schedule).contains(where: { ["排期此平台", "取消排期"].contains($0.title) }),
              visibleViews(in: schedule).contains(where: { ($0 as? NSTextField)?.stringValue == "选一条内容来排期" }) else {
            return "Focus: empty 排期 inspector should explain what to pick, not show disabled buttons"
        }
        func legendLabels() -> [String] {
            visibleViews(in: schedule).filter { $0 is StatusDotLabel }.flatMap { badge in
                visibleViews(in: badge).compactMap { ($0 as? NSTextField)?.stringValue }
            }
        }
        let accounts = store.accounts
        store.accounts = []
        schedule.reload()
        guard FollowerAPI.platforms.allSatisfy({ legendLabels().contains($0) }) else {
            return "Focus: schedule shows four fallback platforms without accounts"
        }
        store.accounts = Array(accounts.filter { $0.platform == "B站" }.prefix(1))
        schedule.reload()
        guard legendLabels().contains("B站"), !legendLabels().contains("小红书") else {
            return "Focus: schedule legend must reflect enabled account platforms"
        }
        store.accounts = accounts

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
        guard !buttons(in: today).contains(where: { ["上传封面…", "同步链接封面"].contains($0.title) }) else {
            return "Focus: cover-wall actions belong outside Today"
        }

        let followers = FollowerDashboard(store: store)
        followers.reload()
        guard buttons(in: followers).first(where: { $0.title == "刷新全部" })?.toolTip?.contains(FollowerAPI.monthlyBudgetText) == true,
              !visibleViews(in: followers).compactMap({ ($0 as? NSTextField)?.stringValue }).contains(where: { $0.contains("每月共用") }) else {
            return "Focus: the monthly budget explanation must live in the refresh tooltip"
        }

        store.createItem(title: "创作台测试", body: "正文")
        studio.reload()
        guard !buttons(in: studio).contains(where: { $0.title == "保存" }), studio.statusHintLabel.stringValue == "已保存" else {
            return "Focus: studio must show autosave status instead of a Save button"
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
        store.createItem(title: "渐进披露样本", body: "测试草稿")
        guard let itemID = store.selectedID else { return "disclosure: missing test item" }
        let mainMenu = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
        guard mainMenu.first(where: { $0.title == "文件" })?.items.contains(where: { $0.title == "从最近备份恢复整库…" }) == true,
              mainMenu.first(where: { $0.title == "工作区" })?.items.contains(where: { $0.title == "命令面板" && $0.keyEquivalent == "k" }) == true else {
            return "disclosure: missing file/view menu actions"
        }
        let split = MainSplitViewController(store: store, persistLayout: false)
        let toolbar = split.makeToolbar()
        guard !split.toolbarDefaultItemIdentifiers(toolbar).contains(.init("capture")),
              split.toolbarAllowedItemIdentifiers(toolbar).contains(.init("capture")) else { return "disclosure: toolbar defaults removed customization" }

        let insights = InsightsRulesWorkspaceView(store: store)
        insights.reload()
        insights.focusManualMetricEntry()
        guard let metrics = button("展开详细指标…", in: insights), insights.detailedMetricFields.isHidden else { return "disclosure: metrics must start collapsed" }
        metrics.performClick(nil)
        insights.dropSecField.stringValue = "16"
        metrics.performClick(nil)
        metrics.performClick(nil)
        guard !insights.detailedMetricFields.isHidden, insights.dropSecField.stringValue == "16" else { return "disclosure: expanding metrics lost draft" }

        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.reload()
        guard button("导出发布包", in: schedule) == nil,
              let publish = button("展开发布包与填表…", in: schedule) else { return "disclosure: publishing tools must start collapsed" }
        publish.performClick(nil)
        guard button("导出发布包", in: schedule) != nil else { return "disclosure: publishing tools not reachable" }

        let review = MediaReviewWorkspaceView(store: store)
        review.reload()
        guard button("关联成片…", in: review) != nil, button("音频体检", in: review) == nil else { return "disclosure: no-media review actions" }
        if let error = verifyReviewActionRow(review: review, store: store, root: root) { return error }
        store.selectedID = nil
        schedule.reload()
        let inspector = InspectorPanelView(store: store)
        inspector.reload()
        guard button("生成发布包", in: schedule) == nil,
              button("选择或新建条目", in: schedule) != nil,
              visibleButtons(in: inspector).isEmpty else { return "disclosure: no-selection forms still visible" }
        store.selectedID = itemID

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
        guard button("扫描投递", in: accounts) != nil, button("补齐视频号 / X / Instagram", in: accounts) != nil,
              button("登录", in: accounts.sidecarHost) != nil, labels.contains("披露测试品牌"),
              !labels.contains(where: { $0.contains("7 端") }) else { return "disclosure: account diagnostics not reachable" }
        return verifyNodeLocator()
    }

    @MainActor
    private static func verifyUI1FoundationLayoutAndMenus(store: WorkspaceStore) -> String? {
        // 1. Verify standard Edit & Window menus exist on AppDelegate helper or mainMenu installer
        let delegate = AppDelegate(rootOverride: nil)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        delegate.installMainMenuForTesting()
        guard let mainMenu = NSApp.mainMenu else { return "UI-1 mainMenu was not installed" }
        let titles = mainMenu.items.compactMap { $0.submenu?.title }
        guard titles.contains("编辑"), titles.contains("窗口") else {
            return "UI-1 missing standard Edit or Window menu: \(titles)"
        }
        if let editMenu = mainMenu.items.compactMap(\.submenu).first(where: { $0.title == "编辑" }) {
            let editActions = editMenu.items.map { $0.title }
            for required in ["撤销", "重做", "剪切", "复制", "粘贴", "全选"] {
                guard editActions.contains(required) else {
                    return "UI-1 Edit menu missing item: \(required)"
                }
            }
        }

        // 2. Verify the default sidebar width and that all four pane minimums fit.
        let fourPaneMinimum: CGFloat = 1130
        let suiteName = "cutloom.ui1.test.\(UUID().uuidString)"
        guard let testDefaults = UserDefaults(suiteName: suiteName) else { return "UI-1 failed to create test UserDefaults" }
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let split = MainSplitViewController(store: store, persistLayout: true, layoutDefaults: testDefaults)
        let win = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1360, height: 700))
        win.minSize = NSSize(width: fourPaneMinimum, height: 700)
        win.layoutIfNeeded()
        guard split.sidebarItem.minimumThickness == 180, abs(split.sidebarController.view.frame.width - 200) <= 1 else {
            win.close()
            return "UI-1 sidebar minimum or default width mismatch (width=\(split.sidebarController.view.frame.width))"
        }
        split.splitView.setPosition(205, ofDividerAt: 0)
        win.layoutIfNeeded()
        guard abs(split.sidebarController.view.frame.width - 205) <= 1 else {
            win.close()
            return "UI-1 sidebar width did not follow the divider"
        }

        split.switchMode(.studio)
        split.setInspectorCollapsed(false)
        split.setSidebarCollapsed(false)
        win.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))

        let minSum = split.sidebarItem.minimumThickness
            + split.listItem.minimumThickness
            + split.detailItem.minimumThickness
            + split.inspectorItem.minimumThickness
            + 3 * split.splitView.dividerThickness
        guard minSum <= fourPaneMinimum, split.splitViewItems.allSatisfy({ !$0.isCollapsed }) else {
            win.close()
            return "UI-1 four panes must fit at their combined minimum \(minSum) pt"
        }
        guard split.sidebarItem.canCollapse else {
            win.close()
            return "UI-1 sidebarItem must be collapsible"
        }

        // 3. Verify sidebar collapse & width persistence across restart
        split.setSidebarCollapsed(true)
        split.setInspectorCollapsed(false)
        split.saveLayoutState()
        win.close()

        let splitReloaded = MainSplitViewController(store: store, persistLayout: true, layoutDefaults: testDefaults)
        let win2 = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: fourPaneMinimum, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win2.contentViewController = splitReloaded
        win2.layoutIfNeeded()
        let restoredSidebarCollapsed = splitReloaded.sidebarItem.isCollapsed
        let restoredInspectorCollapsed = splitReloaded.inspectorItem.isCollapsed
        win2.close()

        guard restoredSidebarCollapsed, !restoredInspectorCollapsed else {
            return "UI-1 split collapse state did not persist across restart (sidebar=\(restoredSidebarCollapsed), inspector=\(restoredInspectorCollapsed))"
        }
        return nil
    }

    @MainActor
    private static func verifyUI3StudioPolish(store: WorkspaceStore) -> String? {
        let savedDefault = UserDefaults.standard.object(forKey: StudioWorkspaceView.scriptFontDefaultsKey)
        UserDefaults.standard.removeObject(forKey: StudioWorkspaceView.scriptFontDefaultsKey)
        defer {
            if let savedDefault {
                UserDefaults.standard.set(savedDefault, forKey: StudioWorkspaceView.scriptFontDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: StudioWorkspaceView.scriptFontDefaultsKey)
            }
        }

        store.createItem(title: "UI3 测试脚本", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let itemID = store.selectedID else { return "UI-3 failed to create test item" }
        let studio = StudioWorkspaceView(store: store)
        studio.frame = NSRect(x: 0, y: 0, width: 760, height: 620)
        studio.reload()

        guard studio.seg.label(forSegment: 3) == "版本" else {
            return "UI-3 expected tab 3 title '版本', got '\(studio.seg.label(forSegment: 3) ?? "")'"
        }
        guard !studio.scriptEmptyOverlay.isHidden else {
            return "UI-3 empty script body must show scriptEmptyOverlay"
        }

        let startSize = studio.scriptFontSize
        studio.increaseFontTapped()
        guard studio.scriptFontSize == startSize + 1 else {
            return "UI-3 increaseFontTapped did not increment font size"
        }
        guard UserDefaults.standard.double(forKey: StudioWorkspaceView.scriptFontDefaultsKey) == Double(startSize + 1) else {
            return "UI-3 font size did not persist to UserDefaults"
        }
        studio.decreaseFontTapped()
        guard studio.scriptFontSize == startSize else {
            return "UI-3 decreaseFontTapped did not restore font size"
        }

        if var updated = store.items.first(where: { $0.id == itemID }) {
            updated.body = "第一段测试口播。\n第二段详细展开。"
            store.update(item: updated)
        }
        studio.reload()
        guard studio.scriptEmptyOverlay.isHidden else {
            return "UI-3 non-empty script body must hide scriptEmptyOverlay"
        }

        store.addPackagingOption(itemID: itemID, label: "方案 A", title: "测试标题 A", coverText: "大字 A", hookText: "钩子 A", ratio: "16:9")
        store.addPackagingOption(itemID: itemID, label: "方案 B", title: "测试标题 B", coverText: "大字 B", hookText: "钩子 B", ratio: "16:9")
        studio.reload()
        guard let firstRow = studio.pkgListStack.arrangedSubviews.first as? NSStackView,
              firstRow.orientation == .horizontal,
              firstRow.arrangedSubviews.count == 2 else {
            return "UI-3 expected 2-column horizontal packaging comparison row"
        }
        return nil
    }

    @MainActor
    private static func verifyUI4ReviewPlayerLifecycle(store: WorkspaceStore, tmp: URL) -> String? {
        let review = MediaReviewWorkspaceView(store: store)
        review.frame = NSRect(x: 0, y: 0, width: 820, height: 640)

        let missingPath = tmp.appendingPathComponent("missing-\(UUID().uuidString).mp4").path
        review.showPreview(path: missingPath)
        guard review.isPlayerErrorVisible, review.playerErrorTitleText.contains("丢失"), !review.hasActivePlayer else {
            return "UI-4 missing file must display explicit error state without active player"
        }

        let mkvURL = tmp.appendingPathComponent("sample-clip.mkv")
        try? Data("mkv".utf8).write(to: mkvURL)
        review.showPreview(path: mkvURL.path)
        guard review.isPlayerErrorVisible, review.playerErrorTitleText.contains("MKV"), !review.hasActivePlayer else {
            return "UI-4 unsupported .mkv format must display explicit error message"
        }

        let mp4URL = tmp.appendingPathComponent("sample-valid.mp4")
        try? Data("mp4".utf8).write(to: mp4URL)
        review.selectedAssetPath = mp4URL.path
        review.showPreview(path: mp4URL.path)
        guard review.hasActivePlayer, review.statusObservation != nil, !review.isPlayerErrorVisible else {
            return "UI-4 supported .mp4 should mount player and attach status observation"
        }

        review.stopAndClearPlayer()
        guard !review.hasActivePlayer, review.statusObservation == nil else {
            return "UI-4 stopAndClearPlayer must pause, clear player item, and release KVO observation"
        }
        return verifyReviewReportPresentation(review: review, tmp: tmp)
    }

    @MainActor
    private static func verifyUI5SchedulePolish(store: WorkspaceStore) -> String? {
        store.createItem(title: "UI5 排期日历测试", body: "排期测试正文内容足够长度用于验证多平台发布规格。", kind: "video")
        guard let itemID = store.selectedID else { return "UI-5 failed to create test item" }
        _ = store.scheduleRelease(itemID: itemID, platform: "bilibili", scheduledAt: ISO8601DateFormatter().string(from: Date()))

        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.frame = NSRect(x: 0, y: 0, width: 900, height: 680)
        schedule.layoutSubtreeIfNeeded()

        var buttonTitles: [String] = []
        func collectButtons(in root: NSView) {
            for sub in root.subviews {
                if let btn = sub as? NSButton { buttonTitles.append(btn.title) }
                collectButtons(in: sub)
            }
        }
        collectButtons(in: schedule)
        guard buttonTitles.contains("生成发布包"), buttonTitles.contains("回到今天"), !buttonTitles.contains(where: { $0.contains("Staging") }) else {
            return "UI-5 expected Chinese schedule actions without 'Staging': \(buttonTitles)"
        }

        let twoMonthsAgo = Calendar.current.date(byAdding: .month, value: -2, to: Date()) ?? Date()
        schedule.setMonthAndSelectionForTest(displayedMonth: twoMonthsAgo, selectedDate: twoMonthsAgo)
        schedule.todayTapped()
        let cal = Calendar.current
        let nowComps = cal.dateComponents([.year, .month], from: Date())
        let shownComps = cal.dateComponents([.year, .month], from: schedule.currentCalendarView.displayedMonth)
        guard nowComps == shownComps else {
            return "UI-5 todayTapped did not return displayedMonth to current month"
        }

        schedule.reload()
        schedule.layoutSubtreeIfNeeded()
        if let rep = schedule.currentCalendarView.bitmapImageRepForCachingDisplay(in: schedule.currentCalendarView.bounds) {
            schedule.currentCalendarView.cacheDisplay(in: schedule.currentCalendarView.bounds, to: rep)
        }
        guard schedule.currentCalendarView.lastRenderedPillCount >= 1 else {
            return "UI-5 expected CalendarMonthView to render scheduled entry pill (bounds=\(schedule.currentCalendarView.bounds), entries=\(schedule.currentCalendarView.scheduleEntries.count))"
        }
        return nil
    }

    @MainActor
    private static func verifyUI6InsightsAndAccountsPolish(store: WorkspaceStore) -> String? {
        guard PanelUI.formatMetricNumber(128_500) == "128,500",
              PanelUI.formatMetricNumber(15_000, compact: true) == "1.5万",
              PanelUI.formatMetricNumber(120_000, compact: true) == "12万" else {
            return "UI-6 PanelUI.formatMetricNumber formatting mismatch"
        }

        let insights = InsightsRulesWorkspaceView(store: store)
        insights.frame = NSRect(x: 0, y: 0, width: 920, height: 680)
        insights.reload()
        insights.layoutSubtreeIfNeeded()

        var labelTexts: [String] = []
        var buttonTitles: [String] = []
        func collectTexts(in root: NSView) {
            for sub in root.subviews {
                if let btn = sub as? NSButton { buttonTitles.append(btn.title) }
                if let tf = sub as? NSTextField { labelTexts.append(tf.stringValue) }
                collectTexts(in: sub)
            }
        }
        collectTexts(in: insights)
        guard labelTexts.contains("封面点击率%"), !labelTexts.contains("CTR%"), buttonTitles.contains("数据选项…") else {
            return "UI-6 expected localized Chinese labels without 'CTR%'"
        }

        let dashboard = FollowerDashboard(store:store)
        dashboard.reload(); buttonTitles = []; labelTexts = []; collectTexts(in:dashboard)
        guard buttonTitles.contains("添加账号…"), buttonTitles.contains("刷新全部"), !buttonTitles.contains("保存"), !buttonTitles.contains("导入 CSV…") else { return "Follower dashboard entry points" }
        dashboard.note.stringValue = "下次试一个更短的开场"; guard dashboard.note.sendAction(dashboard.note.action,to:dashboard.note.target), (store.rawState["followerReviewNotes"] as? [[String:String]])?.last?["text"] == "下次试一个更短的开场" else { return "One-line review not saved" }
        let funnel = FunnelChartView(frame: NSRect(x: 0, y: 0, width: 640, height: 150))
        funnel.bars = [
            FunnelChartView.BarPoint(label: "封面点击率", value: 6.5, displayText: "6.5%", color: .controlAccentColor),
            FunnelChartView.BarPoint(label: "总完播率", value: 42.0, displayText: "42.0%", color: .systemGreen),
        ]
        if let rep = funnel.bitmapImageRepForCachingDisplay(in: funnel.bounds) {
            funnel.cacheDisplay(in: funnel.bounds, to: rep)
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

    @MainActor
    private static func verifyUI7TeleprompterTimerCleanup() -> String? {
        let tp = TeleprompterWindowController.shared
        tp.present(title: "测试提词器", script: "[00:00-00:05 钩子]\n测试脚本内容。", coreHook: "测试钩子", wpm: 240)
        guard !tp.isTimerRunning else { return "UI-7 teleprompter should start paused on present" }

        tp.startScrollingForTest()
        guard tp.isTimerRunning else { return "UI-7 expected timer running after startScrollingForTest" }

        tp.window?.close()
        guard !tp.isTimerRunning else { return "UI-7 expected windowWillClose to stop teleprompter timer" }

        tp.present(title: "测试提词器", script: "继续测试。", coreHook: "", wpm: 240)
        tp.startScrollingForTest()
        guard tp.isTimerRunning else { return "UI-7 expected timer running before resign active" }

        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
        guard !tp.isTimerRunning else { return "UI-7 expected willResignActiveNotification to stop teleprompter timer" }

        tp.closeTeleprompter()
        guard !tp.isTimerRunning else { return "UI-7 expected closeTeleprompter to leave timer stopped" }
        return nil
    }

    @MainActor
    private static func verifyUI8ConsistencyPolish(store: WorkspaceStore) -> String? {
        let inspector = InspectorPanelView(store: store)
        inspector.frame = NSRect(x: 0, y: 0, width: 280, height: 720)
        inspector.reload()
        inspector.layoutSubtreeIfNeeded()

        let titles = inspector.statusPopup.itemTitles
        guard titles.contains("灵感"), !titles.contains(where: { $0.contains("(idea)") || $0.contains("(draft)") }) else {
            return "UI-8 expected localized statusPopup without English suffixes: \(titles)"
        }

        let prevSelected = store.selectedID
        store.selectedID = nil
        inspector.reload()
        guard !inspector.isItemActionEnabled else {
            return "UI-8 expected inspector actions disabled when no item selected"
        }
        store.selectedID = prevSelected ?? store.items.first?.id
        inspector.reload()

        if let layoutErr = verifyAccountsSwitchWindowBounds() {
            return layoutErr
        }
        return nil
    }

    @MainActor
    private static func verifyAccountsSwitchWindowBounds() -> String? {
        let isoRoot = FileManager.default.temporaryDirectory.appendingPathComponent("cutloom-acc-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: isoRoot) }
        let testStore = WorkspaceStore(rootOverride: isoRoot)
        testStore.load()
        testStore.createItem(title: "十个班，十句“最乱”，问题出在哪？这是一个很长的标题用于验证横向压缩约束", body: "前五秒抛出反常识冲突，用于验证布局不会撑爆。", kind: "video")
        if let itemID = testStore.selectedID {
            testStore.addPackagingOption(
                itemID: itemID,
                label: "方案 A",
                title: "标题：每个班都被说“就你们班最乱”，到底哪个班最乱？长标题换行测试",
                coverText: "就你们班最乱",
                hookText: "同一句话，每个班都听过",
                ratio: "3:4"
            )
        }
        if var bAcc = testStore.account(byID: "acct_modian_bilibili") {
            bAcc.notes = "uid 602666692 · 截至 2026-11-13 粉丝 13,454 (导入验证长备注测试)"
            bAcc.url = "https://space.bilibili.com/602666692"
            _ = testStore.updateAccount(bAcc)
        }
        _ = testStore.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-13", followers: 13_454, source: "manual")

        let split = MainSplitViewController(store: testStore, persistLayout: false)
        let win = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 1120, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.minSize = NSSize(width: 1120, height: 700)
        win.contentViewController = split
        win.toolbar = split.makeToolbar()
        win.layoutIfNeeded()

        split.switchMode(.studio)
        split.setInspectorCollapsed(false)
        win.layoutIfNeeded()

        let t0 = CFAbsoluteTimeGetCurrent()
        split.switchMode(.accounts)
        win.layoutIfNeeded()
        let elapsed = CFAbsoluteTimeGetCurrent() - t0

        let detailVC = split.detailItem.viewController as? WorkspaceDetailController
        let accountsView = detailVC?.accountsView
        accountsView?.reload()
        accountsView?.reload()
        win.layoutIfNeeded()

        let heightLeaks = accountsView?.trendChartView.constraints.filter {
            $0.firstAttribute == .height && $0.secondItem == nil && $0.isActive
        }.count ?? 0

        let splitHeight = split.view.frame.height
        let layoutHeight = win.contentLayoutRect.height
        win.close()

        guard elapsed < 2.0 else {
            return "UI-9 studio->accounts switch took too long: \(elapsed)s"
        }
        guard splitHeight <= layoutHeight + 1.0 else {
            return "UI-9 split.view overflowed contentLayoutRect: splitH=\(splitHeight) layoutH=\(layoutHeight)"
        }
        guard heightLeaks <= 1 else {
            return "UI-9 duplicate active height constraints leaked on trendChartView: \(heightLeaks)"
        }
        return nil
    }
}
