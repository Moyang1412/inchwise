import Foundation

private struct Round7Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func requireRound7(_ test: @autoclosure () -> Bool, _ message: String) throws {
    guard test() else { throw Round7Failure(message: message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound7(root: URL) throws {
        try checkRound7Published(root: root.appendingPathComponent("published"))
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                try await checkRound7Lookup(root: root.appendingPathComponent("lookup"))
                try await checkRound7Avatars(root: root.appendingPathComponent("avatars"))
                try await checkRound7WorkReview(root: root.appendingPathComponent("review"))
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            throw Round7Failure(message: "offline fixtures did not finish")
        }
        try result.get()
    }

    @MainActor
    private static func checkRound7WorkReview(root: URL) async throws {
        let store = WorkspaceStore(rootOverride: root)
        let account = try store.createAccount(brand: "Round 7", platform: "B站", displayName: "Fixture",
                                              followerBindingID: "456").get()
        let id = "B站:BV1test"
        let note = WorkReviewNote(localVideoPath: "未找到的成片.mov", shortcomings: "旁白盖过采访", improvements: "下次先压低背景音乐")
        let absolutePath = root.appendingPathComponent("未找到的成片.mov").standardizedFileURL.path
        let date = Date(timeIntervalSince1970: 1_760_000_100)
        let seed = FollowerWork(id: "BV1test", title: "Fixture", url: nil, publishedAt: date.addingTimeInterval(-60),
                                views: 1, likes: nil, comments: nil)
        try store.recordFollowerWorks(accountID: account.id, platform: "B站", works: [seed], observedAt: date)
        try requireRound7(store.publishedWork(id: id)?.hasReview == false && store.workReview(workID: id) == WorkReviewNote(),
                          "new published work starts without a review")
        let before = store.snapshot.revision
        let transport: IntegrationHTTP.Transport = { request in
            guard let url = request.url, url.path == "/api/v1/bilibili/web/fetch_user_post_videos" else {
                throw Round7Failure(message: "unexpected works refresh URL")
            }
            // A works list gets more time than a follower count (B站's 50-video page used to time out at 15 s).
            guard request.timeoutInterval == IntegrationLimits.worksRequest, IntegrationLimits.worksRequest > IntegrationLimits.followerRequest else {
                throw Round7Failure(message: "works request timeout \(request.timeoutInterval) s")
            }
            // Save while the refresh is suspended in transport and before it can write its response.
            try await MainActor.run {
                try requireRound7(store.saveWorkReview(note, workID: id) && store.snapshot.revision == before + 1,
                                  "save in-flight review in exactly one revision")
                try requireRound7(store.publishedWork(id: id)?.hasReview == true, "review invalidates the published-work cache")
            }
            let fixture = #"{"code":200,"data":{"data":{"list":{"vlist":[{"bvid":"BV1test","title":"Fixture","created":1760000000,"play":4}]}}}}"#
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(fixture.utf8), response)
        }
        let summary = await AccountWorksRefresher.refresh(store: store, accountIDs: [account.id], key: "fixture-key",
                                                          transport: transport, observedAt: date.addingTimeInterval(60))
        let saved = store.workReview(workID: id)
        let updated = store.publishedWork(id: id)
        try requireRound7(store.snapshot.revision == before + 2 && updated?.views == 4 && updated?.viewsDelta == 3
                          && updated?.hasReview == true, "refresh must keep review and write new metrics: \(summary)")
        try requireRound7(saved.localVideoPath == absolutePath && saved.shortcomings == note.shortcomings
                          && saved.improvements == note.improvements && saved.updatedAt != nil,
                          "read back full review and retain missing absolute path")
        try requireRound7(!FileManager.default.fileExists(atPath: absolutePath), "review must not create or modify the local video")
        let reopened = WorkspaceStore(rootOverride: root)
        try requireRound7(reopened.workReview(workID: id) == saved && reopened.publishedWork(id: id)?.hasReview == true,
                          "reopening preserves saved review and refreshed metrics")
        let beforeClear = reopened.snapshot.revision
        try requireRound7(reopened.saveWorkReview(WorkReviewNote(shortcomings: "  \n", improvements: "\t"), workID: id)
                          && reopened.snapshot.revision == beforeClear + 1, "clearing a review uses one revision")
        try requireRound7(reopened.workReview(workID: id) == WorkReviewNote() && reopened.publishedWork(id: id)?.hasReview == false,
                          "clearing removes the review and updates hasReview")
        let reread = WorkspaceStore(rootOverride: root)
        let rows = reread.rawState["workReviews"] as? [String: Any]
        try requireRound7(rows?[id] == nil && reread.workReview(workID: id) == WorkReviewNote(), "cleared review stays deleted")
        print("round7-review: PASS (one revision per change, reopen, missing absolute video path, clear, concurrent refresh)")
    }
}

