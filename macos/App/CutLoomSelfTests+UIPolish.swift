import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyUIPolishFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyUI1FoundationLayoutAndMenus(store: store) { return err }
        if let err = verifyUI3StudioPolish(store: store) { return err }
        if let err = verifyUI4ReviewPlayerLifecycle(store: store, tmp: tmp) { return err }
        if let err = verifyUI5SchedulePolish(store: store) { return err }
        if let err = verifyUI6InsightsAndAccountsPolish(store: store) { return err }
        if let err = verifyUI7TeleprompterTimerCleanup() { return err }
        if let err = verifyUI8ConsistencyPolish(store: store) { return err }
        return nil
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

        // 2. Verify 4-pane minimum thicknesses fit within minimum window width 1120 without clipping/overlap
        let suiteName = "cutloom.ui1.test.\(UUID().uuidString)"
        guard let testDefaults = UserDefaults(suiteName: suiteName) else { return "UI-1 failed to create test UserDefaults" }
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let split = MainSplitViewController(store: store, persistLayout: true, layoutDefaults: testDefaults)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 1120, height: 700)
        win.contentViewController = split
        win.layoutIfNeeded()

        split.switchMode(.studio)
        split.setInspectorCollapsed(false)
        split.setSidebarCollapsed(false)
        win.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))

        let minSum = split.sidebarItem.minimumThickness
            + split.listItem.minimumThickness
            + split.detailItem.minimumThickness
            + split.inspectorItem.minimumThickness
        guard minSum <= 1120 else {
            win.close()
            return "UI-1 4-pane minThickness sum \(minSum) exceeds min window width 1120"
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
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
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

        guard studio.seg.label(forSegment: 3) == "版本对比" else {
            return "UI-3 expected tab 3 title '版本对比', got '\(studio.seg.label(forSegment: 3) ?? "")'"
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
        return nil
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
        guard labelTexts.contains("封面点击率%"), !labelTexts.contains("CTR%"), buttonTitles.contains("导入发布数据 CSV…") else {
            return "UI-6 expected localized Chinese labels without 'CTR%'"
        }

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
