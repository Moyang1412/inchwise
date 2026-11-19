import AppKit

extension MainSplitViewController: NSToolbarDelegate, NSMenuDelegate {
    static func makeMainWindow(for split: MainSplitViewController, size: NSSize) -> NSWindow {
        let sidebarWidth = split.preferredSidebarWidth
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.contentViewController = split
        window.toolbar = split.makeToolbar()
        split.updateWindowChrome(window)
        window.setContentSize(size)
        if !split.sidebarItem.isCollapsed {
            split.splitView.setPosition(sidebarWidth, ofDividerAt: 0)
            // Keep the sidebar width ahead of the overview's width preference (480).
            split.sidebarItem.holdingPriority = .init(481)
        }
        return window
    }

    func makeToolbar() -> NSToolbar {
        let toolbar = NSToolbar(identifier: "CutLoomMain-\(UUID().uuidString)")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        return toolbar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.init("teleprompter"), .init("capture"), .init("palette")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        guard AppFeatures.showsLegacyCreation else { return Self.simplifiedToolbarItems }
        return [.init("sidebar"), .sidebarTrackingSeparator, .init("list"), .init("search"), .init("newIdea"),
                .flexibleSpace, .init("more"), .init("inspector")]
    }

    /// 化繁为简: no item list, item search, 新建 or item inspector — those belong to 创作台 / 审片.
    static let simplifiedToolbarItems: [NSToolbarItem.Identifier] = [.init("sidebar"), .sidebarTrackingSeparator, .flexibleSpace, .init("more")]

    /// Bring the toolbar in line with 设置 › 高级 without recreating the window.
    func syncToolbarToFeatures(_ toolbar: NSToolbar) {
        let wanted = toolbarDefaultItemIdentifiers(toolbar)
        for index in toolbar.items.indices.reversed() where !wanted.contains(toolbar.items[index].itemIdentifier)
            && toolbar.items[index].itemIdentifier.rawValue != "teleprompter" {
            toolbar.removeItem(at: index)
        }
        for (index, identifier) in wanted.enumerated() where !toolbar.items.contains(where: { $0.itemIdentifier == identifier }) {
            toolbar.insertItem(withItemIdentifier: identifier, at: min(index, toolbar.items.count))
        }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if itemIdentifier.rawValue == "search" {
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "搜索"
            item.paletteLabel = item.label
            item.toolTip = "搜索标题、期号、标签 (⌘F)"
            item.isNavigational = true
            item.visibilityPriority = .high
            listController.attachSearch(to: item)
            let width: CGFloat = 216
            item.preferredWidthForSearchField = width
            // The preferred width only controls expansion when search gains focus.
            item.searchField.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true
            return item
        }
        if itemIdentifier.rawValue == "more" {
            let item = NSMenuToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "更多"
            item.paletteLabel = item.label
            item.toolTip = "更多操作"
            item.visibilityPriority = .high
            item.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: item.label)
            item.showsIndicator = false
            let menu = NSMenu(title: item.label)
            menu.delegate = self
            item.menu = menu
            menuNeedsUpdate(menu)
            return item
        }

        let commands: [String: (String, String, String, Selector)] = [
            "sidebar": ("导航栏", "显示或隐藏左侧工作区导航栏 (⌃⌘S)", "sidebar.left", #selector(toggleSidebarPane)),
            "list": ("内容列表", "显示或隐藏中间内容队列栏 (⌘L)", "list.bullet.rectangle", #selector(toggleListPane)),
            "newIdea": ("新建选题", "新建选题 (⌘N)", "plus", #selector(createNewIdea)),
            "capture": ("快速记一笔", "快速记一笔 (⇧⌘N)", "plus.bubble", #selector(presentQuickCaptureSheet)),
            "palette": ("命令面板", "打开命令面板 (⌘K)", "command", #selector(showCommandPalette)),
            "teleprompter": ("口播提词器", "打开口播提词器 (⌘T)", "text.alignleft", #selector(openTeleprompterForCurrentItem)),
            "inspector": ("检查器", "显示或隐藏右侧检查器 (⌘I)", "sidebar.right", #selector(toggleInspectorPane)),
        ]
        guard let (label, tip, symbol, action) = commands[itemIdentifier.rawValue] else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = tip
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        item.isNavigational = ["sidebar", "list", "newIdea"].contains(itemIdentifier.rawValue)
        if ["newIdea", "inspector"].contains(itemIdentifier.rawValue) { item.visibilityPriority = .high }
        return item
    }

    func updateWindowChrome(_ window: NSWindow) {
        let isOverview = activeMode == .inbox || activeMode == .accounts || !AppFeatures.showsLegacyCreation
            || (activeMode == .insights && !detailController.showsPostReviewDetail)
        let item = isOverview ? nil : store.selectedItem
        let title = item?.title ?? activeMode.title
        let subtitle = item == nil ? "" : activeMode.title
        if window.title != title { window.title = title }
        if window.subtitle != subtitle { window.subtitle = subtitle }

        guard let toolbar = window.toolbar else { return }
        let teleprompter = NSToolbarItem.Identifier("teleprompter")
        let existing = toolbar.items.firstIndex { $0.itemIdentifier == teleprompter }
        if activeMode == .studio, item != nil {
            if existing == nil, let more = toolbar.items.firstIndex(where: { $0.itemIdentifier.rawValue == "more" }) {
                toolbar.insertItem(withItemIdentifier: teleprompter, at: more)
            }
        } else if let existing {
            toolbar.removeItem(at: existing)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "快速记一笔", action: #selector(presentQuickCaptureSheet), keyEquivalent: "").target = self
        menu.addItem(withTitle: "命令面板", action: #selector(showCommandPalette), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(listController.displayModeMenuItem())
        menu.addItem(listController.syncCoversMenuItem())
        if activeMode == .studio, store.selectedID != nil {
            let studioCommands = detailController.studioView.workshopMenuItems()
            if !studioCommands.isEmpty {
                let entry = NSMenuItem(title: "创作操作", action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: entry.title)
                studioCommands.forEach { submenu.addItem($0) }
                entry.submenu = submenu
                menu.addItem(entry)
            }
        }
        let selectedItemCommands = detailController.selectedItemCommands()
        if !selectedItemCommands.isEmpty {
            menu.addItem(.separator())
            selectedItemCommands.forEach { menu.addItem($0) }
        }
    }
}
