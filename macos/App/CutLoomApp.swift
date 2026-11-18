import AppKit
import Foundation

// MARK: - AppDelegate & CLI Entry

@objc private protocol StandardEditActions {
    @objc optional func undo(_ sender: Any?)
    @objc optional func redo(_ sender: Any?)
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var mainSplit: MainSplitViewController?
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

        let store = WorkspaceStore(rootOverride: rootOverride)
        store.load()

        let split = MainSplitViewController(store: store)
        self.mainSplit = split

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1360, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "CutLoom"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.collectionBehavior.insert(.fullScreenPrimary)
        win.minSize = NSSize(width: 1020, height: 660)
        win.contentViewController = split
        win.delegate = self
        win.toolbar = split.makeToolbar()
        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(Self.mainWindowAutosaveName)") != nil
        win.setFrameAutosaveName(Self.mainWindowAutosaveName)
        if !hasSavedFrame {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        self.window = win

        installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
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
        let appMenu = NSMenu(title: "CutLoom")
        appMenu.addItem(withTitle: "关于 CutLoom", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: "服务设置…", action: #selector(menuIntegrationSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 CutLoom", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 CutLoom", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "新建选题", action: #selector(menuNewIdea), keyEquivalent: "n")
        let capItem = NSMenuItem(title: "快速记一笔", action: #selector(menuQuickCapture), keyEquivalent: "N")
        capItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(capItem)
        fileMenu.addItem(withTitle: "保存脚本", action: #selector(menuSave), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "搜索内容", action: #selector(menuSearch), keyEquivalent: "f")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "创建整库备份", action: #selector(menuBackup), keyEquivalent: "")
        fileMenu.addItem(withTitle: "从最近备份恢复整库…", action: #selector(menuRestore), keyEquivalent: "")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: #selector(StandardEditActions.undo(_:)), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: #selector(StandardEditActions.redo(_:)), keyEquivalent: "Z")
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
        for mode in WorkspaceMode.allCases {
            let m = NSMenuItem(title: mode.title, action: #selector(menuSwitchMode(_:)), keyEquivalent: "\(mode.rawValue + 1)")
            m.tag = mode.rawValue
            viewMenu.addItem(m)
        }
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

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @MainActor @objc private func menuAbout() {
        let revision = mainSplit.map { "\n工作区修订：r\($0.store.snapshot.revision)" } ?? ""
        let credits = NSAttributedString(
            string: "织帧 · 视频全流程创作台\n灵感编织 · 口播节奏 · 封面安全区 · 跨平台复盘\(revision)",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "CutLoom",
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
    @objc private func menuSwitchMode(_ sender: NSMenuItem) {
        if let mode = WorkspaceMode(rawValue: sender.tag) { mainSplit?.switchMode(mode) }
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

        if let snapIdx = args.firstIndex(of: "--dump-snapshots"), snapIdx + 1 < args.count {
            let outDir = URL(fileURLWithPath: args[snapIdx + 1])
            let code = dumpSnapshots(to: outDir, rootOverride: rootOverride)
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
    private static func dumpSnapshots(to outDir: URL, rootOverride: URL?) -> Int32 {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let store = WorkspaceStore(rootOverride: rootOverride)
        store.load()
        let split = MainSplitViewController(store: store)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "CutLoom"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        win.contentViewController = split
        win.toolbar = split.makeToolbar()
        win.orderBack(nil)

        let captures: [(String, WorkspaceMode, Bool)] = [
            ("01-inbox.png", .inbox, true),
            ("02-studio.png", .studio, true),
            ("03-review.png", .review, true),
            ("04-schedule.png", .schedule, true),
            ("05-insights.png", .insights, true),
            ("06-studio-inspector.png", .studio, false),
        ]

        guard let contentView = win.contentView else { return 1 }
        for (filename, mode, inspectorCollapsed) in captures {
            split.switchMode(mode)
            split.setInspectorCollapsed(inspectorCollapsed)
            contentView.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            contentView.displayIfNeeded()
            let bounds = contentView.bounds
            guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            contentView.cacheDisplay(in: bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                let target = outDir.appendingPathComponent(filename)
                try? png.write(to: target)
                print("SNAPSHOT \(target.path)")
            }
        }
        win.close()
        return 0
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

        let store = WorkspaceStore(rootOverride: rootURL)
        store.load()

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
