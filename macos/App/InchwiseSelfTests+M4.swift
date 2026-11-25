import AppKit
import Foundation

private struct M4Failure: LocalizedError {
    let message: String
    var errorDescription: String? { "m4-features: \(message)" }
}

extension AppDelegate {
    @MainActor
    static func verifyM4Features(root: URL) -> String? {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                try await runM4Checks(root: root)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            return "m4-features: 离线自测超时"
        }
        do {
            try result.get()
            print("m4-features: PASS (F13 Sketchbook Unification, F14 Toolbar/Status Multi-Brand, F15 Cleanup/Contracts)")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @MainActor
    private static func runM4Checks(root: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await verifyM4BenchmarkSheetF13a(root: root.appendingPathComponent("f13a"))
        try verifyM4InsightWindowsF13b(root: root.appendingPathComponent("f13b"))
        try verifyM4IntegrationToolsF13c()
        try verifyM4ToolbarAndStatusF14(root: root.appendingPathComponent("f14"))
        try await verifyM4Tier5Regressions(root: root.appendingPathComponent("tier5-regressions"))
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw M4Failure(message: message) }
    }

    private static func findViews<T: NSView>(in root: NSView, as type: T.Type) -> [T] {
        var result: [T] = []
        if let match = root as? T { result.append(match) }
        for sub in root.subviews { result.append(contentsOf: findViews(in: sub, as: type)) }
        return result
    }

