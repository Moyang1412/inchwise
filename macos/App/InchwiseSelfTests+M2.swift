import AppKit
import Foundation

private struct M2Failure: LocalizedError {
    let message: String
    var errorDescription: String? { "m2-features: \(message)" }
}

extension AppDelegate {
    @MainActor
    static func verifyM2Features(root: URL) -> String? {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do { try await runM2Checks(root: root); result = .success(()) }
            catch { result = .failure(error) }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            return "m2-features: 离线自测超时"
        }
        do {
            try result.get()
            print("m2-features: PASS (TikTok F6 UI/model, F8 TikTok/WeChat Benchmark, dual-engine BenchmarkVideoDownloader)")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @MainActor
    private static func runM2Checks(root: URL) async throws {
        func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw M2Failure(message: message) }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // 1. F6 Platform Model, AccountConnectSheet, AccountWorksSection, SidecarCollectReport
        try expect(AccountRecord.supportedPlatforms.contains("TikTok"), "AccountRecord.supportedPlatforms missing TikTok")
        try expect(!PublishedWork.platformsWithoutPublicPlays.contains("TikTok"), "TikTok has public play_count")
        try expect(SidecarCollectReport.platformNames["tiktok"] == "TikTok", "SidecarCollectReport missing tiktok")

        let store = WorkspaceStore(rootOverride: root.appendingPathComponent("ui-store"))
        store.load()
        let sheet = AccountConnectSheet(store: store, mode: .create(preselectedBrand: "TikTok 测试品牌"))
        sheet.selectPlatform("TikTok")
        try expect(sheet.selectedPlatform == "TikTok", "AccountConnectSheet must allow selecting TikTok")
        try expect(sheet.inputField.placeholderString?.contains("tiktok.com") == true, "TikTok placeholder missing")
        try expect(sheet.inputHintLabel.stringValue.contains("vm.tiktok.com"), "TikTok hint missing short link guidance")

        if let content = sheet.sheetWindow.contentView {
            content.frame = NSRect(x: 0, y: 0, width: 640, height: 590)
            for (name, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
                sheet.sheetWindow.appearance = appearance
                content.layoutSubtreeIfNeeded()
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m2-tiktok-\(name)", issues: &issues)
                try expect(issues.isEmpty, "AccountConnectSheet TikTok VisualLanguage failed (\(name)): \(issues)")
            }
        }

        let worksSection = AccountWorksSection(store: store)
        worksSection.show(account: AccountRecord(id: "u_tk", brand: "测试", platform: "TikTok", displayName: "tk_user"))
        func buttonTitles(in view: NSView) -> [String] {
            let own = (view as? NSButton).map { [$0.title] } ?? []
            return own + view.subviews.flatMap { buttonTitles(in: $0) }
        }
        try expect(buttonTitles(in: worksSection).contains("连接…"), "AccountWorksSection TikTok missing 连接…")

        let reportSummary = SidecarCollectReport.summary(from: #"{"测试":{"brand":"测试","followers":{"tiktok":{"queued":[{"status":"active"}]}}}}"#)
        try expect(reportSummary?.contains("采集完成") == true, "SidecarCollectReport summary failed for tiktok")

        // 2. F8 BenchmarkVideoLink & BenchmarkVideo persistence for TikTok & 视频号
        let m2Links: [(String, String, String?)] = [
            ("https://vm.tiktok.com/ZM6abc123/", "TikTok", nil),
            ("http://vt.tiktok.com/ZS8xyz/", "TikTok", nil),
            ("https://www.tiktok.com/t/ZT8example/", "TikTok", nil),
            ("https://www.tiktok.com/@creator/video/7300000000000000001", "TikTok", "7300000000000000001"),
            ("https://www.tiktok.com/video/7300000000000000002", "TikTok", "7300000000000000002"),
            ("https://weixin.qq.com/sph/AbCdEf123", "视频号", "AbCdEf123"),
        ]
        for (raw, expectedPlat, expectedID) in m2Links {
            let parsed = try BenchmarkVideoLink.extract(from: "分享：\(raw) 。")
            try expect(parsed.platform == expectedPlat && parsed.canonicalID == expectedID && parsed.url.scheme == "https",
                       "BenchmarkVideoLink failed for \(raw)")
        }
        let port80Link = try BenchmarkVideoLink.extract(from: "http://vt.tiktok.com:80/ZS8xyz/")
        try expect(port80Link.url.absoluteString == "https://vt.tiktok.com/ZS8xyz/",
                   "BenchmarkVideoLink did not strip :80 on http->https upgrade: \(port80Link.url.absoluteString)")
        try expect(BenchmarkVideo.platforms.contains("TikTok") && BenchmarkVideo.platforms.contains("视频号"), "BenchmarkVideo.platforms missing TikTok or 视频号")
        try expect(BenchmarkAccount.parse("MS4wLjABAAAA_tiktok_sec_uid", platform: "TikTok") == "MS4wLjABAAAA_tiktok_sec_uid", "BenchmarkAccount.parse secUid")
        try expect(BenchmarkAccount.parse("https://www.tiktok.com/@creator", platform: "TikTok") == nil, "BenchmarkAccount.parse handle URL returns nil")
        try expect(FollowerAPI.isTikTokHandle("creator.one") && FollowerAPI.isTikTokHandle("a1"), "Valid TikTok handles rejected")
        try expect(!FollowerAPI.isTikTokHandle("...") && !FollowerAPI.isTikTokHandle(String(repeating: "a", count: 33))
                   && !FollowerAPI.isTikTokHandle("MS4wLjABAAAAv7iSuuXDJGDvJkmG_8kR8x9q2r3s4t5u6v7w8x9y0zA"),
                   "Invalid/overlong TikTok handles accepted")

        let benchStore = WorkspaceStore(rootOverride: root.appendingPathComponent("bench-store"))
        let longSecUID = "MS4wLjABAAAAv7iSuuXDJGDvJkmG_8kR8x9q2r3s4t5u6v7w8x9y0zA"
        let resolvedLongSecUID = try await BenchmarkRefresher.resolve(longSecUID, platform: "TikTok", store: benchStore, keyOverride: "fixture-key") { req in
            let comps = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)
            guard req.url?.path == "/api/v1/tiktok/web/fetch_user_profile",
                  comps?.queryItems?.contains(URLQueryItem(name: "secUid", value: longSecUID)) == true else {
                throw M2Failure(message: "Long secUid did not route to fetch_user_profile?secUid=...")
            }
            let body = #"{"code":200,"data":{"statusCode":0,"userInfo":{"user":{"secUid":"\#(longSecUID)","uniqueId":"long_tk","nickname":"Long SecUID Creator"},"stats":{"followerCount":1200}}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        try expect(resolvedLongSecUID.id == longSecUID && resolvedLongSecUID.name == "Long SecUID Creator",
                   "BenchmarkRefresher.resolve failed for >32-char MS4 secUid")
        let tkVideo = try benchStore.addBenchmarkVideo(platform: "TikTok", sourceURL: "https://www.tiktok.com/@creator/video/7300000000000000001",
                                                       canonicalID: "7300000000000000001", author: "Creator", title: "TK Clip")
        let wcVideo = try benchStore.addBenchmarkVideo(platform: "视频号", sourceURL: "https://weixin.qq.com/sph/AbCdEf123",
                                                       canonicalID: "AbCdEf123", author: "视频号作者", title: "视频号 Clip")
        let reloadedBench = WorkspaceStore(rootOverride: root.appendingPathComponent("bench-store"))
        reloadedBench.load()
        try expect(reloadedBench.benchmarkVideo(id: tkVideo.id)?.platform == "TikTok"
                   && reloadedBench.benchmarkVideo(id: wcVideo.id)?.platform == "视频号",
                   "BenchmarkVideo TikTok & 视频号 round-trip persistence")

        // 3. F8 Benchmark UI updates
        let uiSuite = SelfTestDefaults.suiteName("m2-bench-ui")
        let uiDefaults = UserDefaults(suiteName: uiSuite)!
        defer { uiDefaults.removePersistentDomain(forName: uiSuite) }
        let studio = BenchmarkWorkspaceView(store: benchStore, defaults: uiDefaults)
        let filterTitles = studio.platformFilterPopup.itemTitles
        try expect(filterTitles.contains("TikTok") && filterTitles.contains("视频号"), "Benchmark filter popup missing TikTok or 视频号: \(filterTitles)")
        try expect(BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://www.tiktok.com/@creator") == "TikTok"
                   && BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://vm.tiktok.com/ZM6/") == "TikTok",
                   "inferBloggerPlatform failed for TikTok")
        let tkWork = FollowerWork(id: "7300000000000000009", title: "TK Work", url: nil, publishedAt: nil, views: 100, likes: 10, comments: 1)
        try expect(BenchmarkWorkspaceView.resolvedWorkURL(for: tkWork, platform: "TikTok") == "https://www.tiktok.com/video/7300000000000000009",
                   "resolvedWorkURL failed for TikTok")
        try expect(BenchmarkVideoStage.pendingStripSubtitle(for: "TikTok", hasYTDLP: false).contains("TikHub"),
                   "BenchmarkVideoStage strip subtitle should mention TikHub when !hasYTDLP")

        // 4. F8 Dual-Engine BenchmarkVideoDownloader offline mock tests
        try await runDownloaderChecks(root: root.appendingPathComponent("downloader"))
    }

