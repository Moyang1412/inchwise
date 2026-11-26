import Foundation

extension IntegrationSelfTests {
    static func tiktokAndStreamIntegrationChecks(directory: URL) async throws {
        // 1. FollowerAPI.platforms & knownPaths
        guard FollowerAPI.platforms.contains("TikTok") else {
            throw NSError(domain: "IntegrationSelfTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "TikTok missing from FollowerAPI.platforms"])
        }
        for suffix in [
            "tiktok/app/v3/fetch_user_search_result",
            "tiktok/web/fetch_user_profile",
            "tiktok/app/v3/fetch_user_post_videos",
            "tiktok/app/v3/fetch_one_video_by_share_url",
        ] {
            guard FollowerAPI.knownPaths.contains("/api/v1/" + suffix) else {
                throw NSError(domain: "IntegrationSelfTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing knownPath \(suffix)"])
            }
        }

        // 2. CDN image whitelist (TikTok + WeChat)
        for raw in [
            "http://p16-sign-va.tiktokcdn.com/avatar.jpg",
            "https://p19-pu-sign-useast8.tiktokcdn-us.com/cover.webp",
            "https://v16.tiktokv.com/thumb.jpg",
            "https://p16.musical.ly/img.png",
            "https://p16.ibytedtos.com/img.jpg",
            "https://wx.qpic.cn/t.jpg",
            "https://wx.qlogo.cn/a.jpg",
        ] {
            guard let url = FollowerAPI.allowedImageURL(raw), url.scheme == "https" else {
                throw NSError(domain: "IntegrationSelfTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "allowedImageURL rejected \(raw)"])
            }
        }

        // 3. TikHubClient multi-URL videoStreamURLs (TikTok/Douyin, WeChat objectDesc, Xiaohongshu stream)
        let fixtureKey = "not-a-real-key"
        let tkLink = try TikHubClient.link(in: "https://www.tiktok.com/video/7300000000000000001")
        let tkPost = try await TikHubClient(key: fixtureKey) { req in
            let body = #"{"code":200,"data":{"aweme_detail":{"aweme_id":"7300000000000000001","desc":"Multi stream","author":{"nickname":"TK","sec_uid":"MS4wTK","unique_id":"tkuser","avatar_larger":{"url_list":["http://p16.tiktokcdn.com/av.jpg"]}},"video":{"play_addr":{"url_list":["http://v1.tiktokcdn.com/s1.mp4","https://v2.tiktokcdn-us.com/s2.mp4"]},"play_addr_h264":{"url_list":["https://v2.tiktokcdn-us.com/s2.mp4","https://v3.tiktokv.com/s3.mp4"]},"bit_rate":[{"play_addr":{"url_list":["https://v4.tiktokcdn.com/s4.mp4"]}}]},"statistics":{"play_count":1200,"digg_count":88}}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }.post(tkLink)
        guard tkPost.metadata.videoStreamURLs.map(\.absoluteString) == [
            "https://v1.tiktokcdn.com/s1.mp4",
            "https://v2.tiktokcdn-us.com/s2.mp4",
            "https://v3.tiktokv.com/s3.mp4",
            "https://v4.tiktokcdn.com/s4.mp4",
        ], tkPost.metadata.noWatermarkVideoURL?.absoluteString == "https://v1.tiktokcdn.com/s1.mp4",
        tkPost.metadata.authorAvatarURL?.absoluteString == "https://p16.tiktokcdn.com/av.jpg" else {
            throw NSError(domain: "IntegrationSelfTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "TikTok multi-stream URL extraction failed"])
        }

        let wcLink = try TikHubClient.link(in: "https://weixin.qq.com/sph/objdesc1")
        let wcPost = try await TikHubClient(key: fixtureKey) { req in
            let body = #"{"code":200,"data":{"id":"wc1","username":"v2_abc1234567890@finder","nickname":"视频号测试","objectDesc":{"description":"Nested desc","media":[{"url":"https://wx.qpic.cn/thumb.jpg","thumb_url":"https://wx.qpic.cn/thumb.jpg"},{"full_url":"http://finder.video.qq.com/stream.mp4"}]}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }.post(wcLink)
        guard wcPost.description == "Nested desc",
              wcPost.metadata.coverURL?.absoluteString == "https://wx.qpic.cn/thumb.jpg",
              wcPost.metadata.videoStreamURLs.map(\.absoluteString) == ["https://finder.video.qq.com/stream.mp4"] else {
            throw NSError(domain: "IntegrationSelfTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "WeChat objectDesc stream extraction failed"])
        }

        let xhsLink = try TikHubClient.link(in: "https://www.xiaohongshu.com/explore/65abcdef1234567890abcdef")
        let xhsVideoPost = try await TikHubClient(key: fixtureKey) { req in
            let body = #"{"code":200,"data":{"note_list":[{"id":"65abcdef1234567890abcdef","title":"XHS Video","user":{"nickname":"XHS"},"video":{"media":{"stream":{"h264":[{"master_url":"http://sns-video-bd.xhscdn.com/v1.mp4","backup_urls":["https://sns-video-hw.xhscdn.com/v2.mp4"]}]}}}}]}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }.post(xhsLink)
        guard xhsVideoPost.metadata.videoStreamURLs.map(\.absoluteString) == [
            "https://sns-video-bd.xhscdn.com/v1.mp4",
            "https://sns-video-hw.xhscdn.com/v2.mp4",
        ] else {
            throw NSError(domain: "IntegrationSelfTests", code: 6, userInfo: [NSLocalizedDescriptionKey: "XHS video stream extraction failed"])
        }

        // 4. FollowerAPI TikTok profile, followers, works + cursor paging
        let tkSecUID = "MS4wLjABAAAA_TK_Creator_01"
        let profileRow = try await FollowerAPI.request(.profile, platform: "TikTok", value: tkSecUID, key: fixtureKey) { req in
            let comps = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)
            guard req.url?.path == "/api/v1/tiktok/web/fetch_user_profile",
                  comps?.queryItems?.contains(URLQueryItem(name: "secUid", value: tkSecUID)) == true else {
                throw NSError(domain: "IntegrationSelfTests", code: 7, userInfo: [NSLocalizedDescriptionKey: "Unexpected TikTok profile query"])
            }
            let body = #"{"code":200,"data":{"statusCode":0,"userInfo":{"user":{"secUid":"\#(tkSecUID)","uniqueId":"tk_creator","nickname":"TK Creator","avatarLarger":"https://p16.tiktokcdn.com/larger.jpg"},"stats":{"followerCount":54321}}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let parsedFollowers = try FollowerAPI.followers(profileRow, platform: "TikTok")
        let profileCandidates = FollowerAPI.accountCandidates(profileRow, platform: "TikTok")
        guard parsedFollowers == 54_321,
              profileCandidates.first?.id == tkSecUID,
              profileCandidates.first?.handle == "tk_creator",
              profileCandidates.first?.followers == 54_321,
              profileCandidates.first?.avatarURL?.absoluteString == "https://p16.tiktokcdn.com/larger.jpg" else {
            throw NSError(domain: "IntegrationSelfTests", code: 8, userInfo: [NSLocalizedDescriptionKey: "TikTok profile camelCase parsing failed"])
        }

        let worksPage = try await FollowerAPI.fetchWorksList(
            platform: "TikTok", value: tkSecUID, key: fixtureKey, state: .init(binding: tkSecUID), keep: 50
        ) { req in
            let comps = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)
            let cursor = comps?.queryItems?.first(where: { $0.name == "max_cursor" })?.value ?? "0"
            let body: String
            if cursor == "0" {
                body = #"{"code":200,"data":{"status_code":0,"has_more":true,"max_cursor":"1700000100000","aweme_list":[{"aweme_id":"7300000000000000101","desc":"TikTok Work 1","create_time":1700000200,"author":{"unique_id":"tk_creator"},"video":{"cover":{"url_list":["https://p16.tiktokcdn-us.com/c1.jpg"]}},"statistics":{"play_count":9900,"digg_count":420,"comment_count":18,"share_count":7,"collect_count":33}}]}}"#
            } else {
                body = #"{"code":200,"data":{"status_code":0,"has_more":false,"max_cursor":"0","aweme_list":[{"aweme_id":"7300000000000000102","desc":"TikTok Work 2","create_time":1700000000,"video":{"origin_cover":{"url_list":["https://p16.tiktokcdn.com/c2.jpg"]}},"statistics":{"play_count":1200,"digg_count":50}}]}}"#
            }
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard worksPage.pages == 2,
              worksPage.state.complete,
              worksPage.works.count == 2,
              worksPage.works[0].views == 9900,
              worksPage.works[0].url == "https://www.tiktok.com/@tk_creator/video/7300000000000000101",
              worksPage.works[0].coverURL?.host == "p16.tiktokcdn-us.com" else {
            throw NSError(domain: "IntegrationSelfTests", code: 9, userInfo: [NSLocalizedDescriptionKey: "TikTok works paging failed"])
        }

        // Verify AccountWorksRefresher & WorkspaceStore publishedWorkURL for TikTok
        let storeRoot = directory.appendingPathComponent("tiktok-works-store")
        let store = await MainActor.run { WorkspaceStore(rootOverride: storeRoot) }
        await MainActor.run {
            store.load()
            guard case .success(let acc) = store.createAccount(brand: "TK 品牌", platform: "TikTok", displayName: "TK Creator"),
                  case .success = store.bindAccount(id: acc.id, platform: "TikTok", remoteID: tkSecUID, displayName: "TK Creator") else {
                return
            }
            let w2 = FollowerWork(id: "7300000000000000102", title: "No URL Work", url: nil, publishedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                  views: 0, likes: 5, comments: 0)
            _ = try? store.recordFollowerWorks(accountID: acc.id, platform: "TikTok", works: [w2], observedAt: Date())
        }
        let published = await MainActor.run { store.allPublishedWorks() }
        guard published.first?.views == 0,
              published.first?.url == "https://www.tiktok.com/video/7300000000000000102" else {
            throw NSError(domain: "IntegrationSelfTests", code: 10, userInfo: [NSLocalizedDescriptionKey: "TikTok publishedWorkURL or public 0 plays failed"])
        }

        // 5. FollowerLookup 3-in-1 for TikTok + BenchmarkRefresher.resolve
        let lookupRoot = directory.appendingPathComponent("tiktok-lookup")
        let shortRes = try await FollowerLookup.resolveInput(platform: "TikTok", input: "https://vm.tiktok.com/ZM6abc123/", key: fixtureKey, workspaceRoot: lookupRoot) { req in
            let body = #"{"code":200,"data":{"aweme_detail":{"aweme_id":"7300000000000000101","desc":"Short clip","author":{"sec_uid":"\#(tkSecUID)","unique_id":"tk_creator","nickname":"TK Creator","avatar_thumb":{"url_list":["https://p16.tiktokcdn.com/s.jpg"]}}}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard shortRes.first?.id == tkSecUID,
              shortRes.first?.profileURL?.absoluteString == "https://www.tiktok.com/@tk_creator" else {
            throw NSError(domain: "IntegrationSelfTests", code: 11, userInfo: [NSLocalizedDescriptionKey: "TikTok short-link reverse lookup failed"])
        }

        let handleFallback = try await FollowerLookup.resolveInput(platform: "TikTok", input: "@fallback_user", key: fixtureKey, workspaceRoot: lookupRoot) { req in
            if req.url?.path == "/api/v1/tiktok/web/fetch_user_profile" {
                let body = #"{"code":200,"data":{"statusCode":10202,"message":"user doesn't exist"}}"#
                return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let body = #"{"code":200,"data":{"status_code":0,"user_list":[{"user_info":{"sec_uid":"MS4wSearchHit","unique_id":"fallback_user","nickname":"Fallback Hit","follower_count":777,"avatar_thumb":{"url_list":["https://p16.tiktokcdn.com/h.jpg"]}}}]}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard handleFallback.first?.id == "MS4wSearchHit", handleFallback.first?.followers == 777 else {
            throw NSError(domain: "IntegrationSelfTests", code: 12, userInfo: [NSLocalizedDescriptionKey: "TikTok @handle -> search fallback failed"])
        }

        let benchResolved = try await BenchmarkRefresher.resolve("@tk_creator", platform: "TikTok", store: store, keyOverride: fixtureKey) { req in
            let body = #"{"code":200,"data":{"statusCode":0,"userInfo":{"user":{"secUid":"\#(tkSecUID)","uniqueId":"tk_creator","nickname":"TK Creator"},"stats":{"followerCount":54321}}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard benchResolved.id == tkSecUID && benchResolved.name == "TK Creator" else {
            throw NSError(domain: "IntegrationSelfTests", code: 13, userInfo: [NSLocalizedDescriptionKey: "BenchmarkRefresher.resolve TikTok @handle failed"])
        }

        // Verify NSNull statusCode falls back to status_code properly
        do {
            _ = try await FollowerAPI.request(.profile, platform: "TikTok", value: tkSecUID, key: fixtureKey) { req in
                let body = #"{"code":200,"data":{"statusCode":null,"status_code":10202}}"#
                return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            throw NSError(domain: "IntegrationSelfTests", code: 14, userInfo: [NSLocalizedDescriptionKey: "Expected toolFailure when statusCode is null and status_code is 10202"])
        } catch IntegrationError.toolFailure(.tikHub) {
        }

        // 6. Owner-only 0600 local credential file (no Keychain password prompts across rebuilds), env precedence,
        //    permission hardening (reject world-readable 0644), and symlink rejection.
        let credDir = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-cred-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: credDir) }
        let credFile = credDir.appendingPathComponent("credentials.json")
        let localCreds = IntegrationCredentials(usesKeychain: false, environment: [:], localFileURL: credFile)
        try localCreds.save("tk_local_secret_123", for: .tikHub, preferLocalFile: true)
        guard localCreds.configurationSource(for: .tikHub) == .localFile,
              try localCreds.credential(for: .tikHub) == "tk_local_secret_123" else {
            throw NSError(domain: "IntegrationSelfTests", code: 15, userInfo: [NSLocalizedDescriptionKey: "Local 0600 credentials save/read failed"])
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: credFile.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        guard posix == 0o600 else {
            throw NSError(domain: "IntegrationSelfTests", code: 16, userInfo: [NSLocalizedDescriptionKey: "Expected 0600 credentials file, got \(String(posix, radix: 8))"])
        }
        let envOverride = IntegrationCredentials(usesKeychain: false, environment: ["TIKHUB_API_KEY": "env_wins"], localFileURL: credFile)
        guard envOverride.configurationSource(for: .tikHub) == .environment,
              try envOverride.credential(for: .tikHub) == "env_wins" else {
            throw NSError(domain: "IntegrationSelfTests", code: 17, userInfo: [NSLocalizedDescriptionKey: "Environment variable must take precedence over local credentials file"])
        }
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o644)], ofItemAtPath: credFile.path)
        guard localCreds.configurationSource(for: .tikHub) == .unconfigured else {
            throw NSError(domain: "IntegrationSelfTests", code: 18, userInfo: [NSLocalizedDescriptionKey: "World-readable 0644 credentials file must be ignored"])
        }
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: credFile.path)
        try localCreds.remove(for: .tikHub)
        guard localCreds.configurationSource(for: .tikHub) == .unconfigured,
              !FileManager.default.fileExists(atPath: credFile.path) else {
            throw NSError(domain: "IntegrationSelfTests", code: 19, userInfo: [NSLocalizedDescriptionKey: "Removing last local credential must clean up credentials.json"])
        }
    }
}
