import Foundation

extension AppDelegate {
    /// TikHub writes a day straight in; the 浏览器助手 queues it for review. Neither may quietly undo the other.
    @MainActor
    static func checkSnapshotConflicts() -> String? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-conflicts-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceStore(rootOverride: root)
        guard case .success(let account) = store.createAccount(brand: "冲突测试", platform: "抖音", displayName: "冲突测试") else {
            return "snapshot-conflicts: account fixture failed"
        }
        let id = account.id
        func day(_ date: String) -> [AccountSnapshotRecord] { store.accountSnapshots.filter { $0.accountId == id && $0.date == date } }

        // A 0 from an automatic source, for an account that has followers, waits in review instead of replacing them.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-19", followers: 5_000, source: "api:TikHub")
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-20", followers: 0, source: "api:TikHub")
        guard day("2026-11-20").first?.status == "pending", store.accountSnapshots.contains(where: { $0.followers == 5_000 && $0.status == "active" }) else {
            return "snapshot-conflicts: a 0 from TikHub went live over a real count (\(day("2026-11-20")))"
        }
        // …but typing 0 by hand is taken as meant.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-18", followers: 0, source: "manual")
        guard day("2026-11-18").first?.status == "active" else { return "snapshot-conflicts: a manual 0 was held back" }

        // Collecting twice on one day leaves one capture waiting, the newer one.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-17", followers: 4_900, source: "agent:maitian-chrome")
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-17", followers: 4_910, source: "agent:maitian-chrome")
        let waiting = day("2026-11-17").filter { $0.status == "pending" }
        guard waiting.count == 1, waiting.first?.followers == 4_910 else {
            return "snapshot-conflicts: one day was queued twice (\(waiting.map(\.followers)))"
        }

