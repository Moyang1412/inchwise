import Foundation

/// Works paging on mocked TikHub pages: an account's first fetch follows each platform's cursor to the end (and
/// stops on a page with nothing new, or one the platform refuses); after that a refresh asks for one page.
extension AppDelegate {
    @MainActor
    static func verifyWorksPaging(root: URL) -> String? {
        var outcome: String??
        let task = Task { @MainActor in outcome = .some(await worksPagingFailure(root: root)) }
        guard waitUntil({ outcome != nil }), let outcome else { task.cancel(); return "works-paging: mocked pages did not finish" }
        if let failure = outcome { return "works-paging: \(failure)" }
        print("works-paging: PASS (B站 pn, 抖音 max_cursor, 小红书 cursor, YouTube token, Shorts list and its retry day, repeat and refused pages, resume after 402 past new posts, expired token, catch-up and a cut-short one)")
        return nil
    }

    nonisolated private static func pagingItems(_ platform: String, _ range: Range<Int>, base: Int) -> [[String: Any]] {
        range.map { n in
            switch platform {
            case "B站": return ["bvid": "BV\(n)", "title": "视频 \(n)", "created": base - n * 3_600, "play": 100 + n]
            case "抖音": return ["aweme_id": "dy\(n)", "desc": "抖音 \(n)", "create_time": base - n * 3_600, "statistics": ["digg_count": n]]
            case "小红书": return ["note_id": "xhs\(n)", "display_title": "笔记 \(n)", "create_time": (base - n * 3_600) * 1_000, "cursor": "c\(n)"]
            case "Shorts": return ["video_id": "short\(n)", "headline": "Short \(n)", "view_count": "1.2K views"]
            default: return ["video_id": "yt\(n)", "title": "YouTube \(n)"]
            }
        }
    }

