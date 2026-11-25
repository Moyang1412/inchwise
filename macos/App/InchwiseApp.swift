import AppKit
import Foundation

// MARK: - AppDelegate & CLI Entry

@objc private protocol StandardEditActions {
    @objc optional func undo(_ sender: Any?)
    @objc optional func redo(_ sender: Any?)
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private(set) var window: NSWindow?
    private(set) var mainSplit: MainSplitViewController?
    private(set) var followerStatusItem: FollowerStatusItemController?
    var settingsWindow: SettingsWindowController?
    private(set) var dailyRefresh: DailyRefreshScheduler?
    /// Opened by the login window: stay in the background (menu bar / Dock) until asked for.
    private var launchedHidden = false
    private let rootOverride: URL?
    private var appearanceObservation: NSKeyValueObservation?
    private static let mainWindowAutosaveName = "CutLoomMainWindow"

    init(rootOverride: URL?) {
        self.rootOverride = rootOverride
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedHidden = AppLifetime.launchedAsLoginItem()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updateApplicationIcon(for: NSApp.effectiveAppearance)
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
            MainActor.assumeIsolated {
                self?.updateApplicationIcon(for: app.effectiveAppearance)
            }
        }

        if rootOverride == nil {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let migration = DataDirectoryMigrator.run(
                support: support,
                currentPID: ProcessInfo.processInfo.processIdentifier
            )
            if !migration.steps.isEmpty { NSLog("Inchwise data migration: %@", migration.steps.joined(separator: ", ")) }
        }

        // The initializer already loads the workspace; a second load() read and hashed everything again before the
        // window could appear.
        let store = WorkspaceStore(rootOverride: rootOverride)

        let split = MainSplitViewController(store: store)
        self.mainSplit = split

