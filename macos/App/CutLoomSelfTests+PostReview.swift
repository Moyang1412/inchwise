import AppKit

extension AppDelegate {
    @MainActor
    static func checkPostReviewWorkflow(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "有样本", body: "原稿")
        guard let compared = store.selectedID else { return "post-review: no first item" }
        store.createItem(title: "零播放")
        guard let zero = store.selectedID else { return "post-review: no second item" }
        store.createItem(title: "缺快照")
        guard let missing = store.selectedID else { return "post-review: no third item" }
        let now = Date()
        let published = now.addingTimeInterval(-3 * 86_400)
        let dateFormatter = ISO8601DateFormatter()
        store.rawState["releases"] = [compared, zero, missing].map { id in
            ["id": "release:\(id)", "episodeId": id, "platform": "B站", "accountId": id == missing ? "other" : "channel",
             "publishedAt": dateFormatter.string(from: published)]
        }
        func snapshot(_ id: String, hours: Double, views: Int, kind: String = "cumulative", platform: String = "B站") -> [String: Any] {
            ["id": UUID().uuidString, "episodeId": id, "platform": platform, "metricKind": kind,
             "values": ["views": views], "observedAt": dateFormatter.string(from: published.addingTimeInterval(hours * 3600))]
        }
        store.rawState["metricSnapshots"] = [
            snapshot(compared, hours: 23, views: 50), snapshot(compared, hours: 30, views: 90),
            snapshot(compared, hours: 24, views: 700, kind: "delta"), snapshot(compared, hours: 24, views: 1000, platform: "抖音"),
            snapshot(zero, hours: 24, views: 0), snapshot(missing, hours: 31, views: 80),
        ]
        let rows = store.postReviewEntries(platform: "B站", accountID: nil, days: 7, now: now)
        guard rows.map(\.item.id) == [compared, zero, missing], rows.map(\.views) == [50, 0, nil],
              store.postReviewEntries(platform: "B站", accountID: "channel", days: 7, now: now).count == 2,
              store.postReviewEntries(platform: "B站", accountID: nil, days: 1, now: now).isEmpty else { return "post-review: cohort filter or ranking" }

        store.selectedID = compared
        let detail = InsightsRulesWorkspaceView(store: store)
        detail.reload()
        let before = store.metricsRows(for: compared).count
        detail.viewsField.stringValue = "120"
        detail.commitPendingEdits()
        guard store.metricsRows(for: compared).count == before, detail.metricDrafts[compared]?.values.contains("120") == true else {
            return "post-review: navigating away should save a draft, not a snapshot"
        }
        let approved = IngestVideoRecord(match: VideoMatchHint(episodeId: zero, platform: "B站"), metrics: [.init(intValues: ["likes": 4])])
        let unmatched = IngestVideoRecord(match: VideoMatchHint(episodeId: "not-in-workspace", platform: "B站"), metrics: [.init(intValues: ["likes": 100])])
        let report = store.applyVideoDataRecords([approved, unmatched], sourceName: "fixture.csv", defaultItemID: compared, previewTargets: [zero, nil])
        guard report.errors.isEmpty, report.matchedCount == 1, report.unmatchedCount == 1, report.snapshotsAdded == 1,
              store.metricsRows(for: compared).count == before else { return "post-review: import ignored the approved target list" }
        let duplicatedTitles: [[String: Any]] = [["id": compared, "title": "同名"], ["id": zero, "title": "同名"]]
        guard store.resolveEpisodeIndex(match: VideoMatchHint(title: "同名"), in: duplicatedTitles, defaultItemID: nil, requireUnique: true) == nil else {
            return "post-review: import should not choose a target among duplicate titles"
        }
        let historical = published.addingTimeInterval(24 * 3600)
        guard store.recordVideoMetric(itemID: compared, platform: "B站", intValues: ["views": 55], doubleValues: [:], observedAt: historical) == "已记录指标快照",
              store.postReviewEntries(platform: "B站", accountID: "channel", days: 7, now: now).first?.views == 55 else {
            return "post-review: writing a historical sample failed"
        }

        let beforeConclusion = store.items.count
        guard (try? store.savePostReviewConclusion(itemID: compared, evidence: "23 小时 50 播放", judgment: "仍需更多样本", nextStep: "测试首帧")) == true,
              store.items.count == beforeConclusion else { return "post-review: saving should not create a follow-up" }
        store.createItem(title: "后续", body: "测试首帧", sourceReviewItemID: compared)
        guard let followUp = store.selectedID else { return "post-review: follow-up not created" }
        let reopened = WorkspaceStore(rootOverride: root)
        guard reopened.postReviewSourceID(itemID: followUp) == compared,
              reopened.postReviewConclusion(itemID: compared)["nextStep"] == "测试首帧",
              reopened.items.first(where: { $0.id == compared })?.body == "原稿" else { return "post-review: conclusion or source link not persisted" }
        return nil
    }
}
