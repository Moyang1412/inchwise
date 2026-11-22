import AppKit
import ServiceManagement

/// Whether 积微 keeps running with no window (so 每天自动刷新 can still happen), and whether it opens at login.
/// Both are the user's choice in 设置 › 通用; nothing here registers a login item on its own.
enum AppLifetime {
    private static let keepRunningKey = "CutLoom.keepRunningAfterWindowClose"

    /// Closing the main window hides it instead of quitting; ⌘Q still quits. On unless turned off.
    static func keepsRunning(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: keepRunningKey) == nil ? true : defaults.bool(forKey: keepRunningKey)
    }

    static func setKeepsRunning(_ on: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: keepRunningKey)
    }

    /// 登录时打开: read from the system, which also shows it in 系统设置 › 通用 › 登录项.
    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    static var loginItemNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Called only from the 设置 checkbox. Returns a message when the system refused.
    static func setOpensAtLogin(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The login window launched us: start in the background, no window.
    static func launchedAsLoginItem(_ event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent) -> Bool {
        guard let event, event.eventClass == kCoreEventClass, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

extension AppDelegate {
    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !AppLifetime.keepsRunning() }

    /// Dock icon clicked (or the app opened again) with the main window hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || window?.isVisible == false { showMainWindow() }
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        if AppLifetime.keepsRunning() {
            // Hidden, not closed: the same window and scroll positions come back on reopen. Notes are saved first;
            // one that can't be asks to retry, drop it or stay, as quitting does.
            guard let mainSplit else { sender.orderOut(nil); return false }
            mainSplit.afterSavingEdits {
                mainSplit.saveLayoutState()
                sender.orderOut(nil)
            }
        } else {
            NSApp.terminate(nil)
        }
        return false
    }
}
