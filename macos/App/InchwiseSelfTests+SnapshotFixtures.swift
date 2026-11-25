import AppKit

/// Fixture captures for the native app CLI. The standalone quality probe uses only the shared verification code.
extension NativeVerification {
    static func dumpSnapshots(to directory: URL, rootOverride: URL?) -> Int32 {
        let validation = validateIsolatedWorkspaceRoot(rootOverride)
        guard case .success(let isolatedRoot) = validation else {
            if case .failure(let error) = validation { fputs("dump-snapshots: \(error.message)\n", stderr) }
            return 1
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        let store = WorkspaceStore(rootOverride: isolatedRoot)
        store.load()
        if ProcessInfo.processInfo.environment["INCHWISE_SNAPSHOT_SEED_WORKS"] == "1" { seedDemoWorks(store) }
        let split = MainSplitViewController(store: store, persistLayout: false)
        let window = MainSplitViewController.makeMainWindow(for: split, size: workspaceAppearances[0].size)
        window.orderBack(nil)
        window.makeKey()
        defer { window.close() }

        do {
            let appearances = workspaceAppearances + [
                ("contrast-light", .accessibilityHighContrastAqua, workspaceAppearances[0].size),
            ]
            for (tag, appearance, size) in appearances {
                let destination = tag == "light" ? directory : directory.appendingPathComponent(tag, isDirectory: true)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                window.appearance = NSAppearance(named: appearance)
                for capture in workspaceCaptures {
                    prepareWorkspace(capture.mode, split: split, window: window, size: size)
                    try writeSnapshot(window, named: capture.filename, in: destination)
                }
                if tag == "light" || tag == "dark" {
                    try captureSimplifiedExtras(split: split, window: window, size: size, directory: destination)
                    try captureFollowersPopover(store: store, window: window, directory: destination)
                    try captureAbout(store: store, appearance: window.appearance, directory: destination)
                    try captureSettings(store: store, appearance: window.appearance, directory: destination)
                }
            }
            return 0
        } catch {
            fputs("dump-snapshots: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func writeSnapshot(_ window: NSWindow, named name: String, in directory: URL) throws {
        let target = directory.appendingPathComponent("\(name).png")
        try snapshotWindow(window, to: target)
        print("SNAPSHOT \(target.path)")
    }

    /// Screenshot-only: give every account a page of videos through the normal save path (so the state hash stays
    /// valid). Image files for avatars / covers, if any, are already in the copied workspace.
    private static func seedDemoWorks(_ store: WorkspaceStore) {
        guard case .success = validateIsolatedWorkspaceRoot(store.appRoot) else {
            assertionFailure("seedDemoWorks requires an isolated workspace root")
            return
        }
        if store.accountSnapshots.isEmpty { seedDemoAccounts(store) }
        let titles = ["城市骑行路线怎么选", "菜市场的摊位为什么这样排", "电梯里的镜子有什么用", "一分钟讲清复利", "为什么同一杯茶喝起来不一样",
                      "三步清理电脑桌面", "地铁换乘为什么总要走很远", "雨天骑车的三个习惯", "便利店的灯为什么这么亮", "早餐摊的定价学问"]
        var bindings = store.rawState["platformBindings"] as? [String: Any] ?? [:]
        let now = Date()
        // Bound first: works belong to the binding they're fetched for.
        for account in store.accounts { bindings[account.id] = ["platform": account.platform, "id": "demo-\(account.id)"] }
        store.rawState["platformBindings"] = bindings
        for (index, account) in store.accounts.enumerated() {
            let works = (0..<(6 + index % 4)).map { k -> FollowerWork in
                let views = (3_000 + (index * 7_919 + k * 3_571) % 52_000) / (k + 1)
                let published = now.addingTimeInterval(-Double(k * 4 + index % 3) * 86_400 - Double((index + k) % 8) * 3_600)
                return FollowerWork(id: "\(account.id.suffix(4))\(String(format: "%02d", k))", title: titles[(k + index) % titles.count],
                                    url: nil, publishedAt: published, views: views, likes: views / 14, comments: views / 180)
            }
            // A daily fetch for the last 30 days first (each video growing fast, then levelling off), so 复盘 draws
            // growth curves; the last fetch has the counts every other page shows.
            for day in stride(from: 30, through: 1, by: -1) {
                let observed = now.addingTimeInterval(-Double(day) * 86_400 - 7_200)
                let grown = works.compactMap { work -> FollowerWork? in
                    guard let published = work.publishedAt, published < observed, let views = work.views else { return nil }
                    let share = 1 - exp(-observed.timeIntervalSince(published) / 86_400 / 2.2)
                    let count = Int(Double(views) * share)
                    return FollowerWork(id: work.id, title: work.title, url: nil, publishedAt: published, views: count,
                                        likes: count / 14, comments: count / 180)
                }
                if !grown.isEmpty { _ = try? store.recordFollowerWorks(accountID: account.id, platform: account.platform, works: grown, observedAt: observed) }
            }
            _ = try? store.recordFollowerWorks(accountID: account.id, platform: account.platform, works: works, observedAt: now.addingTimeInterval(-7_200))
        }
        seedDemoBenchmarkAndComments(store, now: now)
        // One earlier review, so 复盘 shows 「上一条…你写了下次要」 above the newest video's notes.
        let all = store.allPublishedWorks()
        if let newest = all.first, let older = all.first(where: { $0.accountID == newest.accountID && $0.id != newest.id }) {
            store.saveWorkReview(WorkReviewNote(shortcomings: "开头 8 秒才进主题", improvements: "第一句直接给结论，前 3 秒就让路线图出现"), workID: older.id)
        }
    }

    /// A 对标账号 on the first account's platform and a pulled comment file for its newest video, so 账号 and 复盘
    /// show those sections (no network: written as a fetch would leave them).
    private static func seedDemoBenchmarkAndComments(_ store: WorkspaceStore, now: Date) {
        guard let account = store.accounts.first(where: \.enabled) else { return }
        let platform = PanelUI.displayPlatformName(account.platform)
        if let bench = try? store.addBenchmark(platform: platform, binding: "demo-bench", name: "同城骑行志", url: nil, now: now) {
            let works = (0..<6).map { k in
                FollowerWork(id: "BV1bench00\(k)", title: ["夜骑路线合集", "通勤骑行装备", "雨天骑行注意", "城市绿道测评", "一周骑行 Vlog", "新手第一辆车"][k],
                             url: "https://www.bilibili.com/video/BV1bench00\(k)", publishedAt: now.addingTimeInterval(-Double(k * 3 + 2) * 86_400), views: 18_000 + k * 7_300,
                             likes: 900 + k * 60, comments: 80)
            }
            try? store.recordBenchmark(id: bench.id, followers: 86_000, name: nil, works: nil, at: now.addingTimeInterval(-7 * 86_400))
            try? store.recordBenchmark(id: bench.id, followers: 88_400, name: nil, works: works, at: now.addingTimeInterval(-3_600))
        }
        if let sampleVideo = try? store.addBenchmarkVideo(
            platform: "B站",
            sourceURL: "https://www.bilibili.com/video/BV1demo999",
            canonicalID: "BV1demo999",
            author: "同城骑行志",
            title: "为什么 90% 的夜骑路线都在前 3 公里劝退？",
            summaryText: "用三条实测夜骑路线拆解红绿灯密度、照明盲区与回头率最高的城市骑行段。",
            publishedAt: now.addingTimeInterval(-4 * 86_400),
            views: 128_000,
            likes: 9_400,
            comments: 620,
            shares: 1_850,
            collects: 4_300,
            now: now.addingTimeInterval(-7_200)
        ) {
            _ = try? store.updateBenchmarkVideo(id: sampleVideo.id, now: now.addingTimeInterval(-3_600)) { video in
                video.durationSeconds = 214
                video.notes = "[00:03] 开场直接抛反常识数字与对比地图，前 3 秒留人很强\n[00:28] 切入第一段夜骑实拍 + 速度曲线叠字\n[01:45] 总结可复用的三步选线清单"
                video.transcript = "大家晚上去骑车，是不是经常刚出小区三公里就被红绿灯和黑灯瞎火的路段劝退了？今天我实测了三条城市夜骑线，用数据告诉你哪条最顺。"
                video.aiBreakdown = "1. 前 3 秒钩子与留人机制\n用「90%」「前 3 公里劝退」制造强痛点共鸣，并立刻亮出三条路线实测地图。\n\n2. 内容结构与节奏脉络\n总分总结构：00:00 痛点抛出 → 00:28 路线对比 → 01:45 选线清单。\n\n5. 可迁移借鉴清单\n前 3 秒用具体数字和痛点场景开场；对比段给出统一评分维度；结尾给一份可截图保存的清单。"
            }
        }
        _ = try? store.addBenchmarkVideo(
            platform: "YouTube",
            sourceURL: "https://youtu.be/demoBench02",
            canonicalID: "demoBench02",
            author: "CityRide Studio",
            title: "How One Opening Shot Doubled Retention",
            publishedAt: now.addingTimeInterval(-9 * 86_400),
            views: 245_000,
            likes: 14_200,
            comments: 410,
            now: now.addingTimeInterval(-10_800)
        )
        guard let work = store.publishedWorks(accountID: account.id).first else { return }
        let texts = [("路线怎么选的？有地图吗？", 42), ("讲得清楚，路线很实用", 18), ("求一份骑行路线图", 11), ("骑行路线第二段太绕了", 6),
                     ("喜欢这种城市骑行", 5), ("晚上骑安全吗？", 9), ("太长了，前面铺垫有点多", 3), ("下次讲讲装备吧", 4)]
        let comments: [[String: Any]] = texts.enumerated().map { index, item in
            ["id": "c\(index)", "author": "观众\(index + 1)", "text": item.0, "likes": item.1,
             "time": now.addingTimeInterval(-Double(index + 1) * 3_600).ISO8601Format()]
        }
        let file: [String: Any] = ["platform": WorkComments.slug(for: account.platform) ?? "", "accountId": account.id, "workId": work.workID,
                                   "fetchedAt": now.addingTimeInterval(-1_800).ISO8601Format(), "total": comments.count,
                                   "truncated": false, "comments": comments]
        let url = WorkComments.fileURL(root: store.appRoot, accountID: account.id, workID: work.workID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: file) { try? data.write(to: url) }
    }

    /// An empty root gets two accounts on four platforms with 90 days of daily counts, so 今天 shows real movement
    /// (one platform's latest day is missing, which draws the dashed "not recorded yet" tail).
    private static func seedDemoAccounts(_ store: WorkspaceStore) {
        // A fresh workspace already has the preset accounts; make two brands on four platforms only when it doesn't.
        let platforms = ["B站", "小红书", "抖音", "YouTube"]
        var accounts = store.accounts
        if accounts.isEmpty {
            accounts = [("墨点实验室", "moodot"), ("莫扬", "moyang")].flatMap { brand in
                platforms.enumerated().map { AccountRecord(id: "demo-\(brand.1)-\($0.offset)", brand: brand.0, platform: $0.element, displayName: brand.0) }
            }
        }
        let brandNames = Array(Set(accounts.map(\.brand))).sorted()
        var snapshots: [AccountSnapshotRecord] = []
        let today = Date()
        for account in accounts {
            let b = brandNames.firstIndex(of: account.brand) ?? 0, p = platforms.firstIndex(of: account.platform) ?? 0
                let platform = account.platform
                let start = 9_000 + (b * 13 + p * 7) % 9 * 3_100
                let pace = 6 + (b * 5 + p * 11) % 9 * 4
                for offset in stride(from: 89, through: 0, by: -1) {
                    if platform == "YouTube", b == 0, offset == 0 { continue }
                    guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: today) else { continue }
                    let day = FollowerAPI.day(date)
                    let wobble = ((offset * 37 + p * 13 + b * 7) % 11) - 4
                    let followers = start + (89 - offset) * pace + wobble * 3 + (offset < 5 ? (5 - offset) * pace * 2 : 0)
                    snapshots.append(AccountSnapshotRecord(id: "demo-\(account.id)-\(day)", accountId: account.id, date: day,
                                                           followers: followers, source: "manual", capturedAt: "\(day)T12:00:00Z"))
                }
        }
        // Written to the scratch root like a real workspace: the captures reload the store between pages.
        store.rawState["accounts"] = accounts.map { $0.toDict() }
        store.rawState["accountSnapshots"] = snapshots.map { $0.toDict() }
        store.accounts = accounts
        store.accountSnapshots = snapshots
        do { try store.persist(reason: "snapshot-fixture") } catch { fputs("dump-snapshots: demo accounts not saved: \(error)\n", stderr) }
        store.load()
    }

    /// 今天's platform peek and 复盘 with a work selected — the two states a still frame of each page doesn't show.
    private static func captureSimplifiedExtras(split: MainSplitViewController, window: NSWindow, size: NSSize,
                                                directory: URL) throws {
        if let work = split.store.allPublishedWorks().first {
            split.detailController.openWorkReview(work.id)
            prepareWorkspace(.insights, split: split, window: window, size: size)
            try writeSnapshot(window, named: "16-review-work", in: directory)
        }
        let store = split.store
        // 增长曲线 of a video sampled over several days (the demo data has them; a copy of real data from day 3 on).
        if let work = store.allPublishedWorks().first(where: {
            store.workGrowthSamples(accountID: $0.accountID, workID: $0.workID).count >= 3
        }) {
            split.detailController.openWorkReview(work.id)
            prepareWorkspace(.insights, split: split, window: window, size: size)
            let host = split.detailController.workReview.growthHost
            host.scrollToVisible(NSRect(x: 0, y: -200, width: host.bounds.width, height: host.bounds.height + 400))
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            try writeSnapshot(window, named: "16c-review-growth", in: directory)
        }
        // The 评论区 of a work whose comments were pulled (a copy of real data has them; the demo data doesn't).
        if let work = store.allPublishedWorks().first(where: {
            WorkComments.load(root: store.appRoot, accountID: $0.accountID, workID: $0.workID)?.comments.isEmpty == false
        }) {
            split.detailController.openWorkReview(work.id)
            prepareWorkspace(.insights, split: split, window: window, size: size)
            let host = split.detailController.workReview.commentsHost
            host.scrollToVisible(NSRect(x: 0, y: 0, width: host.bounds.width, height: min(host.bounds.height, size.height - 120)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            try writeSnapshot(window, named: "16b-review-comments", in: directory)
        }
        // 对标 › 对标博主 tab, showing followed benchmark bloggers and one-click download actions.
        prepareWorkspace(.benchmarks, split: split, window: window, size: size)
        split.detailController.benchmarkStudio.selectSidebarTab(.bloggers)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try writeSnapshot(window, named: "08b-benchmarks-bloggers", in: directory)
        split.detailController.benchmarkStudio.selectSidebarTab(.videos)
        // 周报 and 复盘规律, each in its own window.
        split.detailController.showWeeklyReport()
        split.detailController.showReviewPatterns()
        for (controller, name) in [(InsightWindows.shared.weeklyForTest as InsightWindowController?, "18-weekly-report"),
                                   (InsightWindows.shared.patternsForTest, "19-review-patterns")] {
            guard let insightWindow = controller?.window else { continue }
            insightWindow.appearance = window.appearance
            controller?.reload()
            insightWindow.contentView?.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            try writeSnapshot(insightWindow, named: name, in: directory)
            insightWindow.orderOut(nil)
        }
        prepareWorkspace(.inbox, split: split, window: window, size: size)
        let dashboard = split.detailController.inboxView.followerDashboard
        guard let card = visibleWorkspaceControls(dashboard).first(where: { $0 is FollowerPlatformCard }) else { return }
        dashboard.peek.show(platform: "B站", anchor: card)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        if let peek = dashboard.peek.contentForTest, let peekWindow = peek.window {
            try snapshotWindow(peekWindow, to: directory.appendingPathComponent("17-today-peek.png"))
            print("SNAPSHOT \(directory.appendingPathComponent("17-today-peek.png").path)")
        }
        try writeSnapshot(window, named: "17-today-with-peek", in: directory)
        dashboard.peek.close()
        // Let the popover finish closing, or the next appearance's 今天 still shows the card ringed as open.
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    }

    private static func captureAbout(store: WorkspaceStore, appearance: NSAppearance?, directory: URL) throws {
        let app = NSApplication.shared
        let previousAppearance = app.appearance
        app.appearance = appearance
        defer { app.appearance = previousAppearance }
        let visibleWindows = Set(app.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        let delegate = AppDelegate(rootOverride: store.appRoot)
        let action = NSSelectorFromString("menuAbout")
        guard app.sendAction(action, to: delegate, from: nil),
              let panel = app.windows.first(where: { $0.isVisible && !visibleWindows.contains(ObjectIdentifier($0)) }) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "无法打开关于窗口"])
        }
        panel.appearance = appearance
        defer { panel.orderOut(nil) }
        try writeSnapshot(panel, named: "11-about", in: directory)
    }

    private static func captureFollowersPopover(store: WorkspaceStore, window: NSWindow, directory: URL) throws {
        let statusItem = FollowerStatusItemController(store: store, onOpenApp: {})
        // The menu-bar UI can supply its real content independently of a status item.
        let hook = NSSelectorFromString("makeContentForSnapshot")
        guard statusItem.responds(to: hook) else {
            print("SNAPSHOT SKIP 12-followers-popover: FollowerStatusItemController.makeContentForSnapshot() 未提供")
            return
        }
        guard let content = statusItem.perform(hook)?.takeUnretainedValue() as? NSViewController,
              let anchor = window.contentView else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "无法加载菜单栏粉丝面板"])
        }
        let popover = NSPopover()
        popover.animates = false
        popover.contentViewController = content
        anchor.layoutSubtreeIfNeeded()
        let position = NSRect(x: anchor.bounds.midX, y: anchor.bounds.maxY - 10, width: 1, height: 1)
        popover.show(relativeTo: position, of: anchor, preferredEdge: .minY)
        defer { popover.close() }
        guard let popoverWindow = content.view.window else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "无法打开菜单栏粉丝面板"])
        }
        popoverWindow.appearance = window.appearance
        try writeSnapshot(popoverWindow, named: "12-followers-popover", in: directory)
    }

    /// 设置 window, one PNG per tab (13-settings-1-通用 …). Leaves the remembered tab as it was.
    private static func captureSettings(store: WorkspaceStore, appearance: NSAppearance?, directory: URL) throws {
        let tabKey = "CutLoom.settings.selectedTab"
        let savedTab = UserDefaults.standard.object(forKey: tabKey)
        defer {
            if let savedTab { UserDefaults.standard.set(savedTab, forKey: tabKey) } else { UserDefaults.standard.removeObject(forKey: tabKey) }
        }
        let hooks = SettingsWindowController.Hooks(
            store: store, isMenuBarFollowersOn: { FollowerStatusItemController.isEnabled() }, setMenuBarFollowers: { _ in },
            trendColorsChanged: {}, openAccounts: {}, backup: {}, restore: {})
        let settings = SettingsWindowController(hooks: hooks)
        guard let window = settings.window else { return }
        window.appearance = appearance
        window.orderBack(nil)
        defer { window.close() }
        for (index, title) in SettingsWindowController.tabTitles.enumerated() {
            settings.showTab(index)
            window.contentView?.layoutSubtreeIfNeeded()
            try writeSnapshot(window, named: "13-settings-\(index + 1)-\(title)", in: directory)
        }
    }

}
