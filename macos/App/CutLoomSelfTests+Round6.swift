import Foundation

private struct Round6Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func requireRound6(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Round6Failure(message: message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound6(root: URL) throws {
        try checkRound6Works(root: root.appendingPathComponent("works"))
        try checkRound6Rename(root: root.appendingPathComponent("brand"))
        try checkRound6Performance(root: root.appendingPathComponent("performance"))
        try reportRound6Fixture(root: root.appendingPathComponent("fixture-copy"))
    }

    @MainActor
    private static func checkRound6Works(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let day = "2026-11-19"
        let publishDay = "2026-11-18"
        let cover = root.appendingPathComponent("latest.png")
        try Data().write(to: cover)
        let itemRows: [[String: Any]] = [
            ["id": "latest", "title": "本期作品", "coverImagePath": "latest.png",
             "postReviewConclusion": ["evidence": "测试证据", "judgment": "测试判断", "nextStep": "测试下一步"]],
            ["id": "views-only", "title": "仅播放"],
            ["id": "zero-interactions", "title": "零互动"],
            ["id": "zero-views", "title": "零播放"],
            ["id": "interactions-only", "title": "仅互动"],
            ["id": "no-metrics", "title": "无指标", "postReviewConclusion": [String: String]()],
            ["id": "previous-end", "title": "上段最后一天"],
            ["id": "previous-start", "title": "上段第一天"],
            ["id": "older", "title": "更早"],
            ["id": "future", "title": "未来"],
            ["id": "scheduled", "title": "仅排期"],
            ["id": "undated", "title": "无首发日期"],
        ]
        store.rawState["items"] = itemRows
        store.items = itemRows.map(ContentItem.init(raw:))
        store.rawState["releases"] = [
            round6Release("latest", "B站", publishDay, url: "https://example.test/latest"),
            round6Release("latest", "B站", day, id: "repost"),
            round6Release("latest", "小红书", day),
            round6Release("latest", "YouTube", day),
            ["id": "legacy-video", "episodeId": "latest", "platform": "视频号", "status": "published",
             "url": "https://example.test/legacy"],
            round6Release("latest", "抖音", "2026-11-20"),
            round6Release("views-only", "B站", "2026-11-16"),
            round6Release("zero-interactions", "B站", "2026-11-15"),
            round6Release("zero-views", "B站", "2026-11-14"),
            round6Release("interactions-only", "B站", "2026-11-13"),
            round6Release("no-metrics", "B站", "2026-10-21"),
            round6Release("previous-end", "B站", "2026-10-20"),
            round6Release("previous-end", "视频号", day),
            round6Release("previous-start", "B站", "2026-09-21"),
            round6Release("older", "B站", "2026-08-01"),
            round6Release("future", "B站", "2026-11-20"),
            ["episodeId": "latest", "platform": "X", "status": "scheduled", "scheduledAt": day],
            ["episodeId": "scheduled", "platform": "B站", "status": "scheduled", "scheduledAt": day],
            ["episodeId": "undated", "platform": "B站", "status": "published"],
            round6Release("missing-item", "B站", day),
        ]
        let metrics = [
            round6Metric("latest", "B站", publishDay, ["views": 90, "likes": 9], releaseID: "latest:B站"),
            round6Metric("latest", "B站", day, ["views": 100, "likes": 15, "comments": 2, "shares": 3, "saves": 4],
                         releaseID: "latest:B站"),
            round6Metric("latest", "B站", day, ["likes": 1_000], releaseID: "repost", hour: "15"),
            round6Metric("latest", "B站", day, ["views": 1_000], hour: "16"),
            round6Metric("latest", "B站", day, ["views": 1_000], releaseID: "wrong-release", hour: "17"),
            round6Metric("latest", "B站", "2026-11-20", ["views": 1_000], releaseID: "latest:B站"),
            round6Metric("latest", "小红书", day, ["views": 50, "likes": 5, "saves": 1]),
            round6Metric("latest", "小红书", day, ["views": 1_000], status: "pending", hour: "15"),
            round6Metric("latest", "小红书", day, ["views": 1_000], kind: "delta", hour: "16"),
            round6Metric("latest", "YouTube", day, ["views": 0]),
            round6Metric("latest", "视频号", day, ["likes": 1]),
            round6Metric("latest", "X", day, ["views": 1_000]),
            round6Metric("views-only", "B站", day, ["views": 50]),
            round6Metric("zero-interactions", "B站", day, ["views": 20, "likes": 0]),
            round6Metric("zero-views", "B站", day, ["views": 0, "likes": 2]),
            round6Metric("interactions-only", "B站", day, ["comments": 70]),
            round6Metric("previous-end", "B站", day, ["views": 40, "likes": 8]),
            round6Metric("previous-start", "B站", day, ["views": 20]),
            round6Metric("older", "B站", day, ["views": 10, "likes": 2]),
        ]
        store.rawState["metricSnapshots"] = metrics
        store.accounts = [
            .init(id: "a", brand: "测试", platform: "B站", displayName: "测试 A"),
            .init(id: "b", brand: "测试", platform: "B站", displayName: "测试 B"),
            .init(id: "disabled", brand: "测试", platform: "YouTube", displayName: "已停用", enabled: false),
        ]
        let followerRows = [("2026-07-31", 57, 33), ("2026-09-20", 80, 60), ("2026-10-20", 80, 80),
                            ("2026-11-17", 100, 200), (publishDay, 120, 200), (day, 100, 195)]
        store.accountSnapshots = followerRows.flatMap { date, a, b in
            [round6Snapshot("a", date, a), round6Snapshot("b", date, b)]
        } + [
            round6Snapshot("a", publishDay, 99_000, hour: "08"),
            round6Snapshot("a", publishDay, 99_001, status: .pending, hour: "18"),
            round6Snapshot("a", day, 99_000, status: .rejected, hour: "18"),
            round6Snapshot("disabled", day, 99_000),
        ]

        let snapshot = store.snapshot
        let digest = CanonicalJSON.StatePayload(store.rawState).hash()
        let stateBytes = try Data(contentsOf: store.stateURL)
        let recent = store.worksRetrospective(days: 30, endingOn: day)
        let all = store.worksRetrospective(days: nil, endingOn: day)
        guard let work = recent.works.first, let latest = store.latestEpisodeSummary(endingOn: day) else {
            throw Round6Failure(message: "latest work is missing")
        }
        try requireRound6(work.itemID == latest.itemID && work.totalViews == latest.totalViews && work.platforms == latest.platforms,
                          "latest episode and first retrospective work disagree")
        let expectedPlatforms: [LatestEpisodeSummary.PlatformStats] = [
            .init(platform: "B站", views: 100, likes: 15, comments: 2, shares: 3, saves: 4, url: "https://example.test/latest"),
            .init(platform: "小红书", views: 50, likes: 5, comments: nil, shares: nil, saves: 1, url: nil),
            .init(platform: "YouTube", views: 0, likes: nil, comments: nil, shares: nil, saves: nil, url: nil),
            .init(platform: "视频号", views: nil, likes: 1, comments: nil, shares: nil, saves: nil, url: "https://example.test/legacy"),
        ]
        let expectedWork = WorksRetrospective.Work(itemID: "latest", title: "本期作品", publishedDay: publishDay,
            coverPath: cover.path, platforms: expectedPlatforms, totalViews: 150, engagements: 31, engagementRate: 31.0 / 150,
            followerGainOnPublishDay: 20, hasConclusion: true)
        try requireRound6(work == expectedWork && work.coverPath == store.quickLook(itemID: "latest")?.coverPath,
                          "work cutoff, release linkage, metrics, URL fallback, cover, follower gain and conclusion: \(work)")
        let recentIDs = ["latest", "views-only", "zero-interactions", "zero-views", "interactions-only", "no-metrics"]
        try requireRound6(recent.works.map(\.itemID) == recentIDs && all.works.map(\.itemID) == recentIDs + ["previous-end", "previous-start", "older"],
                          "first-release dates and window boundaries must determine work order")
        let otherWorks = recent.works.dropFirst()
        try requireRound6(otherWorks.map(\.totalViews) == [50, 20, 0, nil, nil]
                          && otherWorks.map(\.engagements) == [nil, 0, 2, 70, nil]
                          && otherWorks.allSatisfy { $0.engagementRate == nil && !$0.hasConclusion },
                          "zero and missing work metrics must remain distinct")
        try requireRound6(recent.current == .init(startDay: "2026-10-21", endDay: day, workCount: 6,
                          totalViews: 220, medianViews: 35, engagementRate: 33.0 / 170, followerGain: 135),
                          "current period bounds, median, weighted rate, follower delta: \(recent.current)")
        try requireRound6(recent.previous == .init(startDay: "2026-09-21", endDay: "2026-10-20", workCount: 2,
                          totalViews: 60, medianViews: 30, engagementRate: 8.0 / 40, followerGain: 20),
                          "previous period aggregation must use the selected cutoff: \(recent.previous)")
        try requireRound6(all.current == .init(startDay: "2026-08-01", endDay: day, workCount: 9,
                          totalViews: 290, medianViews: 20, engagementRate: 43.0 / 220, followerGain: 205)
                          && all.previous == round6EmptyPeriod("", ""), "all-time period aggregation: \(all.current)")
        let early = store.worksRetrospective(days: 30, endingOn: publishDay)
        try requireRound6(early.works.first?.platforms.map(\.platform) == ["B站", "视频号"] && early.works.first?.totalViews == 90,
                          "a cutoff before cross-posting must exclude later releases and metrics")
        let singleDay = store.worksRetrospective(days: 1, endingOn: day)
        try requireRound6(singleDay.previous.followerGain == 20 && singleDay.current.followerGain == -25,
                          "a backed period preserves a negative net follower change")
        try requireRound6(store.snapshot.revision == snapshot.revision && store.snapshot.hash == snapshot.hash
                          && CanonicalJSON.StatePayload(store.rawState).hash() == digest && Data(contentsOf: store.stateURL) == stateBytes,
                          "retrospective changed workspace state")

        store.rawState["metricSnapshots"] = metrics + [
            round6Metric("latest", "B站", day, ["views": 120, "likes": 900], releaseID: "latest:B站", hour: "18"),
        ]
        store.snapshot.revision += 1
        let updated = store.worksRetrospective(days: 30, endingOn: day).works.first
        try requireRound6(updated?.totalViews == 170 && updated?.engagementRate == 1,
                          "a changed revision must refresh the metric index and bound a work rate to 1")
        store.accountSnapshots.removeAll { $0.accountId == "b" && $0.date == publishDay }
        try requireRound6(store.worksRetrospective(days: 30, endingOn: day).works.first?.followerGainOnPublishDay == nil,
                          "incomplete publish-day coverage must yield nil")

        store.rawState["releases"] = [
            ["episodeId": "scheduled", "platform": "B站", "status": "scheduled", "scheduledAt": day],
            ["episodeId": "undated", "platform": "B站", "status": "published"],
            round6Release("future", "B站", "2026-11-20"),
        ]
        store.snapshot.revision += 1
        let empty = store.worksRetrospective(days: 30, endingOn: day)
        let emptyAll = store.worksRetrospective(days: nil, endingOn: day)
        try requireRound6(empty.works.isEmpty && empty.current == round6EmptyPeriod("2026-10-21", day)
                          && empty.previous == round6EmptyPeriod("2026-09-21", "2026-10-20"), "empty finite periods keep their dates")
        try requireRound6(emptyAll.works.isEmpty && emptyAll.current == round6EmptyPeriod(day, day)
                          && emptyAll.previous == round6EmptyPeriod("", ""), "empty all-time period and previous sentinel")
        print("round6-works: PASS (first publication, release and metric cutoff, latest episode and cover parity, missing versus zero, period aggregation, follower coverage, revision invalidation, read-only)")
    }

    @MainActor
    private static func checkRound6Rename(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let a = AccountRecord(id: "a", brand: "原品牌", platform: "B站", displayName: "账号 A", notes: "保留备注")
        let b = AccountRecord(id: "b", brand: "原品牌", platform: "视频号", displayName: "账号 B", enabled: false)
        let occupied = AccountRecord(id: "c", brand: "已有品牌", platform: "YouTube", displayName: "账号 C", enabled: false)
        let rows = [a.toDict(preserving: ["legacyField": ["value": "保留"]]), b.toDict(), occupied.toDict()]
        store.rawState["accounts"] = rows
        store.rawState["accountSnapshots"] = [round6Snapshot("a", "2026-11-19", 100).toDict()]
        try store.persist(reason: "round6_fixture")
        store.rebuildAccountsAndSnapshots()
        store.selectedAccountID = b.id
        let initialAccounts = store.accounts
        let initialSnapshots = store.accountSnapshots
        let before = store.snapshot
        let beforeBytes = try Data(contentsOf: store.stateURL)
        let eventsFile = root.appendingPathComponent("events.ndjson")
        let beforeEvents = try Data(contentsOf: eventsFile)
        for (from, to) in [(" ", "新品牌"), ("原品牌", " \n "), ("原品牌", " 原品牌 "),
                           ("不存在", "新品牌"), ("原品牌", "\t已有品牌\n")] {
            try requireRound6(!store.renameBrand(from: from, to: to), "invalid rename succeeded: \(from) → \(to)")
        }
        try requireRound6(store.snapshot.revision == before.revision && store.accounts == initialAccounts
                          && Data(contentsOf: store.stateURL) == beforeBytes && Data(contentsOf: eventsFile) == beforeEvents,
                          "invalid rename must not change accounts, state bytes or the event log")

        try FileManager.default.createDirectory(at: store.pendingCommitURL, withIntermediateDirectories: false)
        let failed = !store.renameBrand(from: "原品牌", to: "新品牌")
        try FileManager.default.removeItem(at: store.pendingCommitURL)
        try requireRound6(failed && store.snapshot.revision == before.revision && store.snapshot.hash == before.hash
                          && store.accounts == initialAccounts && Data(contentsOf: store.stateURL) == beforeBytes
                          && Data(contentsOf: eventsFile) == beforeEvents, "pre-commit failure must preserve both accounts and the committed state")

        try requireRound6(store.renameBrand(from: " 原品牌\n", to: "\t新品牌 "), "trimmed rename failed")
        var expectedRows = rows
        expectedRows[0]["brand"] = "新品牌"
        expectedRows[1]["brand"] = "新品牌"
        let disk = try store.readObject(from: store.stateURL)
        let diskAccounts = try round6JSON(disk["accounts"] ?? NSNull())
        try requireRound6(store.snapshot.revision == before.revision + 1 && store.selectedAccountID == b.id
                          && store.accounts == expectedRows.map(AccountRecord.init(dict:)) && store.accountSnapshots == initialSnapshots
                          && diskAccounts == round6JSON(expectedRows), "rename must update every source account once and preserve all other fields")
        let events = try Data(contentsOf: eventsFile)
        let appendedEvents = events.dropFirst(beforeEvents.count).split(separator: 0x0A)
        let event = try appendedEvents.first.flatMap { try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
        try requireRound6(events.starts(with: beforeEvents) && appendedEvents.count == 1 && event?["reason"] as? String == "rename_brand",
                          "rename must append exactly one commit event")
        let reopened = WorkspaceStore(rootOverride: root)
        try requireRound6(reopened.errorMessage == nil && reopened.snapshot.revision == before.revision + 1
                          && reopened.accounts == store.accounts && reopened.accountSnapshots == initialSnapshots,
                          "reopening must recover the renamed accounts and preserve snapshots")
        print("round6-rename: PASS (invalid no-ops, pre-commit failure, one revision and event, preserved fields and snapshots, reopen)")
    }

    @MainActor
    private static func checkRound6Performance(root: URL) throws {
        let day = "2026-11-19"
        let calendar = Calendar(identifier: .gregorian)
        guard let end = ReleaseEvidence.civilDay(day) else { throw Round6Failure(message: "invalid benchmark date") }
        let dates = try (0..<1_000).map { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end) else {
                throw Round6Failure(message: "cannot generate benchmark dates")
            }
            return ReleaseEvidence.day(date)
        }
        let itemIDs = (0..<1_000).map { "performance-\($0)" }
        let itemRows = itemIDs.map { ["id": $0, "title": $0] }
        let releases = itemIDs.enumerated().map { index, id in round6Release(id, "B站", dates[index % 350]) }
        let metrics = itemIDs.map { round6Metric($0, "B站", day, ["views": 50, "likes": 3]) }
            + itemIDs.prefix(10).map { round6Metric($0, "B站", day, ["views": 75, "likes": 5], hour: "18") }
        let accounts = (0..<5).map { AccountRecord(id: "account-\($0)", brand: "测试", platform: "B站", displayName: "\($0)") }
        let snapshots = dates.enumerated().flatMap { index, date in
            accounts.map { round6Snapshot($0.id, date, 1_000 - index) }
        }
        try requireRound6(itemRows.count == 1_000 && snapshots.count == 5_000 && metrics.count == 1_010,
                          "performance fixture size")
        for days: Int? in [30, nil] {
            let label = days.map(String.init) ?? "nil"
            let store = WorkspaceStore(rootOverride: root.appendingPathComponent(label))
            store.rawState["items"] = itemRows
            store.items = itemRows.map(ContentItem.init(raw:))
            store.rawState["releases"] = releases
            store.rawState["metricSnapshots"] = metrics
            store.accounts = accounts
            store.accountSnapshots = snapshots
            let (result, elapsed) = timedRound6Retrospective(store, days: days, day: day)
            let expectedCount = days == nil ? 1_000 : 90
            try requireRound6(result.current.workCount == expectedCount && result.works.count == expectedCount
                              && result.current.totalViews == expectedCount * 50 + 250,
                              "performance query returned incomplete values for days=\(label)")
            let timing = String(format: "%.3f ms", elapsed)
            // The 15 ms budget is for optimised builds; `build-app.sh --dev` compiles with -Onone.
            let budget: Double = _isDebugAssertConfiguration() ? 45 : 15
            try requireRound6(elapsed < budget, "days=\(label) cold timing \(timing) (budget <\(Int(budget)) ms)")
            print("round6-performance: PASS (days=\(label), cold \(timing), 1,000 items, 5,000 account snapshots, 1,010 metric snapshots, budget <15 ms)")
        }
    }

    @MainActor
    private static func reportRound6Fixture(root: URL) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["CUTLOOM_ROUND6_FIXTURE"], !path.isEmpty else { return }
        let day = environment["CUTLOOM_ROUND6_ENDING_ON"] ?? "2026-11-19"
        try requireRound6(ReleaseEvidence.civilDay(day) != nil, "invalid fixture cutoff \(day)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path, isDirectory: true), to: root)
        let store = WorkspaceStore(rootOverride: root)
        try requireRound6(store.errorMessage == nil, "fixture copy load failed: \(store.errorMessage ?? "")")
        print("round6-fixture: endingOn=\(day), items=\(store.items.count), releases=\(store.allReleases().count), accountSnapshots=\(store.accountSnapshots.count)")
        for days: Int? in [30, nil] {
            let label = days.map(String.init) ?? "nil"
            let (result, elapsed) = timedRound6Retrospective(store, days: days, day: day)
            print("round6-fixture days=\(label): \(String(format: "%.3f ms", elapsed)), works=\(result.works.count)")
            for (name, period) in [("current", result.current), ("previous", result.previous)] {
                let values: [String: Any] = [
                    "startDay": period.startDay, "endDay": period.endDay, "workCount": period.workCount,
                    "totalViews": round6JSONValue(period.totalViews), "medianViews": round6JSONValue(period.medianViews),
                    "engagementRate": round6JSONValue(period.engagementRate), "followerGain": round6JSONValue(period.followerGain),
                ]
                print("round6-fixture days=\(label) \(name): \(try round6JSON(values))")
            }
            for work in result.works {
                let platforms: [[String: Any]] = work.platforms.map { row in
                    ["platform": row.platform, "views": round6JSONValue(row.views), "likes": round6JSONValue(row.likes),
                     "comments": round6JSONValue(row.comments), "shares": round6JSONValue(row.shares),
                     "saves": round6JSONValue(row.saves), "url": round6JSONValue(row.url)]
                }
                let values: [String: Any] = [
                    "itemID": work.itemID, "title": work.title, "publishedDay": work.publishedDay,
                    "coverPath": round6JSONValue(work.coverPath), "platforms": platforms,
                    "totalViews": round6JSONValue(work.totalViews), "engagements": round6JSONValue(work.engagements),
                    "engagementRate": round6JSONValue(work.engagementRate),
                    "followerGainOnPublishDay": round6JSONValue(work.followerGainOnPublishDay), "hasConclusion": work.hasConclusion,
                ]
                print("round6-fixture days=\(label) work: \(try round6JSON(values))")
            }
        }
    }

    @MainActor
    private static func timedRound6Retrospective(_ store: WorkspaceStore, days: Int?, day: String) -> (WorksRetrospective, Double) {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = store.worksRetrospective(days: days, endingOn: day)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return (result, elapsed)
    }

    private static func round6Release(_ itemID: String, _ platform: String, _ day: String,
                                      id: String? = nil, url: String? = nil) -> [String: Any] {
        var row: [String: Any] = ["id": id ?? "\(itemID):\(platform)", "episodeId": itemID, "platform": platform,
                                  "status": "published", "publishedAt": day]
        row["publishedUrl"] = url
        return row
    }

    private static func round6Metric(_ itemID: String, _ platform: String, _ day: String, _ values: [String: Int],
                                     releaseID: String? = nil, status: String = "active", kind: String = "cumulative",
                                     hour: String = "12") -> [String: Any] {
        var row: [String: Any] = ["episodeId": itemID, "platform": platform, "observedAt": day, "capturedAt": "\(day)T\(hour):00:00Z",
                                  "values": values, "status": status, "metricKind": kind]
        row["releaseId"] = releaseID
        return row
    }

    private static func round6Snapshot(_ account: String, _ day: String, _ followers: Int,
                                       status: AccountSnapshotStatus = .active, hour: String = "12") -> AccountSnapshotRecord {
        .init(id: "\(account):\(day):\(hour):\(status.rawValue)", accountId: account, date: day, followers: followers,
              source: "test", capturedAt: "\(day)T\(hour):00:00Z", status: status.rawValue)
    }

    private static func round6EmptyPeriod(_ start: String, _ end: String) -> WorksRetrospective.Period {
        .init(startDay: start, endDay: end, workCount: 0, totalViews: nil, medianViews: nil, engagementRate: nil, followerGain: nil)
    }

    private static func round6JSONValue<T>(_ value: T?) -> Any {
        value.map { $0 as Any } ?? NSNull()
    }

    private static func round6JSON(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