        let win = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1360, height: 860))
        win.collectionBehavior.insert(.fullScreenPrimary)
        win.minSize = NSSize(width: 1020, height: 660)
        win.delegate = self
        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(Self.mainWindowAutosaveName)") != nil
        win.setFrameAutosaveName(Self.mainWindowAutosaveName)
        if !hasSavedFrame {
            win.center()
        }
        if !launchedHidden { win.makeKeyAndOrderFront(nil) }
        self.window = win

        installMainMenu()
        let statusItem = FollowerStatusItemController(store: store, onOpenApp: { [weak self] in
            guard let self else { return }
            self.showMainWindow()
            self.mainSplit?.switchMode(.inbox)
        }, onOpenBrandPlatform: { [weak self] platform, brand in
            guard let self else { return }
            self.showMainWindow()
            self.mainSplit?.switchMode(.accounts) {
                self.mainSplit?.detailController.focusFollowerPlatform(platform, brand: brand)
            }
        })
        followerStatusItem = statusItem
        if FollowerStatusItemController.isEnabled() { statusItem.install() }
        if !launchedHidden { NSApp.activate(ignoringOtherApps: true) }
        let scheduler = DailyRefreshScheduler(store: store)
        dailyRefresh = scheduler
        scheduler.start()
        // Accounts bound before photos were saved: fetch each one's profile once so 今天 / 账号 show real avatars.
        if !FollowerRefreshCoordinator.shared.accountsNeedingAvatar(store: store).isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                _ = await FollowerRefreshCoordinator.shared.backfillAvatars(store: store)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let mainSplit, !mainSplit.flushAllPendingEdits() else { return .terminateNow }
        DispatchQueue.main.async {
            mainSplit.resolveFailedEdits { sender.reply(toApplicationShouldTerminate: $0) }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        SidecarBridgeService.shared.stopWidgetServer()
        mainSplit?.saveLayoutState()
    }

    private func updateApplicationIcon(for appearance: NSAppearance) {
        let isDark = ThemeTokens.isDark(appearance)
        let primaryPath = isDark
            ? (Bundle.main.path(forResource: "AppIcon-Dark", ofType: "icns") ?? Bundle.main.path(forResource: "BrandMark-Dark", ofType: "png"))
            : (Bundle.main.path(forResource: "AppIcon", ofType: "icns") ?? Bundle.main.path(forResource: "BrandMark", ofType: "png"))
        let fallbackPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns") ?? Bundle.main.path(forResource: "BrandMark", ofType: "png")
        if let path = primaryPath ?? fallbackPath, let img = NSImage(contentsOfFile: path) {
            NSApp.applicationIconImage = img
        }
    }

    func installMainMenuForTesting() {
        installMainMenu()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "积微")
        appMenu.addItem(withTitle: "关于积微", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "设置…", action: #selector(menuSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏积微", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出积微", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "立即保存", action: #selector(menuSave), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "删除选中平台…", action: #selector(menuDeleteItem), keyEquivalent: String(UnicodeScalar(NSBackspaceCharacter)!))
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "创建整库备份", action: #selector(menuBackup), keyEquivalent: "")
        fileMenu.addItem(withTitle: "从最近备份恢复整库…", action: #selector(menuRestore), keyEquivalent: "")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: #selector(menuUndo), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: #selector(menuRedo), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "工作区")
        Self.insertWorkspaceItems(into: viewMenu)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "周报…", action: #selector(menuWeeklyReport), keyEquivalent: "")
        viewMenu.addItem(withTitle: "复盘规律…", action: #selector(menuReviewPatterns), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "命令面板", action: #selector(menuPalette), keyEquivalent: "k")
        let sidebarMenuItem = NSMenuItem(title: "显示 / 隐藏导航栏", action: #selector(menuToggleSidebar), keyEquivalent: "s")
        sidebarMenuItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(sidebarMenuItem)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let toolsItem = NSMenuItem()
        let toolsMenu = NSMenu(title: "工具")
        toolsMenu.addItem(withTitle: "AI 与数据工具…", action: #selector(menuIntegrationTools), keyEquivalent: "")
        toolsMenu.addItem(withTitle: "TikHub 作品查询…", action: #selector(menuTikHub), keyEquivalent: "")
        toolsItem.submenu = toolsMenu
        mainMenu.addItem(toolsItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        let fullItem = NSMenuItem(title: "进入 / 退出全屏", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullItem.keyEquivalentModifierMask = [.command, .control]
        windowMenu.addItem(fullItem)
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        MenuSymbols.apply(to: mainMenu)
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @MainActor @objc private func menuAbout() {
        let revision = mainSplit.map { "\n工作区修订：r\($0.store.snapshot.revision)" } ?? ""
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.lineSpacing = 3
        let credits = NSMutableAttributedString(
            string: "积微者速成\n",
            attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: centered]
        )
        credits.append(NSAttributedString(
            string: "每天一点点，都算数。\n各平台的粉丝、每条作品的表现和复盘，放在一处。\(revision)",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centered]
        ))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "积微",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            .credits: credits,
        ])
    }
    @objc private func menuIntegrationSettings() { mainSplit?.presentIntegrationSettings() }
    @objc private func menuIntegrationTools() { mainSplit?.presentIntegrationTools() }
    @objc private func menuTikHub() { mainSplit?.presentIntegrationTools(.postLookup) }
    @objc private func menuSave() { mainSplit?.commitCurrentEdits() }
    @MainActor @objc private func menuDeleteItem() {
        // On 账号, ⌘⌫ deletes the selected account (with a confirmation, and ⌘Z brings it back).
        guard let mainSplit, mainSplit.activeMode == .accounts else { return }
        mainSplit.detailController.accountsView.deleteSelectedAccount()
    }
    @MainActor @objc private func menuUndo() { performUndo(redo: false) }
    @MainActor @objc private func menuRedo() { performUndo(redo: true) }

    @MainActor private func performUndo(redo: Bool) {
        let textManager = (NSApp.keyWindow?.firstResponder as? NSTextView)?.undoManager
        if let textManager, redo ? textManager.canRedo : textManager.canUndo {
            if redo { textManager.redo() } else { textManager.undo() }
            return
        }
        guard let mainSplit, NSApp.keyWindow === window, mainSplit.flushAllPendingEdits() else { return }
        if redo { mainSplit.deletionUndoManager.redo() } else { mainSplit.deletionUndoManager.undo() }
    }
    @objc private func menuBackup() { mainSplit?.backupWorkspace() }
    @objc private func menuRestore() { mainSplit?.confirmWorkspaceRestore() }
    @objc private func menuPalette() { mainSplit?.showCommandPalette() }
    @MainActor @objc private func menuWeeklyReport() { mainSplit?.detailController.showWeeklyReport() }
    @MainActor @objc private func menuReviewPatterns() { mainSplit?.detailController.showReviewPatterns() }
    @objc private func menuToggleSidebar() { mainSplit?.toggleSidebarPane() }
    @MainActor @objc private func menuToggleFollowerStatusItem(_ sender: NSMenuItem) {
        followerStatusItem?.setEnabled(!FollowerStatusItemController.isEnabled())
    }

    @objc private func menuFollowerTrendColors(_ sender: NSMenuItem) {
        FollowerTrendAppearance.setGainsAreGreen(sender.tag == 1, in: .standard)
        mainSplit?.detailController.refreshFollowerTrendColors()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuToggleFollowerStatusItem(_:)):
            menuItem.state = FollowerStatusItemController.isEnabled() ? .on : .off
            return true
        case #selector(menuDeleteItem):
            return mainSplit?.activeMode == .accounts && mainSplit?.store.selectedAccountID != nil
        case #selector(menuFollowerTrendColors(_:)):
            menuItem.state = FollowerTrendAppearance.gainsAreGreen(in: .standard) == (menuItem.tag == 1) ? .on : .off
            return true
        default:
            return true
        }
    }

    // MARK: - CLI & Entry Point

    @MainActor
    static func main() {
        let args = CommandLine.arguments
        var rootOverride: URL? = nil
        if let idx = args.firstIndex(of: "--root") {
            // A `--root` with no directory after it must not fall through to the real workspace.
            guard idx + 1 < args.count, !args[idx + 1].isEmpty, !args[idx + 1].hasPrefix("-") else {
                fputs("--root 后面要跟一个工作区目录\n", stderr)
                Foundation.exit(2)
            }
            rootOverride = URL(fileURLWithPath: args[idx + 1])
        }

        if args.contains("--self-test") {
            let code = runSelfTests()
            Foundation.exit(code)
        }

        if args.contains("--self-test-integrations") {
            Task.detached { Foundation.exit(await IntegrationSelfTests.run()) }
            dispatchMain()
        }

        if args.contains("--verify-ui") {
            var snapDir: URL? = nil
            if let sIdx = args.firstIndex(of: "--snapshot-dir"), sIdx + 1 < args.count {
                snapDir = URL(fileURLWithPath: args[sIdx + 1])
            }
            let code = NativeVerification.runVerifyUI(rootOverride: rootOverride, snapshotDir: snapDir)
            Foundation.exit(code)
        }

        if let motionIdx = args.firstIndex(of: "--dump-motion-frames"), motionIdx + 1 < args.count {
            Foundation.exit(NativeVerification.dumpMotionFrames(to: URL(fileURLWithPath: args[motionIdx + 1])))
        }

        if let snapIdx = args.firstIndex(of: "--dump-snapshots"), snapIdx + 1 < args.count {
            let outDir = URL(fileURLWithPath: args[snapIdx + 1])
            let code = NativeVerification.dumpSnapshots(to: outDir, rootOverride: rootOverride)
            Foundation.exit(code)
        }

        if let accountExit = AccountAgentCLI.run(args: args, rootOverride: rootOverride) {
            Foundation.exit(accountExit)
        }

        if let exitCode = runCLIIfNeeded(args: args, rootURL: rootOverride) {
            Foundation.exit(exitCode)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate(rootOverride: rootOverride)
        app.delegate = delegate
        app.run()
    }

    @MainActor
    private static func runCLIIfNeeded(args: [String], rootURL: URL?) -> Int32? {
        // 3.0 removed the content-item commands. A script still calling one gets an error, not a window that never quits.
        let removedFlags: Set<String> = ["--create-item", "--import-asset", "--import-content-dir", "--import-vk-episode",
                                         "--import-metrics", "--import-video-data", "--set-cover", "--lint-item",
                                         "--stage-release", "--bind-release", "--record-metric", "--approve",
                                         "--request-changes", "--complete-review", "--export-publish-bundle"]
        if let removed = args.first(where: removedFlags.contains) {
            fputs("\(removed) 已在 3.0 移除：积微不再管理内容条目，作品数据从平台账号读取\n", stderr)
            return 2
        }
        let cliFlags = ["--export", "--seed-extended-accounts"]
        guard args.contains(where: { cliFlags.contains($0) }) else { return nil }

        // What the phone widget and the 浏览器助手 read on every refresh: a pure read must not scan the 投递 inbox,
        // migrate or restore anything on this Mac.
        let readOnlyExports: Set<String> = ["widget-summary", "accounts", "account-works"]
        let target = args.firstIndex(of: "--export").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        // An unknown or missing target is refused before a store opens: a writable one could migrate or prune backups.
        if args.contains("--export"), !(target.map(readOnlyExports.contains) ?? false) {
            fputs("--export 只支持 widget-summary、accounts、account-works\n", stderr)
            return 2
        }
        let pureExport = target != nil && !args.contains("--seed-extended-accounts")
        let store = WorkspaceStore(rootOverride: rootURL, readOnly: pureExport)   // loads on init

        if args.contains("--seed-extended-accounts") {
            let added = store.seedExtendedPresetAccounts()
            print("{\"ok\":true,\"added\":\(added),\"total\":\(store.accounts.count)}")
            return 0
        }
        switch target {
        case "widget-summary": print(store.exportWidgetSummaryJSON())
        case "accounts": print(store.exportAccountsJSON())
        case "account-works": print(store.exportAccountWorksJSON())
        default: break
        }
        return 0
    }
}