        // Approving a capture older than the day's live count declines it and keeps the newer number.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-21", followers: 5_100, source: "agent:maitian-chrome",
                                        capturedAt: "2026-11-21T08:00:00Z")
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-21", followers: 5_150, source: "api:TikHub",
                                        capturedAt: "2026-11-21T12:00:00.250Z")
        guard let stale = day("2026-11-21").first(where: { $0.status == "pending" }) else {
            return "snapshot-conflicts: the browser capture should still be waiting"
        }
        guard case .success(0) = store.approvePendingAccountSnapshots(ids: [stale.id]) else {
            return "snapshot-conflicts: approving a stale capture should apply nothing"
        }
        let after = day("2026-11-21")
        guard after.first(where: { $0.status == "active" })?.followers == 5_150,
              after.first(where: { $0.id == stale.id })?.status == "rejected",
              store.pendingAccountSnapshots.allSatisfy({ $0.id != stale.id }) else {
            return "snapshot-conflicts: a stale capture replaced a newer count (\(after))"
        }
        // A capture newer than the live count is still approved.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-21", followers: 5_160, source: "agent:maitian-chrome",
                                        capturedAt: "2026-11-21T13:00:00Z")
        guard let fresh = store.pendingAccountSnapshots.first(where: { $0.accountId == id && $0.date == "2026-11-21" }),
              case .success(1) = store.approvePendingAccountSnapshots(ids: [fresh.id]),
              day("2026-11-21").first(where: { $0.status == "active" })?.followers == 5_160 else {
            return "snapshot-conflicts: a newer capture could not be approved"
        }

        // The day's TikHub refresh (the 今天 button, the daily refresh) follows the same 0 rule.
        var report = AccountRefreshReport<Int>()
        report.succeeded[id] = 0
        do { try store.commitFollowerRefresh(report, day: "2026-11-22") } catch { return "snapshot-conflicts: refresh commit threw \(error)" }
        guard day("2026-11-22").first?.status == "pending" else {
            return "snapshot-conflicts: a 0 from the TikHub refresh went live (\(day("2026-11-22")))"
        }
        // A 0 before the account's first real count is its early history, not a logged-out page.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-10-01", followers: 0, source: "api:TikHub")
        guard day("2026-10-01").first?.status == "active" else { return "snapshot-conflicts: an early-history 0 was held back" }

        // The same count captured earlier still doesn't wind the day back to the older capture.
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-23", followers: 5_200, source: "agent:maitian-chrome",
                                        capturedAt: "2026-11-23T08:00:00Z")
        _ = store.recordAccountSnapshot(accountId: id, date: "2026-11-23", followers: 5_200, views: 90, source: "api:TikHub",
                                        capturedAt: "2026-11-23T12:00:00Z")
        if let same = day("2026-11-23").first(where: { $0.status == "pending" }) {
            guard case .success(0) = store.approvePendingAccountSnapshots(ids: [same.id]),
                  day("2026-11-23").first(where: { $0.status == "active" })?.capturedAt == "2026-11-23T12:00:00Z" else {
                return "snapshot-conflicts: an older capture with the same count replaced the newer one"
            }
        } else {
            return "snapshot-conflicts: the same-count capture should be waiting"
        }

        // Metric rows compare by time, not text: 「…00.250Z」 is later than 「…00Z」.
        guard CohortReviewEngine.isAtLeastAsNew(["observedAt": "2026-11-21T10:00:00.250Z"], than: ["observedAt": "2026-11-21T10:00:00Z"]),
              !CohortReviewEngine.isAtLeastAsNew(["observedAt": "2026-11-21T17:00:00+08:00"], than: ["observedAt": "2026-11-21T10:00:00Z"]),
              CohortReviewEngine.dayKey(["observedAt": "2026-11-22T07:00:00+08:00"]) == "2026-11-21" else {
            return "snapshot-conflicts: metric times are compared as text"
        }

        // The collect report says what took effect, what waits, and why a platform added nothing.
        let json = #"""
        {"modian":{"brand":"墨点实验室","followers":{"bilibili":{"accountId":"a","total":10,"queued":[{"date":"2026-11-20","status":"active"},{"date":"2026-11-21","status":"active"},{"date":"2026-11-19","status":"pending"},{"date":"2026-11-18","status":"kept"}]},
        "douyin":{"total":5,"skippedReason":"ambiguous_cutloom_account"},"xhs":{"status":"missing"},"youtube":{"error":"timeout"}},"metricProposals":[]}}
        """#
        guard let report = SidecarCollectReport.summary(from: "log line\n" + json),
              report.contains("2 天的粉丝数已更新，「今天」和曲线已同步"), report.contains("1 天和你手填的数不同"),
              report.contains("抖音：积微里同平台有多个账号"),
              report.contains("小红书：没取到，可能没登录"), report.contains("YouTube：没取到（timeout）"),
              SidecarCollectReport.summary(from: #"{"m":{"brand":"莫扬","followers":{"xhs":{"status":"missing"}},"metricProposals":[]}}"#)?
                .hasPrefix("采集完成，但没有读到新数据") == true,
              SidecarCollectReport.summary(from: #"{"m":{"brand":"b","followers":{"bilibili":{"queued":[{"status":"kept"}]}}}}"#)?
                .hasPrefix("采集完成，粉丝数和已有的一样") == true,
              SidecarCollectReport.summary(from: "not json") == nil else {
            return "snapshot-conflicts: collect report misread the sidecar output"
        }
        if let failure = checkBrowserCaptures() { return failure }
        return nil
    }

    /// 浏览器助手 counts take effect at once, but never go over a typed-in day, never rewrite a past day (except
    /// TikHub's rounded YouTube count), and never undo a later count.
    @MainActor
    private static func checkBrowserCaptures() -> String? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-browser-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "浏览器采集")
        guard let account = store.accounts.first?.id else { return "browser-captures: no account" }
        let today = FollowerAPI.day()
        let past = FollowerAPI.day(Date().addingTimeInterval(-3 * 86_400))
        let typed = FollowerAPI.day(Date().addingTimeInterval(-5 * 86_400))
        let now = ISO8601DateFormatter().string(from: Date())
        let earlier = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3_600))
        func add(_ day: String, _ followers: Int, _ source: String, at: String = now) -> AccountSnapshotRecord? {
            if case .success(let row) = store.recordAccountSnapshot(accountId: account, date: day, followers: followers, source: source, capturedAt: at) { return row }
            return nil
        }
        func active(_ day: String) -> AccountSnapshotRecord? {
            store.accountSnapshots.first { $0.accountId == account && $0.date == day && $0.status == AccountSnapshotStatus.active.rawValue }
        }
        _ = add(past, 900, "api:TikHub", at: earlier)
        _ = add(typed, 800, "manual", at: earlier)
        let fresh = add(today, 1_000, "browser:modian")
        _ = add(past, 950, "browser:modian")
        let waiting = add(typed, 810, "browser:modian")
        let same = add(typed, 800, "browser:modian")
        let gap = add(FollowerAPI.day(Date().addingTimeInterval(-9 * 86_400)), 700, "browser:modian")
        let read = FollowerAPI.day(Date().addingTimeInterval(-7 * 86_400))
        _ = add(read, 600, "browser:modian", at: earlier)
        _ = add(read, 610, "browser:modian")
        _ = add(today, 990, "browser:modian", at: earlier)
        // YouTube's public count is rounded: Studio's exact one replaces TikHub's on a past day.
        guard case .success(let youtube) = store.createAccount(brand: "浏览器采集", platform: "YouTube", displayName: "频道") else {
            return "browser-captures: no YouTube account"
        }
        let ytDay = FollowerAPI.day(Date().addingTimeInterval(-2 * 86_400))
        _ = store.recordAccountSnapshot(accountId: youtube.id, date: ytDay, followers: 2_840, source: "api:TikHub", capturedAt: earlier)
        _ = store.recordAccountSnapshot(accountId: youtube.id, date: ytDay, followers: 2_848, source: "browser:moyang", capturedAt: now)
        let ytActive = store.accountSnapshots.first { $0.accountId == youtube.id && $0.date == ytDay && $0.status == AccountSnapshotStatus.active.rawValue }
        guard ytActive?.followers == 2_848 else { return "browser-captures: YouTube's rounded TikHub count stayed (\(String(describing: ytActive?.followers)))" }
        guard fresh?.status == "active", active(today)?.followers == 1_000,
              active(past)?.followers == 900, active(past)?.source == "api:TikHub", active(read)?.followers == 600,
              waiting?.status == "pending", active(typed)?.followers == 800, same?.source == "manual",
              gap?.status == "active",
              PanelUI.displayDataSource("browser:modian") == "浏览器助手" else {
            return "browser-captures: rules (today \(String(describing: active(today)?.followers)), past \(String(describing: active(past)?.followers)), typed \(String(describing: waiting?.status)))"
        }
        // The browser agreeing with the typed-in count settles the day: its earlier, differing count leaves 待审.
        guard !store.accountSnapshots.contains(where: { $0.accountId == account && $0.date == typed && $0.status == AccountSnapshotStatus.pending.rawValue }) else {
            return "browser-captures: a stale browser count stayed in 待审 after the browser read the typed-in one"
        }
        // Only TikHub's YouTube reading is the rounded one; another source's past day stays.
        let ytOther = FollowerAPI.day(Date().addingTimeInterval(-4 * 86_400))
        _ = store.recordAccountSnapshot(accountId: youtube.id, date: ytOther, followers: 2_830, source: "api:Other", capturedAt: earlier)
        _ = store.recordAccountSnapshot(accountId: youtube.id, date: ytOther, followers: 2_836, source: "browser:moyang", capturedAt: now)
        guard store.accountSnapshots.first(where: { $0.accountId == youtube.id && $0.date == ytOther && $0.status == "active" })?.followers == 2_830 else {
            return "browser-captures: a non-TikHub past YouTube day was rewritten"
        }
        // A browser count sent as an agent payload (inbox/accounts) obeys the same rules: the typed-in day stays.
        _ = store.ingestAccountAgentItems([AccountAgentPayloadItem(accountId: account, date: typed, followers: 777, views: nil, likes: nil,
                                                                   works: nil, source: "browser:modian", submittedAt: now),
                                           AccountAgentPayloadItem(accountId: account, date: past, followers: 955, views: nil, likes: nil,
                                                                   works: nil, source: "browser:modian", submittedAt: now)])
        guard active(typed)?.followers == 800, active(typed)?.source == "manual", active(past)?.followers == 900,
              store.accountSnapshots.contains(where: { $0.accountId == account && $0.date == typed && $0.followers == 777 && $0.status == "pending" }) else {
            return "browser-captures: an ingested browser count went over a typed-in or past day (typed \(String(describing: active(typed)?.followers)), past \(String(describing: active(past)?.followers)))"
        }
        // The collect report names a missing history and a brand left out; 今天 shows those even when counts landed.
        let partial = #"{"modian":{"brand":"modian","followers":{"youtube":{"queued":[{"date":"2026-11-20","followers":5,"status":"active"}],"historyError":"数据分析没有加载出来"}}},"moyang":{"brand":"moyang","skipped":"和另一个浏览器对上了"}}"#
        let summary = SidecarCollectReport.summary(from: partial) ?? ""
        guard summary.hasPrefix("采集完成：1 天"), summary.contains("modian · YouTube：今天的数读到了，历史曲线没取到（数据分析没有加载出来）"),
              summary.contains("moyang：和另一个浏览器对上了"),
              InboxFollowerDashboardView.refreshProblem(summary)?.hasPrefix("modian · YouTube") == true,
              InboxFollowerDashboardView.refreshProblem("采集完成：3 天的粉丝数已更新") == nil else {
            return "browser-captures: partial collect report (\(summary))"
        }
        print("browser-captures: PASS (today takes effect, gaps filled, YouTube's rounded TikHub count replaced, past and typed-in days kept, later count stays, stale 待审 dropped, ingest obeys the same rules, partial report)")
        return nil
    }
}
