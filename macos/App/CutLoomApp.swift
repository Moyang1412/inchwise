import AppKit
import Foundation

// MARK: - AppDelegate & CLI Entry

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var mainSplit: MainSplitViewController?
    private let rootOverride: URL?
    private var appearanceObservation: NSKeyValueObservation?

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
        win.minSize = NSSize(width: 1120, height: 700)
        win.contentViewController = split
        win.toolbar = split.makeToolbar()
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win

        installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        mainSplit?.commitCurrentEdits()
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

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "CutLoom")
        appMenu.addItem(withTitle: "关于 CutLoom", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 CutLoom", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 CutLoom", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "新建选题", action: #selector(menuNewIdea), keyEquivalent: "n")
        let capItem = NSMenuItem(title: "快速捕获灵感", action: #selector(menuQuickCapture), keyEquivalent: "N")
        capItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(capItem)
        fileMenu.addItem(withTitle: "保存脚本", action: #selector(menuSave), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "搜索内容", action: #selector(menuSearch), keyEquivalent: "f")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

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
        viewMenu.addItem(withTitle: "切换检查器", action: #selector(menuToggleInspector), keyEquivalent: "i")
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuAbout() {
        let credits = NSAttributedString(
            string: "织帧 · 视频全流程创作台\n灵感编织 · 口播节奏 · 封面安全区 · 跨平台复盘",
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
    @objc private func menuSave() { mainSplit?.commitCurrentEdits() }
    @objc private func menuSearch() { mainSplit?.focusSearchField() }
    @objc private func menuPalette() { mainSplit?.showCommandPalette() }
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
            "--import-content-dir", "--complete-review", "--request-changes",
            "--import-asset", "--import-metrics", "--import-video-data", "--bind-release", "--set-cover", "--record-metric",
            "--stage-release", "--schedule", "--export",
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

    @MainActor
    private static func runSelfTests() -> Int32 {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mw-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        func fail(_ msg: String) -> Int32 {
            fputs("SELF-TEST FAIL: \(msg)\n", stderr)
            return 1
        }

        let store = WorkspaceStore(rootOverride: tmp)
        store.load()
        store.createItem(title: "测试视频脚本", body: "前5秒反常识开场\n正文案例拆解", kind: "video", audienceMyth: "误区", coreHook: "钩子")
        guard let item = store.selectedItem else { return fail("createItem failed") }

        store.addPackagingOption(itemID: item.id, label: "A", title: "测试短标题", coverText: "3步翻倍", hookText: "别再瞎剪", ratio: "3:4")
        store.generateStoryboardFromScript(itemID: item.id)
        store.addReviewNote(itemID: item.id, timecodeSeconds: 12, category: "节奏", note: "这里停顿太长")
        _ = store.recordVideoMetric(itemID: item.id, platform: "B站", intValues: ["views": 1200], doubleValues: ["ctr": 6.4, "twoSecExitRate": 21.0, "fiveSecCompletion": 68.5, "completionRate": 42.0], variantID: nil, retentionNotes: "5秒钩子有效")
        guard let reloadedItem = store.selectedItem,
              reloadedItem.packagingOptions.count == 1,
              !reloadedItem.storyboardShots.isEmpty,
              reloadedItem.reviewNotes.count == 1 else {
            return fail("video entities did not persist")
        }

        let specBeforeResolve = store.validatePlatformSpec(itemID: item.id, platform: "小红书")
        guard !specBeforeResolve.isValid else { return fail("expected unresolved review note blocker") }
        store.toggleReviewNoteResolved(itemID: item.id, noteID: reloadedItem.reviewNotes[0].id)
        let specAfterResolve = store.validatePlatformSpec(itemID: item.id, platform: "小红书")
        guard specAfterResolve.isValid else { return fail("expected valid spec after resolving review note") }

        try? FileManager.default.createDirectory(at: store.inboxDirectory, withIntermediateDirectories: true)
        let baseRev = store.snapshot.revision
        let baseHash = store.snapshot.hash
        let baseObjRev = store.selectedItem?.objectRevision ?? 0
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let prop1: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-concurrent-1", "createdAt": nowISO,
            "correlationId": "corr-selftest-1", "actor": ["id": "packager-agent", "kind": "subagent"], "action": "propose_packaging",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["packagingOptions"]],
            "ops": [["op": "propose_packaging", "label": "B版", "title": "新对比标题", "coverText": "真伪对比", "hookText": "看第5秒", "platformRatio": "9:16"]],
            "idempotencyKey": "k-1",
        ]
        let prop2: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-concurrent-2", "createdAt": nowISO,
            "correlationId": "corr-selftest-2", "actor": ["id": "storyboard-agent", "kind": "subagent"], "action": "propose_storyboard",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["storyboardShots"]],
            "ops": [["op": "propose_storyboard", "shots": [["shotType": "特写钩子", "visual": "首帧结果", "voice": "直接上效果", "seconds": 4]]]],
            "idempotencyKey": "k-2",
        ]
        let prop1URL = store.inboxDirectory.appendingPathComponent("p1.json")
        let prop2URL = store.inboxDirectory.appendingPathComponent("p2.json")
        try? JSONSerialization.data(withJSONObject: prop1, options: .prettyPrinted).write(to: prop1URL)
        try? JSONSerialization.data(withJSONObject: prop2, options: .prettyPrinted).write(to: prop2URL)
        let r1 = store.acceptProposal(at: prop1URL)
        let r2 = store.acceptProposal(at: prop2URL)
        guard r1.hasPrefix("proposal 已批准"), r2.hasPrefix("proposal 已批准") else {
            return fail("disjoint field-level concurrent proposals should merge: \(r1) / \(r2)")
        }

        let prop3: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-conflict-3", "createdAt": nowISO,
            "correlationId": "corr-selftest-3", "actor": ["id": "other-agent", "kind": "subagent"], "action": "propose_packaging",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["packagingOptions"]],
            "ops": [["op": "propose_packaging", "label": "C", "title": "冲突标题", "coverText": "X", "hookText": "Y", "platformRatio": "3:4"]],
            "idempotencyKey": "k-3",
        ]
        let prop3URL = store.inboxDirectory.appendingPathComponent("p3.json")
        try? JSONSerialization.data(withJSONObject: prop3, options: .prettyPrinted).write(to: prop3URL)
        let r3 = store.acceptProposal(at: prop3URL)
        guard r3.contains("冲突") else { return fail("expected same-field conflict, got \(r3)") }

        _ = store.rejectProposal(at: prop3URL, reason: "Conflict on packaging")
        let outboxFiles = (try? FileManager.default.contentsOfDirectory(atPath: store.outboxDirectory.path)) ?? []
        guard !outboxFiles.isEmpty else { return fail("outbox feedback file not written") }

        guard let undoRes = ThreeWayMerge.revert(
            before: ["title": "原题", "body": "旧正文"],
            after: ["title": "Agent改标题", "body": "Agent改正文"],
            current: ["title": "Agent改标题", "body": "人工精修正文"]
        ) as? [String: Any],
              (undoRes["title"] as? String) == "原题",
              (undoRes["body"] as? String) == "人工精修正文" else {
            return fail("ThreeWayMerge partial undo mismatch")
        }

        let stateFile = tmp.appendingPathComponent("state.json")
        let receiptsFile = tmp.appendingPathComponent("handoff/receipts.ndjson")
        let pendingFile = tmp.appendingPathComponent("pending-commit.json")
        if let stateData = try? Data(contentsOf: stateFile),
           let stateObj = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
           let coreMeta = stateObj["coreMeta"] as? [String: Any] {
            let syntheticPending: [String: Any] = [
                "revision": coreMeta["revision"] ?? 1,
                "afterHash": coreMeta["stateHash"] ?? "",
                "event": ["id": "evt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery"],
                "receipt": ["id": "rcpt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery", "stateHash": coreMeta["stateHash"] ?? ""],
            ]
            try? JSONSerialization.data(withJSONObject: syntheticPending, options: .prettyPrinted).write(to: pendingFile)
            let store2 = WorkspaceStore(rootOverride: tmp)
            store2.load()
            let receiptsRaw = (try? String(contentsOf: receiptsFile, encoding: .utf8)) ?? ""
            guard !FileManager.default.fileExists(atPath: pendingFile.path),
                  receiptsRaw.contains("rcpt-recover") else {
                return fail("pending-commit recovery failed")
            }
        }

        // Test post-publish video data ingestion interfaces (CSV + JSON bundle + release binding + handoff.v2 + dedup)
        let bindMsg = store.bindPublishedRelease(itemID: item.id, platform: "TikTok", platformPostId: "770999888777", url: "https://www.tiktok.com/@creator/video/770999888777", publishedAt: nowISO)
        guard bindMsg.hasPrefix("已绑定") else { return fail("bindPublishedRelease failed: \(bindMsg)") }

        let csvFile = tmp.appendingPathComponent("tiktok-analytics.csv")
        let csvBody = """
        作品ID,发布平台,播放量,点赞,评论,转发,收藏,点击率,5s完播率,完播率,平均播放时长
        770999888777,TikTok,"12,450",680,45,32,210,7.2%,65.5%,31.2%,28.4
        """
        try? csvBody.write(to: csvFile, atomically: true, encoding: .utf8)
        let csvReport1 = store.importVideoDataFile(at: csvFile)
        guard csvReport1.matchedCount == 1, csvReport1.snapshotsAdded == 1, csvReport1.errors.isEmpty else {
            return fail("CSV ingest failed: \(csvReport1.summaryText) \(csvReport1.errors)")
        }
        let csvReport2 = store.importVideoDataFile(at: csvFile)
        guard csvReport2.snapshotsAdded == 0, csvReport2.snapshotsDeduplicated == 1 else {
            return fail("CSV duplicate import was not deduplicated: \(csvReport2.summaryText)")
        }

        store.addHypothesis(itemID: item.id, variable: "前5秒对比开场", prediction: "5秒完播率 > 60%")
        let bundleFile = tmp.appendingPathComponent("video-bundle.json")
        let bundleObj: [String: Any] = [
            "schemaVersion": "video-data-bundle.v1",
            "source": "selftest-scraper",
            "records": [
                [
                    "match": ["url": "https://www.tiktok.com/@creator/video/770999888777/", "platform": "TikTok"],
                    "metrics": [[
                        "observedAt": nowISO,
                        "values": ["views": 15800, "likes": 890, "comments": 61, "fiveSecCompletion": 69.0, "completionRate": 34.0],
                        "retentionCurve": [["second": 0, "ratio": 100], ["second": 5, "ratio": 69.0], ["second": 30, "ratio": 42.5]],
                        "trafficSources": ["recommended": 0.72, "search": 0.18],
                        "retentionNotes": "自然流量推荐占比提升"
                    ]],
                    "comments": [["text": "第5秒对比很直观，想知道具体参数？", "author": "@tester", "likes": 14]],
                    "hypothesisOutcomes": [["variable": "前5秒对比开场", "outcome": "5秒完播达69%", "verdict": "confirmed"]],
                ]
            ],
        ]
        try? JSONSerialization.data(withJSONObject: bundleObj, options: .prettyPrinted).write(to: bundleFile)
        let jsonReport = store.importVideoDataFile(at: bundleFile)
        guard jsonReport.matchedCount == 1, jsonReport.snapshotsAdded == 1, jsonReport.commentsAdded == 1, jsonReport.hypothesesUpdated == 1 else {
            return fail("JSON bundle ingest failed: \(jsonReport.summaryText)")
        }

        let propIngest: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-ingest-4", "createdAt": nowISO,
            "correlationId": "corr-selftest-4", "actor": ["id": "analytics-agent", "kind": "subagent"], "action": "ingest_video_data",
            "base": ["stateId": store.snapshot.stateID, "objectId": "batch", "revision": store.snapshot.revision, "hash": store.snapshot.hash],
            "ops": [[
                "op": "ingest_video_data",
                "match": ["platformPostId": "770999888777", "platform": "TikTok"],
                "metrics": [["observedAt": "2026-11-13T18:00:00Z", "values": ["views": 18200, "likes": 1020]]],
            ]],
            "idempotencyKey": "k-ingest-4",
        ]
        let propIngestURL = store.inboxDirectory.appendingPathComponent("p4-ingest.json")
        try? JSONSerialization.data(withJSONObject: propIngest, options: .prettyPrinted).write(to: propIngestURL)
        let rIngest = store.acceptProposal(at: propIngestURL)
        guard rIngest.hasPrefix("proposal 已批准") else {
            return fail("handoff.v2 ingest_video_data failed: \(rIngest)")
        }

        // Test cover image upload & persistence
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 90, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let coverTmp = tmp.appendingPathComponent("test-cover.png")
            try? pngData.write(to: coverTmp)
            let covMsg = store.setCoverImage(itemID: item.id, from: coverTmp)
            guard covMsg.hasPrefix("已更新封面"), let itemWithCover = store.items.first(where: { $0.id == item.id }), store.coverImage(for: itemWithCover) != nil else {
                return fail("setCoverImage failed: \(covMsg)")
            }
        }

        // Test token-saving hook_5s partial generation & deterministic creator QA
        store.selectedID = item.id
        store.generateHookVariant(preferRemote: false)
        guard let hookUpdated = store.items.first(where: { $0.id == item.id }),
              !hookUpdated.coreHook.isEmpty,
              hookUpdated.body.contains("正文案例拆解") else {
            return fail("hook_5s partial update overwrote body or failed to update coreHook")
        }
        let qa = NativeVerification.evaluateCreatorItem(item: hookUpdated, store: store)
        guard qa.ok else {
            return fail("expected creator QA to pass after review notes resolved: \(qa.errors)")
        }

        // Test duplicateItem + deleteItem atomicity
        let countBeforeDup = store.items.count
        guard let dupID = store.duplicateItem(id: item.id),
              store.items.count == countBeforeDup + 1 else {
            return fail("duplicateItem failed")
        }
        guard store.deleteItem(id: dupID),
              store.items.count == countBeforeDup,
              !store.items.contains(where: { $0.id == dupID }) else {
            return fail("deleteItem failed")
        }
        if let err = NativeVerification.verifyPatternAndTimeline(store: store, itemID: item.id, tempDir: tmp) {
            return fail(err)
        }

        print("Self-test passed: canonicalHash=\(store.snapshot.hash) rev=r\(store.snapshot.revision)")
        return 0
    }
}
