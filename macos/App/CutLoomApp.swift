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
    private let rootOverride: URL?
    private var appearanceObservation: NSKeyValueObservation?
    private static let mainWindowAutosaveName = "CutLoomMainWindow"

    init(rootOverride: URL?) {
        self.rootOverride = rootOverride
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updateApplicationIcon(for: NSApp.effectiveAppearance)
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
            MainActor.assumeIsolated {
                self?.updateApplicationIcon(for: app.effectiveAppearance)
            }
        }

        // The initializer already loads the workspace; a second load() read and hashed everything again before the
        // window could appear.
        let store = WorkspaceStore(rootOverride: rootOverride)
        NotificationCenter.default.addObserver(self, selector: #selector(appFeaturesChanged), name: .appFeaturesDidChange, object: nil)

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
        win.makeKeyAndOrderFront(nil)
        self.window = win

        installMainMenu()
        let statusItem = FollowerStatusItemController(store: store) { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
            self.mainSplit?.switchMode(.inbox)
        }
        followerStatusItem = statusItem
        if FollowerStatusItemController.isEnabled() { statusItem.install() }
        NSApp.activate(ignoringOtherApps: true)
        // Accounts bound before photos were saved: fetch each one's profile once so 今天 / 账号 show real avatars.
        if !FollowerRefreshCoordinator.shared.accountsNeedingAvatar(store: store).isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                _ = await FollowerRefreshCoordinator.shared.backfillAvatars(store: store)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        NSApp.terminate(nil)
        return false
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
        fileMenu.addItem(withTitle: "新建选题", action: #selector(menuNewIdea), keyEquivalent: "n")
        let capItem = NSMenuItem(title: "快速记一笔", action: #selector(menuQuickCapture), keyEquivalent: "N")
        capItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(capItem)
        fileMenu.addItem(withTitle: "立即保存", action: #selector(menuSave), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "搜索内容", action: #selector(menuSearch), keyEquivalent: "f")
        fileMenu.addItem(withTitle: "删除选中条目", action: #selector(menuDeleteItem), keyEquivalent: String(UnicodeScalar(NSBackspaceCharacter)!))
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
        viewMenu.addItem(withTitle: "上一条内容", action: #selector(menuPrevItem), keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!))
        viewMenu.addItem(withTitle: "下一条内容", action: #selector(menuNextItem), keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        viewMenu.addItem(withTitle: "打开口播提词器", action: #selector(menuTeleprompter), keyEquivalent: "t")
        let hookItem = NSMenuItem(title: "仅优化前 5 秒钩子", action: #selector(menuOptimizeHook), keyEquivalent: "h")
        hookItem.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(hookItem)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "命令面板", action: #selector(menuPalette), keyEquivalent: "k")
        let sidebarMenuItem = NSMenuItem(title: "显示 / 隐藏导航栏", action: #selector(menuToggleSidebar), keyEquivalent: "s")
        sidebarMenuItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(sidebarMenuItem)
        viewMenu.addItem(withTitle: "显示 / 隐藏内容列表", action: #selector(menuToggleList), keyEquivalent: "l")
        viewMenu.addItem(withTitle: "显示 / 隐藏检查器", action: #selector(menuToggleInspector), keyEquivalent: "i")
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let displayItem = NSMenuItem()
        let displayMenu = NSMenu(title: "显示")
        displayMenu.addItem(withTitle: "内容列表", action: #selector(menuShowContentList(_:)), keyEquivalent: "").tag = 0
        displayMenu.addItem(withTitle: "封面墙", action: #selector(menuShowContentList(_:)), keyEquivalent: "").tag = 1
        displayMenu.addItem(withTitle: "批量补封面", action: #selector(menuFillMissingCovers), keyEquivalent: "")
        displayMenu.addItem(.separator())
        displayMenu.addItem(withTitle: "放大正文字号", action: #selector(menuIncreaseScriptFont), keyEquivalent: "+")
        displayMenu.addItem(withTitle: "缩小正文字号", action: #selector(menuDecreaseScriptFont), keyEquivalent: "-")
        displayMenu.addItem(withTitle: "还原正文字号", action: #selector(menuResetScriptFont), keyEquivalent: "0")
        displayMenu.addItem(.separator())
        displayMenu.addItem(withTitle: "显示时间刻度", action: #selector(menuToggleTimeMarks), keyEquivalent: "")
        let focusItem = displayMenu.addItem(withTitle: "专注写作", action: #selector(menuToggleWritingFocus), keyEquivalent: "f")
        focusItem.keyEquivalentModifierMask = [.control, .command]
        displayMenu.addItem(withTitle: "专注时打字机滚动", action: #selector(menuToggleTypewriter), keyEquivalent: "")
        let alternateZoomIn = displayMenu.addItem(withTitle: "放大正文字号", action: #selector(menuIncreaseScriptFont), keyEquivalent: "=")
        alternateZoomIn.isHidden = true
        alternateZoomIn.allowsKeyEquivalentWhenHidden = true
        displayItem.submenu = displayMenu
        mainMenu.addItem(displayItem)

        let toolsItem = NSMenuItem()
        let toolsMenu = NSMenu(title: "创作工具")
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
            string: "每天一点点，都算数。\n从选题、写稿、审片、排期到复盘，一个人的视频工作台。\(revision)",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centered]
        ))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "积微",
            .applicationVersion: "2.7.0",
            .credits: credits,
        ])
    }
    @objc private func menuNewIdea() { mainSplit?.createNewIdea() }
    @objc private func menuQuickCapture() { mainSplit?.presentQuickCaptureSheet() }
    @objc private func menuIntegrationSettings() { mainSplit?.presentIntegrationSettings() }
    @objc private func menuIntegrationTools() { mainSplit?.presentIntegrationTools() }
    @objc private func menuTikHub() { mainSplit?.presentIntegrationTools(.postLookup) }
    @objc private func menuSave() { mainSplit?.commitCurrentEdits() }
    @MainActor @objc private func menuDeleteItem() {
        guard let mainSplit else { return }
        // On 账号, ⌘⌫ deletes the selected account (with the same confirmation and ⌘Z undo).
        if mainSplit.activeMode == .accounts {
            mainSplit.detailController.accountsView.deleteSelectedAccount()
            return
        }
        guard let id = mainSplit.store.selectedID else { return }
        mainSplit.deleteContent(id: id)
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
    @objc private func menuSearch() { mainSplit?.focusSearchField() }
    @objc private func menuBackup() { mainSplit?.backupWorkspace() }
    @objc private func menuRestore() { mainSplit?.confirmWorkspaceRestore() }
    @objc private func menuPalette() { mainSplit?.showCommandPalette() }
    @objc private func menuToggleSidebar() { mainSplit?.toggleSidebarPane() }
    @objc private func menuToggleList() { mainSplit?.toggleListPane() }
    @objc private func menuToggleInspector() { mainSplit?.toggleInspectorPane() }
    @objc private func menuPrevItem() { mainSplit?.selectRelativeItem(delta: -1) }
    @objc private func menuNextItem() { mainSplit?.selectRelativeItem(delta: 1) }
    @objc private func menuTeleprompter() { mainSplit?.openTeleprompterForCurrentItem() }
    @objc private func menuOptimizeHook() { mainSplit?.optimizeHookForCurrentItem() }
    @objc private func menuShowContentList(_ sender: NSMenuItem) {
        guard let mainSplit else { return }
        mainSplit.listController.setDisplayMode(isGrid: sender.tag == 1)
        if mainSplit.listItem.isCollapsed { mainSplit.toggleListPane() }
    }
    @objc private func menuFillMissingCovers() { mainSplit?.listController.syncCoversTapped() }
    @objc private func menuIncreaseScriptFont() { mainSplit?.detailController.studioView.increaseFontTapped() }
    @objc private func menuDecreaseScriptFont() { mainSplit?.detailController.studioView.decreaseFontTapped() }
    @objc private func menuResetScriptFont() { mainSplit?.detailController.studioView.resetFontTapped() }
    @objc private func menuToggleTimeMarks() { mainSplit?.detailController.toggleTimeMarks() }
    @objc private func menuToggleWritingFocus() { mainSplit?.toggleWritingFocus() }
    @MainActor @objc private func menuToggleTypewriter() {
        StudioScriptTextView.typewriterPreferred.toggle()
        mainSplit?.detailController.studioView.applyWritingAids()
    }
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
            let onAccounts = mainSplit?.activeMode == .accounts
            menuItem.title = onAccounts ? "删除选中平台…" : "删除选中条目"
            return onAccounts ? mainSplit?.store.selectedAccountID != nil : mainSplit?.store.selectedID != nil
        case #selector(menuToggleTypewriter):
            menuItem.state = StudioScriptTextView.typewriterPreferred ? .on : .off
            return true
        case #selector(menuFollowerTrendColors(_:)):
            menuItem.state = FollowerTrendAppearance.gainsAreGreen(in: .standard) == (menuItem.tag == 1) ? .on : .off
            return true
        case #selector(menuShowContentList(_:)):
            guard let list = mainSplit?.listController else { return false }
            menuItem.state = list.isShowingCoverWall == (menuItem.tag == 1) ? .on : .off
            return true
        case #selector(menuFillMissingCovers):
            return mainSplit != nil
        case #selector(menuToggleTimeMarks):
            menuItem.state = mainSplit?.detailController.showsTimeMarks == true ? .on : .off
            return mainSplit != nil
        case #selector(menuToggleWritingFocus):
            menuItem.state = mainSplit?.writingFocus != nil ? .on : .off
            return mainSplit?.activeMode == .studio && mainSplit?.store.selectedItem != nil
        case #selector(menuIncreaseScriptFont), #selector(menuDecreaseScriptFont), #selector(menuResetScriptFont):
            return mainSplit?.activeMode == .studio && mainSplit?.store.selectedItem != nil
        default:
            return true
        }
    }

    // MARK: - CLI & Entry Point

    @MainActor
    static func main() {
        let args = CommandLine.arguments
        var rootOverride: URL? = nil
        if let idx = args.firstIndex(of: "--root"), idx + 1 < args.count {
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
            let code = NativeVerification.dumpSnapshots(to: outDir, rootOverride: rootOverride, capturePipeline: args.contains("--snapshot-pipeline"))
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
        let cliFlags = [
            "--list", "--lint-item",
            "--import-content-dir", "--import-vk-episode", "--complete-review", "--request-changes",
            "--import-asset", "--import-metrics", "--import-video-data", "--bind-release", "--set-cover", "--record-metric",
            "--stage-release", "--schedule", "--export", "--export-publish-bundle", "--seed-extended-accounts",
            "--validate", "--approve", "--create-item",
        ]
        guard args.contains(where: { cliFlags.contains($0) }) else { return nil }

        // What the phone widget and the 浏览器助手 read on every refresh: a pure read must not scan the 投递 inbox,
        // migrate or restore anything on this Mac.
        let readOnlyExports: Set<String> = ["widget-summary", "cohort-review", "accounts", "account-works"]
        let pureExport = args.firstIndex(of: "--export").map { $0 + 1 < args.count && readOnlyExports.contains(args[$0 + 1]) } ?? false
            && args.filter { cliFlags.contains($0) } == ["--export"]
        let store = WorkspaceStore(rootOverride: rootURL, readOnly: pureExport)   // loads on init

        if args.contains("--list") {
            return NativeVerification.runListCLI(args: args, store: store)
        }

        if args.contains("--lint-item") {
            return NativeVerification.runLintItemCLI(args: args, store: store)
        }

        if args.contains("--create-item") {
            var title = "CLI 新想法"
            var body = "CLI 创建内容"
            if let ti = args.firstIndex(of: "--title"), ti + 1 < args.count { title = args[ti + 1] }
            if let bi = args.firstIndex(of: "--body"), bi + 1 < args.count { body = args[bi + 1] }
            store.createItem(title: title, body: body)
            print("CREATED \(store.selectedID ?? "") rev=\(store.snapshot.revision)")
            return 0
        }

        if let idx = args.firstIndex(of: "--import-content-dir"), idx + 1 < args.count {
            let dir = URL(fileURLWithPath: args[idx + 1])
            let quarantineOther = args.contains("--quarantine-other")
            let msg = store.importContentDirectoryForCLI(at: dir, quarantineOther: quarantineOther)
            print(msg)
            let ok = store.errorMessage == nil && !msg.contains("失败") && !msg.contains("不完整") && !msg.hasPrefix("没有")
            return ok ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--complete-review"), idx + 1 < args.count {
            let msg = store.completeContentReview(contentID: args[idx + 1], evidence: "CLI verified")
            print(msg)
            return msg.hasPrefix("人工审阅已通过") ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--request-changes"), idx + 1 < args.count {
            let msg = store.recordContentReview(contentID: args[idx + 1], state: "changes_requested", evidence: "CLI requested changes")
            print(msg)
            return msg.hasPrefix("审阅已退回修改") ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--import-asset"), idx + 1 < args.count {
            let msg = store.importAsset(at: URL(fileURLWithPath: args[idx + 1]))
            print(msg)
            return (store.errorMessage == nil && !msg.contains("失败")) ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--set-cover"), idx + 2 < args.count {
            let itemID = args[idx + 1]
            let fileURL = URL(fileURLWithPath: args[idx + 2])
            let msg = store.setCoverImage(itemID: itemID, from: fileURL)
            print(msg)
            return msg.hasPrefix("已更新封面") ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--import-metrics"), idx + 1 < args.count {
            let msg = store.importMetricsCSV(at: URL(fileURLWithPath: args[idx + 1]))
            print(msg)
            return (store.errorMessage == nil && !msg.contains("失败")) ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--import-video-data"), idx + 1 < args.count {
            let fileURL = URL(fileURLWithPath: args[idx + 1])
            var defaultID: String?
            if let idIdx = args.firstIndex(of: "--id"), idIdx + 1 < args.count { defaultID = args[idIdx + 1] }
            var defaultPlat: String?
            if let pIdx = args.firstIndex(of: "--platform"), pIdx + 1 < args.count { defaultPlat = args[pIdx + 1] }
            let report = store.importVideoDataFile(at: fileURL, defaultItemID: defaultID, defaultPlatform: defaultPlat)
            print(args.contains("--json") ? report.toJSONText() : report.summaryText)
            let ok = report.errors.isEmpty && (report.matchedCount > 0 || report.snapshotsAdded > 0 || report.snapshotsDeduplicated > 0 || report.unmatchedCount == 0)
            return ok ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--bind-release"), idx + 3 < args.count {
            let itemID = args[idx + 1]
            let platform = args[idx + 2]
            let ref = args[idx + 3]
            let pubAt = (idx + 4 < args.count && !args[idx + 4].hasPrefix("--")) ? args[idx + 4] : nil
            let isURL = ref.hasPrefix("http://") || ref.hasPrefix("https://")
            let postID: String? = isURL ? ref.split(separator: "/").last.map(String.init) : ref
            let urlStr: String? = isURL ? ref : nil
            let msg = store.bindPublishedRelease(itemID: itemID, platform: platform, platformPostId: postID, url: urlStr, publishedAt: pubAt)
            print(msg)
            return msg.hasPrefix("已绑定") ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--record-metric"), idx + 7 < args.count {
            let itemArg = args[idx + 1]
            let itemID: String? = (itemArg == "none" || itemArg == "null") ? nil : itemArg
            let platform = args[idx + 2]
            func optInt(_ raw: String) -> Int? { (raw == "null" || raw == "none") ? nil : Int(raw) }
            let vals: [String: Int?] = [
                "views": optInt(args[idx + 3]),
                "likes": optInt(args[idx + 4]),
                "comments": optInt(args[idx + 5]),
                "shares": optInt(args[idx + 6]),
                "saves": optInt(args[idx + 7]),
            ]
            let msg = store.recordMetric(itemID: itemID, platform: platform, values: vals)
            print(msg)
            return 0
        }

        if let idx = args.firstIndex(of: "--stage-release"), idx + 2 < args.count {
            let msg = store.stageRelease(itemID: args[idx + 1], platform: args[idx + 2])
            print(msg)
            return (msg.hasPrefix("已准备") || msg.contains("duplicate")) ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--schedule"), idx + 3 < args.count {
            let iso = args[idx + 3]
            let msg = store.scheduleRelease(itemID: args[idx + 1], platform: args[idx + 2], scheduledAt: (iso == "none" || iso == "null") ? nil : iso)
            print(msg)
            return 0
        }

        if args.contains("--seed-extended-accounts") {
            let added = store.seedExtendedPresetAccounts()
            print("{\"ok\":true,\"added\":\(added),\"total\":\(store.accounts.count)}")
            return 0
        }

        if let idx = args.firstIndex(of: "--import-vk-episode"), idx + 1 < args.count {
            let dirURL = URL(fileURLWithPath: args[idx + 1])
            var brandOpt: String?
            if let bIdx = args.firstIndex(of: "--brand"), bIdx + 1 < args.count { brandOpt = args[bIdx + 1] }
            let res = store.importVibeKnowledgeEpisode(at: dirURL, brand: brandOpt)
            let payload: [String: Any] = [
                "ok": res.ok,
                "itemId": res.itemID,
                "issueCode": res.issueCode,
                "title": res.title,
                "isUpdate": res.isUpdate,
                "platforms": res.platformsImported,
                "covers": res.coversFound,
                "summary": res.summary,
            ]
            if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                print(s)
            }
            return res.ok ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--export-publish-bundle"), idx + 1 < args.count {
            let itemID = args[idx + 1]
            var brandOpt: String?
            if let bIdx = args.firstIndex(of: "--brand"), bIdx + 1 < args.count { brandOpt = args[bIdx + 1] }
            var outDir: URL?
            if let oIdx = args.firstIndex(of: "--out"), oIdx + 1 < args.count { outDir = URL(fileURLWithPath: args[oIdx + 1], isDirectory: true) }
            let res = store.exportPublishBundle(itemID: itemID, brandOverride: brandOpt, outputDirectoryOverride: outDir)
            let payload: [String: Any] = [
                "ok": res.ok,
                "bundleDir": res.bundleDir.path,
                "publishJson": res.publishJSONURL.path,
                "exportedPlatforms": res.exportedPlatforms,
                "skippedPlatforms": res.skippedPlatforms,
                "blockers": res.blockers.map { ["platform": $0.platform, "code": $0.code, "message": $0.message] },
                "warnings": res.warnings.map { ["platform": $0.platform, "code": $0.code, "message": $0.message] },
                "summary": res.summary,
            ]
            if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                print(s)
            }
            return res.ok ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--export"), idx + 1 < args.count {
            let target = args[idx + 1]
            var itemID: String?
            if let idIdx = args.firstIndex(of: "--id"), idIdx + 1 < args.count { itemID = args[idIdx + 1] }
            print(store.exportHandoffText(target: target, itemID: itemID))
            return 0
        }

        if let idx = args.firstIndex(of: "--validate"), idx + 1 < args.count {
            let msg = store.validateProposal(at: URL(fileURLWithPath: args[idx + 1]))
            print(msg)
            return msg.hasPrefix("proposal 可预演") ? 0 : 1
        }

        if let idx = args.firstIndex(of: "--approve"), idx + 1 < args.count {
            let msg = store.acceptProposal(at: URL(fileURLWithPath: args[idx + 1]))
            print(msg)
            return (msg.hasPrefix("proposal 已批准") || msg.hasPrefix("proposal 已处理过")) ? 0 : 1
        }

        return 1
    }
}
