import AppKit
import Foundation

extension AppDelegate {
    /// Craft round 2 (Claude): menu icons, stage bounce, cover lift,
    /// drag card, swipe actions, settings window. Gestures/haptics/hover feel are manual checks.
    @MainActor
    static func verifyCraftUI(store: WorkspaceStore) -> String? {
        // Stage bounce: only when the same item moves forward.
        let bar = ContentPipelineBar(frame: NSRect(x: 0, y: 0, width: 600, height: 36))
        let action = PipelineAction("写稿", detail: nil, mode: .studio, kind: .writeScript)
        bar.update(stage: .script, action: action, reviewDetail: "", itemID: "a")
        guard bar.lastCelebratedStage == nil else { return "craft-ui: bounce must not play on first load" }
        bar.update(stage: .media, action: action, reviewDetail: "", itemID: "a")
        guard bar.lastCelebratedStage == .media else { return "craft-ui: bounce should play when the item advances" }
        bar.update(stage: .review, action: action, reviewDetail: "", itemID: "b")
        guard bar.lastCelebratedStage == .media else { return "craft-ui: switching items must not bounce" }

        // Menu icons: our commands get symbols; stage names inside 移到状态 do not borrow workspace icons.
        let delegate = AppDelegate(rootOverride: nil)
        delegate.installMainMenuForTesting()
        let commands = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        for title in ["新建选题", "命令面板", "专注写作", "设置…"] {
            guard commands.first(where: { $0.title == title })?.image != nil else { return "craft-ui: menu item \(title) has no icon" }
        }
        guard commands.contains(where: { $0.title == "设置…" && $0.keyEquivalent == "," }) else { return "craft-ui: ⌘, should open 设置" }
        let statusMenu = NSMenu()
        statusMenu.addItem(withTitle: "审片", action: nil, keyEquivalent: "")
        MenuSymbols.apply(to: statusMenu)
        guard statusMenu.items[0].image == nil else { return "craft-ui: stage names must not get workspace icons" }

        // Cover lift and drag card.
        let poster = CoverThumbnailView(frame: NSRect(x: 0, y: 0, width: 160, height: 90))
        poster.liftsOnHover = true
        poster.onClick = {}
        poster.setLifted(true)
        guard poster.isLifted else { return "craft-ui: cover wall poster should lift on hover" }
        poster.setLifted(false)
        guard !poster.isLifted else { return "craft-ui: cover wall poster should settle on exit" }
        let card = ContentDragPreview.image(title: "拖拽卡片", stage: .script, platform: "B站", cover: nil)
        let expected = NSSize(width: ContentDragPreview.cardSize.width + ContentDragPreview.shadowPadding * 2,
                              height: ContentDragPreview.cardSize.height + ContentDragPreview.shadowPadding * 2)
        guard card.size == expected else { return "craft-ui: drag card size \(card.size)" }

        // Swipe actions.
        if store.items.isEmpty { store.createItem(title: "轻扫测试", body: "正文") }
        let split = MainSplitViewController(store: store, persistLayout: false)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1400, height: 860))
        defer { window.close() }
        split.switchMode(.studio)
        split.listController.reload()
        if !split.listController.visibleItems.isEmpty {
            let titles = split.listController.rowActionTitlesForTest(row: 0)
            guard titles.count == 2, titles.last == "删除" else { return "craft-ui: swipe actions \(titles)" }
        }

        // Space preview content and the menu-bar popover's refresh button.
        if let first = store.items.first, let look = store.quickLook(itemID: first.id) {
            let glance = ContentQuickLook.makeContent(look).view
            glance.layoutSubtreeIfNeeded()
            guard abs(glance.fittingSize.width - ContentQuickLook.width) < 1 else { return "craft-ui: quick look width \(glance.fittingSize.width)" }
        }
        let popoverContent = FollowerStatusItemController(store: store, onOpenApp: {}).makeContentForSnapshot().view
        func buttonTitles(_ view: NSView) -> [String] { ((view as? NSButton).map { [$0.title] } ?? []) + view.subviews.flatMap(buttonTitles) }
        guard buttonTitles(popoverContent).contains(where: { $0 == "刷新" || $0 == "正在刷新…" }) else {
            return "craft-ui: menu-bar popover needs a refresh button"
        }

        // Settings window: four tabs, remembers the tab (restored afterwards so the test leaves no trace).
        let tabKey = "CutLoom.settings.selectedTab"
        let savedTab = UserDefaults.standard.object(forKey: tabKey)
        defer {
            if let savedTab { UserDefaults.standard.set(savedTab, forKey: tabKey) } else { UserDefaults.standard.removeObject(forKey: tabKey) }
        }
        let hooks = SettingsWindowController.Hooks(
            store: store, isMenuBarFollowersOn: { true }, setMenuBarFollowers: { _ in }, trendColorsChanged: {},
            showsTimeMarks: { false }, toggleTimeMarks: {}, calendarModeChanged: { _ in }, typewriterChanged: {},
            scriptFont: { _ in }, openAccounts: {}, backup: {}, restore: {})
        let settings = SettingsWindowController(hooks: hooks)
        defer { settings.window?.close() }
        guard SettingsWindowController.tabTitles == ["通用", "外观", "账号与连接", "高级"] else { return "craft-ui: settings tabs" }
        guard settings.controlTitlesForTest(tab: 0).contains("在菜单栏显示今天涨粉"),
              settings.controlTitlesForTest(tab: 1).contains("涨红跌绿"),
              settings.controlTitlesForTest(tab: 2).contains("更改密钥…"),
              settings.controlTitlesForTest(tab: 3).contains("创建整库备份") else { return "craft-ui: settings pages missing controls" }
        settings.showTab(3)
        guard settings.selectedTabIndex == 3, settings.window?.title == "高级" else { return "craft-ui: settings tab switch" }
        return verifyCraftRound3UI(store: store)
    }
}
