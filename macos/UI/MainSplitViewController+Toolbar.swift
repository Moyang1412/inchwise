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
        let toolbar = NSToolbar(identifier: "InchwiseMain-\(UUID().uuidString)")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        return toolbar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.init("palette")]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("sidebar"), .sidebarTrackingSeparator, .flexibleSpace, .init("more")]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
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
            "sidebar": ("导航栏", "显示或隐藏左侧导航栏 (⌃⌘S)", "sidebar.left", #selector(toggleSidebarPane)),
            "palette": ("命令面板", "打开命令面板 (⌘K)", "command", #selector(showCommandPalette)),
        ]
        guard let (label, tip, symbol, action) = commands[itemIdentifier.rawValue] else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = label
        item.paletteLabel = label
        item.toolTip = tip
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = self
        item.action = action
        item.isNavigational = itemIdentifier.rawValue == "sidebar"
        return item
    }

    func updateWindowChrome(_ window: NSWindow) {
        if window.title != activeMode.title { window.title = activeMode.title }
        if !window.subtitle.isEmpty { window.subtitle = "" }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "命令面板", action: #selector(showCommandPalette), keyEquivalent: "").target = self
        menu.addItem(withTitle: "AI 与数据工具…", action: #selector(openIntegrationTools), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "创建整库备份", action: #selector(backupFromMenu), keyEquivalent: "").target = self
    }

    @objc private func openIntegrationTools() { presentIntegrationTools() }
    @objc private func backupFromMenu() { backupWorkspace() }
}
