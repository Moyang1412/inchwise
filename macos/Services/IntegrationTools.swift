import Foundation

enum IntegrationTool: String, CaseIterable, Sendable {
    case quickSearch = "网页搜索"
    case onlineAnswer = "联网问答"
    case deepResearch = "深度搜索"
    case readPage = "读取网页"
    case imageResearch = "以图搜图"
    case transcription = "语音转写"
    case ocr = "文档 / 图片识字"
    case documentQuestion = "文件问答"
    case narration = "生成 AI 配音"
    case postLookup = "TikHub 作品查询"

    var provider: IntegrationProvider { self == .postLookup ? .tikHub : .deepSeek }
    var needsFile: Bool { [.imageResearch, .transcription, .ocr, .documentQuestion].contains(self) }
    var needsText: Bool { self != .transcription && self != .ocr }

    var hint: String {
        switch self {
        case .quickSearch: return "输入关键词（最多 128 字），返回网页标题、摘要和链接，不生成答案。"
        case .onlineAnswer: return "输入问题。DeepSeek 按需联网；结果会标出是否调用了工具及可用来源。"
        case .deepResearch: return "输入需要多步查证的问题。开启推理，耗时和费用可能高于普通联网问答。"
        case .readPage: return "粘贴一条公开网页链接，提取正文。"
        case .imageResearch: return "选择一张 PNG、JPEG、GIF 或 WebP（≤ 8 MiB），说明要找什么；显示模型返回的参考链接。"
        case .transcription: return "选择本地音频或视频（≤ 30 分钟）。用 FFmpeg 分段，只上传音轨；返回纯文本，不生成字幕时间码。"
        case .ocr: return "选择 PDF、Word、PPT 或图片（≤ 32 MiB），提取各页文字。"
        case .documentQuestion: return "选择 PDF、Word、PPT、图片或文本 / 表格（≤ 32 MiB），输入问题；上传时设置附件一小时到期。"
        case .narration: return "输入要朗读的文本（最多 5,000 字），生成后可导出 WAV。"
        case .postLookup: return "粘贴小红书、抖音、B站、视频号或 TikTok 的公开作品链接 / 分享文案，只读取作品数据。"
        }
    }

    var placeholder: String {
        switch self {
        case .quickSearch: return "例：嗅觉如何唤起自传体记忆"
        case .onlineAnswer, .deepResearch: return "输入你想查证的问题…"
        case .readPage: return "https://…"
        case .imageResearch: return "例：寻找与这张图相似的公开图片，给出来源。"
        case .documentQuestion: return "例：这份报告依据哪些原始数据？"
        case .narration: return "输入要转为配音的文字…"
        case .postLookup: return "粘贴作品链接或平台分享文案…"
        case .transcription, .ocr: return ""
        }
    }
}

struct IntegrationResult: Sendable {
    let title: String
    let text: String
    var sourceURL: URL? = nil
    var platform: String? = nil
    var audio: Data? = nil
    var partial = false
    var hasNoResults = false
}

enum IntegrationToolRunner {
    static func run(_ tool: IntegrationTool, input: String, file: URL?, key: String, voice: DeepSeekClient.Voice,
                    richLayout: Bool, progress: @escaping @Sendable (Int, Int) async -> Void) async throws -> IntegrationResult {
        let limit: TimeInterval
        switch tool {
        case .quickSearch, .readPage: limit = IntegrationLimits.quick
        case .onlineAnswer, .imageResearch: limit = IntegrationLimits.generation
        case .deepResearch, .ocr, .documentQuestion, .narration: limit = IntegrationLimits.research
        case .postLookup: limit = IntegrationLimits.followerBatch
        case .transcription: limit = IntegrationLimits.transcription
        }
        return try await IntegrationLimits.$deadline.withValue(.now + .seconds(limit)) {
            try await IntegrationLimits.withTimeout(limit) {
                try await perform(tool, input: input, file: file, key: key, voice: voice, richLayout: richLayout, progress: progress)
            }
        }
    }

