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

        // The collect report says what was queued, and why a platform added nothing.
        let json = #"""
        {"modian":{"brand":"墨点实验室","followers":{"bilibili":{"accountId":"a","total":10,"queued":[{"date":"2026-11-20"},{"date":"2026-11-21"}]},
        "douyin":{"total":5,"skippedReason":"ambiguous_cutloom_account"},"xhs":{"status":"missing"},"youtube":{"error":"timeout"}},"metricProposals":[]}}
        """#
        guard let report = SidecarCollectReport.summary(from: "log line\n" + json),
              report.contains("2 天的粉丝数"), report.contains("抖音：积微里同平台有多个账号"),
              report.contains("小红书：没取到，可能没登录"), report.contains("YouTube：没取到（timeout）"),
              SidecarCollectReport.summary(from: #"{"m":{"brand":"莫扬","followers":{"xhs":{"status":"missing"}},"metricProposals":[]}}"#)?
                .hasPrefix("采集完成，但没有新数据进待审") == true,
              SidecarCollectReport.summary(from: "not json") == nil else {
            return "snapshot-conflicts: collect report misread the sidecar output"
        }
        return nil
    }
}