private actor Round7ImageFixture {
    var calls: [String] = []
    let validImage: Data

    init(validImage: Data) { self.validImage = validImage }

    func fetch(_ url: URL) async throws -> Data {
        let part = url.lastPathComponent
        calls.append(part)
        switch part {
        case "oversized": return Data(repeating: 0, count: 2 * 1024 * 1024 + 1)
        case "invalid": return Data("not an image".utf8)
        case "failed": throw URLError(.cannotConnectToHost)
        default: return validImage
        }
    }
}

@MainActor
private final class Round7ImageObservation {
    var count = 0
}

extension AppDelegate {
    @MainActor
    static func checkRound7Avatars(root: URL) async throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aXRYAAAAASUVORK5CYII=")!
        let fixture = Round7ImageFixture(validImage: png)
        let store = WorkspaceStore(rootOverride: root)
        store.remoteImages.fetch = { try await fixture.fetch($0) }
        let account = try store.createAccount(brand: "round7-avatar", platform: "抖音", displayName: "fixture avatar").get()
        let source = URL(string: "https://p1.douyinpic.com/original")!
        let observation = Round7ImageObservation()
        let notes = NotificationCenter.default
        let token = notes.addObserver(forName: .accountAvatarsDidChange, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                if let changed = note.object as? WorkspaceStore, changed === store { observation.count += 1 }
            }
        }
        defer { notes.removeObserver(token) }

        let installed = store.recordAccountAvatar(accountID: account.id, remoteURL: source)
        let duplicate = store.recordAccountAvatar(accountID: account.id, remoteURL: source)
        await installed?.value
        await duplicate?.value
        let expectedFile = root.appendingPathComponent("avatars/\(account.id).png")
        try requireRound7(store.avatarFileURL(accountID: account.id)?.path == expectedFile.path,
                          "avatar was not cached as a decoded PNG")
        try requireRound7(store.brandAvatarFileURL(brand: account.brand) == store.avatarFileURL(accountID: account.id),
                          "brand has no avatar from its enabled account")
        let initialCalls = await fixture.calls
        try requireRound7(initialCalls == ["original"] && observation.count == 1, "duplicate avatar download or missing notification")
        try requireRound7(store.setAccountEnabled(id: account.id, enabled: false), "disable avatar fixture account")
        try requireRound7(store.brandAvatarFileURL(brand: account.brand) == nil, "disabled account supplied a brand avatar")
        try requireRound7(store.setAccountEnabled(id: account.id, enabled: true), "enable avatar fixture account")

        let reopened = WorkspaceStore(rootOverride: root)
        reopened.remoteImages.fetch = { try await fixture.fetch($0) }
        try requireRound7(reopened.avatarFileURL(accountID: account.id)?.path == expectedFile.path,
                          "reopened workspace did not read cached avatar")
        let warm = reopened.recordAccountAvatar(accountID: account.id, remoteURL: source)
        await warm?.value
        let warmCalls = await fixture.calls
        try requireRound7(warmCalls == initialCalls, "reopened workspace downloaded the same avatar again")

        for part in ["oversized", "invalid", "failed"] {
            let url = URL(string: "https://p1.douyinpic.com/\(part)")!
            await store.recordAccountAvatar(accountID: account.id, remoteURL: url)?.value
            let contents = try Data(contentsOf: expectedFile)
            try requireRound7(contents == png && observation.count == 1, "rejected replacement erased a cached avatar")
        }
        let blocked = store.recordAccountAvatar(accountID: account.id, remoteURL: URL(string: "https://p1.douyinpic.com.example.org/blocked")!)
        try requireRound7(blocked == nil, "avatar accepted a non-CDN domain")

        let coverName = store.workCoverFileKey(platform: "抖音", workID: "fixture")
        store.recordWorkCover(platform: "抖音", workID: "fixture", remoteURL: source)
        await store.remoteImages.pendingTask(in: .workCovers, named: coverName)?.value
        // A photo landing within moments of another is announced with the rest of its burst, a little later.
        for _ in 0..<20 where observation.count < 2 { try await Task.sleep(nanoseconds: 50_000_000) }
        try requireRound7(store.workCoverFileURLs()[coverName]?.path == root.appendingPathComponent("covers/works/抖音-fixture.png").path
                          && observation.count == 2, "work cover was not cached or did not notify")

        // A burst of downloads: one notice at once, then exactly one more when the hold ends — not one per picture.
        let burst = Round7ImageObservation()
        let burstToken = notes.addObserver(forName: .accountAvatarsDidChange, object: reopened, queue: nil) { _ in
            MainActor.assumeIsolated { burst.count += 1 }
        }
        defer { notes.removeObserver(burstToken) }
        for _ in 0..<5 { reopened.notifyImageDownloaded() }
        try requireRound7(burst.count == 1, "a burst of downloads did not show its first photo at once")
        try await Task.sleep(nanoseconds: 150_000_000)
        try requireRound7(burst.count == 1, "a burst of downloads was announced before its hold ended")
        for _ in 0..<30 where burst.count < 2 { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 600_000_000)
        try requireRound7(burst.count == 2 && reopened.imageNoticeHold == nil,
                          "a burst of downloads should end in exactly one more notice (\(burst.count))")

        guard let tombstone = store.deleteAccountForUndo(id: account.id) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try requireRound7(store.avatarFileURL(accountID: account.id) == nil && !FileManager.default.fileExists(atPath: expectedFile.path),
                          "delete did not remove avatar bytes")
        try requireRound7(store.restoreDeletedAccount(tombstone), "could not restore account with avatar")
        let restored = try Data(contentsOf: expectedFile)
        try requireRound7(store.avatarFileURL(accountID: account.id)?.path == expectedFile.path && restored == png
                          && observation.count == 4, "undo did not restore avatar bytes and notify")

        let profileURL = URL(string: "https://p1.douyinpic.com/profile")!
        let boundID = "MS4fixture-profile"
        store.rawState["platformBindings"] = [account.id: ["id": boundID, "platform": "抖音"]]
        try store.persist(reason: "round7_avatar_profile_fixture")
        let profile = try JSONSerialization.data(withJSONObject: ["code": 200, "data": ["user": ["sec_uid": boundID,
            "nickname": "fixture avatar", "follower_count": 42, "avatar_thumb": ["url_list": [profileURL.absoluteString]]]]])
        let coordinator = FollowerRefreshCoordinator(transport: { request in
            guard let url = request.url, url.path.hasSuffix("/handler_user_profile") else { throw URLError(.badURL) }
            return (profile, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, credentials: IntegrationCredentials(usesKeychain: false, environment: ["TIKHUB_API_KEY": "fixture-only"]))
        let outcome = await coordinator.refresh(store: store, manual: true)
        await store.remoteImages.pendingTask(in: .avatars, named: RemoteImageCache.fileKey(account.id))?.value
        for _ in 0..<20 where observation.count < 5 { try await Task.sleep(nanoseconds: 50_000_000) }
        let finalCalls = await fixture.calls
        try requireRound7(outcome == .updated(accounts: 1) && finalCalls.last == "profile" && observation.count == 5,
                          "profile refresh did not cache avatar from the existing payload")
    }
}

