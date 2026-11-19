import AppKit

extension MainSplitViewController {
    func startupWorkspaceMode() -> WorkspaceMode {
        let today = FollowerAPI.day()
        let firstLaunchToday = layoutDefaults.string(forKey: LayoutKey.lastStartupDay) != today
        layoutDefaults.set(today, forKey: LayoutKey.lastStartupDay)
        let savedMode = WorkspaceMode(rawValue: layoutDefaults.integer(forKey: LayoutKey.activeMode)) ?? .inbox
        return firstLaunchToday || !AppFeatures.visibleModes.contains(savedMode) ? .inbox : savedMode
    }

    func saveLayoutState() {
        guard isViewLoaded, writingFocus == nil else { return }
        layoutDefaults.set(sidebarItem.isCollapsed, forKey: LayoutKey.sidebarCollapsed)
        layoutDefaults.set(inspectorItem.isCollapsed, forKey: LayoutKey.inspectorCollapsed)
        let sidebarWidth = sidebarController.view.frame.width
        if sidebarWidth >= sidebarItem.minimumThickness {
            layoutDefaults.set(Double(sidebarWidth), forKey: LayoutKey.sidebarWidth)
        }
        let listWidth = listController.view.frame.width
        if !listItem.isCollapsed, listWidth >= listItem.minimumThickness {
            layoutDefaults.set(Double(listWidth), forKey: LayoutKey.listWidth)
        }
        let inspectorWidth = inspectorView.frame.width
        if !inspectorItem.isCollapsed, inspectorWidth >= inspectorItem.minimumThickness {
            layoutDefaults.set(Double(inspectorWidth), forKey: LayoutKey.inspectorWidth)
        }
    }
}
