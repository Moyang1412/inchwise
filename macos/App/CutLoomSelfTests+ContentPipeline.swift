import Foundation

extension AppDelegate {
    @MainActor
    static func verifyContentPipeline(root: URL) -> String? {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let formatter = ISO8601DateFormatter()
        let old = formatter.string(from: now.addingTimeInterval(-9 * 86_400))
        let recent = formatter.string(from: now.addingTimeInterval(-86_400))
        let future = formatter.string(from: now.addingTimeInterval(86_400))
        let boundary = formatter.string(from: now.addingTimeInterval(-3 * 86_400))
        let text = String(repeating: "这是一段已写好的口播稿。", count: 3)
        let rows: [[String: Any]] = [
            ["id": "idea", "body": " \n ", "createdAt": old],
            ["id": "script", "body": "已经开写"],
            ["id": "media", "body": text, "coreHook": "开场"],
            ["id": "review", "reviewNotes": [
                ["id": "n1", "note": "请检查收音", "createdAt": old],
                ["id": "n2", "note": "缩短停顿", "createdAt": old],
            ]],
            ["id": "scheduled", "scheduledAt": future],
            ["id": "published"],
            ["id": "retro"],
            ["id": "ready", "status": "ready"],
            ["id": "linked"],
            ["id": "old-published"],
            ["id": "legacy", "status": "published", "scheduledAt": future],
            ["id": "conclusion", "postReviewConclusion": ["judgment": "钩子带来了更多观看"]],
            ["id": "boundary"],
        ]
        let releases: [[String: Any]] = [
            ["episodeId": "published", "status": "published", "publishedAt": recent],
            ["episodeId": "retro", "status": "published", "publishedAt": recent],
            ["episodeId": "old-published", "status": "published", "publishedAt": old],
            ["episodeId": "conclusion", "status": "published", "publishedAt": recent],
            ["episodeId": "boundary", "status": "published", "publishedAt": boundary],
            ["episodeId": "scheduled", "status": "planned", "platform": "B站", "scheduledAt": future],
        ]
        let state: [String: Any] = [
            "items": rows,
            "episodes": [["id": "review", "updatedAt": old]],
            "releases": releases,
            "assets": [
                ["episodeId": "linked", "role": "video", "createdAt": recent],
                ["episodeId": "idea", "role": "image", "createdAt": recent],
            ],
            "metricSnapshots": [
                ["episodeId": "retro", "values": ["views": 200]],
                ["episodeId": "published", "status": "pending", "values": ["views": 200]],
            ],
        ]
        let items = rows.map(ContentItem.init(raw:))
        let pipeline = ContentPipeline(items: items, state: state)
        guard Array(items.prefix(7)).map({ pipeline.stage(of: $0) }) == PipelineStage.allCases else {
            return "F1 seven-stage fixtures"
        }

        let expected: [(WorkspaceMode, String)] = [
            (.studio, "写前 5 秒钩子"), (.studio, "写前 5 秒钩子"), (.review, "关联成片"),
            (.review, "处理 2 条批注"), (.schedule, "按排期发布"), (.insights, "发布后第 3 天，录一次数据"),
            (.insights, "写下复盘结论"), (.schedule, "选一个发布时间"), (.review, "完成审片"),
            (.insights, "录一次数据"), (.insights, "录一次数据"), (.insights, "发布后第 3 天，录一次数据"),
        ]
        for (item, expected) in zip(items, expected) {
            let action = pipeline.nextAction(for: item, now: now)
            guard action.workspaceMode == expected.0, action.title == expected.1 else {
                return "F1 unexpected action for \(item.id): \(action.title) → \(action.mode)"
            }
        }
        guard pipeline.stage(of: items[10]) == .published, pipeline.stage(of: items[11]) == .retro,
              pipeline.stalledDays(items[0], now: now) == 9,
              pipeline.stalledDays(items[1], now: now) == nil,
              pipeline.stalledDays(items[3], now: now) == 9,
              pipeline.stalledDays(items[4], now: now) == nil,
              pipeline.attentionCount(for: .studio, now: now) == 2,
              pipeline.attentionCount(for: .review, now: now) == 2,
              pipeline.attentionCount(for: .schedule, now: now) == 1,
              pipeline.attentionCount(for: .insights, now: now) == 1,
              pipeline.attentionCount(for: .insights, now: now.addingTimeInterval(1)) == 2 else {
            return "F1 evidence, stalled dates or attention counts"
        }

        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "缓存测试")
        guard let item = store.selectedItem, store.contentPipeline.stage(of: item) == .idea else { return "F1 cache initialization" }
        let cachedRevision = store.pipelineCache?.revision
        _ = store.contentPipeline
        guard store.pipelineCache?.revision == cachedRevision,
              store.bindPublishedRelease(itemID: item.id, platform: "B站", platformPostId: "BV1test", url: nil, publishedAt: old).hasPrefix("已绑定"),
              store.contentPipeline.stage(of: item) == .published,
              store.pipelineCache?.revision != cachedRevision else { return "F1 release-only cache invalidation" }

        var largeRows: [[String: Any]] = []
        var episodes: [[String: Any]] = []
        var largeReleases: [[String: Any]] = []
        var metrics: [[String: Any]] = []
        for index in 0..<5_000 {
            let stage = index % 7
            var row = rows[stage]
            let id = "bulk-\(index)"
            row["id"] = id
            largeRows.append(row)
            episodes.append(["id": id, "updatedAt": formatter.string(from: now.addingTimeInterval(-Double(index)))])
            if stage == 5 || stage == 6 {
                largeReleases.append(["episodeId": id, "status": "published", "publishedAt": recent])
            }
            if stage == 6 { metrics.append(["episodeId": id, "values": ["views": index]]) }
        }
        let largeItems = largeRows.map(ContentItem.init(raw:))
        let largeState: [String: Any] = ["items": largeRows, "episodes": episodes, "releases": largeReleases, "metricSnapshots": metrics]
        let started = DispatchTime.now().uptimeNanoseconds
        let bulk = ContentPipeline(items: largeItems, state: largeState)
        let actions = largeItems.map { bulk.nextAction(for: $0, now: now).kind }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        guard actions.count == 5_000, actions.first == .writeHook, actions[6] == .writeConclusion, ms < 30 else {
            return String(format: "F1 5,000 items took %.2f ms (budget <30 ms)", ms)
        }
        print(String(format: "content-pipeline-5000: PASS (%.2f ms)", ms))
        return nil
    }
}
