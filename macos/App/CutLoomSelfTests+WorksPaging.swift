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
        print("works-paging: PASS (B站 pn, 抖音 max_cursor, 小红书 cursor, YouTube token, Shorts list, repeat and refused pages, resume after 402, catch-up, one page after)")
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
                if token == "next-1" { data = ["videos": items("YouTube", 30..<60), "continuation_token": "next-2"] }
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
            guard store.followerWorksComplete(accountID: account.id) == binding,
                  AccountWorksRefresher.needsFullFetch([account.id], store: store) == 0 else { return "\(platform): history not marked fetched" }
            _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [account.id], key: "fixture-key",
                                                    transport: transport, observedAt: observed.addingTimeInterval(3_600))
            let again = log.take()
            guard again == later else { return "\(platform): later refresh sent \(again)" }
            let reopened = WorkspaceStore(rootOverride: root)
            guard reopened.followerWorksComplete(accountID: account.id) == binding else { return "\(platform): marker not saved" }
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
              store.followerWorksComplete(accountID: noShorts.id) == "UC-no-shorts",
              store.followerWorksComplete(accountID: noShorts.id, list: AccountWorksRefresher.shortsList) == nil else {
            return "refused Shorts: \(noShortsSummary), works \(store.publishedWorks(accountID: noShorts.id).count)"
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
            let range = cursor == "0" ? 0..<20 : cursor == "1700" ? 20..<40 : 40..<45
            let more: [String: Any] = cursor == "0" ? ["has_more": 1, "max_cursor": 1_700] : cursor == "1700" ? ["has_more": 1, "max_cursor": 1_500] : ["has_more": 0, "max_cursor": 1_400]
            var data: [String: Any] = ["aweme_list": items("抖音", range)]
            data.merge(more) { $1 }
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data] as [String: Any])
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard case .success(let paid) = store.createAccount(brand: "Paging 3", platform: "抖音", displayName: "额度",
                                                             followerBindingID: "paid") else { return "paid account not created" }
        let paidSummary = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: flaky, observedAt: observed)
        guard log.take() == ["抖音 max_cursor=0", "抖音 max_cursor=1700"], store.followerWorksComplete(accountID: paid.id) == nil,
              store.followerWorksResume(accountID: paid.id, binding: "paid") == ["max_cursor": "1700"],
              paidSummary.contains("第 1 页停下") else {
            return "402 mid-history: \(paidSummary), resume \(String(describing: store.followerWorksResume(accountID: paid.id, binding: "paid")))"
        }
        declined = false
        _ = await AccountWorksRefresher.refresh(store: store, accountIDs: [paid.id], key: "fixture-key", transport: flaky,
                                                observedAt: observed.addingTimeInterval(60))
        let resumed = log.take()
        guard resumed == ["抖音 max_cursor=0", "抖音 max_cursor=1700", "抖音 max_cursor=1500"],
              store.followerWorksComplete(accountID: paid.id) == "paid", store.followerWorksResume(accountID: paid.id, binding: "paid") == nil,
              store.publishedWorks(accountID: paid.id).count == 45 else {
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
        guard caughtUp == ["抖音 max_cursor=0", "抖音 max_cursor=1800"], store.publishedWorks(accountID: paid.id).count == 70 else {
            return "catch-up after a burst: sent \(caughtUp), works \(store.publishedWorks(accountID: paid.id).count)"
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
              store.followerWorksComplete(accountID: timed.id) == nil else {
            return "timed-out page: sent \(timedSent), kept \(timedKept.count), marked \(store.followerWorksComplete(accountID: timed.id) ?? "nil")"
        }
        guard FollowerAPI.nextWorksPage(["has_more": 0, "max_cursor": 5], platform: "抖音") == nil,
              FollowerAPI.nextWorksPage(["page": ["pn": 3, "ps": 50, "count": 150]], platform: "B站") == nil,
              FollowerAPI.nextWorksPage(["has_more": true, "notes": [["cursor": "z"]]], platform: "小红书") == ["cursor": "z"] else {
            return "nextWorksPage end-of-list rules"
        }
        return nil
    }
}
