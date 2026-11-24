import AppKit
import Foundation

private struct BenchmarkStudioFailure: LocalizedError {
    let message: String
    var errorDescription: String? { "benchmark-studio: \(message)" }
}

extension AppDelegate {
    @MainActor
    static func checkBenchmarkStudio(root: URL) throws {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do { try await runBenchmarkStudioChecks(root: root); result = .success(()) }
            catch { result = .failure(error) }
        }
        guard waitUntil({ result != nil }), let result else { task.cancel(); throw BenchmarkStudioFailure(message: "离线自测超时") }
        try result.get()
    }

    @MainActor
    private static func runBenchmarkStudioChecks(root: URL) async throws {
        func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw BenchmarkStudioFailure(message: message) }
        }
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)

        let links: [(String, String, String?)] = [
            ("分享： https://v.douyin.com/abc/。", "抖音", nil),
            ("https://www.douyin.com/video/123456789?modal_id=123456789", "抖音", "123456789"),
            ("https://www.douyin.com/note/123456789", "抖音", "123456789"),
            ("https://b23.tv/BVfixture", "B站", nil),
            ("文案 https://www.bilibili.com/video/BV1abc123。", "B站", "BV1abc123"),
            ("https://xhslink.com/abc", "小红书", nil),
            ("https://www.xiaohongshu.com/explore/note-1", "小红书", "note-1"),
            ("https://www.xiaohongshu.com/discovery/item/note-2", "小红书", "note-2"),
            ("https://www.youtube.com/watch?v=abcdefghijk", "YouTube", "abcdefghijk"),
            ("https://youtu.be/abcdefghijk", "YouTube", "abcdefghijk"),
            ("https://www.youtube.com/shorts/short_id-1", "YouTube", "short_id-1"),
        ]
        for (input, platform, id) in links {
            let link = try BenchmarkVideoLink.extract(from: input)
            try expect(link.platform == platform && link.canonicalID == id && link.url.scheme == "https", "链接解析 \(input)")
        }
        try expect((try BenchmarkVideoLink.extract(from: "http://b23.tv/BVfixture")).url.scheme == "https", "http 自动升 https")
        for rejected in ["https://example.com/video/1", "file:///tmp/video.mp4", "https://b23.tv:8443/a", "https://user:pass@b23.tv/a"] {
            do { _ = try BenchmarkVideoLink.extract(from: rejected); throw BenchmarkStudioFailure(message: "错误链接未拒绝 \(rejected)") }
            catch let failure as BenchmarkStudioFailure { throw failure }
            catch { }
        }
        do { _ = try BenchmarkVideoLink.extract(from: "https://b23.tv/a https://youtu.be/abcdefghijk"); throw BenchmarkStudioFailure(message: "多链接未拒绝") }
        catch let failure as BenchmarkStudioFailure { throw failure }
        catch { }

        try expect(BenchmarkTimestamp.formatClock(seconds: -2) == "00:00", "负时间码")
        try expect(BenchmarkTimestamp.formatClock(seconds: 14) == "00:14", "短时间码")
        try expect(BenchmarkTimestamp.formatClock(seconds: 3725) == "1:02:05", "长时间码")
        try expect(BenchmarkTimestamp.format(seconds: 14) == "[00:14]", "时间码格式")
        let timestamps = BenchmarkTimestamp.extract(from: "[00:14] 开场动作\n【1:02:05】结尾动作\n【02:30】中段\n[99:99]坏")
        try expect(timestamps.map(\.seconds) == [14, 3725, 150] && timestamps[0].snippet == "开场动作", "时间码提取")

        let store = WorkspaceStore(rootOverride: root)
        let beforeAccounts = store.accounts
        let beforeWorks = store.allPublishedWorks()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var video = try store.addBenchmarkVideo(platform: "B站", sourceURL: "https://www.bilibili.com/video/BVfixture", canonicalID: "BVfixture", now: now)
        let duplicate = try store.addBenchmarkVideo(platform: "B站", sourceURL: video.sourceURL, canonicalID: "BVfixture", author: "作者", title: "标题", views: 123, now: now.addingTimeInterval(1))
        try expect(video.id == duplicate.id && duplicate.title == "标题" && duplicate.views == 123 && store.benchmarkVideos().count == 1, "去重与元数据补全")
        video = duplicate
        _ = try store.updateBenchmarkVideo(id: video.id) { item in item.notes = "笔记"; item.transcript = "转写"; item.aiBreakdown = "拆解" }
        let source = root.appendingPathComponent("fixture.mp4"); try Data(repeating: 7, count: 32).write(to: source)
        video = try store.attachLocalBenchmarkVideo(id: video.id, from: source, now: now)
        try expect(store.benchmarkVideoHasLocalFile(video), "本地视频复制")
        let coverURL = store.benchmarkVideosDirectory.appendingPathComponent("\(video.id).jpg")
        try Data(repeating: 3, count: 8).write(to: coverURL)
        _ = try store.updateBenchmarkVideo(id: video.id) { item in item.coverFilename = coverURL.lastPathComponent }
        do { _ = try store.attachLocalBenchmarkVideo(id: video.id, from: root.appendingPathComponent("bad.txt")); throw BenchmarkStudioFailure(message: "非法后缀未拒绝") }
        catch let failure as BenchmarkStudioFailure { throw failure }
        catch { }
        _ = try store.removeBenchmarkVideoLocalFile(id: video.id)
        let removed = store.benchmarkVideo(id: video.id)
        try expect(removed?.localVideoFilename == nil && removed?.notes == "笔记" && removed?.transcript == "转写" && removed?.aiBreakdown == "拆解"
                   && files.fileExists(atPath: coverURL.path), "仅删除本地视频并保留封面")
        _ = try store.attachLocalBenchmarkVideo(id: video.id, from: source)
        let replacement = root.appendingPathComponent("fixture.mov"); try Data(repeating: 8, count: 24).write(to: replacement)
        _ = try store.attachLocalBenchmarkVideo(id: video.id, from: replacement)
        try expect(files.fileExists(atPath: coverURL.path) && !files.fileExists(atPath: store.benchmarkVideosDirectory.appendingPathComponent("\(video.id).mp4").path), "替换视频不误删封面")
        try store.deleteBenchmarkVideo(id: video.id)
        try expect(store.benchmarkVideo(id: video.id) == nil && store.accounts == beforeAccounts && store.allPublishedWorks() == beforeWorks, "删除与隔离")
        let unsafe = try store.addBenchmarkVideo(platform: "B站", sourceURL: "https://b23.tv/fixture", now: now)
        do { _ = try store.updateBenchmarkVideo(id: unsafe.id) { $0.localVideoFilename = "../a.mp4" }; throw BenchmarkStudioFailure(message: "路径穿越未拒绝") }
        catch let failure as BenchmarkStudioFailure { throw failure }
        catch { }
        let reopened = WorkspaceStore(rootOverride: root)
        reopened.load()
        try expect(reopened.benchmarkVideo(id: unsafe.id)?.sourceURL == unsafe.sourceURL, "重开持久化")

        try expect(BenchmarkVideoDownloader.parseProgressLine("[download]  42.3% of 10MiB")?.fraction == 0.423, "下载进度解析")
        let info = try JSONSerialization.data(withJSONObject: ["title": "Info", "uploader": "Maker", "description": "Desc", "upload_date": "20240102", "duration": 12.5, "view_count": 10, "like_count": 2, "comment_count": 1, "repost_count": 3])
        let metadata = BenchmarkVideoDownloader.parseInfoJSON(info)
        try expect(metadata.title == "Info" && metadata.author == "Maker" && metadata.views == 10 && metadata.shares == 3, "info.json 解析")

        let downloadDir = root.appendingPathComponent("download")
        let mockRunner: BenchmarkVideoDownloader.Runner = { _, arguments, onLine in
            guard let output = arguments.first(where: { $0.contains("%(ext)s") }) else { throw BenchmarkStudioFailure(message: "缺少输出参数") }
            let base = output.replacingOccurrences(of: "%(ext)s", with: "mp4")
            let baseURL = URL(fileURLWithPath: base)
            try Data(repeating: 1, count: 64).write(to: baseURL)
            try Data(repeating: 2, count: 8).write(to: baseURL.deletingPathExtension().appendingPathExtension("jpg"))
            try info.write(to: baseURL.deletingPathExtension().appendingPathExtension("info.json"))
            onLine("[download]  42.3% of 10MiB"); onLine("[Merger] Done")
            return BenchmarkDownloadCommandResult(exitCode: 0, stderrTail: "")
        }
        let link = try BenchmarkVideoLink.extract(from: "https://youtu.be/abcdefghijk")
        let media = try await BenchmarkVideoDownloader.download(videoID: "fixture_1", link: link, destinationDirectory: downloadDir, progress: { _ in }, runner: mockRunner)
        try expect(media.videoFilename == "fixture_1.mp4" && media.coverFilename == "fixture_1.jpg" && files.fileExists(atPath: downloadDir.appendingPathComponent(media.videoFilename).path), "mock 下载落盘")
        try expect((try files.contentsOfDirectory(atPath: downloadDir.path)).allSatisfy { !$0.hasPrefix(".staging-") }, "staging 清理")
        let cancellationRunner: BenchmarkVideoDownloader.Runner = { _, _, _ in
            while true { try await Task.sleep(for: .milliseconds(50)) }
        }
        let cancelTask = Task { try await BenchmarkVideoDownloader.download(videoID: "cancel_1", link: link, destinationDirectory: downloadDir, progress: { _ in }, runner: cancellationRunner) }
        try await Task.sleep(for: .milliseconds(80)); cancelTask.cancel()
        do { _ = try await cancelTask.value; throw BenchmarkStudioFailure(message: "取消未抛出") }
        catch is CancellationError { }
        catch let failure as BenchmarkStudioFailure { throw failure }
        catch { throw BenchmarkStudioFailure(message: "取消错误类型") }
        try expect((try files.contentsOfDirectory(atPath: downloadDir.path)).allSatisfy { !$0.hasPrefix(".staging-") }, "取消清理 staging")

        let oldDeepSeekKey = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"]
        let fixtureCredentials = IntegrationCredentials(usesKeychain: false, environment: ["DEEPSEEK_API_KEY": "test-key"])
        try expect((try? fixtureCredentials.credential(for: .deepSeek)) == "test-key", "独立凭据夹具")
        setenv("DEEPSEEK_API_KEY", "test-key", 1)
        defer { if let oldDeepSeekKey { setenv("DEEPSEEK_API_KEY", oldDeepSeekKey, 1) } else { unsetenv("DEEPSEEK_API_KEY") } }
        let serviceStore = WorkspaceStore(rootOverride: root.appendingPathComponent("service"))
        let serviceVideo = try serviceStore.addBenchmarkVideo(platform: "YouTube", sourceURL: link.url.absoluteString, canonicalID: link.canonicalID, title: "分析对象")
        _ = try serviceStore.attachLocalBenchmarkVideo(id: serviceVideo.id, from: source)
        let transcribed = try await BenchmarkStudyService.transcribe(videoID: serviceVideo.id, store: serviceStore, progress: { _, _ in }, deepSeekTransport: mockDeepSeekTransport) { _, _, _ in "mock transcript" }
        try expect(transcribed == "mock transcript" && serviceStore.benchmarkVideo(id: serviceVideo.id)?.transcript == "mock transcript", "mock 转写落盘")
        let analysis = try await BenchmarkStudyService.analyzeStructure(videoID: serviceVideo.id, store: serviceStore, deepSeekTransport: mockDeepSeekTransport)
        try expect(analysis == "mock breakdown" && serviceStore.benchmarkVideo(id: serviceVideo.id)?.aiBreakdown == "mock breakdown", "mock 拆解落盘")

        // UI smoke: player stage, rate control, timestamp note insertion & chips, study tabs, blogger migration & ⌘5 wiring.
        let uiSuite = SelfTestDefaults.suiteName("benchmark-ui")
        guard let uiDefaults = UserDefaults(suiteName: uiSuite) else { throw BenchmarkStudioFailure(message: "defaults unavailable") }
        defer { uiDefaults.removePersistentDomain(forName: uiSuite) }
        let blogger = try serviceStore.addBenchmark(platform: "B站", binding: "998877", name: "测试对标博主", url: "https://space.bilibili.com/998877", now: now)
        try serviceStore.recordBenchmark(id: blogger.id, followers: 50_000, name: nil, works: [
            FollowerWork(id: "BV1uiTest", title: "测试对标作品", url: "https://www.bilibili.com/video/BV1uiTest", publishedAt: now, views: 8_000, likes: 400, comments: 20),
        ], at: now)
        let split = MainSplitViewController(store: serviceStore, persistLayout: false, layoutDefaults: uiDefaults)
        let window = MainSplitViewController.makeMainWindow(for: split, size: NSSize(width: 1360, height: 840))
        defer { window.close() }
        split.switchMode(.benchmarks)
        let studio = split.detailController.benchmarkStudio
        studio.openVideo(serviceVideo.id)
        try expect(split.activeMode == .benchmarks && split.detailController.backdrop.mode == .benchmarks, "切换对标页与背景光晕")
        try expect(studio.videoStage.isPlayingVideoForTest, "已挂载本地视频应加载播放器")
        studio.videoStage.setRate(1.5)
        try expect(abs(studio.videoStage.selectedRateForTest - 1.5) < 0.01, "倍速切换")
        studio.insertTimestampIntoNotes(seconds: 14)
        studio.notesEditor.text += "开场钩子"
        studio.notesChanged()
        try expect(studio.commitNotes(), "拆解笔记保存")
        try expect(serviceStore.benchmarkVideo(id: serviceVideo.id)?.notes.contains("[00:14]") == true && studio.timestampChipCountForTest == 1, "时间码写入与跳转标签")
        studio.selectStudyTab(.transcript, animated: false)
        try expect(!studio.transcriptPanel.isHidden && studio.notesPanel.isHidden, "切到口播逐字稿页签")
        studio.selectStudyTab(.breakdown, animated: false)
        try expect(!studio.breakdownPanel.isHidden && studio.transcriptPanel.isHidden, "切到 AI 拆解页签")
        studio.selectStudyTab(.notes, animated: false)
        studio.selectSidebarTab(.bloggers)
        try expect(studio.bloggerRows.count == 1 && !studio.bloggerDetailScroll.isHidden, "对标博主列表与详情")
        try expect(BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://space.bilibili.com/123") == "B站"
                   && BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://www.douyin.com/user/MS4abc") == "抖音"
                   && BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://www.xiaohongshu.com/user/profile/5f1e2d3c4b5a69788796a5b4") == "小红书"
                   && BenchmarkWorkspaceView.inferBloggerPlatform(from: "https://www.youtube.com/@demo") == "YouTube", "自动识别博主平台")
        try expect(split.buildPaletteActions().contains(where: { $0.title == "分析对象" && $0.shortcut == "对标" }), "命令面板检索对标视频")
        print("benchmark-studio: PASS")
    }

    private static let mockDeepSeekTransport: IntegrationHTTP.Transport = { request in
        let response = #"{"choices":[{"finish_reason":"stop","message":{"content":"mock breakdown"}}]}"#.data(using: .utf8)!
        return (response, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }
}
