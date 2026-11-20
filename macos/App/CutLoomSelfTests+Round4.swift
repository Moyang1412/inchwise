import Foundation

private struct Round4Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func requireRound4(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Round4Failure(message: message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound4(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let day = "2026-11-19"
        let publishDay = "2026-11-18"
        let previousDay = "2026-11-17"
        let latestID = "latest"
        let previousID = "previous"
        let title = "最新一期测试作品"
        let now = ReleaseEvidence.date(day)!
        let cover = root.appendingPathComponent("covers/latest.png")
        try FileManager.default.createDirectory(at: cover.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jW5kAAAAASUVORK5CYII=")!
        try pixel.write(to: cover)
        let hub = root.appendingPathComponent("sidecar/src/hub.mjs")
        try FileManager.default.createDirectory(at: hub.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: hub)

        let historicalIDs = (0..<997).map { "history-\($0)" }
        let itemRows: [[String: Any]] = [
            ["id": latestID, "title": title],
            ["id": previousID, "title": "上一期测试作品"],
            ["id": "future", "title": "未来测试作品"],
        ] + historicalIDs.map { ["id": $0, "title": $0] }
        store.rawState["items"] = itemRows
        store.items = itemRows.map(ContentItem.init(raw:))
        let currentURL = "https://example.test/latest/bilibili"
        let videoURL = "https://example.test/latest/video"
        func release(_ itemID: String, _ platform: String, on day: String? = nil, url: String? = nil) -> [String: Any] {
            var row: [String: Any] = ["id": "\(itemID)-\(platform)", "episodeId": itemID, "platform": platform, "status": "published"]
            row["publishedAt"] = day
            row["publishedUrl"] = url
            return row
        }
        store.rawState["releases"] = [
            release(latestID, "B站", on: publishDay, url: currentURL),
            release(latestID, "小红书", on: day),
            release(latestID, "YouTube", on: day),
            ["id": "\(latestID)-视频号", "episodeId": latestID, "platform": "视频号", "status": "published", "url": videoURL],
            release(latestID, "抖音", on: "2026-11-20"),
            release(previousID, "B站", on: previousDay),
            release(previousID, "小红书", on: day),
            release("future", "B站", on: "2026-11-20"),
            ["episodeId": latestID, "platform": "X", "status": "scheduled", "scheduledAt": day],
        ] + historicalIDs.map { release($0, "B站", on: "2026-11-16") }

        func metric(_ itemID: String, _ platform: String, on observedDay: String = day,
                    values: [String: Int], status: String = "active", kind: String = "cumulative",
                    releaseID: String? = nil, capturedAt: String? = nil) -> [String: Any] {
            var row: [String: Any] = ["episodeId": itemID, "platform": platform, "observedAt": observedDay,
                                      "values": values, "status": status, "metricKind": kind]
            row["releaseId"] = releaseID
            row["capturedAt"] = capturedAt
            return row
        }
        store.rawState["metricSnapshots"] = [
            metric(latestID, "B站", on: publishDay, values: ["views": 7_000, "likes": 300]),
            metric(latestID, "B站", values: ["views": 12_000, "likes": 420, "comments": 180, "shares": 20, "saves": 10]),
            metric(latestID, "B站", values: ["likes": 900], capturedAt: "\(day)T18:00:00Z"),
            metric(latestID, "B站", values: ["views": 99_999], releaseID: "wrong-release"),
            metric(latestID, "B站", on: "2026-11-20", values: ["views": 90_000]),
            metric(latestID, "小红书", values: ["views": 8_000, "likes": 120, "saves": 40]),
            metric(latestID, "小红书", values: ["views": 90_000], status: "pending"),
            metric(latestID, "小红书", values: ["views": 90_000], kind: "delta"),
            metric(latestID, "YouTube", values: ["views": 0]),
            metric(latestID, "视频号", values: ["likes": 7]),
            metric(latestID, "X", values: ["views": 90_000]),
            metric(previousID, "B站", values: ["views": 3_200]),
            metric(previousID, "小红书", values: ["views": 4_800]),
        ] + historicalIDs.map { metric($0, "B站", values: ["views": 500]) }

        store.accounts = [
            AccountRecord(id: "bili", brand: "测试", platform: "B站", displayName: "站"),
            AccountRecord(id: "red", brand: "测试", platform: "小红书", displayName: "红"),
            AccountRecord(id: "video", brand: "测试", platform: "视频号", displayName: "号"),
            AccountRecord(id: "disabled", brand: "测试", platform: "抖音", displayName: "停用账号", enabled: false),
        ]
        let snapshots = [
            round4Snapshot("bili", day: previousDay, followers: 100),
            round4Snapshot("red", day: previousDay, followers: 200),
            round4Snapshot("video", day: previousDay, followers: 300),
            round4Snapshot("bili", day: publishDay, followers: 120),
            round4Snapshot("red", day: publishDay, followers: 244),
            round4Snapshot("video", day: publishDay, followers: 322),
            round4Snapshot("bili", day: day, followers: 150),
            round4Snapshot("red", day: day, followers: 270),
            round4Snapshot("video", day: day, followers: 90_000, status: .pending),
            round4Snapshot("video", day: day, followers: 90_000, status: .rejected),
            round4Snapshot("video", day: "2026-11-21", followers: 90_000),
            round4Snapshot("disabled", day: day, followers: 90_000),
            round4Snapshot("disabled", day: day, followers: 90_001, status: .pending),
        ]
        var historyDay = "2026-11-16"
        var history: [AccountSnapshotRecord] = []
        for index in 0..<(5_000 - snapshots.count) {
            if index > 0, index.isMultiple(of: store.accounts.count) {
                historyDay = WorkspaceStore.shiftDateString(historyDay, byDays: -1)!
            }
            let account = store.accounts[index % store.accounts.count]
            history.append(round4Snapshot(account.id, day: historyDay, followers: index % 100))
        }
        store.accountSnapshots = snapshots + history

        let proposalURL = store.inboxDirectory.appendingPathComponent("round4-proposal.json")
        let proposal: [String: Any] = [
            "schemaVersion": "handoff.v1", "kind": "proposal", "id": "round4-proposal",
            "createdAt": "2026-11-19T00:00:00Z", "correlationId": "round4", "idempotencyKey": "round4",
            "actor": ["id": "fixture", "kind": "agent"], "action": "save_draft",
            "base": ["stateId": store.snapshot.stateID, "objectId": latestID, "revision": store.snapshot.revision, "hash": store.snapshot.hash],
            "ops": [["op": "save_draft", "id": latestID, "text": "用于测试的草稿"]],
        ]
        try JSONSerialization.data(withJSONObject: proposal).write(to: proposalURL)
        try Data("invalid json".utf8).write(to: store.inboxDirectory.appendingPathComponent("round4-malformed.json"))

        try requireRound4(store.items.count == 1_000 && store.accountSnapshots.count == 5_000, "round4 performance fixture size")
        let revision = store.snapshot.revision
        let stateBytes = try Data(contentsOf: store.stateURL)
        let stateHash = CanonicalJSON.StatePayload(store.rawState).hash()
        let healthStart = DispatchTime.now().uptimeNanoseconds
        let health = store.systemHealth(now: now)
        let healthMS = Double(DispatchTime.now().uptimeNanoseconds - healthStart) / 1_000_000
        let episodeStart = DispatchTime.now().uptimeNanoseconds
        let episode = store.latestEpisodeSummary(endingOn: day)
        let episodeMS = Double(DispatchTime.now().uptimeNanoseconds - episodeStart) / 1_000_000
        guard let episode else { throw Round4Failure(message: "latest episode is missing") }

        try requireRound4(health.signals.map(\.id) == ["followers", "tikhub", "sidecar", "pending"]
                          && health.signals.map(\.title) == ["粉丝数据", "TikHub", "浏览器助手", "待审"]
                          && health.signals.allSatisfy({ !$0.help.isEmpty }), "system health order, titles and help")
        try requireRound4Signal(health, "followers", .attention, "今天 2/3 个账号已更新")
        try requireRound4Signal(health, "tikhub", .off, "独立工作区")
        try requireRound4Signal(health, "sidecar", .ok, "就绪")
        try requireRound4Signal(health, "pending", .attention, "3 条待审")
        try requireRound4(store.listInboxProposals().map(\.status) == ["ready"], "valid handoff fixture")
        try requireRound4(health.signals.first(where: { $0.id == "tikhub" })?.help.contains("未联网验证") == true,
                          "TikHub help must explain local-only status")

        let expected = LatestEpisodeSummary(itemID: latestID, title: title, publishedDay: publishDay,
                                            coverPath: cover.path, platforms: [
            .init(platform: "B站", views: 12_000, likes: 420, comments: 180, shares: 20, saves: 10, url: currentURL),
            .init(platform: "小红书", views: 8_000, likes: 120, comments: nil, shares: nil, saves: 40, url: nil),
            .init(platform: "YouTube", views: 0, likes: nil, comments: nil, shares: nil, saves: nil, url: nil),
            .init(platform: "视频号", views: nil, likes: 7, comments: nil, shares: nil, saves: nil, url: videoURL),
        ], totalViews: 20_000, previousTotalViews: 8_000, followerGainOnPublishDay: 86)
        try requireRound4(episode == expected, "latest episode fixture output: \(episode)")
        try requireRound4(episode.coverPath == store.quickLook(itemID: latestID)?.coverPath, "episode and Quick Look cover parity")
        let insights = store.followerInsights(endingOn: day)
        for kind in [FollowerInsight.Kind.views, .engagement] {
            try requireRound4(insights.first(where: { $0.kind == kind })?.text.contains("『\(title)』") == true,
                              "episode and \(kind.rawValue) insight must use the same first publication ranking")
        }
        try requireRound4(store.snapshot.revision == revision && CanonicalJSON.StatePayload(store.rawState).hash() == stateHash
                          && Data(contentsOf: store.stateURL) == stateBytes && FileManager.default.fileExists(atPath: proposalURL.path),
                          "round4 reads must preserve state and the inbox proposal")
        try requireRound4(healthMS < 3, String(format: "system health %.3f ms (budget <3 ms without Keychain)", healthMS))
        try requireRound4(episodeMS < 5, String(format: "latest episode %.3f ms (budget <5 ms)", episodeMS))

        for signal in health.signals {
            print("round4-health-\(signal.id): \(signal.level.rawValue) \(signal.title) · \(signal.detail)（\(signal.help)）")
        }
        print("round4-episode: \(episode.itemID) · \(episode.title) · \(episode.publishedDay) · cover=\(episode.coverPath ?? "nil") · views=\(round4Value(episode.totalViews)) · previous=\(round4Value(episode.previousTotalViews)) · followerGain=\(round4Value(episode.followerGainOnPublishDay))")
        for row in episode.platforms {
            print("round4-platform: \(row.platform) · views=\(round4Value(row.views)) likes=\(round4Value(row.likes)) comments=\(round4Value(row.comments)) shares=\(round4Value(row.shares)) saves=\(round4Value(row.saves)) url=\(row.url ?? "nil")")
        }
        print(String(format: "round4-performance: PASS (first call, 1,000 items, 5,000 account snapshots, 1,010 metric snapshots, system health %.3f ms without Keychain, latest episode %.3f ms)", healthMS, episodeMS))

        try requireRound4(store.latestEpisodeSummary(endingOn: "2026-11-15") == nil
                          && store.latestEpisodeSummary(endingOn: "2026-02-30") == nil, "episode absence and invalid cutoff")
        let early = store.latestEpisodeSummary(endingOn: publishDay)
        try requireRound4(early?.totalViews == 7_000 && early?.previousTotalViews == nil,
                          "episode cutoff applies to both current and earlier metrics")
        store.accountSnapshots.removeAll { $0.accountId == "red" && $0.date == previousDay }
        try requireRound4(store.latestEpisodeSummary(endingOn: day)?.followerGainOnPublishDay == nil,
                          "incomplete publish-day baseline must produce no follower gain")

        store.accountSnapshots.append(round4Snapshot("video", day: day, followers: 350))
        try requireRound4Signal(store.systemHealth(now: now), "followers", .ok, "今天已更新")
        let tomorrow = ReleaseEvidence.date("2026-11-20")!
        try requireRound4Signal(store.systemHealth(now: tomorrow), "followers", .attention, "最近 11月19日")
        store.accountSnapshots.removeAll { $0.status != AccountSnapshotStatus.active.rawValue || $0.accountId != "disabled" }
        try FileManager.default.removeItem(at: hub)
        try FileManager.default.removeItem(at: proposalURL)
        let clearedHealth = store.systemHealth(now: now)
        try requireRound4Signal(clearedHealth, "followers", .off, "还没有数据")
        try requireRound4Signal(clearedHealth, "sidecar", .off, "未安装")
        try requireRound4Signal(clearedHealth, "pending", .ok, "没有待审")
        try checkRound4CredentialCache(root: root.appendingPathComponent("credential-cache"), now: now)
        print("round4: PASS (read-only state, publication and metric cutoff, missing data, health transitions, credential cache)")
    }

    @MainActor
    private static func checkRound4CredentialCache(root: URL, now: Date) throws {
        let store = WorkspaceStore(rootOverride: root)
        var lookups = 0
        var source = IntegrationCredentials.Source.environment
        func lookup() -> IntegrationCredentials.Source {
            lookups += 1
            return source
        }
        let configured = store.systemHealth(now: now, tikHubSource: lookup, sidecarState: .widgetRunning)
        try requireRound4Signal(configured, "tikhub", .ok, "已配置")
        try requireRound4Signal(configured, "sidecar", .ok, "小组件运行中")
        source = .keychainUnreadable
        let sameRevision = store.systemHealth(now: now, tikHubSource: lookup, sidecarState: .notInstalled)
        try requireRound4Signal(sameRevision, "tikhub", .ok, "已配置")
        try requireRound4(lookups == 1, "TikHub source should be read once in a reload")
        store.snapshot.revision += 1
        let changedRevision = store.systemHealth(now: now, tikHubSource: lookup, sidecarState: .notInstalled)
        try requireRound4Signal(changedRevision, "tikhub", .attention, "钥匙串不可读")
        try requireRound4(lookups == 2, "a new revision should refresh the TikHub source")
        source = .unconfigured
        store.snapshot.revision += 1
        try requireRound4Signal(store.systemHealth(now: now, tikHubSource: lookup, sidecarState: .notInstalled),
                               "tikhub", .attention, "未配置")
    }

    private static func requireRound4Signal(_ health: SystemHealth, _ id: String, _ level: SystemHealth.Level, _ detail: String) throws {
        let signal = health.signals.first { $0.id == id }
        try requireRound4(signal?.level == level && signal?.detail == detail, "unexpected \(id) signal: \(String(describing: signal))")
    }

    private static func round4Snapshot(_ accountID: String, day: String, followers: Int,
                                       status: AccountSnapshotStatus = .active) -> AccountSnapshotRecord {
        AccountSnapshotRecord(id: "\(accountID):\(day):\(status.rawValue)", accountId: accountID, date: day,
                              followers: followers, source: "test", capturedAt: "\(day)T12:00:00Z", status: status.rawValue)
    }

    private static func round4Value(_ value: Int?) -> String {
        value.map(String.init) ?? "nil"
    }
}