extension AppDelegate {
    @MainActor
    static func checkRound7Lookup(root: URL) async throws {
        let key = "round7-fixture-key"
        let prefix = "/api/v1/douyin/"
        let exact = prefix + "web/handler_user_profile_v2"
        let primary = prefix + "search/fetch_user_search_v2"
        let fallback = prefix + "search/fetch_user_search"
        let resolver = prefix + "web/get_sec_user_id"
        let budget = root.appendingPathComponent("budget")
        let searchBody = #"{"code":200,"data":{"status_code":0,"data":[{"user_info":{"sec_uid":"MS4Alpha","nickname":"三格","unique_id":"alpha.1","avatar_thumb":{"url_list":["http://p1.douyinpic.com/a","https://p1.douyinpic.com/a"]}}},{"user":{"sec_user_id":"MS4Beta","nickname":"四格","unique_id":"beta","avatar_medium":{"url_list":["https://p2.douyinpic.com/b"]}}}]}}"#
        let fixture = Round7LookupFixture(root: budget, key: key, replies: [
            .init(path: primary, method: "POST", params: ["keyword": "三格", "cursor": "0"], status: 200, body: searchBody),
            .init(path: exact, method: "GET", params: ["unique_id": "1234567"], status: 200,
                  body: #"{"code":200,"data":{"user":{"sec_uid":"MS4Exact","nickname":"实验账号","unique_id":"1234567","avatar_thumb":{"url_list":["https://p1.douyinpic.com/id"]}}}}"#),
            .init(path: resolver, method: "GET", params: ["url": "https://v.douyin.com/Round7abc/"], status: 200,
                  body: #"{"code":200,"data":"MS4Shared"}"#),
            .init(path: exact, method: "GET", params: ["unique_id": "absent.name"], status: 200,
                  body: #"{"code":200,"message_zh":"请传入合法抖音号","data":null}"#),
            .init(path: primary, method: "POST", params: ["keyword": "absent.name", "cursor": "0"], status: 200, body: searchBody),
            .init(path: primary, method: "POST", params: ["keyword": "备用昵称", "cursor": "0"], status: 200,
                  body: #"{"code":200,"data":{"status_code":503,"status_msg":"上游暂停"}} "#),
            .init(path: fallback, method: "POST", params: ["keyword": "备用昵称", "cursor": "0", "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""], status: 200, body: searchBody),
            // The exact-ID endpoint times out; the same 抖音号 is then searched, and the exact match comes first.
            .init(path: exact, method: "GET", params: ["unique_id": "beta"], status: 408, body: #"{"code":408,"message":"timeout"}"#),
            .init(path: primary, method: "POST", params: ["keyword": "beta", "cursor": "0"], status: 200, body: searchBody),
            // v2's real shape: a flat user_list with nick_name and the sec_uid as user_id; numeric ids are skipped.
            .init(path: primary, method: "POST", params: ["keyword": "莫扬", "cursor": "0"], status: 200,
                  body: #"{"code":200,"data":{"user_list":[{"nick_name":"莫扬粉丝团","user_id":"12345","fans_cnt":3},{"nick_name":"莫扬","user_id":"MS4wLjABAAAAmoyang","fans_cnt":120,"avatar_url":"https://p3.douyinpic.com/m"}]}}"#),
            // The older search hides each user card in a JSON string.
            .init(path: primary, method: "POST", params: ["keyword": "卡片号", "cursor": "0"], status: 200,
                  body: #"{"code":200,"data":{"user_list":[]}}"#),
            .init(path: fallback, method: "POST", params: ["keyword": "卡片号", "cursor": "0", "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""], status: 200,
                  body: #"{"code":200,"data":{"user_list":[{"dynamic_patch":{"raw_data":"{\"user_info\":{\"sec_uid\":\"MS4Card\",\"nickname\":\"卡片号\",\"unique_id\":\"card\"}}"}}]}}"#),
            .init(path: primary, method: "POST", params: ["keyword": "待脱敏昵称", "cursor": "0"], status: 503,
                  body: #"{"code":503,"message":"主接口维护 待脱敏昵称","data":{"secret":"fixture-full-body-marker"}}"#),
            .init(path: fallback, method: "POST", params: ["keyword": "待脱敏昵称", "cursor": "0", "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""], status: 502,
                  body: #"{"code":502,"message_zh":"备用接口维护 待脱敏昵称 Bearer round7-fixture-key https://example.test/?token=fixture-url-marker","data":{"secret":"fixture-full-body-marker"}}"#),
            .init(path: primary, method: "POST", params: ["keyword": "查无人", "cursor": "0"], status: 200,
                  body: #"{"code":200,"data":{"status_code":0,"user_list":[]}}"#),
            // An empty v2 answer asks the backup search once; it's empty too.
            .init(path: fallback, method: "POST", params: ["keyword": "查无人", "cursor": "0", "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""],
                  status: 200, body: #"{"code":200,"data":{"status_code":0,"user_list":[]}}"#),
        ])
        let transport: IntegrationHTTP.Transport = { try await fixture.send($0) }
        func lookup(_ input: String) async throws -> [FollowerCandidate] {
            try await FollowerLookup.find(platform: "抖音", input: input, key: key, workspaceRoot: root, transport: transport)
        }
        func failure(_ input: String) async -> String? {
            do { _ = try await lookup(input); return nil }
            catch { return error.localizedDescription }
        }

        let nested = try await lookup("三格")
        try requireRound7(nested.map(\.id) == ["MS4Alpha", "MS4Beta"], "round7 nested Douyin candidates")
        try requireRound7(nested.map { $0.avatarURL?.absoluteString } == ["https://p1.douyinpic.com/a", "https://p2.douyinpic.com/b"],
                          "round7 candidate avatars must follow the candidate IDs")
        let profile = try await lookup("@1234567")
        try requireRound7(profile.first?.id == "MS4Exact" && profile.first?.handle == "1234567" && profile.first?.avatarURL != nil,
                          "round7 Douyin exact handle and avatar")
        let shared = try await lookup("复制这段文字，打开抖音  https://v.douyin.com/Round7abc/?from=share。看看他的主页")
        try requireRound7(shared.first?.id == "MS4Shared", "round7 Douyin share text resolution")
        let homeInput = "主页 https://www.douyin.com/user/MS4Direct?from=share"
        let homepage = try await FollowerLookup.find(platform: "抖音", input: homeInput, key: "", workspaceRoot: root, transport: transport)
        try requireRound7(homepage.first?.id == "MS4Direct" && FollowerLookup.douyinHomepageCandidate(in: homeInput) == homepage.first,
                          "round7 full profile link without transport")
        let exactMiss = try await lookup("absent.name")
        try requireRound7(exactMiss.first?.id == "MS4Alpha", "round7 exact miss tries nickname")
        let backedUp = try await lookup("备用昵称")
        try requireRound7(backedUp.first?.id == "MS4Alpha", "round7 failed primary search tries the documented backup")

        let timedOut = try await lookup("beta")
        try requireRound7(timedOut.first?.id == "MS4Beta", "round7 a timed-out 抖音号 lookup searches and ranks the exact match first")
        let flat = try await lookup("莫扬")
        try requireRound7(flat.map(\.id) == ["MS4wLjABAAAAmoyang"] && flat.first?.avatarURL != nil, "round7 v2 flat user_list")
        let card = try await lookup("卡片号")
        try requireRound7(card.first?.id == "MS4Card" && card.first?.handle == "card", "round7 older search's embedded user card")

        let service = await failure("待脱敏昵称")
        try requireRound7(service?.contains("接口报错") == true && service?.contains("HTTP 502") == true && service?.contains("备用接口维护") == true,
                          "round7 HTTP failure shows service message and status")
        let empty = await failure("查无人")
        try requireRound7(empty?.contains("没找到这个账号") == true, "round7 empty response differs from a service failure")
        let invalid = await failure("https://www.douyin.com/video/123")
        try requireRound7(invalid?.contains("没认出抖音账号主页") == true, "round7 invalid link has its own message")

        let month = budget.appendingPathComponent(String(FollowerAPI.day().prefix(7)) + ".json")
        let spent = try JSONDecoder().decode(Int.self, from: Data(contentsOf: month))
        // 10 requests + 1 (an empty v2 search asks the backup once) + 5 (timeout, flat v2, embedded card).
        try requireRound7(spent == 16, "round7 search paths reserve one budget slot each (got \(spent))")
        try JSONEncoder().encode(FollowerAPI.monthlyRequestLimit).write(to: month, options: .atomic)
        let exhausted = await failure("已达额度")
        try requireRound7(exhausted?.contains("预算已用完") == true, "round7 exhausted budget blocks lookup and fallback")
        let attempts = await fixture.attempts
        try requireRound7(attempts == 17, "round7 fixture saw only the expected requests plus the blocked reservation (got \(attempts))")

        let log = root.appendingPathComponent("logs/follower-lookup.jsonl")
        let text = try String(contentsOf: log, encoding: .utf8)
        let rows = try text.split(separator: "\n").compactMap {
            try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        try requireRound7(rows.compactMap { $0["failure"] as? String } == [
            "not_found", "service", "service", "not_found", "service", "service", "not_found", "not_found", "invalid_link", "budget_exhausted"
        ], "round7 each failed lookup attempt produces one diagnostic")
        let failed = rows.first { $0["httpStatus"] as? Int == 502 }
        try requireRound7(failed?["path"] as? String == fallback && (failed?["responseKeys"] as? [String])?.contains("data") == true
                          && failed?["tikhubCode"] as? Int == 502 && failed?["inputType"] as? String == "nickname"
                          && failed?["platform"] as? String == "抖音" && failed?["time"] is String,
                          "round7 diagnostic retains response metadata")
        for secret in [key, "fixture-full-body-marker", "fixture-url-marker", "待脱敏昵称", "absent.name"] {
            try requireRound7(!text.contains(secret), "round7 diagnostic leaks lookup input or credentials")
        }
        print("round7-douyin-lookup: PASS (mocked requests and redacted failure diagnostics)")
    }
}

private actor Round7LookupFixture {
    struct Reply: Sendable {
        let path: String
        let method: String
        let params: [String: String]
        let status: Int
        let body: String
    }

    let root: URL
    let key: String
    let replies: [Reply]
    private(set) var attempts = 0

    init(root: URL, key: String, replies: [Reply]) {
        self.root = root
        self.key = key
        self.replies = replies
    }

    func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        let index = attempts
        attempts += 1
        guard let url = request.url else { throw URLError(.badURL) }
        try FollowerAPI.reserve(path: url.path, root: root)
        guard replies.indices.contains(index) else { throw URLError(.badServerResponse) }
        let response = replies[index]
        let params: [String: String]
        if let body = request.httpBody, let values = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
            params = values.mapValues { String(describing: $0) }
        } else {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            params = Dictionary(query.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
        guard url.host == "api.tikhub.io", url.path == response.path, request.httpMethod == response.method,
              request.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)", params == response.params,
              let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return (Data(response.body.utf8), http)
    }
}

extension AppDelegate {
    @MainActor
    static func checkRound7Published(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root.appendingPathComponent("cache"))
        let account = AccountRecord(id: "round7-account", brand: "样本品牌", platform: "B站", displayName: "样本账号")
        let other = AccountRecord(id: "round7-other", brand: "样本品牌", platform: "B站", displayName: "另一个账号")
        store.rawState["accounts"] = [account.toDict(), other.toDict()]
        store.accounts = [account, other]
        let day = "2026-10-12"
        let laterDay = "2026-10-13"
        guard let published = ReleaseEvidence.civilDay(day), let scheduled = ReleaseEvidence.civilDay(laterDay) else {
            try requireRound7(false, "calendar fixture dates")
            return
        }
        let observed = scheduled.addingTimeInterval(86400)
        let firstURL = "https://www.bilibili.com/video/BVround7"
        store.rawState["items"] = [
            ["id": "matched", "title": "本地已关联"],
            ["id": "native-only", "title": "原有发布记录"],
            ["id": "scheduled-only", "title": "后续排期"],
        ]
        store.rebuildItems()
        store.rawState["releases"] = [
            ["id": "matched-release", "episodeId": "matched", "platform": "B站", "accountId": account.id,
             "publishedAt": published.ISO8601Format(), "publishedUrl": firstURL, "platformPostId": "BVround7",
             "scheduledAt": scheduled.ISO8601Format(), "status": "published"],
            ["id": "another-account", "episodeId": "matched", "platform": "B站", "accountId": other.id,
             "scheduledAt": scheduled.ISO8601Format(), "status": "planned"],
            ["id": "native-only-release", "episodeId": "native-only", "platform": "B站", "accountId": account.id,
             "publishedAt": laterDay, "status": "published"],
            ["id": "scheduled-only-release", "episodeId": "scheduled-only", "platform": "B站", "accountId": account.id,
             "scheduledAt": laterDay, "status": "scheduled"],
        ]
        store.rawState["followerWorks"] = [account.id: [
            ["old-title", "旧作品 · 播放 9 · 评论 0"],
            ["id": "BVround7", "title": "旧一版", "views": 8, "fetchedAt": published.ISO8601Format(),
             "publishedAt": published.ISO8601Format()],
        ]]
        try store.persist(reason: "round7_published_fixture")
        let legacy = store.publishedWorks(accountID: account.id)
        try requireRound7(legacy.map(\.title) == ["旧一版", "旧作品"] && legacy.first?.viewsDelta == nil,
                          "published reads both legacy cache forms")
        let cacheRevision = store.snapshot.revision
        func newWork(views: Int) -> FollowerWork {
            FollowerWork(id: "BVround7", title: "抓取作品", url: firstURL, publishedAt: published,
                         views: views, likes: 4, comments: 0, shares: 2, collects: 7)
        }
        let first = try store.recordFollowerWorks(accountID: account.id, platform: account.platform,
                                                    works: [newWork(views: 11)], observedAt: observed)
        let firstWork = store.publishedWork(id: "B站:BVround7")
        try requireRound7(first.matched == 1 && first.snapshotsWritten == 1 && firstWork?.viewsDelta == 3
                          && firstWork?.shares == 2 && firstWork?.collects == 7 && firstWork?.linkedItemID == "matched"
                          && store.snapshot.revision == cacheRevision + 1, "published updates metrics history and release association")
        _ = try store.recordFollowerWorks(accountID: account.id, platform: account.platform,
                                          works: [newWork(views: 18)], observedAt: observed.addingTimeInterval(10))
        let reopened = WorkspaceStore(rootOverride: store.appRoot)
        try requireRound7(reopened.publishedWork(id: "B站:BVround7")?.viewsDelta == 7
                          && reopened.publishedWorks(brand: account.brand).count == 2,
                          "published retains delta and legacy history after reopening")
        let actual = reopened.calendarEntries(fromDay: day, toDay: day)
        try requireRound7(actual.count == 1 && actual.first?.state == .published && actual.first?.workID == "B站:BVround7"
                          && actual.first?.accountID == account.id, "published calendar uses work and date boundaries")
        let following = reopened.calendarEntries(fromDay: laterDay, toDay: laterDay)
        try requireRound7(following.count == 3 && following.filter { $0.state == .published }.map(\.title) == ["原有发布记录"]
                          && following.contains { $0.accountID == other.id && $0.itemID == "matched" && $0.state == .scheduled }
                          && following.contains { $0.itemID == "scheduled-only" && $0.time == nil && $0.state == .scheduled },
                          "calendar deduplicates published releases and keeps other accounts and native releases")
        try requireRound7(reopened.calendarEntries(fromDay: laterDay, toDay: day).isEmpty, "calendar rejects reversed range")
        let nextPage = (0..<55).map { index in
            FollowerWork(id: "recent-\(index)", title: "新作 \(index)", url: nil,
                         publishedAt: published.addingTimeInterval(Double(index + 1)), views: nil, likes: nil, comments: nil)
        }
        _ = try reopened.recordFollowerWorks(accountID: account.id, platform: account.platform, works: nextPage, observedAt: observed.addingTimeInterval(30))
        let retained = reopened.publishedWorks(accountID: account.id)
        let stored = ((reopened.rawState["followerWorks"] as? [String: Any])?[account.id] as? [Any])?.count ?? 0
        try requireRound7(stored > 55 && retained.count == stored && retained.first?.workID == "recent-54"
                          && retained.contains { $0.workID == "recent-0" }
                          && reopened.followerWorks(accountID: account.id).count == 20, "published shows every kept work, not only 50")
        try checkRound7WorkStats()
        try checkRound7PublishedPerformance(root: root.appendingPathComponent("performance"))
        print("round7-published: PASS (legacy rows, every kept work, two samples, calendar, four platform shapes)")
    }

    private static func checkRound7WorkStats() throws {
        let bilibili = FollowerAPI.workStats(["data": ["list": ["vlist": [
            ["bvid": "BVround7", "title": "样本", "created": 1_760_000_000, "pic": "//i0.hdslb.com/cover.jpg",
             "stat": ["share": 9, "favorite": 12]],
        ]]]], platform: "B站").first
        let douyin = FollowerAPI.workStats(["aweme_list": [
            ["aweme_id": "dy7", "desc": "样本", "video": ["cover": ["url_list": ["https://p3.douyinpic.com/cover.webp"]]],
             "statistics": ["share_count": 2, "collect_count": 3]],
        ]], platform: "抖音").first
        let red = FollowerAPI.workStats(["data": ["notes": [
            ["id": "red7", "note_card": ["display_title": "样本", "images_list": [["url_size_large": "https://sns-img.xhscdn.com/cover"]],
             "interact_info": ["share_count": "0", "collected_count": "1.2万", "comments_count": "6"]]],
        ]]], platform: "小红书").first
        let youtube = FollowerAPI.workStats(["videos": [
            ["video_id": "yt7", "title": "样本", "thumbnail": "https://i.ytimg.com/vi/yt7/hqdefault.jpg", "published_time": "18小时前"],
        ]], platform: "YouTube").first
        try requireRound7(bilibili?.shares == 9 && bilibili?.collects == 12 && bilibili?.coverURL?.host == "i0.hdslb.com",
                          "B站 work cover and metrics")
        try requireRound7(douyin?.shares == 2 && douyin?.collects == 3 && douyin?.coverURL?.host == "p3.douyinpic.com",
                          "Douyin work cover and metrics")
        try requireRound7(red?.shares == 0 && red?.collects == 12_000 && red?.comments == 6 && red?.coverURL?.host == "sns-img.xhscdn.com",
                          "Xiaohongshu work cover and metrics")
        try requireRound7(youtube?.coverURL?.host == "i.ytimg.com" && youtube?.shares == nil && youtube?.collects == nil
                          && youtube.flatMap(\.publishedAt).map({ abs(Date().timeIntervalSince($0) - 18 * 3_600) < 120 }) == true,
                          "YouTube thumbnail, missing values, and 18小时前 counted back from now")
    }

    @MainActor
    private static func checkRound7PublishedPerformance(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let accounts = (0..<50).map {
            AccountRecord(id: "perf-\($0)", brand: "样本品牌 \($0 / 5)", platform: "B站", displayName: "\($0)")
        }
        guard let anchor = ReleaseEvidence.civilDay("2026-10-01") else {
            try requireRound7(false, "benchmark date")
            return
        }
        var state: [String: [[String: Any]]] = [:]
        var releases: [[String: Any]] = []
        for (accountIndex, account) in accounts.enumerated() {
            let rows: [[String: Any]] = (0..<50).map { index in
                let number = accountIndex * 50 + index
                let id = "BVround7-" + String(format: "%06d", number)
                let date = anchor.addingTimeInterval(Double((number % 27) * 86400 + (number % 3600)))
                releases.append(["id": "release-\(number)", "episodeId": "episode-\(number)", "platform": account.platform,
                                 "accountId": account.id, "platformPostId": id, "publishedUrl": "https://www.bilibili.com/video/\(id)"])
                return ["id": id, "title": "作品 \(number)", "publishedAt": date.timeIntervalSince1970,
                        "fetchedAt": anchor.timeIntervalSince1970, "views": number, "previousValues": ["views": number]]
            }
            state[account.id] = rows
        }
        store.accounts = accounts
        store.rawState["followerWorks"] = state
        store.rawState["releases"] = releases
        func timed<T>(_ query: () -> T) -> (T, Double) {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = query()
            return (result, Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let (works, worksCold) = timed { store.allPublishedWorks() }
        let (_, worksWarm) = timed { store.allPublishedWorks() }
        store.publishedWorksCache = nil
        let (entries, calendarCold) = timed { store.calendarEntries(fromDay: "2026-10-01", toDay: "2026-10-31") }
        let (_, calendarWarm) = timed { store.calendarEntries(fromDay: "2026-10-01", toDay: "2026-10-31") }
        try requireRound7(works.count == 2_500 && works.allSatisfy { $0.linkedItemID != nil }
                          && entries.count == 2_500, "published benchmark fixture coverage")
        let timing = String(format: "works %.3f/%.3f ms, calendar %.3f/%.3f ms", worksCold, worksWarm, calendarCold, calendarWarm)
        let limit: Double = _isDebugAssertConfiguration() ? 65 : 10
        print("round7-published-performance: \(timing) (cold/warm, 50×50 works, \(Int(limit)) ms limit)")
        try requireRound7(worksCold < limit && calendarCold < limit, "published work/calendar performance \(timing)")
    }
}