    private static func perform(_ tool: IntegrationTool, input: String, file: URL?, key: String, voice: DeepSeekClient.Voice,
                                richLayout: Bool, progress: @Sendable (Int, Int) async -> Void) async throws -> IntegrationResult {
        if tool.needsText && input.isEmpty { throw IntegrationError.message("请先填写所需文字或链接。") }
        if tool.needsFile && file == nil { throw IntegrationError.message("请先选择要处理的本地文件。") }
        if tool == .postLookup {
            let link = try TikHubClient.link(in: input)
            let post = try await TikHubClient(key: key).post(link)
            return render(post)
        }
        let client = DeepSeekClient(key: key)
        switch tool {
        case .quickSearch:
            let hits = try await client.search(input)
            let text = hits.enumerated().map { index, hit in
                ["\(index + 1). \(hit.title)", hit.url, hit.date, hit.summary ?? hit.snippet]
                    .compactMap { $0 }.joined(separator: "\n")
            }.joined(separator: "\n\n")
            return IntegrationResult(title: "网页搜索：\(String(input.prefix(60)))",
                                     text: hits.isEmpty ? "没有返回可用的搜索结果。" : "来源：DeepSeek 网页搜索\n\n\(text)",
                                     hasNoResults: hits.isEmpty)
        case .onlineAnswer, .deepResearch, .imageResearch:
            let answer = try await client.research(input, deep: tool == .deepResearch, image: tool == .imageResearch ? file : nil)
            return render(answer, title: "\(tool.rawValue)：\(String(input.prefix(60)))", showsWebStatus: true)
        case .readPage:
            guard let url = integrationWebURL(input) else { throw IntegrationError.message("请粘贴一条完整的公开 HTTP 或 HTTPS 链接。") }
            let page = try await client.fetch(url)
            return IntegrationResult(title: page.title.isEmpty ? "网页参考" : String(page.title.prefix(160)),
                                     text: "来源：\(url.absoluteString)\n\n\(page.content)", sourceURL: url)
        case .transcription:
            guard let file else { throw IntegrationError.message("请先选择音频或视频。") }
            let text = try await SpeechTranscription.run(source: file, client: client, progress: progress)
            return IntegrationResult(title: "转写：\(file.lastPathComponent)",
                                     text: "来源：\(file.lastPathComponent) · DeepSeek 语音转写（无时间码）\n\n\(text)")
        case .ocr:
            guard let file else { throw IntegrationError.message("请先选择文档或图片。") }
            let result = try await client.recognizeText(in: file)
            let warning = result.truncatedPages.isEmpty ? "" : "\n未完整提取页码：\(result.truncatedPages.map(String.init).joined(separator: "、"))"
            return IntegrationResult(title: "文字提取：\(file.lastPathComponent)",
                                     text: "来源：\(file.lastPathComponent) · DeepSeek OCR\(warning)\n\n\(result.text)",
                                     partial: !result.truncatedPages.isEmpty)
        case .documentQuestion:
            guard let file else { throw IntegrationError.message("请先选择要提问的文件。") }
            let answer = try await client.question(input, aboutDocument: file, richLayout: richLayout)
            var result = render(answer, title: "文件问答：\(file.lastPathComponent)", showsWebStatus: false)
            result = IntegrationResult(title: result.title, text: "文件：\(file.lastPathComponent)\n问题：\(input)\n\n\(result.text)", partial: result.partial)
            return result
        case .narration:
            let audio = try await client.synthesize(input, voice: voice)
            return IntegrationResult(title: "积微 · AI 配音", text: "配音已生成 · \(voice.title) · WAV\n点击「导出 WAV…」保存。", audio: audio)
        case .postLookup:
            throw IntegrationError.toolFailure(.tikHub)
        }
    }

    private static func render(_ post: TikHubClient.Post) -> IntegrationResult {
        let checkedAt = ISO8601DateFormatter().string(from: Date())
        var lines = [post.title, "平台：\(post.link.platform.rawValue) · 来源：TikHub", "作品链接：\(post.link.url.absoluteString)", "查询时间（UTC）：\(checkedAt)"]
        if let author = post.author { lines.append("作者：\(author)") }
        if let published = post.publishedAt { lines.append("发布时间（UTC）：\(ISO8601DateFormatter().string(from: published))") }
        lines.append(post.metrics.isEmpty ? "本次未返回互动数据。" : post.metrics.map { "\($0.label)：\($0.value)" }.joined(separator: " · "))
        if let description = post.description, description != post.title { lines += ["", description] }
        return IntegrationResult(title: post.title, text: lines.joined(separator: "\n"), sourceURL: post.link.url, platform: post.link.platform.rawValue)
    }

    private static func render(_ answer: DeepSeekClient.Answer, title: String, showsWebStatus: Bool) -> IntegrationResult {
        var lines = ["模型：\(DeepSeekClient.model)"]
        if showsWebStatus {
            if answer.completedCalls > 0 { lines.append("联网工具调用成功：\(answer.completedCalls) 次") }
            else { lines.append("未观察到成功的联网工具调用，请勿当作已联网核实。") }
            if answer.failedCalls > 0 { lines.append("未完成的工具调用：\(answer.failedCalls) 次") }
        }
        if answer.truncated { lines.append("注意：回答达到长度上限，以下为截断结果。") }
        lines += ["", answer.text]
        let citations = sourceLines(answer.citations, images: false)
        let images = sourceLines(answer.imageResults, images: true)
        if !citations.isEmpty { lines += ["", "回答引用的来源"] + citations }
        else if showsWebStatus { lines += ["", "此回答未附可读取的网页引用。"] }
        if !images.isEmpty { lines += ["", "工具返回的图片线索"] + images }
        return IntegrationResult(title: title, text: lines.joined(separator: "\n"), partial: answer.truncated)
    }

    private static func sourceLines(_ sources: [DeepSeekClient.Source], images: Bool) -> [String] {
        var seen = Set<URL>()
        return sources.compactMap { source in
            let links = (images ? [source.url, source.imageURL] : [source.url]).compactMap { $0.flatMap(integrationWebURL) }
                .filter { seen.insert($0).inserted }
            guard !links.isEmpty else { return nil }
            return ([source.title].compactMap { $0 } + links.map(\.absoluteString)).joined(separator: "\n")
        }
    }
}
