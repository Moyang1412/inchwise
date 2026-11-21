import AppKit

extension AppDelegate {
    /// 化繁为简: four pages; 账号 shows each account's works, 排期 shows who posted what on which day, 复盘 plays the
    /// linked local cut and keeps 哪里不足 / 下次怎么改.
    @MainActor
    static func verifySimplifiedPages(root: URL) -> String? {
        let previous = AppFeatures.legacyOverride
        AppFeatures.legacyOverride = false
        defer { AppFeatures.legacyOverride = previous }
        guard AppFeatures.visibleModes == [.inbox, .schedule, .insights, .accounts] else { return "simplified: visible modes" }

        let suite = "CutLoom.SimplifiedTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return "simplified: defaults unavailable" }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(rootOverride: root)
        let first = AccountRecord(id: "simple-bili", brand: "墨点实验室", platform: "B站", displayName: "墨点实验室")
        let second = AccountRecord(id: "simple-douyin", brand: "墨点实验室", platform: "抖音", displayName: "墨点实验室")
        store.accounts = [first, second]
        store.rawState["platformBindings"] = [first.id: ["platform": "B站", "id": "offline-fixture"]]
        let now = Date()
        let calendar = Calendar.current
        let earlier = calendar.date(byAdding: .hour, value: -3, to: now) ?? now
        let older = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        do {
            try store.recordFollowerWorks(accountID: first.id, platform: "B站", works: [
                FollowerWork(id: "BV1new", title: "城市骑行路线怎么选", url: "https://www.bilibili.com/video/BV1new", publishedAt: earlier,
                             views: 12_300, likes: 860, comments: 42),
                FollowerWork(id: "BV1old", title: "电梯里的镜子有什么用", url: nil, publishedAt: older, views: 4_100, likes: 210, comments: 9),
            ], observedAt: now)
        } catch { return "simplified: seeding works failed \(error.localizedDescription)" }

        // Avatars: http CDN links are upgraded, and a bound account without a photo is fetched once per 30 days.
        guard FollowerAPI.allowedImageURL("http://i0.hdslb.com/bfs/face/a.jpg")?.absoluteString == "https://i0.hdslb.com/bfs/face/a.jpg",
              FollowerAPI.allowedImageURL("http://example.com/a.jpg") == nil else { return "simplified: avatar URL upgrade" }
        let worksPayload: [String: Any] = ["aweme_list": [["video": ["cover": ["url_list": ["https://p3.douyinpic.com/cover.jpeg"]]],
                                                          "author": ["avatar_thumb": ["url_list": ["https://p3.douyinpic.com/face.jpeg"]]]]]]
        let coversOnly: [String: Any] = ["items": [["thumbnails": [["url": "https://i.ytimg.com/vi/x/hq.jpg"]]]]]
        guard FollowerAPI.authorAvatar(worksPayload)?.lastPathComponent == "face.jpeg", FollowerAPI.authorAvatar(coversOnly) == nil else {
            return "simplified: works lists should give the author's photo, never a video cover"
        }
        let xhsProfile: [String: Any] = ["data": ["images": ["http://sns-avatar-qc.xhscdn.com/avatar/a.jpg"], "imageb": "https://ci.xiaohongshu.com/b.jpg"]]
        let ytVideos: [String: Any] = ["items": [["videoId": "yt1", "title": ["runs": [["text": "城市"], ["text": "骑行"]]]]]]
        guard FollowerAPI.rows(xhsProfile).lazy.compactMap(FollowerAPI.avatar).first?.scheme == "https",
              FollowerAPI.allowedImageURL("https://ci.xiaohongshu.com/b.jpg") != nil,
              FollowerAPI.workStats(ytVideos, platform: "YouTube").map(\.title) == ["城市骑行"] else {
            return "simplified: 小红书 photo lists / YouTube rich titles should parse"
        }
        let ref = Date(timeIntervalSince1970: 1_795_000_000)
        let dayGap = { (raw: Any) -> Int? in
            FollowerAPI.workDate(raw, now: ref).map { Int((ref.timeIntervalSince($0) / 86_400).rounded()) }
        }
        guard dayGap("3 天前") == 3, dayGap("3 days ago") == 3, dayGap("Streamed 2 weeks ago") == 14, dayGap("昨天") == 1,
              dayGap(["simpleText": "5 days ago"]) == 5, FollowerAPI.workDate("2026-11-12") != nil, dayGap("不是日期") == nil,
              FollowerLookup.bilibiliUID(in: "UID:602666692") == "602666692",
              FollowerLookup.bilibiliUID(in: "https://space.bilibili.com/602666692?spm=x") == "602666692",
              FollowerLookup.bilibiliUID(in: "墨点实验室") == nil,
              FollowerAPI.accountCandidates(["items": [["goto": "author", "param": "42", "title": "<em class=\"keyword\">墨点</em>实验室"]]],
                                            platform: "B站").first.map({ "\($0.id) \($0.name)" }) == "42 墨点实验室" else {
            return "simplified: relative publish dates, B站 UID input, B站 app search rows"
        }
        // 侧车 rows use 积微's names and find the sidecar's browser by name (莫扬Moyang ↔ 莫扬).
        let profiles = ["墨点实验室", "莫扬"]
        guard SidecarBridgeService.profile(for: "墨点实验室", in: profiles) == "墨点实验室",
              SidecarBridgeService.profile(for: "莫扬Moyang", in: profiles) == "莫扬",
              SidecarBridgeService.profile(for: "新账号", in: profiles) == nil else {
            return "simplified: sidecar brand ↔ profile matching"
        }
        let previousBackfill = FollowerRefreshCoordinator.avatarBackfillDefaults
        FollowerRefreshCoordinator.avatarBackfillDefaults = defaults
        defer { FollowerRefreshCoordinator.avatarBackfillDefaults = previousBackfill }
        let coordinator = FollowerRefreshCoordinator()
        guard coordinator.accountsNeedingAvatar(store: store).map(\.id) == [first.id] else {
            return "simplified: a bound account without a photo should be backfilled"
        }
        let backfillKey = "CutLoom.avatarBackfill.v\(FollowerRefreshCoordinator.avatarBackfillGeneration).\(store.snapshot.stateID).\(first.id)"
        defaults.set(now, forKey: backfillKey)
        guard coordinator.accountsNeedingAvatar(store: store).isEmpty,
              coordinator.accountsNeedingAvatar(store: store, now: now.addingTimeInterval(31 * 86_400)).count == 1 else {
            return "simplified: avatar backfill should wait 30 days between attempts"
        }

        let split = MainSplitViewController(store: store, persistLayout: false, layoutDefaults: defaults)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1400, height: 850))
        defer { window.close() }
        split.view.layoutSubtreeIfNeeded()
        guard split.sidebarController.numberOfRows(in: NSTableView()) == 4 else { return "simplified: sidebar should list 4 pages" }

        // 今天: a platform card can be hidden (and restored) without touching accounts or data.
        let day = FollowerAPI.day(now)
        store.accountSnapshots = [first, second].map {
            AccountSnapshotRecord(id: "simple-\($0.id)", accountId: $0.id, date: day, followers: 1_000, source: "fixture", capturedAt: day)
        }
        let hideDashboard = InboxFollowerDashboardView(store: store, defaults: defaults)
        hideDashboard.reload(endingOn: day)
        let shownBefore = hideDashboard.visiblePlatformsForTest
        hideDashboard.setPlatform("抖音", hidden: true)
        let shownHidden = hideDashboard.visiblePlatformsForTest
        hideDashboard.setPlatform("抖音", hidden: false)
        guard shownBefore == ["B站", "抖音"], shownHidden == ["B站"], hideDashboard.visiblePlatformsForTest == ["B站", "抖音"],
              store.accounts.count == 2 else {
            return "simplified: hiding a platform on 今天 (got \(shownBefore) → \(shownHidden))"
        }
        // A platform picked for the chart stays after the pointer leaves its card, and across a rebuild.
        hideDashboard.pinnedChartPlatform = "B站"
        let rebuilt = InboxFollowerDashboardView(store: store, defaults: defaults)
        rebuilt.reload(endingOn: day)
        guard hideDashboard.growthChart.highlightedPlatform == "B站", rebuilt.growthChart.highlightedPlatform == "B站",
              rebuilt.chartPlatformPopup.titleOfSelectedItem == "B站" else {
            return "simplified: the chart's picked platform didn't stay (\(String(describing: rebuilt.growthChart.highlightedPlatform)))"
        }
        rebuilt.pinnedChartPlatform = nil
        guard rebuilt.growthChart.highlightedPlatform == nil, rebuilt.chartPlatformPopup.titleOfSelectedItem == "全平台" else {
            return "simplified: picking 全平台 again didn't clear the chart's platform"
        }
        // 「全部账号 ▾」: one brand's accounts only, for the total and the cards; back to all of them.
        let other = AccountRecord(id: "simple-moyang", brand: "莫扬", platform: "B站", displayName: "莫扬")
        store.accounts.append(other)
        store.accountSnapshots.append(AccountSnapshotRecord(id: "simple-moyang-snap", accountId: other.id, date: day, followers: 500,
                                                            source: "fixture", capturedAt: day))
        defer { defaults.removeObject(forKey: InboxFollowerDashboardView.chartBrandKey) }
        let byBrand = InboxFollowerDashboardView(store: store, defaults: defaults)
        byBrand.reload(endingOn: day)
        let allCount = byBrand.rendered?.trend.currentFollowers
        defaults.set("莫扬", forKey: InboxFollowerDashboardView.chartBrandKey)
        byBrand.rendered = nil
        byBrand.reload(endingOn: day)
        guard byBrand.chartBrandPopup.itemTitles == ["全部账号", "墨点实验室", "莫扬"], !byBrand.chartBrandPopup.isHidden, allCount == 2_500,
              byBrand.chartBrandPopup.titleOfSelectedItem == "莫扬", byBrand.rendered?.trend.currentFollowers == 500,
              byBrand.visiblePlatformsForTest == ["B站"] else {
            return "simplified: picking one account on 今天 (all \(String(describing: allCount)), one \(String(describing: byBrand.rendered?.trend.currentFollowers)), \(byBrand.visiblePlatformsForTest))"
        }
        // One card left: no platform menu, so a kept platform can't strand the chart; the peek lists that brand only.
        defaults.set("B站", forKey: InboxFollowerDashboardView.chartPlatformKey)
        defer { defaults.removeObject(forKey: InboxFollowerDashboardView.chartPlatformKey) }
        byBrand.rendered = nil
        byBrand.reload(endingOn: day)
        guard byBrand.chartPlatformPopup.isHidden, byBrand.pinnedChartPlatform == nil, byBrand.growthChart.highlightedPlatform == nil,
              byBrand.peek.brand == "莫扬",
              PlatformPeekView(platform: "B站", store: store, defaults: defaults, brand: "莫扬").accountIDs == [other.id] else {
            return "simplified: one brand's 今天 with one card (pinned \(String(describing: byBrand.pinnedChartPlatform)), peek \(String(describing: byBrand.peek.brand)))"
        }
        store.accounts.removeAll { $0.id == other.id }
        store.accountSnapshots.removeAll { $0.accountId == other.id }
        byBrand.rendered = nil
        byBrand.reload(endingOn: day)
        guard byBrand.rendered?.trend.currentFollowers == 2_000, byBrand.chartBrandPopup.isHidden else {
            return "simplified: with one brand left, 今天 should show every account again"
        }
        // 全平台 starting inside the range says which platform had no data before.
        let chart = FollowerGrowthChart(defaults: defaults)
        let p = { (date: String, n: Int?) in FollowerTrendPoint(date: date, followers: n, missingAccountNames: []) }
        chart.update(series: [.init(platform: "B站", points: [p("2026-11-01", 10), p("2026-11-02", 11), p("2026-11-03", 12)]),
                              .init(platform: "抖音", points: [p("2026-11-01", nil), p("2026-11-02", 5), p("2026-11-03", 6)])],
                     dots: [], all: [p("2026-11-01", nil), p("2026-11-02", 16), p("2026-11-03", 18)])
        chart.mode = .total
        guard chart.lateStartNote == "11月2日前抖音没有数据，全平台从这天画起" else {
            return "simplified: late 全平台 note (\(chart.lateStartNote ?? "nil"))"
        }
        // A platform with only a gap before that day had data: it isn't named as having none.
        chart.update(series: [.init(platform: "B站", points: [p("2026-11-01", 10), p("2026-11-02", 11), p("2026-11-03", 12)]),
                              .init(platform: "抖音", points: [p("2026-11-01", nil), p("2026-11-02", nil), p("2026-11-03", 6)]),
                              .init(platform: "小红书", points: [p("2026-11-01", 3), p("2026-11-02", nil), p("2026-11-03", 4)])],
                     dots: [], all: [p("2026-11-01", nil), p("2026-11-02", nil), p("2026-11-03", 22)])
        guard chart.lateStartNote == "11月3日前有平台缺数据，全平台从这天画起" else {
            return "simplified: late 全平台 note with a gap (\(chart.lateStartNote ?? "nil"))"
        }
        chart.highlightedPlatform = "B站"
        guard chart.lateStartNote == nil else { return "simplified: a single platform's line needs no 全平台 note" }
        // The daily bars: every shown platform's change added up, or the hovered platform's alone.
        chart.update(series: [.init(platform: "B站", points: [p("2026-11-01", 10), p("2026-11-02", 11), p("2026-11-03", 14)], deltas: [nil, 1, 3]),
                              .init(platform: "抖音", points: [p("2026-11-01", nil), p("2026-11-02", 5), p("2026-11-03", 3)], deltas: [nil, nil, -2])],
                     dots: [], all: [p("2026-11-01", nil), p("2026-11-02", 16), p("2026-11-03", 17)])
        chart.mode = .gain
        chart.highlightedPlatform = nil
        let together = chart.barsForTest
        chart.highlightedPlatform = "抖音"
        guard together.values == [nil, 1, 1], together.missing[1] == ["抖音"], chart.barsForTest.values == [nil, nil, -2] else {
            return "simplified: daily bars (\(together.values), \(chart.barsForTest.values))"
        }
        // From the page itself: B站 has the day before, 抖音 doesn't — the sum names it; 总量's 全平台 bar follows its
        // line (every account, hidden platforms too), so it is unknown rather than B站's change alone.
        let yesterday = WorkspaceStore.shiftDateString(day, byDays: -1) ?? day
        store.accountSnapshots.append(AccountSnapshotRecord(id: "simple-bili-before", accountId: first.id, date: yesterday,
                                                            followers: 970, source: "fixture", capturedAt: yesterday))
        let barsPage = InboxFollowerDashboardView(store: store, defaults: defaults)
        barsPage.reload(endingOn: day)
        barsPage.pinnedChartPlatform = nil   // (B站 is still kept for the chart from the check above)
        barsPage.growthChart.mode = .gain
        let pageBars = barsPage.growthChart.barsForTest
        barsPage.setPlatform("抖音", hidden: true)
        barsPage.growthChart.mode = .total
        let totalBars = barsPage.growthChart.barsForTest
        barsPage.setPlatform("抖音", hidden: false)
        store.accountSnapshots.removeAll { $0.id == "simple-bili-before" }
        guard pageBars.values.last == 30, pageBars.missing.last == ["抖音"], totalBars.values.last == .some(nil) else {
            return "simplified: 今天's daily bars (\(pageBars.values.suffix(2)), 总量 \(totalBars.values.suffix(2)))"
        }

        // 今天: no creation pieces; 最近发布 lists the newest videos across accounts.
        split.switchMode(.inbox)
        let today = split.detailController.inboxView
        today.reload(now: now)
        guard today.legacyOnlyViews.allSatisfy(\.isHidden), !today.recentWorks.isHidden,
              today.recentWorks.rows.map(\.work.workID) == ["BV1new", "BV1old"] else {
            return "simplified: 今天 should hide creation pieces and list recent works (got \(today.recentWorks.rows.map(\.work.workID)))"
        }

        // 账号 › 作品
        store.selectedAccountID = first.id
        split.switchMode(.accounts)
        let accounts = split.detailController.accountsView
        accounts.reload()
        let rows = accounts.worksSection.rows
        guard !accounts.worksSection.isHidden, rows.map(\.work.workID) == ["BV1new", "BV1old"],
              rows.first?.work.views == 12_300 else {
            return "simplified: 账号 should list the account's works newest first (got \(rows.map(\.work.workID)))"
        }

        // A row opens it in 复盘.
        guard rows.first?.accessibilityPerformPress() == true, split.activeMode == .insights else {
            return "simplified: work row did not open 复盘"
        }
        let review = split.detailController.workReview
        let workID = "B站:BV1new"
        guard !review.isHidden, review.selectedWorkID == workID, review.titleLabel.stringValue == "城市骑行路线怎么选",
              review.listRows.count == 2 else {
            return "simplified: 复盘 did not show the selected work"
        }
        // Unlinked: a slim drop strip (not a black player with 更换 / 取消关联), so the notes stay in view.
        guard review.stage.isStripForTest, !review.stage.showsFileRowForTest, review.stage.hintTextForTest == "把本地成片拖到这里" else {
            return "simplified: an unlinked work should open on the drop strip"
        }
        review.step(1)
        let stepped = review.selectedWorkID
        review.step(-1)
        guard stepped == "B站:BV1old", review.selectedWorkID == workID else {
            return "simplified: ↑/↓ should step through the 复盘 list (got \(stepped ?? "nil"))"
        }
        if let failure = Self.checkWorkComparison() { return failure }

        // Notes save and mark the work as reviewed.
        review.shortcomingsEditor.text = "开头 8 秒才进主题"
        review.improvementsEditor.text = "第一句直接给结论"
        review.commitNotes()
        let saved = store.workReview(workID: workID)
        guard saved.shortcomings == "开头 8 秒才进主题", saved.improvements == "第一句直接给结论",
              store.publishedWork(id: workID)?.hasReview == true else {
            return "simplified: 复盘 notes were not saved"
        }
        // The row's ring fills in and both notes tick step 3; two videos are too few to compare, so the card says so.
        guard review.listRows.first(where: { $0.work.id == workID })?.isReviewedMarkForTest == true,
              review.stepsView.states == [.done, .todo, .done], review.verdictForTest?.badge == "样本还少" else {
            return "simplified: 复盘 row mark, steps or verdict after saving (\(review.stepsView.states))"
        }
        // That save made it reviewed: the check draws itself, on whichever row the following reload leaves.
        review.reload()
        guard Motion.reduced || review.listRows.first(where: { $0.work.id == workID })?.isCelebratingForTest == true else {
            return "simplified: the just-reviewed row should draw its check, also after the reload"
        }
        // The earlier video's 下次怎么改 shows above this one's notes.
        guard review.previousCallout.isHidden else { return "simplified: no earlier review, so no callout" }
        store.saveWorkReview(WorkReviewNote(improvements: "先压低背景音乐"), workID: "B站:BV1old")
        review.renderDetail()
        guard !review.previousCallout.isHidden, review.previousImprovement(before: store.publishedWork(id: workID)!)?.text == "先压低背景音乐" else {
            return "simplified: 复盘 should show what the previous review said to change"
        }
        // A restored backup changes this work's notes underneath: the untouched editors follow, and opening another
        // work must not write the old text back.
        var restored = store.workReview(workID: workID)
        restored.shortcomings = "备份里的不足"
        store.saveWorkReview(restored, workID: workID)
        review.renderDetail()
        review.commitNotes()
        guard review.shortcomingsEditor.text == "备份里的不足", store.workReview(workID: workID).shortcomings == "备份里的不足" else {
            return "simplified: a restored note was overwritten by the editor's old text"
        }
        restored.shortcomings = "开头 8 秒才进主题"
        store.saveWorkReview(restored, workID: workID)
        review.renderDetail()

        // Linking a local cut plays it; a moved file says so instead of a blank player.
        let cut = root.appendingPathComponent("cut.mp4")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: cut.path, contents: Data())
        review.linkVideo(cut)
        guard store.workReview(workID: workID).localVideoPath == cut.path, review.stage.isPlayingVideoForTest else {
            return "simplified: linking a local video did not load the player"
        }
        review.linkVideo(root.appendingPathComponent("moved.mp4"))
        guard !review.stage.isPlayingVideoForTest, review.stage.hintTextForTest.contains("找不到") else {
            return "simplified: a missing local video should say it can't be found"
        }
        review.linkVideo(nil)
        guard store.workReview(workID: workID).localVideoPath == nil, store.workReview(workID: workID).shortcomings == "开头 8 秒才进主题" else {
            return "simplified: unlinking the video must keep the notes"
        }

        // 排期 › who posted what.
        split.switchMode(.schedule)
        let calendarView = split.detailController.publishCalendar
        guard split.detailController.backdrop.mode == .schedule else {
            return "simplified: the page glow should follow the page (排期)"
        }
        guard !calendarView.isHidden, calendarView.grid.entryCountForTest >= 2 else {
            return "simplified: 排期 should show the published works (got \(calendarView.grid.entryCountForTest))"
        }
        calendarView.selectDay(FollowerAPI.day(earlier))
        // Shortly after midnight both seeded works share a day, so look the row up instead of assuming it's first.
        guard let dayRow = calendarView.dayRows.compactMap({ $0 as? PublishedWorkRow }).first(where: { $0.work.workID == "BV1new" }) else {
            return "simplified: 排期 day panel should list that day's works"
        }
        // Arrow keys walk the days and turn the month; an empty day finds the nearest days with videos.
        let shownMonth = calendarView.month
        calendarView.moveSelection(by: -45)
        guard calendarView.month < shownMonth, calendarView.nearestDays(around: calendarView.selectedDay).next != nil else {
            return "simplified: 排期 moving 45 days back should turn the month and still find the next publish day"
        }
        calendarView.goTo(day: FollowerAPI.day(earlier))
        guard dayRow.accessibilityPerformPress(), split.activeMode == .insights, review.selectedWorkID == workID else {
            return "simplified: 排期 entry did not open 复盘"
        }
        guard split.listItem.isCollapsed, split.inspectorItem.isCollapsed else {
            return "simplified: item list and inspector should stay closed"
        }
        print("simplified-pages: PASS (4 pages, 账号 works, 复盘 notes + local video, 排期 calendar)")
        return nil
    }

    /// 复盘's numbers against the account: rank, plays vs the median, and per-play rates vs the median rate.
    static func checkWorkComparison() -> String? {
        func work(_ id: String, account: String = "a", views: Int, likes: Int) -> PublishedWork {
            PublishedWork(accountID: account, brand: "b", platform: "B站", workID: id, title: id, url: nil, publishedAt: nil,
                          coverFileURL: nil, views: views, likes: likes, comments: nil, shares: nil, collects: nil, viewsDelta: nil,
                          fetchedAt: nil, linkedItemID: nil, hasReview: false)
        }
        let target = work("t", views: 3_000, likes: 300)
        let all = [target, work("p1", views: 1_000, likes: 50), work("p2", views: 2_000, likes: 100), work("p3", views: 4_000, likes: 200),
                   work("other", account: "z", views: 99_000, likes: 1)]
        let comparison = WorkComparison.make(for: target, among: all)
        guard comparison.peerCount == 3, comparison.rank == 2, comparison.medianCount == 2_000,
              comparison.viewsLine(3_000)?.text == "4 条里第 2 · 比平常高 50%", comparison.viewsLine(3_000)?.tone == 1,
              comparison.rateLine("赞")?.text == "赞播比 10.0% · 平常 5.0%",
              WorkComparison.versus(102, 100).text == "持平", WorkComparison.versus(250, 100).text == "2.5 倍" else {
            return "simplified: 复盘 comparison (got \(comparison.viewsLine(3_000)?.text ?? "nil"), \(comparison.rateLine("赞")?.text ?? "nil"))"
        }
        guard WorkComparison.make(for: target, among: Array(all.prefix(3))).viewsLine(3_000) == nil else {
            return "simplified: fewer than 3 other videos should not be compared"
        }
        return nil
    }
}
