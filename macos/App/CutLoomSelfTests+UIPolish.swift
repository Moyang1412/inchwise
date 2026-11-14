import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyUIPolishFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyUI1FoundationLayoutAndMenus(store: store) { return err }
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
}
