import AppKit

extension AppDelegate {
    /// 设置 window (⌘,). Built lazily; reopening keeps the last tab.
    @MainActor @objc func menuSettings() {
        guard let split = mainSplit else { return }
        if settingsWindow == nil {
            let hooks = SettingsWindowController.Hooks(
                store: split.store,
                isMenuBarFollowersOn: { FollowerStatusItemController.isEnabled() },
                setMenuBarFollowers: { [weak self] on in self?.followerStatusItem?.setEnabled(on) },
                trendColorsChanged: { [weak split] in split?.detailController.refreshFollowerTrendColors() },
                openAccounts: { [weak self] in
                    self?.window?.makeKeyAndOrderFront(nil)
                    self?.mainSplit?.switchMode(.accounts)
                },
                backup: { [weak self] in
                    self?.window?.makeKeyAndOrderFront(nil)
                    self?.mainSplit?.backupWorkspace()
                },
                restore: { [weak self] in
                    self?.window?.makeKeyAndOrderFront(nil)
                    self?.mainSplit?.confirmWorkspaceRestore()
                },
                dailyRefreshChanged: { [weak self] in
                    Task { @MainActor in await self?.dailyRefresh?.tick() }
                },
                opensAtLogin: split.store.integrationCredentials.usesKeychain ? { AppLifetime.opensAtLogin } : nil,
                setOpensAtLogin: { AppLifetime.setOpensAtLogin($0) }
            )
            settingsWindow = SettingsWindowController(hooks: hooks)
        }
        settingsWindow?.refresh()
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    /// Opens 设置 on a given tab (今天's TikHub pill → 账号与连接).
    @MainActor func openSettings(tab: Int) {
        menuSettings()
        settingsWindow?.showTab(tab)
    }

    var settingsWindowForTest: SettingsWindowController? { settingsWindow }
}
