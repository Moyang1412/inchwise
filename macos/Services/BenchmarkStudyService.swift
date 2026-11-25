import Foundation

@MainActor
enum BenchmarkStudyService {
    static func collect(input: String, store: WorkspaceStore,
                       tikHubTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> BenchmarkVideo {
        try await collectWithPost(input: input, store: store, tikHubTransport: tikHubTransport).video
    }

    static func collectWithPost(input: String, store: WorkspaceStore,
                                tikHubTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> (video: BenchmarkVideo, post: TikHubClient.Post?) {
        let link = try BenchmarkVideoLink.extract(from: input)
        var details: (title: String, author: String, summary: String, date: Date?, views: Int?, likes: Int?, comments: Int?, shares: Int?, collects: Int?) = ("", "", "", nil, nil, nil, nil, nil, nil)
        var prefetchedPost: TikHubClient.Post?
        if link.platform != "YouTube", let key = try? store.integrationCredentials.credential(for: .tikHub),
           let platform = TikHubClient.Platform(rawValue: link.platform),
           let post = try? await TikHubClient(key: key, transport: tikHubTransport).post(TikHubClient.Link(url: link.url, platform: platform)) {
            prefetchedPost = post
            details.title = post.title; details.author = post.author ?? ""; details.summary = post.description ?? ""; details.date = post.publishedAt
            for metric in post.metrics { assign(metric, to: &details) }
        }
        let video = try store.addBenchmarkVideo(platform: link.platform, sourceURL: link.url.absoluteString, canonicalID: link.canonicalID,
                                                author: details.author, title: details.title, summaryText: details.summary, publishedAt: details.date,
                                                views: details.views, likes: details.likes, comments: details.comments, shares: details.shares, collects: details.collects)
        return (video, prefetchedPost)
    }

    static func download(videoID: String, store: WorkspaceStore, progress: @escaping @MainActor (BenchmarkDownloadProgress) -> Void,
                         runner: BenchmarkVideoDownloader.Runner? = nil,
                         streamFetch: BenchmarkVideoDownloader.StreamFetch? = nil,
                         prefetchedPost: TikHubClient.Post? = nil,
                         tikHubTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> BenchmarkVideo {
        guard let video = store.benchmarkVideo(id: videoID) else { throw IntegrationError.message("找不到对标视频。") }
        let link = try BenchmarkVideoLink.extract(from: video.sourceURL)
        _ = try store.updateBenchmarkVideo(id: videoID) { item in item.downloadState = .downloading; item.downloadError = nil }
        let tikHubKey = link.platform == "YouTube" ? nil : try? store.integrationCredentials.credential(for: .tikHub)
        do {
            let media = try await BenchmarkVideoDownloader.download(videoID: videoID, link: link, destinationDirectory: store.benchmarkVideosDirectory,
                                                                      tikHubKey: tikHubKey, tikHubTransport: tikHubTransport,
                                                                      prefetchedPost: prefetchedPost,
                                                                      progress: { value in await progress(value) },
                                                                      runner: runner, streamFetch: streamFetch)
            let updated = try store.updateBenchmarkVideo(id: videoID) { item in
                item.localVideoFilename = media.videoFilename; item.coverFilename = media.coverFilename; item.fileSizeBytes = media.fileSizeBytes
                item.durationSeconds = media.durationSeconds ?? item.durationSeconds; item.downloadState = .ready; item.downloadError = nil
                if item.title.isEmpty { item.title = media.title }; if item.author.isEmpty { item.author = media.author }; if item.summaryText.isEmpty { item.summaryText = media.summaryText }
                if item.publishedAt == nil { item.publishedAt = media.publishedAt }; if item.views == nil { item.views = media.views }; if item.likes == nil { item.likes = media.likes }
                if item.comments == nil { item.comments = media.comments }; if item.shares == nil { item.shares = media.shares }; if item.collects == nil { item.collects = media.collects }
            }
            store.cleanupBenchmarkVideoFiles(id: videoID, keeping: media.videoFilename)
            return updated
        } catch is CancellationError {
            _ = try? store.updateBenchmarkVideo(id: videoID) { item in
                item.downloadState = store.benchmarkVideoHasLocalFile(item) ? .ready : .pending; item.downloadError = nil
            }
            throw CancellationError()
        } catch {
            _ = try? store.updateBenchmarkVideo(id: videoID) { item in item.downloadState = .failed; item.downloadError = error.localizedDescription }
            throw error
        }
    }

    static func transcribe(videoID: String, store: WorkspaceStore, progress: @escaping @Sendable (Int, Int) async -> Void,
                           deepSeekTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production,
                           transcriber: (@Sendable (URL, DeepSeekClient, @escaping @Sendable (Int, Int) async -> Void) async throws -> String)? = nil) async throws -> String {
        guard let video = store.benchmarkVideo(id: videoID), store.benchmarkVideoHasLocalFile(video), let url = store.benchmarkVideoFileURL(for: video) else {
            throw IntegrationError.message("请先下载或导入本地视频。")
        }
        let key = try store.integrationCredentials.credential(for: .deepSeek)
        let client = DeepSeekClient(key: key, transport: deepSeekTransport)
        let result = try await (transcriber ?? { source, client, callback in try await SpeechTranscription.run(source: source, client: client, progress: callback) })(url, client, progress)
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw IntegrationError.message("未生成转写内容。") }
        _ = try store.updateBenchmarkVideo(id: videoID) { item in item.transcript = result }
        return result
    }

    static func analyzeStructure(videoID: String, store: WorkspaceStore,
                                 deepSeekTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> String {
        guard let video = store.benchmarkVideo(id: videoID) else { throw IntegrationError.message("找不到对标视频。") }
        guard !video.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !video.summaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw IntegrationError.message("请先补充标题、简介或逐字稿，再开始结构拆解。")
        }
        let key = try store.integrationCredentials.credential(for: .deepSeek)
        let transcript = video.transcript.count > 12_000 ? String(video.transcript.prefix(12_000)) + "\n[逐字稿已截断，以上为前 12000 字]" : video.transcript
        let system = "你是短视频内容分析师。请基于给定素材做事实清楚、可执行的中文拉片拆解，不虚构素材中没有的信息。请严格按五个模块输出，并为每个模块写出观察依据。"
        let user = """
        请拆解这条对标视频。
        标题：\(video.title)
        作者：\(video.author)
        简介：\(video.summaryText)
        逐字稿：
        \(transcript)

        请按以下五个模块输出：
        1. 前 3 秒钩子与留人机制
        2. 内容结构与节奏脉络
        3. 情绪转折与表达亮点
        4. 互动引导与转化设计
        5. 可迁移借鉴清单（3 条具体可执行动作）
        """
        let result = try await DeepSeekClient(key: key, transport: deepSeekTransport).generateScript(system: system, user: user)
        _ = try store.updateBenchmarkVideo(id: videoID) { item in item.aiBreakdown = result }
        return result
    }

    private static func assign(_ metric: (label: String, value: Int64), to details: inout (title: String, author: String, summary: String, date: Date?, views: Int?, likes: Int?, comments: Int?, shares: Int?, collects: Int?)) {
        let value = Int(metric.value)
        switch metric.label {
        case "播放", "浏览": details.views = value
        case "点赞": details.likes = value
        case "评论": details.comments = value
        case "分享": details.shares = value
        case "收藏": details.collects = value
        default: break
        }
    }
}
