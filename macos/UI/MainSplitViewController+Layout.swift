import AppKit

extension MainSplitViewController {
    /// The first launch of a day opens on 今天; otherwise the page you were on.
    func startupWorkspaceMode() -> WorkspaceMode {
        let today = FollowerAPI.day()
        let firstLaunchToday = layoutDefaults.string(forKey: LayoutKey.lastStartupDay) != today
        layoutDefaults.set(today, forKey: LayoutKey.lastStartupDay)
        let savedMode = WorkspaceMode(rawValue: layoutDefaults.integer(forKey: LayoutKey.activeMode)) ?? .inbox
        return firstLaunchToday ? .inbox : savedMode
    }

    func saveLayoutState() {
        guard isViewLoaded else { return }
        layoutDefaults.set(sidebarItem.isCollapsed, forKey: LayoutKey.sidebarCollapsed)
        let sidebarWidth = sidebarController.view.frame.width
        if sidebarWidth >= sidebarItem.minimumThickness {
            layoutDefaults.set(Double(sidebarWidth), forKey: LayoutKey.sidebarWidth)
        }
    }
}
