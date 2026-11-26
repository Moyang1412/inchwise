import AVFoundation
import Foundation

enum IntegrationSelfTests {
    private static let fixtureKey = "not-a-real-key"

    static func run() async -> Int32 {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-integrations-test-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            try await credentialsAndErrors()
            try await refreshReliability()
            try await checkRound2FollowerRefresh(root: directory.appendingPathComponent("follower-refresh"))
            try await web(directory: directory)
            try await documents(directory: directory)
            try await audio(directory: directory)
            try await platformPosts()
            try await wechatChannelsAndReverseLookup(directory: directory)
            try await tiktokAndStreamIntegrationChecks(directory: directory)
            try await m3QuotaAndDiagnosticsChecks(directory: directory)
            let budget = directory.appendingPathComponent("budget")
            let path = "/api/v1/youtube/web_v2/search_channels"
            try check(FollowerAPI.monthlyRequestLimit == 5_000, "US$50 monthly ceiling")
            let month = budget.appendingPathComponent(String(FollowerAPI.day().prefix(7)) + ".json")
            try FileManager.default.createDirectory(at: budget, withIntermediateDirectories: true)
            try JSONEncoder().encode(FollowerAPI.monthlyRequestLimit - 2).write(to: month)
            for _ in 0..<2 { try FollowerAPI.reserve(path: path, root: budget) }
            try await expectFailure("预算") { try FollowerAPI.reserve(path: path, root: budget) }
            try await expectFailure("未知") { try FollowerAPI.reserve(path: "/unknown", root: budget) }
            try check(FollowerAPI.candidates(["channels":[["channel_id":"UCexample","title":"示例"]]], platform:"YouTube").first?.0 == "UCexample", "Formatted channel ID")
            try check(try FollowerAPI.followers(["data":["subscriber_count":"9.84万位订阅者"]], platform:"YouTube") == 98400, "Public subscriber count")
            try await expectFailure("未返回") { try FollowerAPI.followers([:],platform:"B站") }
            print("Integration self-test passed: credentials, DeepSeek web/image, OCR/files, ASR/TTS, TikHub (5 platforms); mocked HTTP")
            return 0
        } catch {
            fputs("Integration self-test failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    @MainActor
    private static func refreshReliability() async throws {
        let clock = ContinuousClock()
        let start = clock.now
        var requests: [String] = []
        let client = IntegrationHTTP(provider: .tikHub, key: fixtureKey) { request in
            if request.url?.path == "/offline" { throw URLError(.notConnectedToInternet) }
            return try response(request, .tikHub, "/success", method: "GET", text: "{}")
        }
        let offline = try await AccountRefreshReport<Int>.collect(["success", "offline", "skip", "skip-again"]) { id in
            requests.append(id)
            _ = try await client.request("/\(id)", method: "GET", timeout: IntegrationLimits.followerRequest)
            return 1
        }
        let elapsed = start.duration(to: clock.now).components
        let milliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
        try check(requests == ["success", "offline"] && offline.succeeded == ["success": 1] &&
                  offline.failed.keys.sorted() == ["offline"] && offline.skippedOffline == ["skip", "skip-again"], "offline batch stops immediately")

        let slow = IntegrationHTTP(provider: .tikHub, key: fixtureKey) { request in
            try await Task.sleep(for: .seconds(5))
            return try response(request, .tikHub, "/slow", method: "GET", text: "{}")
        }
        let deadline = try await AccountRefreshReport<Int>.collect(["success", "slow", "skip"], budget: 0.1) { id in
            if id != "success" { _ = try await slow.request("/\(id)", method: "GET") }
            return 1
        }
        try check(deadline.succeeded == ["success": 1] && deadline.failed.isEmpty && deadline.skippedByDeadline == ["slow", "skip"], "deadline retains finished accounts")
        let task = Task { @MainActor in
            try await AccountRefreshReport<Int>.collect(["success", "slow"]) { id in
                if id == "slow" { _ = try await slow.request("/slow", method: "GET") }
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        do {
            _ = try await task.value
            throw FixtureFailure("Cancelled batch returned a writable partial result")
        } catch is CancellationError {}
        print(String(format: "refresh-deadline-offline-cancellation: PASS (%.3f ms offline batch)", milliseconds))
    }

    private static func credentialsAndErrors() async throws {
        let isolated = IntegrationCredentials(usesKeychain: false, environment: [:])
        try await expectFailure("配置 DeepSeek") { try isolated.credential(for: .deepSeek) }
        let environment = IntegrationCredentials(usesKeychain: false, environment: ["TIKHUB_API_KEY": " \(fixtureKey)\n"])
        try check(environment.credential(for: .tikHub) == fixtureKey, "Environment key normalization")
        try check(IntegrationCredentials.normalizedKey("Bearer value") == nil, "Reject authorization header pasted as key")

        let noRequest = DeepSeekClient(key: fixtureKey) { _ in throw FixtureFailure("Invalid input reached HTTP") }
        try await expectFailure("128") { try await noRequest.search(String(repeating: "字", count: 129)) }
        try await expectFailure("公开网页") { try await noRequest.fetch(URL(fileURLWithPath: "/tmp/fixture")) }
        try await expectFailure("有效的 WAV") { try await noRequest.transcribeWAV(Data([1, 2, 3])) }
        for status in [302, 401, 402, 429, 503] {
            let client = DeepSeekClient(key: fixtureKey) { request in
                try response(request, .deepSeek, "/v1/tools/search", status: status, text: fixtureKey)
            }
            try await expectFailure("\(status)") { try await client.search("fixture") }
        }
    }

    private static func web(directory: URL) async throws {
        let image = directory.appendingPathComponent("reference.png")
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jW5kAAAAASUVORK5CYII=")!
        try pixel.write(to: image)
        let client = DeepSeekClient(key: fixtureKey) { request in
            let path = request.url?.path
            let payload = try json(request)
            if path == "/v1/tools/search" {
                try check(payload["query"] as? String == "test query" && payload["count"] as? Int == 10, "Search payload")
                return try response(request, .deepSeek, "/v1/tools/search", text: #"{"results":[{"title":"Site","url":"https://example.com/fact","summary":"Source summary"},{"title":"Invalid","url":"file:///tmp/fixture"}]}"#)
            }
            if path == "/v1/tools/fetch" {
                try check(payload["url"] as? String == "https://example.com/fact", "Fetch payload")
                return try response(request, .deepSeek, "/v1/tools/fetch", text: #"{"title":"Site","content":"Source content"}"#)
            }
            try check(payload["model"] as? String == "deepseek-flash" && payload["stream"] as? Bool == false, "Chat model and response mode")
            try check((payload["safety_check"] as? [String: String])?["level"] == "high", "Safety check")
            let messages = payload["messages"] as? [[String: Any]]
            let tools = (payload["tools"] as? [[String: String]])?.compactMap { $0["type"] }
            if messages?.first?["role"] as? String == "system" {
                try check(tools == nil && messages?.last?["content"] as? String == "draft", "Studio prompt stays non-web")
                return try response(request, .deepSeek, "/chat/completions", text: #"{"choices":[{"finish_reason":"stop","message":{"content":"Draft output"}}]}"#)
            }
            try check(tools == ["deepseek_web_search", "deepseek_read_url"], "Web tools declared")
            let thinking = (payload["thinking"] as? [String: String])?["type"]
            if let blocks = messages?.last?["content"] as? [[String: Any]] {
                try check(thinking == "disabled" && blocks.first?["text"] as? String == "find it", "Image question")
                try check((blocks.last?["image_url"] as? [String: String])?["url"] == "data:image/png;base64,\(pixel.base64EncodedString())", "Image attachment format")
                return try response(request, .deepSeek, "/chat/completions", text: #"{"choices":[{"finish_reason":"stop","message":{"content":"Image result","server_tool_calls":[{"calls":[{"kind":"image_search","status":"completed","sources":[{"url":"https://example.com/credit","image_url":"https://example.com/pixel.png"}]}]}]}}]}"#)
            }
            if messages?.last?["content"] as? String == "filtered" {
                return try response(request, .deepSeek, "/chat/completions", text: #"{"choices":[{"finish_reason":"content_filter","message":{"content":null}}]}"#)
            }
            try check(thinking == "enabled", "Thinking mode")
            return try response(request, .deepSeek, "/chat/completions", text: #"{"choices":[{"finish_reason":"length","message":{"content":"Partial answer","annotations":[{"type":"url_citation","url_citation":{"url":"https://example.com/fact","title":"Site"}}],"server_tool_calls":[{"calls":[{"kind":"deep_search","status":"completed"},{"kind":"deep_fetch","status":"failed"}]}]}}]}"#)
        }
        let results = try await client.search(" test query ")
        try check(results.count == 1 && results.first?.summary == "Source summary", "Search hit and URL filtering")
        let page = try await client.fetch(URL(string: "https://example.com/fact")!)
        try check(page.content == "Source content", "Fetched page")
        let research = try await client.research("question", deep: true)
        try check(research.truncated && research.completedCalls == 1 && research.failedCalls == 1 && research.citations.first?.title == "Site", "Chat status, truncation and citations")
        let imageResult = try await client.research("find it", deep: false, image: image)
        try check(imageResult.imageResults.first?.imageURL == "https://example.com/pixel.png", "Image search result")
        let script = try await client.generateScript(system: "test", user: "draft")
        try check(script == "Draft output", "Studio script result")
        try await expectFailure("审核未通过") { try await client.research("filtered", deep: false) }
    }

    private static func documents(directory: URL) async throws {
        let document = directory.appendingPathComponent("fixture.pdf")
        try Data("fixture only".utf8).write(to: document)
        let requests = ObservedRequests()
        let client = DeepSeekClient(key: fixtureKey) { request in
            let path = request.url?.path ?? ""
            await requests.record(path)
            switch path {
            case "/v1/tools/ocr":
                try check(contains(request, "name=\"purpose\"\r\n\r\ntext_recognition") && contains(request, "filename=\"document.pdf\""), "OCR multipart purpose and name")
                return try response(request, .deepSeek, path, text: #"{"page_count":2,"pages":[{"index":1,"text":"Second","finish_reason":"length"},{"index":0,"text":"<｜ref｜>First<｜/ref｜>","finish_reason":"stop"}]}"#)
            case "/files":
                try check(contains(request, "name=\"purpose\"\r\n\r\nrich_layout_recognition") && contains(request, "name=\"expires_after[seconds]\"\r\n\r\n3600"), "File purpose and expiry")
                return try response(request, .deepSeek, path, text: #"{"id":"file-api-fixture"}"#)
            case "/chat/completions":
                let payload = try json(request)
                let blocks = (payload["messages"] as? [[String: Any]])?.last?["content"] as? [[String: String]]
                try check(blocks?.first == ["type": "file", "file_id": "file-api-fixture"] && payload["tools"] == nil, "Document in a non-web chat")
                return try response(request, .deepSeek, path, text: #"{"choices":[{"finish_reason":"stop","message":{"content":"Document answer"}}]}"#)
            case "/files/file-api-fixture":
                return try response(request, .deepSeek, path, method: "DELETE", text: #"{"deleted":true}"#)
            default:
                throw FixtureFailure("Unexpected document request")
            }
        }
        let ocr = try await client.recognizeText(in: document)
        try check(ocr.text == "第 1 页\nFirst\n\n第 2 页\nSecond" && ocr.truncatedPages == [2], "OCR page sequence and partial page notice")
        let answer = try await client.question("question", aboutDocument: document, richLayout: true)
        try check(answer.text == "Document answer", "Document answer")
        let paths = await requests.entries
        try check(paths == ["/v1/tools/ocr", "/files", "/chat/completions", "/files/file-api-fixture"], "Stored file cleaned up after answer")
        let timedOut = DeepSeekClient(key: fixtureKey) { request in
            try response(request, .deepSeek, "/v1/tools/ocr", text: #"{"error":{"code":"gateway_timeout_error","message":"fixture"}}"#)
        }
        try await expectFailure("504") { try await timedOut.recognizeText(in: document) }
    }

    private static func audio(directory: URL) async throws {
        let pcm = Data([50, 0, 0, 0, 1, 0])
        let parts = ObservedRequests()
        let client = DeepSeekClient(key: fixtureKey) { request in
            if request.url?.path == "/v1/tools/tts" {
                let payload = try json(request)
                try check(payload["text"] as? String == "说给你听" && payload["voice_id"] as? String == "tide" && payload["format"] as? String == "pcm", "TTS payload")
                return try response(request, .deepSeek, "/v1/tools/tts", mime: "audio/pcm", data: pcm)
            }
            let prefix = Data("Content-Type: audio/wav\r\n\r\n".utf8)
            try check(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true, "ASR multipart")
            guard let body = request.httpBody, let audioStart = body.range(of: prefix)?.upperBound,
                  let audioEnd = body.range(of: Data("\r\n--Inchwise-".utf8), in: audioStart..<body.endIndex)?.lowerBound else {
                throw FixtureFailure("ASR audio body")
            }
            let wav = body.subdata(in: audioStart..<audioEnd)
            try check(WAVContainer.validated(wav) != nil && wav.count < 8 * 1024 * 1024, "ASR receives bounded PCM WAV")
            let part = await parts.record(String(wav.count))
            return try response(request, .deepSeek, "/v1/tools/asr", text: "{\"text\":\"Segment \(part)\"}")
        }
        let speech = try await client.synthesize("说给你听", voice: .tide)
        try check(WAVContainer.validated(speech) != nil && speech.suffix(pcm.count) == pcm, "TTS WAV frame and payload")
        let narration = directory.appendingPathComponent("narration.wav")
        try speech.write(to: narration)
        let format = try AVAudioFile(forReading: narration).fileFormat
        try check(format.sampleRate == 24000 && format.channelCount == 1, "WAV sample rate and channel count")
        let manual = try await client.transcribeWAV(speech)
        try check(manual == "Segment 1", "ASR transcript")

        guard SpeechTranscription.hasFFmpeg else {
            print("Integration self-test: FFmpeg unavailable; skipped local audio segmentation fixture")
            return
        }
        let source = directory.appendingPathComponent("audio.wav")
        try WAVContainer.encode(monoPCM16: Data(count: 111 * 16000 * 2), sampleRate: 16000).write(to: source)
        let progress = ObservedRequests()
        let transcript = try await SpeechTranscription.run(source: source, client: client) { current, total in
            await progress.record("\(current)/\(total)")
        }
        let sizes = await parts.entries.compactMap(Int.init)
        let steps = await progress.entries
        try check(transcript == "Segment 2\n\nSegment 3" && steps == ["1/2", "2/2"] && sizes.count == 3 && sizes[1] > sizes[2], "Ordered chunked audio and progress")
        try WAVContainer.encode(monoPCM16: Data(count: 1801 * 16000 * 2), sampleRate: 16000).write(to: source)
        try await expectFailure("没有上传任何音频") { try await SpeechTranscription.run(source: source, client: client) { _, _ in } }
        let afterOversize = await parts.entries.count
        try check(afterOversize == 3, "Oversized audio rejected before transport")
    }

    private static func platformPosts() async throws {
        let samples: [(TikHubClient.Platform, String, String, String, String)] = [
            (.douyin, "https://v.douyin.com/fixture/", "douyin/web/fetch_one_video_by_share_url", "share_url",
             #"{"aweme_detail":{"aweme_id":"123","desc":"Fixture\nCaption","author":{"nickname":"Author"},"create_time":1700000000,"statistics":{"digg_count":0,"comment_count":null,"collect_count":-1}},"filter_detail":{}}"#),
            (.xiaohongshu, "https://www.xiaohongshu.com/explore/fixture?xsec_token=A+B=", "xiaohongshu/app_v2/get_image_note_detail", "share_text",
             #"{"data":{"note_list":[{"id":"123","title":"Fixture","user":{"nickname":"Author"},"time":1700000000000,"liked_count":"0"}]}}"#),
            (.bilibili, "https://b23.tv/fixture", "bilibili/web/fetch_one_video_v3", "url",
             #"{"data":{"View":{"bvid":"BVfixture","title":"Fixture","owner":{"name":"Author"},"pubdate":1700000000,"stat":{"like":0}}}}"#),
            (.wechat, "https://weixin.qq.com/sph/fixture", "wechat_channels/v2/fetch_video_detail", "share_url",
             #"{"id":"123","description":"Fixture","nickname":"Author","create_time":1700000000,"like_count":0}"#),
            (.tiktok, "https://www.tiktok.com/@author/video/123", "tiktok/app/v3/fetch_one_video_by_share_url", "share_url",
             #"{"aweme_list":[{"aweme_id":"123","desc":"Fixture","author":{"nickname":"Author"},"create_time":1700000000,"statistics":{"digg_count":0}}]}"#),
        ]
        for (platform, url, path, field, data) in samples {
            let link = try TikHubClient.link(in: "分享文案：\(url) 。")
            try check(link.platform == platform && link.url.absoluteString == url, "Route sharing URL for \(platform.rawValue)")
            let client = TikHubClient(key: fixtureKey) { request in
                let method = platform == .wechat ? "POST" : "GET"
                if platform == .wechat {
                    let payload = try json(request)
                    try check(payload[field] as? String == url && payload["raw"] as? Bool == false, "WeChat request body")
                } else {
                    let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
                    try check(components?.queryItems == [URLQueryItem(name: field, value: url)], "Exact query parameter: \(platform.rawValue)")
                    if platform == .xiaohongshu { try check(components?.percentEncodedQuery?.contains("%2B") == true, "Plus encoded in signed link") }
                }
                return try response(request, .tikHub, "/api/v1/\(path)", method: method, text: "{\"code\":200,\"data\":\(data)}")
            }
            let post = try await client.post(link)
            try check(post.title == "Fixture" && post.author == "Author" && post.publishedAt?.timeIntervalSince1970 == 1700000000, "Normalize post for \(platform.rawValue)")
            try check(post.metrics.count == 1 && post.metrics.first?.label == "点赞" && post.metrics.first?.value == 0, "Preserve zero and omit missing counts")
        }
        try await expectFailure("未识别") { try TikHubClient.link(in: "https://v.douyin.com.evil.invalid/123") }
        try await expectFailure("未识别") { try TikHubClient.link(in: "https://fake@v.douyin.com/123") }
        try await expectFailure("只查询一个") { try TikHubClient.link(in: "https://v.douyin.com/123 https://b23.tv/fixture") }
        let link = try TikHubClient.link(in: "https://v.douyin.com/fixture")
        let failed = TikHubClient(key: fixtureKey) { request in
            try response(request, .tikHub, "/api/v1/douyin/web/fetch_one_video_by_share_url", method: "GET",
                         text: #"{"code":200,"data":{"filter_detail":{"reason":"fixture"},"aweme_detail":{"aweme_id":"123","desc":"Should not display"}}}"#)
        }
        try await expectFailure("未返回可读") { try await failed.post(link) }
    }

    private static func wechatChannelsAndReverseLookup(directory: URL) async throws {
        try check(FollowerAPI.platforms.contains("视频号"), "视频号 in FollowerAPI.platforms")
        for suffix in ["wechat_search/v2/fetch_search", "wechat_channels/v2/fetch_user_profile",
                       "wechat_channels/v2/fetch_user_videos", "wechat_channels/v2/fetch_channel_id_to_username",
                       "youtube/web_v2/get_video_info_v2"] {
            try check(FollowerAPI.knownPaths.contains("/api/v1/" + suffix), "knownPath \(suffix)")
        }
        try check(FollowerAPI.allowedImageURL("http://wx.qlogo.cn/mmhead/abc")?.scheme == "https", "qlogo.cn allowed")
        try check(FollowerAPI.allowedImageURL("https://finder.video.qq.com/cover.jpg") != nil, "finder.video.qq.com allowed")
        try check(FollowerAPI.allowedImageURL("https://wx.qpic.cn/avatar.png") != nil, "qpic.cn allowed")

        let searchPayload: [String: Any] = ["items": [
            ["jumpInfo": ["userName": "gh_official_123"], "nickName": "公众号号"],
            ["jumpInfo": ["userName": "v2_060000231003b20faec8c4e48b1ac6d4ca05eb35b077@finder"],
             "nickName": "墨点视频号", "headUrl": "https://wx.qlogo.cn/mmhead/finder1", "fans_count": 3210],
        ]]
        let filtered = FollowerAPI.accountCandidates(searchPayload, platform: "视频号")
        try check(filtered.count == 1 && filtered.first?.id.hasSuffix("@finder") == true && filtered.first?.followers == 3210,
                  "WeChat search strictly filters v2_...@finder")

        let finderID = "v2_060000231003b20faec8c4e48b1ac6d4ca05eb35b077@finder"
        let wechatProfileRow = try await FollowerAPI.request(.profile, platform: "视频号", value: finderID, key: fixtureKey) { req in
            try check(req.timeoutInterval >= 30, "WeChat profile timeout >= 30s")
            let body = try json(req)
            try check(body["username"] as? String == finderID && body["raw"] as? Bool == false, "WeChat profile POST body")
            return try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_user_profile", method: "POST",
                                text: #"{"code":200,"data":{"username":"\#(finderID)","nickname":"墨点视频号","fans_count":4321,"head_url":"https://wx.qlogo.cn/mmhead/p"}}"#)
        }
        try check(try FollowerAPI.followers(wechatProfileRow, platform: "视频号") == 4321, "WeChat fans_count")

        let worksPage1 = try await FollowerAPI.request(.works, platform: "视频号", value: finderID, key: fixtureKey) { req in
            try check(req.timeoutInterval >= 30, "WeChat works timeout >= 30s")
            let body = try json(req)
            try check(body["last_buffer"] as? String == "" && body["raw"] as? Bool == false, "WeChat works POST body")
            return try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_user_videos", method: "POST",
                                text: #"{"code":200,"data":{"up_continue":true,"last_buffer":"buf_2","videos":[{"id":"obj1","title":"视频号作品1","read_count":880,"like_count":42,"comment_count":5,"forward_count":11,"fav_count":9,"create_time":1700000000,"media":{"url":"https://finder.video.qq.com/video.mp4","thumb_url":"https://wx.qpic.cn/t1"}}]}}"#)
        }
        let parsedWorks = FollowerAPI.workStats(worksPage1, platform: "视频号")
        try check(parsedWorks.count == 1 && parsedWorks[0].views == 880 && parsedWorks[0].shares == 11
                  && parsedWorks[0].collects == 9 && parsedWorks[0].coverURL?.absoluteString == "https://wx.qpic.cn/t1",
                  "WeChat workStats mapping prefers thumb_url over video url")
        try check(FollowerAPI.nextWorksPage(worksPage1, platform: "视频号") == ["last_buffer": "buf_2"], "WeChat cursor paging")

        // Verify TikHubClient WeChat cover precedence (thumb_url before video url, and video-only url rejected as cover).
        let wechatLink = try TikHubClient.link(in: "分享视频号链接:https://weixin.qq.com/sph/xyz789.")
        try check(wechatLink.platform == .wechat && wechatLink.url.absoluteString == "https://weixin.qq.com/sph/xyz789",
                  "Strip trailing period from share URL")
        let wcClient = TikHubClient(key: fixtureKey) { req in
            try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_video_detail", method: "POST",
                         text: #"{"code":200,"data":{"id":"w2","username":"\#(finderID)","nickname":"墨点视频号","title":"封面优先","media":{"url":"https://finder.video.qq.com/video.mp4","thumb_url":"https://wx.qpic.cn/t1"}}}"#)
        }
        let wcPost = try await wcClient.post(wechatLink)
        try check(wcPost.metadata.coverURL?.absoluteString == "https://wx.qpic.cn/t1"
                  && wcPost.metadata.noWatermarkVideoURL?.absoluteString == "https://finder.video.qq.com/video.mp4",
                  "TikHubClient WeChat coverURL prefers thumb_url over mp4 url")
        let wcNoThumbClient = TikHubClient(key: fixtureKey) { req in
            try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_video_detail", method: "POST",
                         text: #"{"code":200,"data":{"id":"w3","username":"\#(finderID)","nickname":"墨点视频号","title":"无封面","media":{"url":"https://finder.video.qq.com/video.mp4"}}}"#)
        }
        let wcNoThumbPost = try await wcNoThumbClient.post(wechatLink)
        try check(wcNoThumbPost.metadata.coverURL == nil, "TikHubClient WeChat coverURL ignores mp4 stream url")

        let root = directory.appendingPathComponent("reverse-lookup")
        let bVideo = try await FollowerLookup.resolveInput(platform: "B站", input: "https://www.bilibili.com/video/BV1test", key: fixtureKey, workspaceRoot: root) { req in
            try response(req, .tikHub, "/api/v1/bilibili/web/fetch_one_video_v3", method: "GET",
                         text: #"{"code":200,"data":{"data":{"View":{"bvid":"BV1test","title":"B站视频","owner":{"mid":602666692,"name":"墨点实验室","face":"http://i0.hdslb.com/bfs/face/a.jpg"},"pubdate":1700000000,"stat":{"view":100}}}}}"#)
        }
        try check(bVideo.first?.id == "602666692" && bVideo.first?.name == "墨点实验室" && bVideo.first?.avatarURL?.host == "i0.hdslb.com",
                  "B站 single-video reverse lookup")

        let wcVideo = try await FollowerLookup.resolveInput(platform: "视频号", input: "https://weixin.qq.com/sph/abc123", key: fixtureKey, workspaceRoot: root) { req in
            try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_video_detail", method: "POST",
                         text: #"{"code":200,"data":{"id":"1","username":"\#(finderID)","nickname":"墨点视频号","head_url":"https://wx.qlogo.cn/mmhead/w","title":"视频号分享"}}"#)
        }
        try check(wcVideo.first?.id == finderID && wcVideo.first?.avatarURL?.host == "wx.qlogo.cn", "视频号 single-video reverse lookup")

        let ytVideo = try await FollowerLookup.resolveInput(platform: "YouTube", input: "https://youtu.be/dQw4w9WgXcQ", key: fixtureKey, workspaceRoot: root) { req in
            try response(req, .tikHub, "/api/v1/youtube/web_v2/get_video_info_v2", method: "GET",
                         text: #"{"code":200,"data":{"channel_id":"UCxyz123456789012345678","channel_name":"MoyangYT","channel_handle":"@moyang","channel_follower_count":"1.5万","thumbnails":[{"url":"https://yt3.ggpht.com/yt1"}]}}"#)
        }
        try check(ytVideo.first?.id == "UCxyz123456789012345678" && ytVideo.first?.followers == 15_000, "YouTube single-video reverse lookup")

        let dyVideo = try await FollowerLookup.resolveInput(platform: "抖音", input: "https://www.douyin.com/video/7123456", key: fixtureKey, workspaceRoot: root) { req in
            try response(req, .tikHub, "/api/v1/douyin/web/fetch_one_video_by_share_url", method: "GET",
                         text: #"{"code":200,"data":{"aweme_detail":{"aweme_id":"7123456","desc":"抖音作品","author":{"sec_uid":"MS4wDyAuthor","nickname":"抖音作者","unique_id":"dy_handle","avatar_thumb":{"url_list":["https://p1.douyinpic.com/d.jpg"]}},"video":{"play_addr":{"url_list":["https://v26.douyinvod.com/nowm.mp4"]}},"statistics":{"digg_count":9}}}}"#)
        }
        try check(dyVideo.first?.id == "MS4wDyAuthor" && dyVideo.first?.handle == "dy_handle", "抖音 single-video reverse lookup")

        let xhsNote = try await FollowerLookup.resolveInput(platform: "小红书", input: "https://www.xiaohongshu.com/explore/65abcdef1234567890abcdef", key: fixtureKey, workspaceRoot: root) { req in
            try response(req, .tikHub, "/api/v1/xiaohongshu/app_v2/get_image_note_detail", method: "GET",
                         text: #"{"code":200,"data":{"note_list":[{"id":"65abcdef1234567890abcdef","title":"笔记","user":{"user_id":"5f1234567890abcdef123456","nickname":"小红书作者","red_id":"xhs1","imageb":"https://sns-avatar-qc.xhscdn.com/a.jpg"}}]}}"#)
        }
        try check(xhsNote.first?.id == "5f1234567890abcdef123456" && xhsNote.first?.handle == "xhs1", "小红书 single-note reverse lookup")

        let enriched = await FollowerLookup.enrichCandidate(
            FollowerCandidate(id: finderID, name: "墨点视频号", handle: finderID),
            platform: "视频号",
            key: fixtureKey
        ) { req in
            try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_user_profile", method: "POST",
                         text: #"{"code":200,"data":{"username":"\#(finderID)","nickname":"墨点视频号","fans_count":9876,"head_url":"https://wx.qlogo.cn/mmhead/e"}}"#)
        }
        try check(enriched.followers == 9876 && enriched.avatarURL?.host == "wx.qlogo.cn", "enrichCandidate populates followers and avatar")

        // Verify http:// share links upgrade to https:// and route to single-video reverse lookup across platforms.
        let httpCases: [(String, String, String, String, String)] = [
            ("视频号", "http://weixin.qq.com/sph/abc123", "/api/v1/wechat_channels/v2/fetch_video_detail", "POST",
             #"{"code":200,"data":{"id":"1","username":"\#(finderID)","nickname":"墨点视频号","title":"视频号HTTP"}}"#),
            ("B站", "http://b23.tv/abc123", "/api/v1/bilibili/web/fetch_one_video_v3", "GET",
             #"{"code":200,"data":{"data":{"View":{"bvid":"BVhttp","title":"B站HTTP","owner":{"mid":1001,"name":"UP主"}}}}}"#),
            ("小红书", "http://xhslink.com/a/abc123", "/api/v1/xiaohongshu/app_v2/get_image_note_detail", "GET",
             #"{"code":200,"data":{"note_list":[{"id":"n1","title":"笔记HTTP","user":{"user_id":"5f1234567890abcdef123456","nickname":"小红书HTTP"}}]}}"#),
            ("抖音", "http://v.douyin.com/iRNB5234/", "/api/v1/douyin/web/fetch_one_video_by_share_url", "GET",
             #"{"code":200,"data":{"aweme_detail":{"aweme_id":"a1","desc":"抖音HTTP","author":{"sec_uid":"MS4wHttp","nickname":"抖音HTTP"}}}}"#),
        ]
        for (plat, rawURL, expectedPath, method, payload) in httpCases {
            let hitPaths = ObservedRequests()
            let resolved = try await FollowerLookup.resolveInput(platform: plat, input: rawURL, key: fixtureKey, workspaceRoot: root) { req in
                let path = req.url?.path ?? ""
                await hitPaths.record(path)
                if path == "/api/v1/douyin/web/get_sec_user_id" {
                    return try response(req, .tikHub, path, method: "GET", text: #"{"code":200,"data":{}}"#)
                }
                return try response(req, .tikHub, expectedPath, method: method, text: payload)
            }
            let recordedPaths = await hitPaths.entries
            try check(recordedPaths.contains(expectedPath) && !resolved.isEmpty, "http:// share link routed for \(plat)")
        }

        // Verify baseResponse.ret != 0 (both Int -1 and String "-1") fails in TikHubClient and FollowerAPI.request.
        for retLiteral in ["-1", "\"-1\""] {
            let errClient = TikHubClient(key: fixtureKey) { req in
                try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_video_detail", method: "POST",
                             text: #"{"code":200,"data":{"baseResponse":{"ret":\#(retLiteral),"errMsg":"err"},"id":"stub","nickname":"stub"}}"#)
            }
            try await expectFailure("未返回可读") { try await errClient.post(wechatLink) }
            try await expectFailure("TikHub") {
                try await FollowerAPI.request(.profile, platform: "视频号", value: finderID, key: fixtureKey) { req in
                    try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_user_profile", method: "POST",
                                 text: #"{"code":200,"data":{"baseResponse":{"ret":\#(retLiteral),"errMsg":"err"}}}"#)
                }
            }
        }
        let okRetZero = try await FollowerAPI.request(.profile, platform: "视频号", value: finderID, key: fixtureKey) { req in
            try response(req, .tikHub, "/api/v1/wechat_channels/v2/fetch_user_profile", method: "POST",
                         text: #"{"code":200,"data":{"baseResponse":{"ret":"0"},"username":"\#(finderID)","fans_count":123}}"#)
        }
        try check(try FollowerAPI.followers(okRetZero, platform: "视频号") == 123, "baseResponse.ret == \"0\" succeeds")

        // WeChat Channels public profiles often return placeholder fans_count: 0 — never write fake 0, and skip nested 0 when real count exists.
        try await expectFailure("视频号公开主页隐藏粉丝数") {
            let zeroRow: FollowerAPI.Row = ["username": finderID, "nickname": "墨点实验室", "fans_count": 0]
            return try FollowerAPI.followers(zeroRow, platform: "视频号")
        }
        let nestedPositive: FollowerAPI.Row = ["fans_count": 0, "stats": ["fans_count": 888]]
        try check(try FollowerAPI.followers(nestedPositive, platform: "视频号") == 888, "WeChat skips placeholder 0 when real count exists")
        let zeroCand = FollowerAPI.accountCandidates(["username": finderID, "nickname": "墨点实验室", "fans_count": 0], platform: "视频号")
        try check(zeroCand.first?.followers == nil, "WeChat candidate hides placeholder 0 followers")

        // WeChat Channels real wxapp.tc.qq.com cover_url + cover_url_token extraction (and video stream rejection).
        let wechatWorkPayload: FollowerAPI.Row = [
            "videos": [[
                "id": "15062467461860040018",
                "title": "闻到花露水想起的事",
                "cover_img_url": "",
                "create_time": 1795586045,
                "like_count": 2,
                "media": [
                    "cover_url": "https://wxapp.tc.qq.com/251/20304/stodownload?encfilekey=abc123",
                    "cover_url_token": "tok_xyz",
                    "url": "https://wxapp.tc.qq.com/251/20302/stodownload?encfilekey=vid999",
                    "full_url": "https://wxapp.tc.qq.com/251/20302/stodownload?encfilekey=vid999&token=vtok",
                ],
            ]],
        ]
        let wechatParsed = FollowerAPI.workStats(wechatWorkPayload, platform: "视频号")
        try check(wechatParsed.first?.coverURL?.absoluteString == "https://wxapp.tc.qq.com/251/20304/stodownload?encfilekey=abc123&token=tok_xyz",
                  "WeChat wxapp.tc.qq.com cover_url + cover_url_token parsed")
        let wechatStreamOnly: FollowerAPI.Row = [
            "media": ["url": "https://wxapp.tc.qq.com/251/20302/stodownload?encfilekey=vid999"],
        ]
        try check(FollowerAPI.wechatWorkCover(wechatStreamOnly) == nil, "WeChat extensionless wxapp.tc.qq.com video url rejected as cover")

        // TikTok EU/regional CDN domains + cover_original_scale + photo post cover extraction.
        let tkEUWork: FollowerAPI.Row = [
            "aweme_list": [
                [
                    "aweme_id": "7711976390286904590",
                    "desc": "TikTok EU cover",
                    "create_time": 1795584443,
                    "video": [
                        "cover_original_scale": ["url_list": ["https://p16-pu-sign-no.tiktokcdn-eu.com/tos-eu/cover.jpeg"]],
                    ],
                ],
                [
                    "aweme_id": "7711976390286904591",
                    "desc": "TikTok photo post",
                    "create_time": 1795584444,
                    "image_post_info": [
                        "image_post_cover": ["display_image": ["url_list": ["https://p16.ibyteimg.com/tos/photo.webp"]]],
                    ],
                ],
            ],
        ]
        let tkParsed = FollowerAPI.workStats(tkEUWork, platform: "TikTok")
        try check(tkParsed.count == 2
                  && tkParsed[0].coverURL?.host == "p16-pu-sign-no.tiktokcdn-eu.com"
                  && tkParsed[1].coverURL?.host == "p16.ibyteimg.com",
                  "TikTok EU CDN and photo-post covers parsed")

        // YouTube Shorts number_of_views + /shorts/ URL + Atom RSS parsing & merging.
        let ytShortsPayload: FollowerAPI.Row = [
            "videos": [[
                "video_id": "TKOg6RiC96g",
                "title": "辞职开店，成了叫魄力，败了为什么就叫鲁莽？",
                "type": "SHORTS",
                "number_of_views": 858,
                "published_time": "",
                "thumbnails": [["url": "https://i.ytimg.com/vi/TKOg6RiC96g/oar2.jpg"]],
            ]],
        ]
        let ytShortsParsed = FollowerAPI.workStats(ytShortsPayload, platform: "YouTube")
        try check(ytShortsParsed.first?.views == 858
                  && ytShortsParsed.first?.url == "https://www.youtube.com/shorts/TKOg6RiC96g",
                  "YouTube Shorts parses number_of_views and /shorts/ URL")
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
         <entry>
          <yt:videoId>TKOg6RiC96g</yt:videoId>
          <title>辞职开店，成了叫魄力，败了为什么就叫鲁莽？</title>
          <link rel="alternate" href="https://www.youtube.com/shorts/TKOg6RiC96g"/>
          <published>2026-11-26T03:51:08+00:00</published>
          <media:group>
           <media:thumbnail url="https://i1.ytimg.com/vi/TKOg6RiC96g/hqdefault.jpg"/>
           <media:community>
            <media:starRating count="24"/>
            <media:statistics views="120"/>
           </media:community>
          </media:group>
         </entry>
        </feed>
        """
        let rssParsed = FollowerAPI.parseYouTubeRSSWorks(Data(rssXML.utf8))
        try check(rssParsed.count == 1 && rssParsed[0].publishedAt != nil && rssParsed[0].likes == 24 && rssParsed[0].views == 120,
                  "YouTube Atom RSS parses publishedAt, views, likes, and /shorts/ URL")
        let oldLongVideo = FollowerWork(id: "xoqv76O27tw", title: "Old Long Video", url: "https://www.youtube.com/watch?v=xoqv76O27tw",
                                        publishedAt: Date(timeIntervalSince1970: 1_700_000_000), views: 223, likes: nil, comments: nil)
        let mergedYT = FollowerAPI.mergeYouTubeWorks(videos: [oldLongVideo], shorts: ytShortsParsed, rss: rssParsed)
        try check(mergedYT.first?.id == "TKOg6RiC96g"
                  && mergedYT.first?.publishedAt == rssParsed[0].publishedAt
                  && mergedYT.first?.views == 858
                  && mergedYT.first?.likes == 24
                  && mergedYT.first?.coverURL?.absoluteString == "https://i.ytimg.com/vi/TKOg6RiC96g/oar2.jpg",
                  "YouTube merge puts RSS-dated Short first with max views and TikHub cover")
        try check(!FollowerAPI.isYouTubeChannelID("https://evil.example/UC123456789012")
                  && FollowerAPI.isYouTubeChannelID("UCjW2Avf4Jp82p6sUax7oZAg"),
                  "YouTube RSS channelID validation blocks SSRF")
    }

    private struct FixtureFailure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private actor ObservedRequests {
        private(set) var entries: [String] = []
        @discardableResult func record(_ entry: String) -> Int {
            entries.append(entry)
            return entries.count
        }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        guard try condition() else { throw FixtureFailure(label) }
    }

    private static func expectFailure<Value>(_ expected: String, _ operation: () async throws -> Value) async throws {
        do { _ = try await operation() }
        catch {
            try check(error.localizedDescription.contains(expected) && !error.localizedDescription.contains(fixtureKey), "Unexpected failure: \(error.localizedDescription)")
            return
        }
        throw FixtureFailure("Expected failure: \(expected)")
    }

    private static func json(_ request: URLRequest) throws -> [String: Any] {
        guard let bytes = request.httpBody, let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw FixtureFailure("Request JSON body")
        }
        return payload
    }

    private static func contains(_ request: URLRequest, _ text: String) -> Bool {
        request.httpBody?.range(of: Data(text.utf8)) != nil
    }

    private static func response(_ request: URLRequest, _ provider: IntegrationProvider, _ path: String,
                                 method: String = "POST", status: Int = 200, text: String) throws -> (Data, URLResponse) {
        try response(request, provider, path, method: method, status: status, mime: "application/json", data: Data(text.utf8))
    }

    private static func response(_ request: URLRequest, _ provider: IntegrationProvider, _ path: String,
                                 method: String = "POST", status: Int = 200, mime: String, data: Data) throws -> (Data, URLResponse) {
        guard let url = request.url, url.scheme == "https", url.host == provider.baseURL.host, url.path == path,
              request.httpMethod == method, request.value(forHTTPHeaderField: "Authorization") == "Bearer \(fixtureKey)",
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime]) else {
            throw FixtureFailure("Request route/method/authorization for \(provider.rawValue) \(path)")
        }
        return (data, response)
    }
}
