import AppKit

/// The 工作区 menu and ⌘1…⌘4 follow the sidebar: 今天 · 排期 · 复盘 · 账号.
extension AppDelegate {
    static func insertWorkspaceItems(into menu: NSMenu, at index: Int = 0) {
        for (offset, mode) in WorkspaceMode.allCases.enumerated() {
            let item = NSMenuItem(title: mode.title, action: #selector(AppDelegate.menuSwitchMode(_:)), keyEquivalent: "\(offset + 1)")
            item.tag = mode.rawValue
            menu.insertItem(item, at: index + offset)
        }
    }

    @objc func menuSwitchMode(_ sender: NSMenuItem) {
        guard let mode = WorkspaceMode(rawValue: sender.tag) else { return }
        mainSplit?.switchMode(mode)
    }
}