    @MainActor
    private static func runDownloaderChecks(root: URL) async throws {
        func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw M2Failure(message: message) }
        }
        let files = FileManager.default
        let downloadDir = root.appendingPathComponent("videos")
        let tkLink = try BenchmarkVideoLink.extract(from: "https://www.tiktok.com/@creator/video/7300000000000000001")

        // SSRF / safe CDN URL checks
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "http://cdn.tiktokcdn.com/v.mp4")!), "Reject plain http CDN")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://127.0.0.1/v.mp4")!), "Reject loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://169.254.169.254/latest")!), "Reject link-local")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://192.168.1.10/v.mp4")!), "Reject private IPv4")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:127.0.0.1]/v.mp4")!), "Reject IPv4-mapped IPv6 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:169.254.169.254]/latest")!), "Reject IPv4-mapped IPv6 link-local")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:10.0.0.1]/v.mp4")!), "Reject IPv4-mapped IPv6 10/8")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:172.16.0.1]/v.mp4")!), "Reject IPv4-mapped IPv6 172.16/12")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:192.168.1.1]/v.mp4")!), "Reject IPv4-mapped IPv6 192.168/16")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:100.64.0.1]/v.mp4")!), "Reject IPv4-mapped IPv6 CGNAT")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:0.0.0.0]/v.mp4")!), "Reject IPv4-mapped IPv6 unspecified")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:224.0.0.1]/v.mp4")!), "Reject IPv4-mapped IPv6 multicast")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:7f00:1]/v.mp4")!), "Reject hex IPv4-mapped IPv6 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::127.0.0.1]/v.mp4")!), "Reject IPv4-compatible IPv6 loopback")
        try expect(BenchmarkVideoDownloader.isBlockedHost("[fe80::1%en0]"), "Reject IPv6 with zone ID")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://2130706433/v.mp4")!), "Reject decimal IPv4 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://127.1/v.mp4")!), "Reject shorthand IPv4 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://0x7f000001/v.mp4")!), "Reject hex IPv4 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://2852039166/latest")!), "Reject decimal IPv4 metadata")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://0177.0.0.1/v.mp4")!), "Reject octal IPv4 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://010.0.0.1/v.mp4")!), "Reject leading-zero 10/8 IPv4")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://localhost./v.mp4")!), "Reject trailing-dot localhost")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://localhost.localdomain/v.mp4")!), "Reject localhost.localdomain")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://sub.localhost.localdomain/v.mp4")!), "Reject subdomain of localhost.localdomain")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://foo.local./v.mp4")!), "Reject trailing-dot .local")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:0:127.0.0.1]/v.mp4")!), "Reject IPv4-translated IPv6 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[64:ff9b::127.0.0.1]/v.mp4")!), "Reject NAT64 IPv6 loopback")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[64:ff9b:1::1]/v.mp4")!), "Reject NAT64 local-use IPv6")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[fec0::1]/v.mp4")!), "Reject deprecated site-local IPv6")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[100::1]/v.mp4")!), "Reject discard-only IPv6")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[2001:db8::1]/v.mp4")!), "Reject documentation IPv6")
        try expect(BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[::ffff:8.8.8.8]/v.mp4")!), "Allow public IPv4-mapped IPv6")
        try expect(BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[2606:4700:4700::1111]/v.mp4")!), "Allow public IPv6")
        try expect(BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://[64:ff9b::8.8.8.8]/v.mp4")!), "Allow public NAT64 IPv6")
        try expect(!BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://user:pass@v16.tiktokcdn.com/v.mp4")!), "Reject credentials")
        try expect(BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://v16.tiktokcdn.com/v.mp4")!), "Allow valid HTTPS CDN")
        try expect(BenchmarkVideoDownloader.isSafeCDNURL(URL(string: "https://v16-webapp-prime.tiktokcdn-us.com/video.mp4")!), "Allow valid TikTok US CDN")

        // Case A: TikHub direct stream succeeds without yt-dlp (runner == nil), with mirror fallback & http->https upgrade
        let mockPostTransport: IntegrationHTTP.Transport = { req in
            let payload = #"{"code":200,"data":{"aweme_detail":{"aweme_id":"7300000000000000001","desc":"TikTok Direct","author":{"nickname":"TKAuthor","sec_uid":"MS4wTK"},"video":{"play_addr":{"url_list":["http://v1.tiktokcdn.com/bad.mp4","http://v2.tiktokcdn.com/good.mp4"]}},"statistics":{"play_count":500,"digg_count":40}}}}"#
            return (Data(payload.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
        }
        let seenStreamURLs = ObservedURLs()
        let mirrorStreamFetch: BenchmarkVideoDownloader.StreamFetch = { url, headers, partURL, _ in
            await seenStreamURLs.append(url.absoluteString)
            guard headers["Authorization"] == nil else { throw M2Failure(message: "Must never forward TikHub Authorization to CDN") }
            guard url.scheme == "https" else { throw M2Failure(message: "Stream URL must be upgraded to https://") }
            if url.host == "v1.tiktokcdn.com" {
                throw IntegrationError.message("HTTP 403")
            }
            try Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32]).write(to: partURL)
            return ("video/mp4", 12)
        }
        let mediaA = try await BenchmarkVideoDownloader.download(
            videoID: "tk_direct_1", link: tkLink, destinationDirectory: downloadDir,
            tikHubKey: "fixture-key", tikHubTransport: mockPostTransport,
            progress: { _ in }, runner: nil, streamFetch: mirrorStreamFetch
        )
        let fetchedURLs = await seenStreamURLs.values
        try expect(fetchedURLs == ["https://v1.tiktokcdn.com/bad.mp4", "https://v2.tiktokcdn.com/good.mp4"],
                   "Mirror fallback order mismatch: \(fetchedURLs)")
        try expect(mediaA.videoFilename == "tk_direct_1.mp4" && mediaA.title == "TikTok Direct" && mediaA.views == 500,
                   "TikHub direct stream metadata mismatch")
        try expect(files.fileExists(atPath: downloadDir.appendingPathComponent("tk_direct_1.mp4").path), "Direct stream file missing")
        try expect((try files.contentsOfDirectory(atPath: downloadDir.path)).allSatisfy { !$0.hasPrefix(".staging-") }, "Staging leaked")

        // Case B: TikHub returns HTML payload (rejected) -> falls back to yt-dlp without re-calling TikHub when prefetchedPost supplied
        let htmlRejectStreamFetch: BenchmarkVideoDownloader.StreamFetch = { _, _, partURL, _ in
            try Data("<!doctype html><html>blocked</html>".utf8).write(to: partURL)
            return ("text/html", 34)
        }
        let runnerCalls = ObservedURLs()
        let fallbackRunner: BenchmarkVideoDownloader.Runner = { _, arguments, _ in
            await runnerCalls.append("yt-dlp")
            let out = arguments.first(where: { $0.contains("%(ext)s") })!.replacingOccurrences(of: "%(ext)s", with: "mp4")
            try Data(repeating: 5, count: 64).write(to: URL(fileURLWithPath: out))
            return BenchmarkDownloadCommandResult(exitCode: 0, stderrTail: "")
        }
        let prefetched = TikHubClient.Post(
            link: TikHubClient.Link(url: tkLink.url, platform: .tiktok),
            title: "Prefetched Title", author: "Prefetched Author", description: nil, publishedAt: nil,
            metrics: [("播放", 900)],
            metadata: TikHubClient.VideoMetadata(videoStreamURLs: [URL(string: "https://v1.tiktokcdn.com/html.mp4")!])
        )
        let mediaB = try await BenchmarkVideoDownloader.download(
            videoID: "tk_fallback_2", link: tkLink, destinationDirectory: downloadDir,
            tikHubKey: "fixture-key",
            tikHubTransport: { _ in throw M2Failure(message: "Must not re-fetch TikHub when prefetchedPost is provided") },
            prefetchedPost: prefetched,
            progress: { _ in }, runner: fallbackRunner, streamFetch: htmlRejectStreamFetch
        )
        let calledRunner = await runnerCalls.values == ["yt-dlp"]
        try expect(calledRunner && mediaB.videoFilename == "tk_fallback_2.mp4" && mediaB.title == "Prefetched Title",
                   "yt-dlp fallback after HTML rejection failed")

        // Case C: Cancellation during TikHub direct stream propagates CancellationError and cleans staging
        let cancelStreamFetch: BenchmarkVideoDownloader.StreamFetch = { _, _, _, _ in
            while true { try await Task.sleep(for: .milliseconds(30)) }
        }
        let cancelTask = Task {
            try await BenchmarkVideoDownloader.download(
                videoID: "tk_cancel_3", link: tkLink, destinationDirectory: downloadDir,
                tikHubKey: "fixture-key", prefetchedPost: prefetched,
                progress: { _ in }, runner: nil, streamFetch: cancelStreamFetch
            )
        }
        try await Task.sleep(for: .milliseconds(60))
        cancelTask.cancel()
        do {
            _ = try await cancelTask.value
            throw M2Failure(message: "CancellationError not thrown during direct stream")
        } catch is CancellationError {
        }
        try expect((try files.contentsOfDirectory(atPath: downloadDir.path)).allSatisfy { !$0.hasPrefix(".staging-") }, "Cancel leaked staging")

        // Case D: Both TikHub stream and yt-dlp unavailable -> throws actionable error deterministically
        do {
            _ = try await BenchmarkVideoDownloader.download(
                videoID: "tk_fail_4", link: tkLink, destinationDirectory: downloadDir,
                tikHubKey: "fixture-key", prefetchedPost: prefetched,
                progress: { _ in }, runner: nil, streamFetch: htmlRejectStreamFetch,
                ytDLPPathLookup: { nil }
            )
            throw M2Failure(message: "Expected failure when both engines fail")
        } catch let err as M2Failure {
            throw err
        } catch {
            try expect(error.localizedDescription.contains("TikHub 直链下载失败"), "Unexpected error copy: \(error.localizedDescription)")
        }

        // Case E: validateStreamFile rejects HTML error page when multi-byte UTF-8 splits across byte 256
        let splitHTMLURL = root.appendingPathComponent("split-utf8-error.part")
        let htmlPrefix = Data("<!DOCTYPE html><html><head><title>".utf8)
        let padCount = max(0, 254 - htmlPrefix.count)
        var splitPayload = htmlPrefix
        splitPayload.append(Data(repeating: 0x61, count: padCount)) // 'a' padding up to byte 254
        splitPayload.append(Data([0xE4, 0xB8, 0xAD])) // "中" straddling byte 256
        splitPayload.append(Data("</body></html>".utf8))
        try splitPayload.write(to: splitHTMLURL)
        do {
            _ = try BenchmarkVideoDownloader.validateStreamFile(
                at: splitHTMLURL,
                contentType: "application/octet-stream",
                sourceURL: URL(string: "https://v16.tiktokcdn.com/v.mp4")!,
                declaredSize: Int64(splitPayload.count)
            )
            throw M2Failure(message: "validateStreamFile must reject HTML with split multi-byte UTF-8 at byte 256")
        } catch let err as M2Failure {
            throw err
        } catch {
            // Expected rejection
        }
    }

    private actor ObservedURLs {
        private(set) var values: [String] = []
        func append(_ value: String) { values.append(value) }
    }
}
