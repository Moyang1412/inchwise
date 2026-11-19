import AppKit

/// The 工作区 menu and ⌘1… follow the visible pages: 今天 ⌘1 · 排期 ⌘2 · 复盘 ⌘3 · 账号 ⌘4 by default.
extension AppDelegate {
    static func insertWorkspaceItems(into menu: NSMenu, at index: Int = 0) {
        for (offset, mode) in AppFeatures.visibleModes.enumerated() {
            let item = NSMenuItem(title: mode.title, action: #selector(AppDelegate.menuSwitchMode(_:)), keyEquivalent: "\(offset + 1)")
            item.tag = mode.rawValue
            menu.insertItem(item, at: index + offset)
        }
    }

    @objc func menuSwitchMode(_ sender: NSMenuItem) {
        guard let mode = WorkspaceMode(rawValue: sender.tag) else { return }
        mainSplit?.switchMode(mode)
    }

    /// 设置 › 高级 toggled 创作台 / 审片: rebuild the menu and sidebar, and leave a page that just disappeared.
    @objc func appFeaturesChanged() {
        if let menu = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "工作区" })?.submenu {
            let old = menu.items.filter { $0.action == #selector(AppDelegate.menuSwitchMode(_:)) }
            let index = old.first.map { menu.index(of: $0) } ?? 0
            old.forEach(menu.removeItem)
            Self.insertWorkspaceItems(into: menu, at: max(0, index))
        }
        guard let split = mainSplit else { return }
        if let toolbar = window?.toolbar { split.syncToolbarToFeatures(toolbar) }
        split.sidebarController.rebuildNavigation(activeMode: split.activeMode)
        if !AppFeatures.visibleModes.contains(split.activeMode) { split.switchMode(.inbox) } else { split.switchMode(split.activeMode) }
    }
}
