import AppKit
import Foundation

extension AppDelegate {
    /// 复盘 › 增长曲线, offline: what a fetch keeps, how a curve is read, the same-age median, the chart's axes, and
    /// the store writing samples through the normal save path.
    @MainActor
    static func checkWorkGrowth(root: URL) -> String? {
        let day: TimeInterval = 86_400, hour: TimeInterval = 3_600
        let t0 = Date(timeIntervalSince1970: 1_780_000_000)

        // What a fetch keeps: young videos only, one sample per few hours, a cap, and stale videos dropped.
        var history: [String: Any] = [:]
        history = WorkGrowthHistory.adding([("young", t0, ["views": 100]), ("old", t0.addingTimeInterval(-40 * day), ["views": 9]),
                                            ("undated", nil, ["views": 5]), ("empty", t0, [:])],
                                           at: t0.addingTimeInterval(6 * hour), to: history)
        guard Set(history.keys) == ["young"] else { return "work-growth: only young, dated videos with counts are sampled (\(history.keys.sorted()))" }
        history = WorkGrowthHistory.adding([("young", t0, ["views": 150])], at: t0.addingTimeInterval(7 * hour), to: history)
        history = WorkGrowthHistory.adding([("young", t0, ["views": 400])], at: t0.addingTimeInterval(30 * hour), to: history)
        let young = (history["young"] as? [Any] ?? []).compactMap(WorkGrowthSample.init)
        guard young.map({ $0.values["views"] }) == [150, 400] else {
            return "work-growth: a refresh within 3 hours replaces the last sample (\(young.map { $0.values }))"
        }
        var capped: [String: Any] = [:]
        for index in 0..<60 {
            capped = WorkGrowthHistory.adding([("busy", t0, ["views": index])], at: t0.addingTimeInterval(Double(index) * 4 * hour), to: capped)
        }
        let busy = (capped["busy"] as? [Any] ?? []).compactMap(WorkGrowthSample.init)
        guard busy.count == WorkGrowthHistory.maxSamples, busy.last?.values["views"] == 59, busy.allSatisfy({ $0.at.timeIntervalSince(t0) <= 30 * day }) else {
            return "work-growth: samples are capped and stop at 30 days (\(busy.count))"
        }
        let later = WorkGrowthHistory.adding([("fresh", t0.addingTimeInterval(200 * day), ["views": 1])], at: t0.addingTimeInterval(200 * day + hour), to: history)
        guard later["young"] == nil, later["fresh"] != nil else { return "work-growth: a video unsampled for 120 days is dropped" }

        // A curve: from 0 at publishing when first seen early, read between samples, nothing outside them.
        let samples = [WorkGrowthSample(at: t0.addingTimeInterval(day), values: ["views": 1_000, "likes": 50]),
                       WorkGrowthSample(at: t0.addingTimeInterval(3 * day), values: ["views": 3_000])]
        guard let curve = WorkGrowthCurve(samples: samples, publishedAt: t0, metric: "views"),
              curve.points.first == .init(age: 0, value: 0), curve.sampleCount == 2, curve.age == 3 * day,
              curve.value(at: 2 * day) == 2_000, curve.value(at: 12 * hour) == 500, curve.value(at: 4 * day) == nil else {
            return "work-growth: curve reading"
        }
        let lateStart = WorkGrowthCurve(samples: [WorkGrowthSample(at: t0.addingTimeInterval(10 * day), values: ["views": 9_000])],
                                        publishedAt: t0, metric: "views")
        guard lateStart?.points.count == 1, lateStart?.value(at: 2 * day) == nil,
              WorkGrowthCurve(samples: samples, publishedAt: nil, metric: "views") == nil,
              WorkGrowthCurve(samples: samples, publishedAt: t0, metric: "likes")?.sampleCount == 1 else {
            return "work-growth: a video first seen late has no early curve; no date, no curve"
        }

        // The same-age median needs three peers sampled at that age.
        func line(_ perDay: Double) -> WorkGrowthCurve {
            WorkGrowthCurve(points: [.init(age: 0, value: 0), .init(age: 5 * day, value: perDay * 5)])
        }
        let two = WorkGrowthComparison.make(for: curve, peers: [line(500), line(1_000)])
        let four = WorkGrowthComparison.make(for: curve, peers: [line(500), line(1_000), line(2_000), lateStart].compactMap { $0 })
        guard two.medianNow == nil, two.medianCurve.isEmpty, four.peersNow == 3, four.medianNow == 3_000,
              four.medianCurve.first?.value == 0, four.medianCurve.last?.age == 3 * day else {
            return "work-growth: same-age median (\(String(describing: four.medianNow)), \(four.peersNow))"
        }
        guard WorkGrowthComparison.ageText(5 * hour) == "发布 5 小时", WorkGrowthComparison.ageText(3 * day) == "发布 3 天",
              WorkGrowthChartView.niceCeiling(3_285) == 5_000, WorkGrowthChartView.niceCeiling(1_000) == 1_000,
              WorkGrowthChartView.niceCeiling(12) == 20,
              WorkGrowthChartView.ageTicks(4 * day) == [0, day, 2 * day, 3 * day, 4 * day],
              WorkGrowthChartView.ageTicks(30 * day).count <= 6, WorkGrowthChartView.ageTicks(20 * hour) == [0, 6 * hour, 12 * hour, 18 * hour] else {
            return "work-growth: labels and axes (\(WorkGrowthChartView.ageTicks(20 * hour)))"
        }

        // Through the store: each fetch adds a sample; hidden plays aren't stored as 0; a rebound account starts over.
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard let account = try? store.createAccount(brand: "growth", platform: "抖音", displayName: "growth fixture").get() else {
            return "work-growth: fixture account"
        }
        store.rawState["platformBindings"] = [account.id: ["id": "growth-uid", "platform": "抖音"]]
        let published = Date().addingTimeInterval(-3 * day)
        func fetch(_ views: Int, at offset: TimeInterval) {
            let work = FollowerWork(id: "g1", title: "增长", url: nil, publishedAt: published, views: views, likes: views / 10, comments: 1)
            _ = try? store.recordFollowerWorks(accountID: account.id, platform: "抖音", works: [work], observedAt: published.addingTimeInterval(offset))
        }
        fetch(800, at: 20 * hour)
        fetch(0, at: 44 * hour)   // 抖音 hiding plays: a 0, not a real count
        let stored = store.workGrowthSamples(accountID: account.id, workID: "g1")
        guard stored.count == 2, stored[0].values["views"] == 800, stored[1].values["views"] == nil, stored[1].values["likes"] == 0 else {
            return "work-growth: store samples (\(stored.map(\.values)))"
        }
        guard let work = store.allPublishedWorks().first(where: { $0.accountID == account.id && $0.workID == "g1" }),
              store.workGrowthCurves(accountID: account.id, metric: "views", works: [work])[work.id]?.sampleCount == 1,
              store.workGrowthStartedAt != nil else {
            return "work-growth: curves from the store"
        }
        store.rawState["platformBindings"] = [account.id: ["id": "growth-other", "platform": "抖音"]]
        fetch(50, at: 60 * hour)
        guard store.workGrowthSamples(accountID: account.id, workID: "g1").count == 1 else {
            return "work-growth: a rebound account's history starts over"
        }
        return nil
    }
}
