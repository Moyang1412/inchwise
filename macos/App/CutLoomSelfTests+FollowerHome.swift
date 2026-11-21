import AppKit

extension AppDelegate {
    @MainActor
    static func checkFollowerHome(root: URL) -> String? {
        func views(in view: NSView) -> [NSView] {
            guard !view.isHidden else { return [] }
            return [view] + view.subviews.flatMap { views(in: $0) }
        }

        let suite = "CutLoom.FollowerHomeTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return "follower-home: defaults unavailable" }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(rootOverride: root)
        let first = AccountRecord(id: "follower-home-first", brand: "墨点实验室", platform: "B站", displayName: "墨点实验室")
        let empty = AccountRecord(id: "follower-home-empty", brand: "莫扬", platform: "抖音", displayName: "莫扬")
        store.accounts = [first, empty, AccountRecord(id: "follower-home-disabled", brand: "莫扬",
                                                       platform: "小红书", displayName: "莫扬", enabled: false)]
        let now = Date()
        let day = FollowerAPI.day(now)
        let prior = Calendar.current.date(byAdding: .day, value: -1, to: now).map(FollowerAPI.day) ?? ""
        store.accountSnapshots = [(prior, 10_000), (day, 10_100)].map { date, count in
            AccountSnapshotRecord(id: "test-\(date)", accountId: first.id, date: date, followers: count,
                                  source: "fixture", capturedAt: date)
        }
        store.rawState["platformBindings"] = [first.id: ["platform": first.platform, "id": "offline-fixture"]]

        let split = MainSplitViewController(store: store, persistLayout: false, layoutDefaults: defaults)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1400, height: 850))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        guard let today = views(in: split.detailController.view).first(where: { $0 is InboxDashboardView }) as? InboxDashboardView,
              let body = today.followerDashboard.superview as? NSStackView,
              body.arrangedSubviews.count >= 5,
              body.arrangedSubviews[1] === today.followerDashboard,
              body.arrangedSubviews[2] === today.insightsView,   // 数据解读 sits right under the charts it explains
              body.arrangedSubviews[3] === today.latestEpisode,
              body.arrangedSubviews[4] is InboxWeeklyRhythmView else { return "follower-home: section order" }

        let dashboard = today.followerDashboard
        let dashboardViews = views(in: dashboard)
        let cards = dashboardViews.filter { $0.identifier?.rawValue.hasPrefix("cutloom.today.follower-platform.") == true }
        guard Set(cards.compactMap { $0.identifier?.rawValue }) == ["cutloom.today.follower-platform.B站", "cutloom.today.follower-platform.抖音"],
              dashboardViews.compactMap({ $0 as? NSButton }).contains(where: { $0.title == "录入或连接账号" }),
              dashboardViews.compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "1.01 万" }),
              dashboard.visibleColumnCount == 4 else { return "follower-home: cards, mixed empty state or wide grid" }
        // The next round number: 10,100 is heading for 2 万.
        guard dashboard.milestoneForTest?.target == 20_000,
              dashboardViews.contains(where: { $0.identifier?.rawValue == "cutloom.today.follower-milestone" }) else {
            return "follower-home: the milestone line (\(String(describing: dashboard.milestoneForTest)))"
        }
        // One growth chart for every platform; each compact card says how much its platform moved in the range.
        let platformCards = dashboardViews.compactMap { $0 as? FollowerPlatformCard }
        guard platformCards.first(where: { $0.platform == "B站" })?.deltaText.hasSuffix("+100") == true,
              dashboard.growthChart.series.map(\.platform) == ["B站", "抖音"], !dashboard.insightText.isEmpty,
              dashboardViews.compactMap({ $0 as? FollowerTrendView }).isEmpty else {
            return "follower-home: one growth chart and compact platform cards (\(platformCards.map(\.deltaText)))"
        }
        // Besides growth, each card says what each account stands at now.
        let bili = platformCards.first(where: { $0.platform == "B站" })
        guard bili?.accountCountsForTest.count == 1, bili?.accountCountsForTest.first?.hasSuffix(" 10,100") == true else {
            return "follower-home: platform card should list each account's current followers (\(bili?.accountCountsForTest ?? []))"
        }

        window.setContentSize(NSSize(width: 1060, height: 750))
        window.contentView?.layoutSubtreeIfNeeded()
        guard dashboard.visibleColumnCount == 2,
              let period = dashboardViews.compactMap({ $0 as? NSSegmentedControl }).first(where: { $0.identifier?.rawValue == "cutloom.today.follower-period" }),
              period.selectedSegment == 1 else { return "follower-home: compact grid or default 30-day period" }
        period.selectedSegment = 0
        _ = period.sendAction(period.action, to: period.target)
        guard dashboard.growthChart.series.allSatisfy({ $0.points.count == 7 }) else {
            return "follower-home: 7-day selection did not update charts"
        }
        let reopened = InboxDashboardView(store: store, defaults: defaults)
        reopened.reload(now: now)
        guard views(in: reopened.followerDashboard).compactMap({ $0 as? NSSegmentedControl }).first(where: { $0.identifier?.rawValue == "cutloom.today.follower-period" })?.selectedSegment == 0 else {
            return "follower-home: period setting did not persist"
        }
        guard FollowerTrendAppearance.deltaColor(1, defaults: defaults) == .systemRed,
              FollowerTrendAppearance.deltaColor(-1, defaults: defaults) == .systemGreen else {
            return "follower-home: default gain/loss colors"
        }
        FollowerTrendAppearance.setGainsAreGreen(true, in: defaults)
        guard FollowerTrendAppearance.gainsAreGreen(in: defaults),
              FollowerTrendAppearance.deltaColor(1, defaults: defaults) == .systemGreen else {
            return "follower-home: inverse gain/loss colors"
        }
        defaults.set(WorkspaceMode.studio.rawValue, forKey: MainSplitViewController.LayoutKey.activeMode)
        guard split.startupWorkspaceMode() == .inbox, split.startupWorkspaceMode() == .studio else {
            return "follower-home: daily startup and same-day workspace restoration"
        }

        let firstCard = views(in: dashboard).first { $0.identifier?.rawValue == "cutloom.today.follower-platform.B站" }
        // 今天's platform card opens a peek (photo, followers, latest works); its 「在账号页查看」 opens 账号 on that account.
        guard firstCard?.accessibilityPerformPress() == true, dashboard.peek.platform == "B站",
              let peek = dashboard.peek.contentForTest, peek.accountIDs == [first.id] else {
            return "follower-home: card did not open the platform peek"
        }
        guard let open = views(in: peek).compactMap({ $0 as? NSButton }).first(where: { $0.title == "在账号页查看" }),
              open.performClickReturning(), split.activeMode == .accounts, store.selectedAccountID == first.id,
              !split.detailController.accountsView.isHidden else {
            return "follower-home: peek did not navigate to 账号 with the platform's account selected"
        }
        // Cards always open downward: a peek taller than the room below caps there and scrolls instead of flipping.
        let tall = PlatformPeekView(platform: "B站", store: store, defaults: defaults)
        let natural = tall.fittingSize
        let (capped, cappedSize) = PlatformPeekController.container(for: tall, room: 120)
        let (_, freeSize) = PlatformPeekController.container(for: PlatformPeekView(platform: "B站", store: store, defaults: defaults), room: 5_000)
        guard (natural.height <= PlatformPeekController.minimumHeight || (capped.view is NSScrollView && cappedSize.height == PlatformPeekController.minimumHeight)), freeSize.height == natural.height else {
            return "follower-home: a tall peek should cap to the room below and scroll (got \(cappedSize), natural \(natural))"
        }
        // Under each name: no 「B站 · 名字」 echo of what the header already says.
        if views(in: peek).compactMap({ $0 as? NSTextField }).contains(where: { !$0.isHidden && $0.stringValue.hasPrefix("B站 · ") }) {
            return "follower-home: the peek repeats 「B站 · 名字」 under the account name"
        }
        // 实时-ish: 今天 offers one manual fetch (one request per connected account) and says when each count was taken.
        let calendar = Calendar(identifier: .gregorian)
        let noon = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
        let morning = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 9, minute: 32)) ?? Date()
        let lastNight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 21, minute: 4)) ?? Date()
        let earlier = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 8)) ?? Date()
        guard dashboard.refreshButton.title == "刷新粉丝（1 次额度）", !dashboard.refreshButton.isHidden,
              FollowerFreshness.text(morning, now: noon, calendar: calendar) == "9:32",
              FollowerFreshness.text(lastNight, now: noon, calendar: calendar) == "昨天 21:04",
              FollowerFreshness.text(earlier, now: noon, calendar: calendar) == "11月3日" else {
            return "follower-home: 刷新粉丝 button or update times (\(dashboard.refreshButton.title))"
        }
        // 总量: the same chart plots each platform's follower count itself, on a fitted axis with round gridlines.
        dashboard.chartModeControl.selectedSegment = 1
        dashboard.changeChartMode()
        let chartTotals = dashboard.growthChart.plotted.first?.compactMap { $0 } ?? []
        let grid = dashboard.growthChart.gridValuesForTest
        dashboard.chartModeControl.selectedSegment = 0
        dashboard.changeChartMode()
        guard chartTotals.last == 10_100, !grid.isEmpty, grid.allSatisfy({ (9_000...11_000).contains($0) }),
              dashboard.growthChart.mode == .gain, dashboard.growthChart.plotted.first?.compactMap({ $0 }).last == 100 else {
            return "follower-home: 总量 mode should plot follower counts with gridlines (\(chartTotals.suffix(2)), grid \(grid))"
        }
        // 现在的粉丝: each account's newest count added up, even when one account wasn't fetched today (the same total
        // 账号 shows); the account behind is named. Deltas keep using complete days.
        let presets = AccountRecord.presetAccounts
        if presets.count >= 2 {
            func account(_ record: AccountRecord, _ date: String, _ count: Int) -> FollowerAccountTrend {
                let trend = FollowerTrend(points: [], dailyDeltas: [], perAccount: [], latestFollowers: count, latestDate: date, periodDelta: nil)
                return FollowerAccountTrend(account: record, trend: trend)
            }
            let mixed = FollowerTrend(points: [], dailyDeltas: [], perAccount: [account(presets[0], "2026-11-20", 32_080),
                                                                                 account(presets[1], "2026-11-19", 21_198)],
                                      latestFollowers: 53_248, latestDate: "2026-11-19", periodDelta: nil)
            guard mixed.currentFollowers == 53_278, mixed.laggingAccounts.map(\.account.id) == [presets[1].id] else {
                return "follower-home: current followers should add each account's newest count (\(mixed.currentFollowers ?? -1))"
            }
        }
        if let failure = checkTitleWrapLayoutSettles() { return failure }
        if let failure = checkCrashGuards() { return failure }
        if let failure = checkDataGuards() { return failure }
        if let failure = checkSnapshotConflicts() { return failure }
        if let failure = checkPlatformLogos() { return failure }
        if let failure = checkWorkComments() { return failure }
        if let failure = checkReviewRedesign() { return failure }
        // Two-line titles break near the middle and not through a common word.
        let titleFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let oneLine = ("地铁换乘为什么总要走很远" as NSString).size(withAttributes: [.font: titleFont]).width
        let wrapped = TitleWrap.balanced("地铁换乘为什么总要走很远", font: titleFont, width: oneLine * 0.9)
        let halves = wrapped.split(separator: "\n").map(String.init)
        guard halves.count == 2, !halves[0].hasSuffix("为什"), halves.allSatisfy({ $0.count >= 4 }),
              TitleWrap.balanced("一分钟讲清复利", font: titleFont, width: 400) == "一分钟讲清复利" else {
            return "follower-home: balanced title wrapping (\(wrapped))"
        }
        // Two or three accounts sit side by side (none hidden below the fold); four wrap into two rows of two.
        guard PlatformPeekView.columns(for: 1) == 1, PlatformPeekView.columns(for: 2) == 2, PlatformPeekView.columns(for: 3) == 3,
              PlatformPeekView.columns(for: 4) == 2, PlatformPeekView.width(forColumns: 2) > PlatformPeekView.width(forColumns: 1) else {
            return "follower-home: a platform's accounts should lay out in side-by-side columns"
        }
        print("follower-home: PASS (grid, empty platform, period, colors, startup, platform peek and 账号 navigation)")
        return nil
    }
}

private extension NSButton {
    func performClickReturning() -> Bool {
        guard let action, let target else { return false }
        return NSApp.sendAction(action, to: target, from: self)
    }
}