    @MainActor
    private static func verifyM4BenchmarkSheetF13a(root: URL) async throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let ownBili) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "自有 B站"),
              case .success = store.bindAccount(id: ownBili.id, platform: "B站", remoteID: "123456", displayName: "自有 B站") else {
            throw M4Failure(message: "F13a account setup failed")
        }

        // Platform auto-inference + ambiguous @handle check
        try expect(BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://space.bilibili.com/777888") == "B站", "B站 URL infer failed")
        try expect(BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://www.tiktok.com/@creator") == "TikTok", "TikTok URL infer failed")
        try expect(BenchmarkWorkspaceView.inferBloggerPlatform(from: "@creator") == nil, "Bare @handle must stay ambiguous")

        let sheet = BenchmarkAccountAddSheet(store: store)
        try expect(!sheet.sheetWindow.isReleasedWhenClosed, "BenchmarkAccountAddSheet must keep isReleasedWhenClosed = false")
        if let content = sheet.sheetWindow.contentView {
            content.frame = NSRect(x: 0, y: 0, width: 520, height: 350)
            for (modeName, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
                sheet.sheetWindow.appearance = appearance
                content.layoutSubtreeIfNeeded()
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m4-benchmark-add-\(modeName)", issues: &issues)
                try expect(issues.isEmpty, "BenchmarkAccountAddSheet VisualLanguage failed (\(modeName)): \(issues)")
            }
        }

        // Empty validation error
        sheet.inputField.stringValue = ""
        sheet.confirmTapped()
        try expect(!sheet.statusLabel.isHidden && sheet.statusLabel.textColor == .systemRed, "Empty input must show inline error")

        // Bare @handle guidance
        sheet.inputField.stringValue = "@somecreator"
        sheet.confirmTapped()
        try expect(sheet.statusLabel.stringValue.contains("TikTok") && sheet.statusLabel.stringValue.contains("YouTube"),
                   "Bare @handle must guide user to choose TikTok or YouTube")

        // Own-account duplicate guard
        sheet.inputField.stringValue = "https://space.bilibili.com/123456"
        sheet.confirmTapped()
        try expect(sheet.statusLabel.stringValue == "这是你自己的账号，不用加成对标。", "Own-account guard failed")

        // Fast-path parse add + onAdded callback + duplicate benchmark guard
        var addedAccounts: [BenchmarkAccount] = []
        sheet.onAdded = { addedAccounts.append($0) }
        sheet.inputField.stringValue = "https://space.bilibili.com/999001"
        sheet.confirmTapped()
        try expect(addedAccounts.count == 1 && addedAccounts[0].binding == "999001", "Fast-path B站 parse should add immediately")

        sheet.inputField.stringValue = "https://space.bilibili.com/999001"
        sheet.confirmTapped()
        try expect(sheet.statusLabel.stringValue.contains("已添加过"), "Duplicate benchmark guard failed")

        // Async mock BenchmarkRefresher.resolve for TikTok @handle
        sheet.tikHubKeyOverride = "mock-tikhub-key"
        sheet.lookupTransport = { request in
            let urlStr = request.url?.absoluteString ?? ""
            try expect(urlStr.contains("tiktok/web/fetch_user_profile"), "Unexpected TikTok resolve path: \(urlStr)")
            let payload = #"{"code":200,"data":{"userInfo":{"user":{"secUid":"MS4wLjAB_mock_tk","nickname":"MockTK","uniqueId":"mock_tk"},"stats":{"followerCount":42000}}}}"#
            return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        sheet.platformPopup.selectItem(withTitle: "TikTok")
        sheet.inputField.stringValue = "@mock_tk"
        sheet.confirmTapped()
        await sheet.awaitPendingResolutionForTest()
        try expect(addedAccounts.count == 2 && addedAccounts[1].platform == "TikTok" && addedAccounts[1].binding == "MS4wLjAB_mock_tk",
                   "Async TikTok @handle resolve failed")

        // Async mock BenchmarkRefresher.resolve for YouTube @handle
        sheet.lookupTransport = { request in
            let urlStr = request.url?.absoluteString ?? ""
            try expect(urlStr.contains("youtube/web_v2/get_channel_id"), "Unexpected YouTube resolve path: \(urlStr)")
            let comps = URLComponents(string: urlStr)
            let channelURL = comps?.queryItems?.first(where: { $0.name == "channel_url" })?.value
            try expect(channelURL == "https://www.youtube.com/@mkbhd", "Unexpected YouTube channel_url: \(channelURL ?? "nil")")
            let payload = #"{"code":200,"data":{"channel_id":"UCBJycsmduvYEL83R_U4JriQ","title":"Marques Brownlee"}}"#
            return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        sheet.platformPopup.selectItem(withTitle: "YouTube")
        sheet.inputField.stringValue = "@mkbhd"
        sheet.confirmTapped()
        await sheet.awaitPendingResolutionForTest()
        try expect(addedAccounts.count == 3 && addedAccounts[2].platform == "YouTube"
                   && addedAccounts[2].binding == "UCBJycsmduvYEL83R_U4JriQ",
                   "Async YouTube @handle resolve failed")
        try expect(store.benchmarkAccounts(platform: "YouTube").contains(where: { $0.binding == "UCBJycsmduvYEL83R_U4JriQ" }),
                   "Resolved YouTube @handle must persist in store")

        // Invalid YouTube @handle strings fail cleanly without network call
        sheet.lookupTransport = { _ in
            throw M4Failure(message: "Unexpected network call for invalid handle")
        }
        for invalidHandle in ["@", "@bad handle"] {
            sheet.platformPopup.selectItem(withTitle: "YouTube")
            sheet.inputField.stringValue = invalidHandle
            sheet.confirmTapped()
            await sheet.awaitPendingResolutionForTest()
            try expect(!sheet.statusLabel.isHidden
                       && sheet.statusLabel.textColor == .systemRed
                       && sheet.statusLabel.stringValue.contains("YouTube @handle"),
                       "Invalid YouTube handle '\(invalidHandle)' must fail cleanly without hitting transport, got: \(sheet.statusLabel.stringValue)")
        }

        // Cancel in-flight task cleanly via cancelTapped and standalone performClose(nil)
        sheet.lookupTransport = { request in
            try await Task.sleep(for: .seconds(5))
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        sheet.platformPopup.selectItem(withTitle: "TikTok")
        sheet.inputField.stringValue = "@slow_tk"
        sheet.confirmTapped()
        try expect(sheet.isResolving, "Sheet should enter isResolving during async lookup")
        sheet.cancelTapped()
        try expect(!sheet.isResolving && sheet.resolveTask == nil, "cancelTapped must cancel resolveTask and clear isResolving")

        sheet.present(in: nil)
        sheet.platformPopup.selectItem(withTitle: "YouTube")
        sheet.inputField.stringValue = "@slow_yt"
        sheet.confirmTapped()
        try expect(sheet.isResolving, "Standalone sheet should enter isResolving during async lookup")
        sheet.sheetWindow.performClose(nil)
        try expect(!sheet.isResolving && sheet.resolveTask == nil, "performClose(nil) must trigger windowWillClose and cancel resolveTask")

        // BenchmarkWorkspaceView duplicate-open guard
        let defaults = UserDefaults(suiteName: SelfTestDefaults.suiteName("m4-f13a-bench"))!
        defer { defaults.removePersistentDomain(forName: SelfTestDefaults.suiteName("m4-f13a-bench")) }
        let benchView = BenchmarkWorkspaceView(store: store, defaults: defaults)
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = benchView
        hostWindow.orderBack(nil)
        defer { hostWindow.close() }
        benchView.addBloggerTapped()
        let firstSheet = benchView.addBloggerSheet
        try expect(firstSheet != nil, "addBloggerTapped must present BenchmarkAccountAddSheet")
        benchView.addBloggerTapped()
        try expect(benchView.addBloggerSheet === firstSheet, "Duplicate addBloggerTapped must not open second sheet")
        firstSheet?.dismiss()
        sheet.sheetWindow.close()
    }

    @MainActor
    private static func verifyM4InsightWindowsF13b(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let acc) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点 B站") else {
            throw M4Failure(message: "F13b account setup failed")
        }
        let now = Date()
        let works = (0..<8).map { idx in
            FollowerWork(id: "BVm4_\(idx)", title: "周报与规律测试视频 \(idx)", url: nil,
                         publishedAt: now.addingTimeInterval(-Double((idx + 1) * 86_400)),
                         views: 1_000 + idx * 500, likes: 50 + idx * 20, comments: 5 + idx)
        }
        try store.recordFollowerWorks(accountID: acc.id, platform: "B站", works: works, observedAt: now)

        let weekly = WeeklyReportWindowController(store: store, openWork: { _ in })
        let patterns = ReviewPatternsWindowController(store: store, openWork: { _ in })
        defer {
            weekly.window?.close()
            patterns.window?.close()
        }
        weekly.reload()
        patterns.reload()

        for (name, controller) in [("weekly", weekly as InsightWindowController), ("patterns", patterns as InsightWindowController)] {
            guard let win = controller.window, let content = win.contentView else {
                throw M4Failure(message: "Missing contentView for \(name)")
            }
            try expect(content is ThemedPaneBackgroundView, "\(name) root must be ThemedPaneBackgroundView")
            try expect(content.subviews.contains(where: { $0 is StatusSketchDivider }), "\(name) must include StatusSketchDivider")
            for (appTag, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
                win.appearance = appearance
                content.layoutSubtreeIfNeeded()
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m4-insight-\(name)-\(appTag)", issues: &issues)
                try expect(issues.isEmpty, "InsightWindow \(name) VisualLanguage failed (\(appTag)): \(issues)")
            }
        }
        try expect(weekly.copyButton is QuietButton && weekly.nextButton is QuietButton, "WeeklyReportWindowController buttons must use QuietButton")
        if let patternContent = patterns.window?.contentView {
            try expect(findViews(in: patternContent, as: SoftPopupButton.self).count >= 1, "ReviewPatternsWindowController must use SoftPopupButton")
        }
    }

    @MainActor
    private static func verifyM4IntegrationToolsF13c() throws {
        let creds = IntegrationCredentials(usesKeychain: false, environment: [:])
        let tools = IntegrationToolsWindow(credentials: creds)
        guard let panel = tools.window, let content = panel.contentView else {
            throw M4Failure(message: "IntegrationToolsWindow failed to create window")
        }
        defer { panel.close() }
        try expect(panel.minSize == NSSize(width: 630, height: 550),
                   "IntegrationToolsWindow minSize must be 630x550, got \(panel.minSize)")

        try expect(findViews(in: content, as: SoftPopupButton.self).count >= 2, "IntegrationToolsWindow must use SoftPopupButton pickers")
        try expect(findViews(in: content, as: StatusSketchDivider.self).count >= 1, "IntegrationToolsWindow must include StatusSketchDivider")
        let paperBoxes = findViews(in: content, as: ThemedLayerView.self).filter { $0.borderWidthValue == 1 }
        try expect(paperBoxes.count >= 2, "IntegrationToolsWindow must wrap input & output in bordered Sketchbook frames")

        let size = NSSize(width: 630, height: 550)
        for (appTag, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
            panel.appearance = appearance
            for tool in IntegrationTool.allCases {
                panel.setContentSize(size)
                tools.selectTool(tool)
                content.layoutSubtreeIfNeeded()
                try expect(content.bounds.width <= size.width + 2 && content.bounds.height <= size.height + 2,
                           "IntegrationToolsWindow overflow for \(appTag)/\(tool.rawValue): \(content.bounds.size)")
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m4-tools-\(appTag)-\(tool.rawValue)", issues: &issues)
                try expect(issues.isEmpty, "IntegrationToolsWindow VisualLanguage failed (\(appTag)/\(tool.rawValue)): \(issues)")
            }
        }
    }

    @MainActor
    private static func verifyM4ToolbarAndStatusF14(root: URL) throws {
        // 1. Deterministic NSToolbar Identifier
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        for acc in store.accounts { _ = store.deleteAccount(id: acc.id) }
        let suite = SelfTestDefaults.suiteName("m4-f14")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let splitA = MainSplitViewController(store: store, persistLayout: false, layoutDefaults: defaults)
        let splitB = MainSplitViewController(store: store, persistLayout: false, layoutDefaults: defaults)
        let tbA = splitA.makeToolbar()
        let tbB = splitB.makeToolbar()
        try expect(tbA.identifier == "InchwiseMainToolbar" && tbA.identifier == tbB.identifier,
                   "Toolbar identifier must be deterministic InchwiseMainToolbar, got \(tbA.identifier)")
        try expect(!tbA.autosavesConfiguration, "Toolbar autosavesConfiguration must remain false")

        // 2. Single-brand status item hides brand switcher
        guard case .success(let b1) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点 B站") else {
            throw M4Failure(message: "F14 single-brand setup failed")
        }
        let day = FollowerAPI.day()
        let yesterday = FollowerAPI.day(Date().addingTimeInterval(-86_400))
        _ = store.recordAccountSnapshot(accountId: b1.id, date: yesterday, followers: 900, views: nil, likes: nil, works: nil, source: "manual")
        _ = store.recordAccountSnapshot(accountId: b1.id, date: day, followers: 1_000, views: nil, likes: nil, works: nil, source: "manual")

        var openedBrandPlatform: (String, String?)?
        let status = FollowerStatusItemController(
            store: store,
            defaults: defaults,
            onOpenApp: {},
            onOpenBrandPlatform: { platform, brand in
                openedBrandPlatform = (platform, brand)
            }
        )
        try expect(status.availableBrandsForTest == ["墨点实验室"], "Expected 1 brand")
        let singleVC = status.makeContentForSnapshot()
        try expect(findViews(in: singleVC.view, as: StatusBrandBar.self).isEmpty, "Single-brand status pocket must omit StatusBrandBar")

        // 3. Multi-brand status item shows switcher, filters totals, routes clicks & passes Light/Dark VisualLanguage
        guard case .success(let b2) = store.createAccount(brand: "莫扬", platform: "B站", displayName: "莫扬 B站"),
              case .success(let b2tk) = store.createAccount(brand: "莫扬", platform: "TikTok", displayName: "莫扬 TK") else {
            throw M4Failure(message: "F14 multi-brand setup failed")
        }
        _ = store.recordAccountSnapshot(accountId: b2.id, date: yesterday, followers: 450, views: nil, likes: nil, works: nil, source: "manual")
        _ = store.recordAccountSnapshot(accountId: b2.id, date: day, followers: 500, views: nil, likes: nil, works: nil, source: "manual")
        _ = store.recordAccountSnapshot(accountId: b2tk.id, date: yesterday, followers: 180, views: nil, likes: nil, works: nil, source: "manual")
        _ = store.recordAccountSnapshot(accountId: b2tk.id, date: day, followers: 200, views: nil, likes: nil, works: nil, source: "manual")

        try expect(status.availableBrandsForTest == ["墨点实验室", "莫扬"], "Expected 2 brands in status controller")
        status.selectBrandForTest("莫扬")
        try expect(status.selectedBrandForTest == "莫扬", "selectBrandForTest must persist active brand")

        let multiVC = status.makeContentForSnapshot()
        let chips = findViews(in: multiVC.view, as: StatusBrandChip.self)
        try expect(chips.map(\.titleText) == ["全部", "墨点实验室", "莫扬"], "Expected 全部 + 2 brand chips, got \(chips.map(\.titleText))")
        let labels = findViews(in: multiVC.view, as: NSTextField.self).map(\.stringValue)
        try expect(labels.contains("莫扬 · 粉丝") && labels.contains("700") && labels.contains("今日 +70"),
                   "Multi-brand filtered hero mismatch: \(labels)")

        let pocketWin = StatusPocketPanel()
        pocketWin.contentViewController = multiVC
        multiVC.view.layoutSubtreeIfNeeded()
        pocketWin.setContentSize(multiVC.view.fittingSize)
        pocketWin.orderBack(nil)
        defer { pocketWin.orderOut(nil) }
        for (appTag, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
            pocketWin.appearance = appearance
            multiVC.view.layoutSubtreeIfNeeded()
            var issues: [NativeVerification.UIIssue] = []
            _ = NativeVerification.auditVisualLanguage(multiVC.view, mode: "m4-status-pocket-\(appTag)", issues: &issues)
            try expect(issues.isEmpty, "Status pocket VisualLanguage failed (\(appTag)): \(issues)")
        }

        // Brand-scoped platform row click routing -> WorkspaceDetailController.focusFollowerPlatform
        let biliRow = findViews(in: multiVC.view, as: StatusPlatformRow.self).first {
            $0.accessibilityLabel()?.contains("B站") == true
        }
        try expect(biliRow?.accessibilityPerformPress() == true, "B站 row accessibilityPerformPress failed")
        try expect(openedBrandPlatform?.0 == "B站" && openedBrandPlatform?.1 == "莫扬",
                   "Expected brand-scoped callback (B站, 莫扬), got \(String(describing: openedBrandPlatform))")

        let detail = WorkspaceDetailController(store: store, defaults: defaults)
        _ = detail.view
        store.selectedAccountID = b1.id // Currently on 墨点实验室 B站
        detail.focusFollowerPlatform("B站", brand: "莫扬")
        try expect(store.selectedAccountID == b2.id, "focusFollowerPlatform(B站, brand: 莫扬) must switch from b1 to b2")
        detail.focusFollowerPlatform("B站", brand: "墨点实验室")
        try expect(store.selectedAccountID == b1.id, "focusFollowerPlatform(B站, brand: 墨点实验室) must switch back to b1")

        status.selectBrandForTest(nil)
        try expect(status.selectedBrandForTest == nil, "Selecting nil must reset brand filter to 全部")
    }

    @MainActor
    private static func verifyM4Tier5Regressions(root: URL) async throws {
        // Test 5: CommentInsightAIService.parseResponse handles prose containing {} outside JSON or fences
        let proseBefore = """
        注意 {示例格式} 仅作说明：
        {"praisePoints":["节奏紧凑"],"painPoints":["音量偏小"],"topicIdeas":["进阶教程"],"nextImprovement":"提高人声音量"}
        """
        let proseAfter = """
        {"praisePoints":["画面清晰"],"painPoints":["结尾仓促"],"topicIdeas":["参数复盘"],"nextImprovement":"结尾增加总结"}
        备注：{以上为自动提炼结果}
        """
        let fencedWithProse = """
        前置说明 {占位符}：
        ```json
        {"praisePoints":["案例实用"],"painPoints":["字幕太小"],"topicIdeas":["实操拆解"],"nextImprovement":"放大重点字幕并给出 {关键词} 提示"}
        ```
        尾部注释 {完成}
        """
        for (tag, raw, expectedPraise, expectedImp) in [
            ("prose-before", proseBefore, "节奏紧凑", "提高人声音量"),
            ("prose-after", proseAfter, "画面清晰", "结尾增加总结"),
            ("fenced-with-prose", fencedWithProse, "案例实用", "放大重点字幕并给出 {关键词} 提示"),
        ] {
            let parsed = try CommentInsightAIService.parseResponse(raw, analyzedCount: 3)
            try expect(parsed.praisePoints == [expectedPraise] && parsed.nextImprovement == expectedImp,
                       "parseResponse(\(tag)) mismatch: \(parsed)")
        }

        // Test 1: WorkReviewView+Comments AI button re-enable, failure banner, and cancellation refresh
        let reviewRoot = root.appendingPathComponent("review-comments")
        let store = WorkspaceStore(rootOverride: reviewRoot)
        store.load()
        guard case .success(let acc) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点 B站") else {
            throw M4Failure(message: "Tier 5 Test 1 account setup failed")
        }
        let workItem = FollowerWork(id: "BV1", title: "测试评论洞察", url: nil, publishedAt: Date(), views: 1000, likes: 50, comments: 2)
        try store.recordFollowerWorks(accountID: acc.id, platform: "B站", works: [workItem], observedAt: Date())
        let commentsJSON = """
        {"schemaVersion":"inchwise-comments.v1","platform":"B站","accountId":"\(acc.id)","workId":"BV1","title":"测试评论洞察",
         "fetchedAt":"2026-11-21T05:00:00.000Z","total":2,"truncated":false,"closed":false,"comments":[
          {"id":"c1","author":"匿名A","authorId":"u1","text":"节奏很好","time":"2026-11-20T08:00:00Z","likes":10,"ip":"北京","replyTotal":0,"replies":[]},
          {"id":"c2","author":"匿名B","authorId":"u2","text":"求参数教程","time":"2026-11-20T09:00:00Z","likes":5,"ip":"上海","replyTotal":0,"replies":[]}
         ]}
        """
        let commentURL = WorkComments.fileURL(root: reviewRoot, accountID: acc.id, workID: "BV1")
        try FileManager.default.createDirectory(at: commentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(commentsJSON.utf8).write(to: commentURL)

        let suite = SelfTestDefaults.suiteName("m4-tier5-review")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reviewView = WorkReviewView(store: store, defaults: defaults)
        reviewView.reload()
        reviewView.select(workID: "B站:BV1")
        reviewView.deepSeekKeyOverrideForTest = "test-deepseek-key"

        let stamped = WorkComments.loadStamped(root: reviewRoot, accountID: acc.id, workID: "BV1")!
        reviewView.deepSeekTransportForTest = { req in
            let payload = #"{"choices":[{"finish_reason":"stop","message":{"content":"{\"praisePoints\":[\"节奏很好\"],\"painPoints\":[],\"topicIdeas\":[\"参数教程\"],\"nextImprovement\":\"补参数表\"}"}}]}"#
            return (Data(payload.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        await reviewView.runAICommentSummary(for: reviewView.selectedWork!, comments: stamped.file.comments, stamp: stamped.stamp)
        let aiButtons1 = findViews(in: reviewView.commentsHost, as: NSButton.self).filter {
            $0.identifier?.rawValue == "work-review.ai-comment-insights"
        }
        try expect(aiButtons1.count == 1 && aiButtons1[0].isEnabled && aiButtons1[0].title == "重新 AI 总结",
                   "Test 1 success button mismatch: enabled=\(aiButtons1.first?.isEnabled ?? false) title=\(aiButtons1.first?.title ?? "nil")")
        try expect(findViews(in: reviewView.commentsHost, as: NSView.self).contains { $0.identifier?.rawValue == "work-review.ai-insight-card" },
                   "Test 1 insight card missing after success")

        reviewView.deepSeekTransportForTest = { req in
            (Data("server error".utf8), HTTPURLResponse(url: req.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        await reviewView.runAICommentSummary(for: reviewView.selectedWork!, comments: stamped.file.comments, stamp: stamped.stamp)
        let aiButtons2 = findViews(in: reviewView.commentsHost, as: NSButton.self).filter {
            $0.identifier?.rawValue == "work-review.ai-comment-insights"
        }
        let errLabels = findViews(in: reviewView.commentsHost, as: NSTextField.self).filter { $0.stringValue.hasPrefix("AI 评论洞察失败：") }
        try expect(!errLabels.isEmpty, "Test 1 failure banner missing after HTTP 500")
        try expect(aiButtons2.count == 1 && aiButtons2[0].isEnabled && aiButtons2[0].title != "AI 分析中…",
                   "Test 1 failure button stuck: enabled=\(aiButtons2.first?.isEnabled ?? false) title=\(aiButtons2.first?.title ?? "nil")")

        reviewView.deepSeekTransportForTest = { req in
            while true { try await Task.sleep(for: .milliseconds(30)) }
        }
        reviewView.summarizeCommentsWithAITapped()
        try await Task.sleep(for: .milliseconds(20))
        let taskToCancel = reviewView.aiInsightTasks["B站:BV1"]
        taskToCancel?.cancel()
        await taskToCancel?.value
        let aiButtons3 = findViews(in: reviewView.commentsHost, as: NSButton.self).filter {
            $0.identifier?.rawValue == "work-review.ai-comment-insights"
        }
        try expect(aiButtons3.count == 1 && aiButtons3[0].isEnabled && aiButtons3[0].title != "AI 分析中…",
                   "Test 1 cancelled button stuck: enabled=\(aiButtons3.first?.isEnabled ?? false) title=\(aiButtons3.first?.title ?? "nil")")

        // Test 3: SettingsWindowController overlapping startEnvironmentCheck & stale CancellationError clobber guard
        actor SettingsRaceGate {
            private var envCalls = 0
            private var envStarted1 = false
            private var envWait1: CheckedContinuation<Void, Never>?
            private var envRelease1: CheckedContinuation<Void, Never>?
            private var envRelease2: CheckedContinuation<Void, Never>?
            private var connCalls = 0
            private var connStarted1 = false
            private var connWait1: CheckedContinuation<Void, Never>?
            private var connRelease1: CheckedContinuation<Void, Never>?

            func runEnv() async -> LocalEnvironmentCheck.Report {
                envCalls += 1
                let idx = envCalls
                if idx == 1 {
                    envStarted1 = true
                    envWait1?.resume()
                    envWait1 = nil
                    await withCheckedContinuation { envRelease1 = $0 }
                } else if idx == 2 {
                    await withCheckedContinuation { envRelease2 = $0 }
                }
                return LocalEnvironmentCheck.Report(tools: [])
            }
            func waitForEnv1() async { if !envStarted1 { await withCheckedContinuation { envWait1 = $0 } } }
            func releaseEnv1() { envRelease1?.resume(); envRelease1 = nil }
            func releaseEnv2() { envRelease2?.resume(); envRelease2 = nil }

            func runConn(req: URLRequest) async throws -> (Data, URLResponse) {
                connCalls += 1
                if connCalls == 1 {
                    connStarted1 = true
                    connWait1?.resume()
                    connWait1 = nil
                    await withCheckedContinuation { connRelease1 = $0 }
                    throw CancellationError()
                }
                let body = #"{"code":200,"user_data":{"balance":9.99,"account_disabled":false}}"#
                return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            func waitForConn1() async { if !connStarted1 { await withCheckedContinuation { connWait1 = $0 } } }
            func releaseConn1() { connRelease1?.resume(); connRelease1 = nil }
        }

        let raceGate = SettingsRaceGate()
        let settingsStore = WorkspaceStore(rootOverride: root.appendingPathComponent("settings-race"))
        settingsStore.load()
        let raceHooks = SettingsWindowController.Hooks(
            store: settingsStore,
            isMenuBarFollowersOn: { false },
            setMenuBarFollowers: { _ in },
            trendColorsChanged: {},
            openAccounts: {},
            backup: {},
            restore: {},
            tikHubTransport: { req in try await raceGate.runConn(req: req) },
            environmentChecker: { await raceGate.runEnv() },
            credentialOverride: { _ in "test-key" }
        )
        let settings = SettingsWindowController(hooks: raceHooks)
        defer { settings.close() }
        settings.startEnvironmentCheck()
        await raceGate.waitForEnv1()
        settings.startEnvironmentCheck()
        await raceGate.releaseEnv1()
        try await Task.sleep(for: .milliseconds(20))
        await raceGate.releaseEnv2()
        for _ in 0..<100 where settings.isCheckingEnvironment || settings.environmentReport == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try expect(!settings.isCheckingEnvironment && settings.environmentReport != nil,
                   "Test 3 overlapping startEnvironmentCheck stuck: checking=\(settings.isCheckingEnvironment) nilReport=\(settings.environmentReport == nil)")

        settings.startConnectionTest(for: .tikHub)
        await raceGate.waitForConn1()
        settings.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        await settings.runConnectionTest(for: .tikHub)
        guard case .success = settings.connectionTestResults[.tikHub] else {
            throw M4Failure(message: "Test 3 Task 2 did not reach .success")
        }
        await raceGate.releaseConn1()
        try await Task.sleep(for: .milliseconds(30))
        guard case .success = settings.connectionTestResults[.tikHub] else {
            throw M4Failure(message: "Test 3 stale CancellationError clobbered .success: \(String(describing: settings.connectionTestResults[.tikHub]))")
        }
    }
}
