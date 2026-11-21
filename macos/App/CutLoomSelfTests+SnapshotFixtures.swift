import AppKit

/// Fixture captures for the native app CLI. The standalone quality probe uses only the shared verification code.
extension NativeVerification {
    static func dumpSnapshots(to directory: URL, rootOverride: URL?, capturePipeline: Bool = false) -> Int32 {
        NSApplication.shared.setActivationPolicy(.accessory)
        let store = WorkspaceStore(rootOverride: rootOverride)
        store.load()
        if ProcessInfo.processInfo.environment["CUTLOOM_SNAPSHOT_SEED_WORKS"] == "1" { seedDemoWorks(store) }
        let originalSelection = store.selectedID
        let pipelineItems: [PipelineStage: ContentItem]
        if capturePipeline {
            let pipeline = store.contentPipeline
            pipelineItems = Dictionary(grouping: store.items, by: { pipeline.stage(of: $0) }).compactMapValues(\.first)
            let missing = PipelineStage.allCases.filter { pipelineItems[$0] == nil }
            guard missing.isEmpty else {
                fputs("dump-snapshots: 缺少阶段样例 \(missing.map(\.title).joined(separator: "、"))\n", stderr)
                return 1
            }
        } else {
            pipelineItems = [:]
        }
        let writingItemID = pipelineItems[.script]?.id
            ?? store.items.first(where: { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.id
            ?? store.selectedID ?? store.items.first?.id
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
                store.selectedID = originalSelection
                let destination = tag == "light" ? directory : directory.appendingPathComponent(tag, isDirectory: true)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                window.appearance = NSAppearance(named: appearance)
                for capture in workspaceCaptures {
                    prepareWorkspace(capture.mode, showPostReviewDetail: capture.name == "insights-detail",
                                     inspectorCollapsed: capture.inspectorCollapsed, split: split, window: window, size: size)
                    if capture.mode == .studio {
                        split.detailController.studioView.scriptTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
                    }
                    try writeSnapshot(window, named: capture.filename, in: destination)
                }
                if capturePipeline && (tag == "light" || tag == "dark") {
                    let stageDirectory = destination.appendingPathComponent("pipeline", isDirectory: true)
                    try FileManager.default.createDirectory(at: stageDirectory, withIntermediateDirectories: true)
                    for stage in PipelineStage.allCases {
                        let mode = stage.workspaceMode
                        prepareWorkspace(mode, showPostReviewDetail: mode == .insights, inspectorCollapsed: true,
                                         split: split, window: window, size: size, itemID: pipelineItems[stage]?.id)
                        if mode == .studio {
                            split.detailController.studioView.scriptTextView.scrollRangeToVisible(NSRange(location: 0, length: 0))
                        }
                        try writeSnapshot(window, named: "\(stage.rawValue + 1)-\(stage.title)", in: stageDirectory)
                    }
                    prepareWorkspace(.studio, showPostReviewDetail: false, inspectorCollapsed: true,
                                     split: split, window: window, size: size, itemID: pipelineItems[.script]?.id)
                    split.toggleWritingFocus()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.08))
                    try writeSnapshot(window, named: "8-专注写作", in: stageDirectory)
                    split.exitWritingFocus()
                }
                if tag == "light" || tag == "dark" {
                    if AppFeatures.showsLegacyCreation {
                        try captureScheduleWeek(split: split, window: window, size: size, directory: destination)
                        try captureWritingGoal(itemID: writingItemID, split: split, window: window, size: size,
                                               directory: destination)
                    } else {
                        try captureSimplifiedExtras(split: split, window: window, size: size, directory: destination)
                    }
                    try captureFollowersPopover(store: store, window: window, directory: destination)
                    try captureAbout(store: store, appearance: window.appearance, directory: destination)
                    try captureSettings(store: store, appearance: window.appearance, directory: destination)
                    try captureLatestEpisodeSample(appearance: window.appearance, directory: destination)
                    try captureReviewTimelineSample(appearance: window.appearance, directory: destination)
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
            _ = try? store.recordFollowerWorks(accountID: account.id, platform: account.platform, works: works, observedAt: now.addingTimeInterval(-7_200))
        }
        // One earlier review, so 复盘 shows 「上一条…你写了下次要」 above the newest video's notes.
        let all = store.allPublishedWorks()
        if let newest = all.first, let older = all.first(where: { $0.accountID == newest.accountID && $0.id != newest.id }) {
            store.saveWorkReview(WorkReviewNote(shortcomings: "开头 8 秒才进主题", improvements: "第一句直接给结论，前 3 秒就让路线图出现"), workID: older.id)
        }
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
            prepareWorkspace(.insights, showPostReviewDetail: false, inspectorCollapsed: true, split: split, window: window, size: size)
            try writeSnapshot(window, named: "16-review-work", in: directory)
        }
        // The 评论区 of a work whose comments were pulled (a copy of real data has them; the demo data doesn't).
        let store = split.store
        if let work = store.allPublishedWorks().first(where: {
            WorkComments.load(root: store.appRoot, accountID: $0.accountID, workID: $0.workID)?.comments.isEmpty == false
        }) {
            split.detailController.openWorkReview(work.id)
            prepareWorkspace(.insights, showPostReviewDetail: false, inspectorCollapsed: true, split: split, window: window, size: size)
            let host = split.detailController.workReview.commentsHost
            host.scrollToVisible(NSRect(x: 0, y: 0, width: host.bounds.width, height: min(host.bounds.height, size.height - 120)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            try writeSnapshot(window, named: "16b-review-comments", in: directory)
        }
        prepareWorkspace(.inbox, showPostReviewDetail: false, inspectorCollapsed: true, split: split, window: window, size: size)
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

    private static func captureScheduleWeek(split: MainSplitViewController, window: NSWindow, size: NSSize,
                                    directory: URL) throws {
        prepareWorkspace(.schedule, showPostReviewDetail: false, inspectorCollapsed: true,
                         split: split, window: window, size: size)
        guard let schedule = visibleWorkspaceControls(split.detailController.view)
            .first(where: { $0 is SchedulePublishWorkspaceView }) as? SchedulePublishWorkspaceView else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "找不到排期页周视图"])
        }
        let previousMode = schedule.calendarView.displayMode
        schedule.setCalendarModeForTest(.week)
        defer { schedule.setCalendarModeForTest(previousMode) }
        try writeSnapshot(window, named: "09-schedule-week", in: directory)
    }

    private static func captureWritingGoal(itemID: String?, split: MainSplitViewController, window: NSWindow,
                                   size: NSSize, directory: URL) throws {
        guard let itemID else {
            print("SNAPSHOT SKIP 10-studio-focus-60s: 工作区无内容条目")
            return
        }

        let defaults = UserDefaults.standard
        let argumentDomain = UserDefaults.argumentDomain
        let previousArguments = defaults.volatileDomain(forName: argumentDomain)
        var snapshotArguments = previousArguments
        snapshotArguments[StudioWorkspaceView.durationTargetKey(itemID)] = 60
        defaults.setVolatileDomain(snapshotArguments, forName: argumentDomain)
        defer { defaults.setVolatileDomain(previousArguments, forName: argumentDomain) }

        prepareWorkspace(.studio, showPostReviewDetail: false, inspectorCollapsed: true,
                         split: split, window: window, size: size, itemID: itemID)
        split.toggleWritingFocus()
        defer { split.exitWritingFocus() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        let studio = split.detailController.studioView
        guard studio.isWritingFocused, studio.durationTargetSeconds == 60 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "无法启用专注写作或 60 秒目标"])
        }
        let start = NSRange(location: 0, length: 0)
        studio.scriptTextView.setSelectedRange(start)
        studio.scriptTextView.scrollRangeToVisible(start)
        try writeSnapshot(window, named: "10-studio-focus-60s", in: directory)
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
            trendColorsChanged: {}, showsTimeMarks: { true }, toggleTimeMarks: {}, calendarModeChanged: { _ in },
            typewriterChanged: {}, scriptFont: { _ in }, openAccounts: {}, backup: {}, restore: {})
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

    /// 最近一期 with sample numbers: the fixture workspace has nothing published, so the card would stay hidden there.
    private static func captureLatestEpisodeSample(appearance: NSAppearance?, directory: URL) throws {
        let card = LatestEpisodeCard()
        card.update(LatestEpisodeSummary(
            itemID: "sample", title: "为什么同一杯茶喝起来不一样", publishedDay: "2026-11-17", coverPath: nil,
            platforms: [.init(platform: "小红书", views: 18_400, likes: 612, comments: 88, shares: nil, saves: 240, url: nil),
                        .init(platform: "B站", views: 9_300, likes: 410, comments: 56, shares: 31, saves: nil, url: nil),
                        .init(platform: "抖音", views: 4_100, likes: 95, comments: 12, shares: 8, saves: nil, url: nil)],
            totalViews: 31_800, previousTotalViews: 25_600, followerGainOnPublishDay: 86))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 270), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "最近一期（示例数据）"
        window.appearance = appearance
        let host = NSView()
        PanelUI.pin(card, inside: host, insets: NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24))
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try writeSnapshot(window, named: "14-latest-episode-sample", in: directory)
    }

    /// 审片 timeline under a 42 s cut, with a 39 s script's beats and three notes (sample data; the fixture has no video).
    private static func captureReviewTimelineSample(appearance: NSAppearance?, directory: URL) throws {
        let strip = ReviewTimelineStrip()
        strip.duration = 42
        strip.playhead = 13
        strip.beats = ScriptBeat.beats(in: "很多人以为，选骑行路线只看距离。但真正决定这段路好不好骑的，是每个转弯前你还剩下多少选择。\n"
            + "选路线时，先看有没有连续的非机动车道，再看红绿灯和大型路口的位置。比起多骑五分钟，连过三个不好判断的大路口更容易让人中途改道。\n"
            + "出发前，把能停下来休息的地方也画在地图上。第一次去，就选一条哪怕中间下雨也能从容退出的路线。", wordsPerMinute: 240)
        strip.markers = [.init(seconds: 3, resolved: true, text: "开头字幕压住人脸"), .init(seconds: 18, resolved: false, text: "这里节奏拖"),
                         .init(seconds: 33, resolved: false, text: "地图特写太短")]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "审片时间轴（示例数据）"
        window.appearance = appearance
        let host = NSView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.heightAnchor.constraint(equalToConstant: ReviewTimelineStrip.height).isActive = true
        PanelUI.pin(strip, inside: host, insets: NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24))
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try writeSnapshot(window, named: "15-review-timeline-sample", in: directory)
    }
}
