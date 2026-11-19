import Foundation
import SQLite3

private struct Round3Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func requireRound3(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Round3Failure(message: message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound3(root: URL) throws {
        try checkRound3AccountUndo(root: root.appendingPathComponent("account-undo"))
        try checkRound3FollowerInsights(root: root.appendingPathComponent("insights"))
        try checkRound3ReleaseCalendar(root: root.appendingPathComponent("release-calendar"))
    }

    @MainActor
    private static func checkRound3AccountUndo(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        store.rawState["accounts"] = ["a", "middle", "b"].map {
            ["id": $0, "platform": "B站", "displayName": "账号 \($0)", "enabled": true] as [String: Any]
        }
        let snapshots = [
            round3Snapshot("a", day: "2026-11-18", followers: 71),
            round3Snapshot("middle", day: "2026-11-18", followers: 34),
            round3Snapshot("a", day: "2026-11-19", followers: 75, status: .pending),
            round3Snapshot("b", day: "2026-11-19", followers: 19),
        ]
        store.rawState["accountSnapshots"] = snapshots.map { $0.toDict() }
        store.rawState["items"] = [["id": "work-a", "title": "作品 A", "accountId": "a"], ["id": "work-b", "title": "作品 B"]]
        store.rawState["episodes"] = [["id": "work-a", "accountId": "a"], ["id": "work-b"]]
        store.rawState["releases"] = [["id": "release-a", "episodeId": "work-a", "accountId": "a"],
                                      ["id": "release-b", "episodeId": "work-b", "accountId": "b"]]
        store.rawState["metricSnapshots"] = [["id": "direct", "accountId": "a"], ["id": "linked", "releaseId": "release-a"],
                                             ["id": "other", "releaseId": "release-b"]]
        store.rawState["followerWorks"] = ["a": [["work-a", "作品 A"]], "b": [["work-b", "作品 B"]]]
        store.rawState["followerAttemptDays"] = ["a": "2026-11-19", "b": "2026-11-18"]
        try store.persist(reason: "round3_account_fixture")
        store.rebuildItems()

        func diskContentHash() throws -> String {
            var state = try store.decodeStateObject(Data(contentsOf: store.stateURL))
            // Both fields are refreshed by normal commits and included in the protocol hash.
            state.removeValue(forKey: "revision")
            state.removeValue(forKey: "updatedAt")
            return CanonicalJSON.StatePayload(state).hash()
        }

        let baseHash = try diskContentHash()
        let initialRevision = store.snapshot.revision
        try requireRound3(store.accountSnapshotIndex.pendingCounts["a"] == 1, "account fixture pending index")
        guard let first = store.deleteAccountForUndo(id: "a") else { throw Round3Failure(message: store.errorMessage ?? "delete a") }
        try requireRound3(first.id == "a" && first.displayName == "账号 a" && store.account(byID: "a") == nil
                        && store.accountSnapshotIndex.pendingCounts["a"] == nil && store.accountSnapshotIndex.activeByAccount["a"] == nil,
                        "account deletion or index invalidation")
        try requireRound3(store.items.map(\.id) == ["work-b"] && store.allReleases().count == 1
                        && store.metricsRows(for: nil).compactMap { $0["id"] as? String } == ["other"]
                        && store.followerWorks(accountID: "a").isEmpty
                        && (store.rawState["followerAttemptDays"] as? [String: String])?["a"] == nil,
                        "account deletion did not remove linked rows and caches")
        try requireRound3(store.restoreDeletedAccount(first), "single undo failed")
        try requireRound3(try diskContentHash() == baseHash, "single undo altered persisted content")

        guard let a = store.deleteAccountForUndo(id: "a"), let b = store.deleteAccountForUndo(id: "b") else {
            throw Round3Failure(message: store.errorMessage ?? "delete two accounts")
        }
        try requireRound3(store.restoreDeletedAccount(b) && store.restoreDeletedAccount(a), "reverse-order undo failed")
        try requireRound3(try diskContentHash() == baseHash && store.snapshot.revision == initialRevision + 6
                        && store.accountSnapshotIndex.pendingCounts["a"] == 1
                        && store.accountSnapshotIndex.activeByAccount["a"]?.map(\.followers) == [71],
                        "reverse-order undo or rebuilt index")
        try requireRound3(!store.restoreDeletedAccount(a) && store.errorMessage?.contains("ID 已被占用") == true,
                        "occupied ID should block restoration")
        let replacement = WorkspaceStore(rootOverride: root.appendingPathComponent("different-workspace"))
        try requireRound3(!replacement.restoreDeletedAccount(a) && replacement.errorMessage?.contains("工作区已更换") == true,
                        "replacement workspace should block restoration")
        print("round3-account-undo: PASS (persisted canonical content, pending and active index, linked rows and caches, reverse order, conflicts)")
    }

    @MainActor
    private static func checkRound3FollowerInsights(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let day = "2026-11-19"
        let episodeID = "bot"
        store.items = [ContentItem(raw: ["id": episodeID, "title": "10 个 Bot 组"])]
        store.accounts = [
            AccountRecord(id: "red", brand: "测试", platform: "小红书", displayName: "红"),
            AccountRecord(id: "bili", brand: "测试", platform: "B站", displayName: "站"),
            AccountRecord(id: "video", brand: "测试", platform: "视频号", displayName: "号"),
            AccountRecord(id: "disabled", brand: "测试", platform: "抖音", displayName: "停用账号", enabled: false),
        ]
        let counts: [(String, [Int])] = [
            ("2026-11-10", [1_000, 2_000, 3_000]), ("2026-11-12", [1_066, 2_070, 3_100]),
            ("2026-11-17", [1_230, 2_200, 3_235]), ("2026-11-18", [1_260, 2_228, 3_263]),
            (day, [1_322, 2_300, 3_305]),
        ]
        let snapshots = counts.flatMap { date, followers in
            zip(["red", "bili", "video"], followers).map { round3Snapshot($0.0, day: date, followers: $0.1) }
        }
        store.accountSnapshots = snapshots + [round3Snapshot("red", day: day, followers: 90_000, status: .pending)]
        let releases: [[String: Any]] = [
            ["id": "r-red", "episodeId": episodeID, "platform": "小红书", "publishedAt": "2026-11-18", "status": "published"],
            ["id": "r-bili", "episodeId": episodeID, "platform": "B站", "publishedAt": "2026-11-18", "status": "published"],
        ]
        store.rawState["releases"] = releases
        func metric(_ platform: String, at: String = day, values: [String: Int], status: String = "active", kind: String = "cumulative") -> [String: Any] {
            ["episodeId": episodeID, "platform": platform, "observedAt": at, "values": values, "status": status, "metricKind": kind]
        }
        let metrics = [metric("小红书", values: ["views": 12_000, "likes": 420, "comments": 180]),
                       metric("B站", values: ["views": 8_000, "likes": 120, "saves": 40]),
                       metric("B站", at: "2026-11-18", values: ["views": 5_000, "likes": 300]),
                       metric("小红书", at: "2026-11-20", values: ["views": 900_000, "likes": 100]),
                       metric("B站", values: ["views": 99_999, "likes": 300], status: "pending"),
                       metric("B站", values: ["views": 99_999, "likes": 300], kind: "delta")]
        store.rawState["metricSnapshots"] = metrics
        let expected = [
            FollowerInsight(kind: .gain, tag: "涨粉", text: "近 7 天涨粉最多的是小红书 +256，占全平台 +691 的 37%。",
                            emphasis: ["7", "小红书", "+256", "+691", "37%"]),
            FollowerInsight(kind: .publishDay, tag: "发布日", text: "『10 个 Bot 组』发布当天全平台涨了 86 粉，比前 7 天日均（95）少 9%。",
                            emphasis: ["86", "7", "95", "9%"]),
            FollowerInsight(kind: .views, tag: "播放", text: "『10 个 Bot 组』播放最多的是小红书 12,000 次，占已记录播放的 60%。",
                            emphasis: ["小红书", "12,000", "60%"]),
            FollowerInsight(kind: .engagement, tag: "互动", text: "『10 个 Bot 组』互动率最高的是小红书（5%），是最低的 B站（2%）的 2.5 倍。",
                            emphasis: ["小红书", "5%", "B站", "2%", "2.5"]),
        ]
        let initialRevision = store.snapshot.revision
        let initialState = CanonicalJSON.StatePayload(store.rawState).hash()
        let actual = store.followerInsights(endingOn: day)
        try requireRound3(actual == expected, "insight fixture output: \(actual)")
        try requireRound3(store.snapshot.revision == initialRevision && CanonicalJSON.StatePayload(store.rawState).hash() == initialState,
                        "insights changed workspace state")
        for insight in actual { print("round3-insight-\(insight.kind.rawValue): \(insight.text)") }

        store.accountSnapshots.removeAll { $0.accountId == "red" && $0.date == day && $0.status == "active" }
        try requireRound3(store.followerInsights(endingOn: day).map(\.kind) == [.publishDay, .views, .engagement], "pending follower cannot fill gain baseline")
        store.accountSnapshots.removeAll { $0.date == "2026-11-10" }
        let viewsOnly = metric("B站", values: ["views": 8_000])
        store.rawState["metricSnapshots"] = [metrics[0], viewsOnly]
        try requireRound3(store.followerInsights(endingOn: day).map(\.kind) == [.views], "publish baseline or interaction data should be required")
        store.rawState["metricSnapshots"] = [metrics[0]]
        try requireRound3(store.followerInsights(endingOn: day).isEmpty && store.followerInsights(endingOn: "2026-02-30").isEmpty,
                        "single-platform playback share or invalid date")

        let previousDay = "2026-10-01"
        store.items += (1..<1_000).map { ContentItem(raw: ["id": "old-\($0)", "title": "过去的作品 \($0)"]) }
        store.rawState["releases"] = releases + (1..<1_000).map { index in
            ["id": "r-old-\(index)", "episodeId": "old-\(index)", "platform": "B站", "status": "published",
             "publishedAt": String(format: "2026-10-01T08:%02d:%02dZ", index / 60, index % 60)]
        }
        store.rawState["metricSnapshots"] = metrics
        store.accountSnapshots = snapshots + (0..<(5_000 - snapshots.count)).map {
            round3Snapshot("past-\($0)", day: previousDay, followers: $0)
        }
        let start = DispatchTime.now().uptimeNanoseconds
        let result = store.followerInsights(endingOn: day)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        try requireRound3(result == expected, "large insights fixture output")
        try requireRound3(elapsed < 5, String(format: "insights cold %.3f ms for 1,000 items and 5,000 follower snapshots (budget <5 ms)", elapsed))
        print(String(format: "round3-insights: PASS (cold %.3f ms for 1,000 items, 1,001 releases and 5,000 follower snapshots, budget <5 ms)", elapsed))
    }

    private static func round3Snapshot(_ accountID: String, day: String, followers: Int,
                                       status: AccountSnapshotStatus = .active) -> AccountSnapshotRecord {
        AccountSnapshotRecord(id: "snap:\(accountID):\(day):\(status.rawValue)", accountId: accountID, date: day,
                              followers: followers, source: "test", capturedAt: "\(day)T12:00:00Z", status: status.rawValue)
    }

    @MainActor
    private static func checkRound3ReleaseCalendar(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let database = root.appendingPathComponent("sidecar/data/hub.db")
        try FileManager.default.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try requireRound3(sqlite3_open(database.path, &handle) == SQLITE_OK, "could not open isolated sidecar fixture")
        let sql = """
        CREATE TABLE tasks (episode_id TEXT, platform TEXT, state TEXT, PRIMARY KEY (episode_id, platform));
        INSERT INTO tasks VALUES ('work-a', 'bilibili', 'failed'), ('work-a', 'xhs', 'awaiting_user'),
          ('work-a', 'youtube', 'scheduled'), ('work-a', 'douyin', 'failed'), ('work-b', 'youtube', 'published');
        """
        try requireRound3(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "could not populate isolated sidecar fixture")

        store.items = [ContentItem(raw: ["id": "work-a", "title": "已发布作品"]), ContentItem(raw: ["id": "work-b", "title": "另一条作品"])]
        store.rawState["releases"] = [
            ["id": "later", "episodeId": "work-a", "platform": "B站", "publishedAt": "2026-11-19"],
            ["id": "release-a", "episodeId": "work-a", "platform": "B站", "publishedAt": "2026-11-17"],
            ["id": "channels", "episodeId": "work-a", "platform": "视频号", "publishedAt": "2026-11-17"],
            ["id": "repeat", "episodeId": "work-a", "platform": "B站", "publishedAt": "2026-11-17"],
            ["id": "url", "episodeId": "work-b", "platform": "小红书", "publishedUrl": "https://example.test/published"],
            ["id": "planned", "episodeId": "work-a", "platform": "小红书", "status": "scheduled", "scheduledAt": "2026-11-18"],
            ["id": "scheduled", "episodeId": "work-b", "platform": "B站", "status": "scheduled", "scheduledAt": "2026-11-18"],
            ["id": "failed", "episodeId": "work-b", "platform": "抖音", "status": "failed"],
        ]
        store.rawState["metricSnapshots"] = [
            ["releaseId": "release-a", "episodeId": "work-a", "platform": "B站", "observedAt": "2026-11-18", "values": ["views": 80]],
            ["releaseId": "release-a", "episodeId": "work-a", "platform": "B站", "observedAt": "2026-11-19", "values": ["views": 123]],
            ["releaseId": "release-a", "episodeId": "work-a", "platform": "B站", "observedAt": "2026-11-20", "values": ["likes": 5]],
            ["releaseId": "repeat", "episodeId": "work-a", "platform": "B站", "observedAt": "2026-11-21", "status": "pending", "values": ["views": 500]],
            ["releaseId": "wrong", "episodeId": "work-a", "platform": "B站", "observedAt": "2026-11-21", "values": ["views": 999]],
            ["episodeId": "work-a", "platform": "小红书", "observedAt": "2026-11-19", "values": ["views": 47]],
            ["episodeId": "work-b", "platform": "YouTube", "observedAt": "2026-11-19", "values": ["views": 0]],
        ]
        let expected = [PublishMarker(day: "2026-11-17", itemID: "work-a", title: "已发布作品", platforms: ["B站", "视频号"]),
                        PublishMarker(day: "2026-11-19", itemID: "work-a", title: "已发布作品", platforms: ["B站"])]
        try requireRound3(store.publishMarkers(from: "2026-11-17", to: "2026-11-19") == expected
                        && store.publishMarkers(from: "2026-11-19", to: "2026-11-19") == [expected[1]]
                        && store.publishMarkers(from: "2026-11-20", to: "2026-11-17").isEmpty,
                        "publish markers must group and sort actual release dates within inclusive bounds")

        let cases: [(String, String, ReleaseCalendarState, Int?)] = [
            ("work-a", "B站", .published, 123), ("work-a", "视频号", .published, nil),
            ("work-a", "小红书", .awaitingUser, nil), ("work-a", "YouTube", .scheduled, nil),
            ("work-a", "抖音", .failed, nil), ("work-a", "Instagram", .planned, nil),
            ("work-b", "小红书", .published, nil), ("work-b", "YouTube", .published, 0),
            ("work-b", "B站", .scheduled, nil), ("work-b", "抖音", .failed, nil),
        ]
        for (itemID, platform, state, views) in cases {
            let info = store.releaseCalendarInfo(itemID: itemID, platform: platform)
            try requireRound3(info == ReleaseCalendarInfo(state: state, views: views), "calendar \(itemID)/\(platform): \(info)")
        }
        print("round3-publish-calendar: PASS (marker grouping and bounds, five calendar states, native and sidecar precedence, cumulative metric provenance)")
    }
}