    private final class PageLog: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func add(_ entry: String) { lock.lock(); seen.append(entry); lock.unlock() }
        func take() -> [String] { lock.lock(); defer { seen.removeAll(); lock.unlock() }; return seen }
    }

    @MainActor
    private static func worksPagingFailure(root: URL) async -> String? {
        let store = WorkspaceStore(rootOverride: root)
        let log = PageLog()
        let base = 1_760_000_000
        let items = { @Sendable (platform: String, range: Range<Int>) in pagingItems(platform, range, base: base) }
        let transport: IntegrationHTTP.Transport = { (request: URLRequest) async throws -> (Data, URLResponse) in
            guard let url = request.url else { throw URLError(.badURL) }
            var query: [String: String] = [:]
            for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { query[item.name] = item.value ?? "" }
            let data: [String: Any]
            var status = 200
            switch url.path {
            case "/api/v1/bilibili/web/fetch_user_post_videos":
                let pn = Int(query["pn"] ?? "") ?? 0
                log.add("B站 pn=\(pn)")
                let end = min(pn * 50, 120)
                let list: [String: Any] = ["vlist": items("B站", (pn - 1) * 50..<end)]
                let page: [String: Any] = ["pn": pn, "ps": 50, "count": 120]
                data = ["data": ["list": list, "page": page] as [String: Any]]
            case "/api/v1/douyin/web/fetch_user_post_videos":
                let cursor = query["max_cursor"] ?? ""
                log.add("抖音 max_cursor=\(cursor)")
                data = cursor == "0" ? ["aweme_list": items("抖音", 0..<20), "has_more": 1, "max_cursor": 1_700]
                    : ["aweme_list": items("抖音", 20..<25), "has_more": 0, "max_cursor": 1_600]
            case "/api/v1/xiaohongshu/app_v2/get_user_posted_notes":
                let cursor = query["cursor"] ?? ""
                log.add("小红书 cursor=\(cursor)")
                // The second page repeats the first: the cursor was ignored, and paging must stop there.
                data = ["has_more": 1, "notes": items("小红书", 0..<20)]
            case "/api/v1/youtube/web_v2/get_channel_videos":
                let token = query["continuation_token"] ?? ""
                log.add("YouTube token=\(token)")
                if token == "expired" { status = 410; data = [:] }
                else if token == "next-1" { data = ["videos": items("YouTube", 30..<60), "continuation_token": "next-2"] }
                else if token == "next-2" { status = 422; data = [:] }
                else { data = ["videos": items("YouTube", 0..<30), "continuation_token": "next-1"] }
            case "/api/v1/youtube/web/get_channel_short_videos":
                let token = query["continuation_token"] ?? ""
                log.add("Shorts token=\(token)")
                if query["channel_id"] == "UC-no-shorts" { status = 404; data = [:] }
                else if token == "s-next" { data = ["videos": items("Shorts", 10..<15)] }
                else { data = ["videos": items("Shorts", 0..<10), "continuation_token": "s-next"] }
            default:
                throw URLError(.unsupportedURL)
            }
            let envelope: [String: Any] = status == 200 ? ["code": 200, "data": data] : ["code": status]
            let body = try JSONSerialization.data(withJSONObject: envelope)
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let expected: [(platform: String, binding: String, first: [String], works: Int, later: [String])] = [
            ("B站", "11", ["B站 pn=1", "B站 pn=2", "B站 pn=3"], 120, ["B站 pn=1"]),
            ("抖音", "sec", ["抖音 max_cursor=0", "抖音 max_cursor=1700"], 25, ["抖音 max_cursor=0"]),
            ("小红书", "xhs-user", ["小红书 cursor=", "小红书 cursor=c19"], 20, ["小红书 cursor="]),
            ("YouTube", "UCx", ["YouTube token=", "YouTube token=next-1", "YouTube token=next-2", "Shorts token=", "Shorts token=s-next"], 75,
             ["YouTube token=", "Shorts token="]),
        ]
        let observed = Date(timeIntervalSince1970: TimeInterval(base + 60))
        func state(_ id: String, _ binding: String, list: String = "") -> FollowerAPI.WorksListState {
            store.followerWorksList(accountID: id, list: list, binding: binding)
        }
        for case let (platform, binding, first, count, later) in expected {
            guard case .success(let account) = store.createAccount(brand: "Paging", platform: platform, displayName: platform,
                                                                    followerBindingID: binding) else { return "\(platform): account not created" }
            guard AccountWorksRefresher.needsFullFetch([account.id], store: store) == 1 else { return "\(platform): new account should need a full fetch" }
            let summary = await AccountWorksRefresher.refresh(store: store, accountIDs: [account.id], key: "fixture-key",
                                                              transport: transport, observedAt: observed)
            let sent = log.take()
            guard sent == first else { return "\(platform): first fetch sent \(sent) (\(summary))" }
            let kept = (store.rawState["followerWorks"] as? [String: Any])?[account.id] as? [Any] ?? []
            guard kept.count == count else { return "\(platform): kept \(kept.count) works, expected \(count) (\(summary))" }
            guard state(account.id, binding).complete, platform != "YouTube" || state(account.id, binding, list: "#shorts").complete,
                  AccountWorksRefresher.needsFullFetch([account.id], store: store) == 0 else { return "\(platform): history not marked fetched" }
            _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [account.id], key: "fixture-key",
                                                    transport: transport, observedAt: observed.addingTimeInterval(3_600))
            let again = log.take()
            guard again == later else { return "\(platform): later refresh sent \(again)" }
            let reopened = WorkspaceStore(rootOverride: root)
            guard reopened.followerWorksList(accountID: account.id, binding: binding).complete,
                  reopened.followerWorksList(accountID: account.id, binding: "other").seen.isEmpty else { return "\(platform): list state not saved per binding" }
            // Every kept work reaches the pages (今天, 排期, 复盘, 账号), not only the newest 50.
            guard reopened.publishedWorks(accountID: account.id).count == count else {
                return "\(platform): pages see \(reopened.publishedWorks(accountID: account.id).count) of \(count) works"
            }
        }
        // A channel whose Shorts list is refused still gets its videos, and the refresh says Shorts were missed.
        guard case .success(let noShorts) = store.createAccount(brand: "Paging 4", platform: "YouTube", displayName: "无 Shorts",
                                                                 followerBindingID: "UC-no-shorts") else { return "no-shorts account not created" }
        let noShortsSummary = await AccountWorksRefresher.refresh(store: store, accountIDs: [noShorts.id], key: "fixture-key",
                                                                  transport: transport, observedAt: observed)
        _ = log.take()
        guard store.publishedWorks(accountID: noShorts.id).count == 60, noShortsSummary.contains("Shorts 这次没取到"),
              state(noShorts.id, "UC-no-shorts").complete, !state(noShorts.id, "UC-no-shorts", list: "#shorts").complete,
              state(noShorts.id, "UC-no-shorts", list: "#shorts").retryAfter != nil else {
            return "refused Shorts: \(noShortsSummary), works \(store.publishedWorks(accountID: noShorts.id).count)"
        }
        // …and its Shorts are left alone until tomorrow rather than asked for on every refresh.
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [noShorts.id], key: "fixture-key",
                                                transport: transport, observedAt: observed.addingTimeInterval(600))
        let sameDay = log.take()
        guard sameDay == ["YouTube token="] else { return "refused Shorts retried the same day: \(sameDay)" }
        // A saved YouTube token that has expired (410) falls back to the page after the boundary.
        let expired = try? await FollowerAPI.fetchWorksList(platform: "YouTube", value: "UCe", key: "fixture-key",
                                                            state: .init(binding: "UCe", seen: ["yt0"], resume: ["continuation_token": "expired"]),
                                                            transport: transport)
        let expiredSent = log.take()
        guard expiredSent == ["YouTube token=", "YouTube token=expired", "YouTube token=next-1", "YouTube token=next-2"],
              expired?.state.complete == true, expired?.state.resume == nil else {
            return "expired token: sent \(expiredSent)"
        }
        guard AccountWorksRefresher.requestsPerRefresh([noShorts.id], store: store) == 2 else {
            return "a YouTube account should count two requests per refresh"
        }
        // Budget or payment trouble mid-history: keep what came in, remember the cursor, say so, and resume there.
        var declined = true
        let flaky: IntegrationHTTP.Transport = { (request: URLRequest) async throws -> (Data, URLResponse) in
            guard let url = request.url else { throw URLError(.badURL) }
            let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "max_cursor" }?.value ?? ""
            log.add("抖音 max_cursor=\(cursor)")
            let declineNow = await MainActor.run { declined }
            if cursor == "1700", declineNow {
                return (Data(#"{"code":402}"#.utf8), HTTPURLResponse(url: url, statusCode: 402, httpVersion: nil, headerFields: nil)!)
            }
            // Once it works again, five posts went up meanwhile: the newest page now points at 1750, not the saved 1700.
            let fresh = cursor == "0" && !declineNow
            let range = cursor == "0" ? 0..<20 : cursor == "1700" ? 20..<40 : cursor == "1750" ? 15..<35 : 40..<45
            let more: [String: Any] = cursor == "0" ? ["has_more": 1, "max_cursor": fresh ? 1_750 : 1_700]
                : cursor == "1700" || cursor == "1750" ? ["has_more": 1, "max_cursor": 1_500] : ["has_more": 0, "max_cursor": 1_400]
            var data: [String: Any] = ["aweme_list": (fresh ? items("抖音", 200..<205) : []) + items("抖音", range)]
            data.merge(more) { $1 }
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data] as [String: Any])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard case .success(let paid) = store.createAccount(brand: "Paging 3", platform: "抖音", displayName: "额度",
                                                             followerBindingID: "paid") else { return "paid account not created" }
        let paidSummary = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: flaky, observedAt: observed)
        guard log.take() == ["抖音 max_cursor=0", "抖音 max_cursor=1700"], !state(paid.id, "paid").complete,
              state(paid.id, "paid").resume == ["max_cursor": "1700"], paidSummary.contains("第 1 页停下") else {
            return "402 mid-history: \(paidSummary), resume \(String(describing: state(paid.id, "paid").resume))"
        }
        declined = false
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: flaky,
                                                observedAt: observed.addingTimeInterval(60))
        let resumed = log.take()
        guard resumed == ["抖音 max_cursor=0", "抖音 max_cursor=1700", "抖音 max_cursor=1500"],
              state(paid.id, "paid").complete, state(paid.id, "paid").resume == nil,
              store.publishedWorks(accountID: paid.id).count == 50 else {
            return "resume after 402: sent \(resumed), works \(store.publishedWorks(accountID: paid.id).count)"
        }
        // More new posts than a page since the last refresh: it reads on until it meets a work it already has.
        let burst: IntegrationHTTP.Transport = { (request: URLRequest) async throws -> (Data, URLResponse) in
            guard let url = request.url else { throw URLError(.badURL) }
            let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "max_cursor" }?.value ?? ""
            log.add("抖音 max_cursor=\(cursor)")
            // 25 new posts (ids 100…124) on top of the 45 already kept.
            let all = items("抖音", 100..<125) + items("抖音", 0..<45)
            let start = cursor == "0" ? 0 : 20
            let data: [String: Any] = ["aweme_list": Array(all[start..<start + 20]), "has_more": 1, "max_cursor": cursor == "0" ? 1_800 : 1_750]
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data] as [String: Any])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: burst,
                                                observedAt: observed.addingTimeInterval(7_200))
        let caughtUp = log.take()
        guard caughtUp == ["抖音 max_cursor=0", "抖音 max_cursor=1800"], store.publishedWorks(accountID: paid.id).count == 75 else {
            return "catch-up after a burst: sent \(caughtUp), works \(store.publishedWorks(accountID: paid.id).count)"
        }
        // A catch-up cut short (45 new posts, the second page times out) is redone in full next time, not lost.
        var timeOut = true
        let burst2: IntegrationHTTP.Transport = { (request: URLRequest) async throws -> (Data, URLResponse) in
            guard let url = request.url else { throw URLError(.badURL) }
            let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "max_cursor" }?.value ?? ""
            log.add("抖音 max_cursor=\(cursor)")
            if cursor == "1900", await MainActor.run(body: { timeOut }) { throw URLError(.timedOut) }
            let all = items("抖音", 300..<345) + items("抖音", 100..<125)
            let start = cursor == "0" ? 0 : cursor == "1900" ? 20 : 40
            let data: [String: Any] = ["aweme_list": Array(all[start..<start + 20]), "has_more": 1,
                                       "max_cursor": cursor == "0" ? 1_900 : cursor == "1900" ? 1_850 : 1_800]
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data] as [String: Any])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: burst2,
                                                observedAt: observed.addingTimeInterval(10_800))
        let cut = log.take()
        timeOut = false
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: burst2,
                                                observedAt: observed.addingTimeInterval(14_400))
        let redone = log.take()
        guard cut == ["抖音 max_cursor=0", "抖音 max_cursor=1900"], redone == ["抖音 max_cursor=0", "抖音 max_cursor=1900", "抖音 max_cursor=1850"],
              store.publishedWorks(accountID: paid.id).count == 120 else {
            return "cut-short catch-up: \(cut) then \(redone), works \(store.publishedWorks(accountID: paid.id).count)"
        }
        // A timeout mid-history keeps the pages that came in and tries the whole history again next time.
        let slow: IntegrationHTTP.Transport = { (request: URLRequest) async throws -> (Data, URLResponse) in
            guard let url = request.url else { throw URLError(.badURL) }
            let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "max_cursor" }?.value
            log.add("抖音 max_cursor=\(cursor ?? "")")
            if cursor != "0" { throw URLError(.timedOut) }
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": ["aweme_list": items("抖音", 0..<20), "has_more": 1, "max_cursor": 1_700]])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard case .success(let timed) = store.createAccount(brand: "Paging 2", platform: "抖音", displayName: "慢",
                                                              followerBindingID: "slow") else { return "slow account not created" }
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [timed.id], key: "fixture-key", transport: slow, observedAt: observed)
        let timedSent = log.take()
        let timedKept = (store.rawState["followerWorks"] as? [String: Any])?[timed.id] as? [Any] ?? []
        guard timedSent == ["抖音 max_cursor=0", "抖音 max_cursor=1700"], timedKept.count == 20,
              !state(timed.id, "slow").complete, state(timed.id, "slow").resume == ["max_cursor": "1700"] else {
            return "timed-out page: sent \(timedSent), kept \(timedKept.count)"
        }
        guard FollowerAPI.nextWorksPage(["has_more": 0, "max_cursor": 5], platform: "抖音") == nil,
              FollowerAPI.nextWorksPage(["page": ["pn": 3, "ps": 50, "count": 150]], platform: "B站") == nil,
              FollowerAPI.nextWorksPage(["has_more": true, "notes": [["cursor": "z"]]], platform: "小红书") == ["cursor": "z"] else {
            return "nextWorksPage end-of-list rules"
        }

        // YouTube Shorts with empty published_time + number_of_views enriched via free official RSS feed:
        // verifies Shorts land at the top of publishedWorks and on the publish calendar, and in BenchmarkRefresher.
        let ytRSSXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
         <entry>
          <yt:videoId>TKOg6RiC96g</yt:videoId>
          <title>最新 Shorts</title>
          <link rel="alternate" href="https://www.youtube.com/shorts/TKOg6RiC96g"/>
          <published>2026-11-26T03:51:08+00:00</published>
          <media:group>
           <media:thumbnail url="https://i1.ytimg.com/vi/TKOg6RiC96g/hqdefault.jpg"/>
           <media:community>
            <media:starRating count="19"/>
            <media:statistics views="42"/>
           </media:community>
          </media:group>
         </entry>
        </feed>
        """
        let ytChannelID = "UCjW2Avf4Jp82p6sUax7oZAg"
        let ytMockTransport: IntegrationHTTP.Transport = { request in
            guard let url = request.url else { throw URLError(.badURL) }
            let data: [String: Any]
            switch url.path {
            case "/api/v1/youtube/web_v2/get_channel_description":
                data = ["subscriber_count": "1200", "title": "对标YT"]
            case "/api/v1/youtube/web_v2/get_channel_videos":
                data = ["videos": [["video_id": "oldLong0001", "title": "旧长视频", "published_time": "2026-01-01", "view_count": 200]]]
            case "/api/v1/youtube/web/get_channel_short_videos":
                data = ["videos": [["video_id": "TKOg6RiC96g", "title": "最新 Shorts", "type": "SHORTS", "number_of_views": 310, "published_time": ""]]]
            default:
                throw URLError(.unsupportedURL)
            }
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let ytRSSTransport: IntegrationHTTP.Transport = { request in
            guard let url = request.url, url.host == "www.youtube.com", url.path == "/feeds/videos.xml" else {
                throw URLError(.badURL)
            }
            return (Data(ytRSSXML.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard case .success(let ytAcct) = store.createAccount(brand: "RSS Shorts", platform: "YouTube", displayName: "YT测试",
                                                              followerBindingID: ytChannelID) else { return "yt rss account not created" }
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [ytAcct.id], key: "fixture-key",
                                                transport: ytMockTransport, observedAt: observed, youtubeRSSTransport: ytRSSTransport)
        let ytWorks = store.publishedWorks(accountID: ytAcct.id)
        guard ytWorks.first?.workID == "TKOg6RiC96g",
              ytWorks.first?.views == 310,
              ytWorks.first?.likes == 19,
              ytWorks.first?.publishedAt != nil,
              ytWorks.first?.url == "https://www.youtube.com/shorts/TKOg6RiC96g",
              store.calendarEntries(fromDay: "2026-11-25", toDay: "2026-11-27").contains(where: { $0.workID == "YouTube:TKOg6RiC96g" }) else {
            return "YouTube RSS Shorts enrichment failed: \(ytWorks.map { ($0.workID, $0.views, $0.publishedAt) })"
        }
        guard let ytBench = try? store.addBenchmark(platform: "YouTube", binding: ytChannelID, name: "YT对标", url: nil) else {
            return "yt benchmark add failed"
        }
        let benchOutcome = await BenchmarkRefresher.refresh(store: store, ids: [ytBench.id], key: "fixture-key",
                                                            transport: ytMockTransport, now: observed, youtubeRSSTransport: ytRSSTransport)
        let benchWorks = store.benchmarkSummary(ytBench, now: observed).works
        guard benchOutcome.updated == 1,
              benchWorks.first?.id == "TKOg6RiC96g",
              benchWorks.first?.views == 310,
              benchWorks.first?.publishedAt != nil else {
            return "YouTube benchmark Shorts enrichment failed: \(benchOutcome), \(benchWorks.map { ($0.id, $0.views, $0.publishedAt) })"
        }
        return nil
    }
}
