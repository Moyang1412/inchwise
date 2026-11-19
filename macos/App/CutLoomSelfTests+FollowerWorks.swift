import Foundation

extension AppDelegate {
    @MainActor
    static func checkFollowerWorks(root: URL) -> String? {
        let published = Date(timeIntervalSince1970: 1_760_000_000)
        let fixtures: [(String, FollowerAPI.Row, FollowerWork)] = [
            ("B站", ["data": ["list": ["vlist": [["bvid": "BV1test", "title": "B站作品", "created": 1_760_000_000, "play": 123, "comment": 4]]]]],
             FollowerWork(id: "BV1test", title: "B站作品", url: nil, publishedAt: published, views: 123, likes: nil, comments: 4)),
            ("抖音", ["aweme_list": [["aweme_id": "aweme-test", "desc": "抖音作品", "share_url": "https://www.douyin.com/video/aweme-test", "create_time": 1_760_000_000,
                                   "statistics": ["play_count": "1.2万", "digg_count": 8, "comment_count": 0]]]],
             FollowerWork(id: "aweme-test", title: "抖音作品", url: "https://www.douyin.com/video/aweme-test", publishedAt: published, views: 12_000, likes: 8, comments: 0)),
            ("小红书", ["data": ["notes": [["note_id": "note-test", "display_title": "小红书作品", "time": "1760000000125", "interact_info": ["liked_count": "1.2万", "comment_count": "--"]]]]],
             FollowerWork(id: "note-test", title: "小红书作品", url: nil, publishedAt: published.addingTimeInterval(0.125), views: nil, likes: 12_000, comments: nil)),
            ("YouTube", ["channel": ["id": "channel", "title": "频道"], "videos": [["video_id": "youtube-test", "title": "YouTube 作品", "url": "https://www.youtube.com/watch?v=youtube-test",
                                                                                     "published_time": "18小时前", "view_count": "343,369次观看", "short_view_count": "34万次观看"]]],
             // "18小时前" is counted back from the fetch time (here `published`), so the calendar can place it.
             FollowerWork(id: "youtube-test", title: "YouTube 作品", url: "https://www.youtube.com/watch?v=youtube-test",
                          publishedAt: published.addingTimeInterval(-18 * 3_600), views: 343_369, likes: nil, comments: nil)),
        ]
        for (platform, fixture, expected) in fixtures {
            guard FollowerAPI.workStats(fixture, platform: platform, now: published) == [expected] else { return "follower-works: \(platform) fixture parsing" }
        }

        let store = WorkspaceStore(rootOverride: root)
        store.createItem(title: "作品复盘")
        guard let itemID = store.selectedID else { return "follower-works: missing review item" }
        let primary = fixtures[0].2
        let observed = published.addingTimeInterval(23 * 3600 + 5)
        func release(_ id: String, item: String, externalID: String? = nil, url: String? = nil, account: String? = "channel", platform: String = "B站") -> [String: Any] {
            var row: [String: Any] = ["id": id, "episodeId": item, "platform": platform, "publishedAt": ISO8601DateFormatter().string(from: published)]
            row["accountId"] = account
            row["externalId"] = externalID
            row["url"] = url
            return row
        }
        func work(_ id: String, views: Int? = 0) -> FollowerWork {
            FollowerWork(id: id, title: "真实标题 · 播放 12", url: nil, publishedAt: published.addingTimeInterval(0.125), views: views, likes: nil, comments: nil)
        }
        let releases = [release("r-ext", item: itemID, externalID: primary.id),
                        release("r-url", item: "url-item", url: "https://example.test/video/url-only", account: nil),
                        release("r-wrong", item: "wrong-item", externalID: "wrong-account", account: "other"),
                        release("r-ambiguous", item: "ambiguous-item", externalID: "multi-match"),
                        release("r-ambiguous-url", item: "second-item", url: "https://example.test/video/multi-match"),
                        release("r-platform", item: "other-platform", externalID: primary.id, platform: "抖音"),
                        release("r-empty", item: "no-values", externalID: "no-values")]
        store.rawState["releases"] = releases
        store.rawState["followerWorks"] = ["legacy": [["old", "旧标题 · 播放 12 · 赞 1"]], "legacy-dict": [["id": "old-dict", "title": "旧字典 · 播放 8"]]]
        let workList = [primary, work("url-only"), work("wrong-account"), work("multi-match")]
        do {
            try store.persist(reason: "follower_works_fixture")
            let revision = store.snapshot.revision
            let first = try store.recordFollowerWorks(accountID: "channel", platform: "B站", works: workList, observedAt: observed)
            guard first == FollowerWorksSyncReport(fetched: 4, matched: 2, snapshotsWritten: 2, duplicates: 0, unmatchedWorkIDs: ["wrong-account", "multi-match"]),
                  store.snapshot.revision == revision + 1, store.rawState["releases"] as? NSArray == releases as NSArray,
                  store.linkedItemID(platform: "B站", workID: primary.id) == itemID,
                  store.linkedItemID(platform: "B站", workID: "url-only") == "url-item",
                  store.linkedItemID(platform: "B站", workID: "multi-match") == nil else { return "follower-works: scoped matching or persistence" }
            guard store.postReviewEntries(platform: "B站", accountID: "channel", days: 7, now: observed).first?.views == 123 else {
                return "follower-works: 24h post-review views"
            }
            let snapshots = store.rawState["metricSnapshots"] as? [[String: Any]] ?? []
            let cache = store.rawState["followerWorks"] as? [String: Any]
            guard snapshots.count == 2, snapshots[0]["values"] as? [String: Int] == ["views": 123, "comments": 4],
                  snapshots[0]["sourceRef"] as? String == "tikhub:B站:BV1test",
                  (snapshots[0]["rawHash"] as? String)?.hasPrefix("sha256:") == true,
                  (cache?["channel"] as? [[String: Any]])?.first?["likes"] == nil else { return "follower-works: snapshot provenance or missing metrics" }

            let repeated = try store.recordFollowerWorks(accountID: "channel", platform: "B站", works: workList, observedAt: observed)
            let sameMinute = try store.recordFollowerWorks(accountID: "channel", platform: "B站", works: workList, observedAt: observed.addingTimeInterval(20))
            guard repeated.snapshotsWritten == 0, repeated.duplicates == repeated.matched, sameMinute == repeated else { return "follower-works: minute-level idempotency" }
            let extra = (0..<20).map { work("extra-\($0)", views: nil) } + [work("no-values", views: nil)]
            let capped = try store.recordFollowerWorks(accountID: "cap", platform: "B站", works: extra, observedAt: observed)
            let noValues = try store.recordFollowerWorks(accountID: "channel", platform: "B站", works: [work("no-values", views: nil)], observedAt: observed)
            guard capped.fetched == 21, store.followerWorks(accountID: "cap") == Array(extra.prefix(20)),
                  noValues.matched == 1, noValues.snapshotsWritten == 0, noValues.duplicates == 0 else { return "follower-works: cache cap or absent metrics" }
            let lastRevision = store.snapshot.revision
            do {
                try store.recordFollowerWorks(accountID: "channel", platform: "B站", works: [], observedAt: observed)
                return "follower-works: empty results must throw"
            } catch IntegrationError.message(let message) where message == "没有返回可显示的作品，保留上次结果。" {}
            guard store.snapshot.revision == lastRevision else { return "follower-works: empty result wrote state" }
            let reloaded = WorkspaceStore(rootOverride: root)
            guard reloaded.snapshot.hash == store.snapshot.hash, reloaded.followerWorks(accountID: "channel") == [work("no-values", views: nil)],
                  reloaded.followerWorks(accountID: "legacy").first?.title == "旧标题",
                  reloaded.followerWorks(accountID: "legacy-dict").first?.title == "旧字典",
                  reloaded.postReviewEntries(platform: "B站", accountID: "channel", days: 7, now: observed).first?.views == 123 else {
                return "follower-works: disk round-trip or legacy cache"
            }
            try reloaded.persist(reason: "follower_works_conflict_fixture")
            do {
                try store.recordFollowerWorks(accountID: "stale", platform: "B站", works: [primary], observedAt: observed.addingTimeInterval(60))
                return "follower-works: stale store write should fail"
            } catch let error as NSError where error.code == 409 {}
            guard store.snapshot.hash == reloaded.snapshot.hash, store.followerWorks(accountID: "stale").isEmpty,
                  store.rawState["metricSnapshots"] as? NSArray == snapshots as NSArray else { return "follower-works: failed write left partial state" }
        } catch {
            return "follower-works: \(error.localizedDescription)"
        }
        print("Follower works self-test passed: four platform fixtures, release matching, 24h review, minute idempotency, legacy cache, disk round-trip and rollback")
        return nil
    }
}
