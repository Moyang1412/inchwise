import CryptoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct GenerationRequest {
    let episodeID: String
    let title: String
    let body: String
    let format: String
    let audienceMyth: String
    let coreHook: String
    let styleVoice: String
    let activeRules: [String]
    let targetPlatform: String?
    let targetDurationSeconds: Int
    let targetSection: String

    init(
        episodeID: String,
        title: String,
        body: String,
        format: String,
        audienceMyth: String = "",
        coreHook: String = "",
        styleVoice: String = "",
        activeRules: [String] = [],
        targetPlatform: String? = nil,
        targetDurationSeconds: Int = 75,
        targetSection: String = "full"
    ) {
        self.episodeID = episodeID
        self.title = title
        self.body = body
        self.format = format
        self.audienceMyth = audienceMyth
        self.coreHook = coreHook
        self.styleVoice = styleVoice
        self.activeRules = activeRules
        self.targetPlatform = targetPlatform
        self.targetDurationSeconds = targetDurationSeconds
        self.targetSection = targetSection
    }

    var contextFingerprint: String {
        [
            title,
            body,
            format,
            audienceMyth,
            coreHook,
            styleVoice,
            activeRules.joined(separator: "|"),
            targetPlatform ?? "",
            String(targetDurationSeconds),
            targetSection,
        ].joined(separator: "\n")
    }
}

struct GenerationResult {
    let text: String
    let shots: [StoryboardShot]
    let provider: String
    let model: String
    let promptVersion: String
    let inputHash: String
    let promptHash: String
}

protocol TextGenerationProvider {
    var providerID: String { get }
    func generate(_ request: GenerationRequest) throws -> GenerationResult
}

/// Replayable deterministic video-script provider that still reflects the episode's
/// audience misconception, hook, style voice, and active writing rules.
final class DeterministicTemplateProvider: TextGenerationProvider {
    let providerID = "native-template"
    private let promptVersion = "native-video-template-v2"

    func generate(_ request: GenerationRequest) throws -> GenerationResult {
        let myth = request.audienceMyth.trimmingCharacters(in: .whitespacesAndNewlines)
        let hook = request.coreHook.trimmingCharacters(in: .whitespacesAndNewlines)
        let topic = request.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "当前主题" : request.title
        let opener = hook.isEmpty
            ? "大多数人都以为「\(topic)」只是表面现象，但真实原因恰恰相反。"
            : hook
        let mythLine = myth.isEmpty
            ? "先把一个常见误解摆到台面上：我们平时按直觉做出的判断，在这里会系统性算错。"
            : "观众常见误区：\(myth)\n先别急着下结论，我们把它拆开看。"
        let mechanismLine = request.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "机制拆解：把核心变量拧动一下，你会直接看到结果为什么出现反差。"
            : "机制与依据：\n\(request.body)"
        let rulesLine = request.activeRules.isEmpty
            ? ""
            : "\n\n[已注入创作规则 \(request.activeRules.count) 条：\(request.activeRules.prefix(3).joined(separator: "；"))]"
        let styleNote = request.styleVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "\n[风格基准已挂载]"

        if request.targetSection == "hook_matrix_3x" {
            let h1 = "别再\(myth.isEmpty ? "凭直觉" : myth)了：决定「\(topic)」上限的反而是这个变量。"
            let h2 = "拍了这么多次「\(topic)」，你第 3 秒就已经把 80% 观众劝退了。"
            let h3 = "看画面右边的对比——只改了这一处，「\(topic)」的完播率直接翻倍。"
            let matrix = """
            [前5秒钩子 A/B 矩阵 · hook_matrix_3x]
            1. 反常识打断：\(h1)
            2. 痛点悬念：\(h2)
            3. 结果前置：\(h3)

            [高点击率备选标题 · CTR]
            - 《为什么大多数人做「\(topic)」总在第 5 秒滑走？》
            - 《只改 1 个细节，「\(topic)」完播率提升 2 倍的底层逻辑》
            - 《别再用老方法拍「\(topic)」：看一遍就懂的对照实验》
            """
            return GenerationResult(
                text: matrix,
                shots: [],
                provider: providerID,
                model: "deterministic-pattern-v1",
                promptVersion: promptVersion + "-hook_matrix_3x",
                inputHash: hash(request.contextFingerprint),
                promptHash: hash(promptVersion + "-hook_matrix_3x\n" + request.styleVoice)
            )
        }

        if request.targetSection == "extract_wisdom_broll" {
            let lines = request.body
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let lead = lines.first ?? "通过反直觉对照揭示「\(topic)」的关键杠杆。"
            let bullets = Array(lines.dropFirst().prefix(3))
            let bulletText = bullets.isEmpty
                ? "- 用真实结果对照代替空泛口号\n- 把最核心结论前移到前 15 秒\n- 结尾给观众可立刻验证的 1 步动作"
                : bullets.map { "- \($0)" }.joined(separator: "\n")
            let wisdom = """
            [Fabric 素材浓缩卡 · 省 Token 创作弹药]
            • 一句话核心论点：\(topic) —— \(lead)
            • 关键反直觉依据：
            \(bulletText)
            • 建议 B-Roll 视觉线索：
              1) [00:00] 错误做法 vs 正确做法同框对比
              2) [00:20] 关键变量变化的数据特写/录屏演示
              3) [00:45] 一句大字金句定帧强化记忆
            """
            return GenerationResult(
                text: wisdom,
                shots: [],
                provider: providerID,
                model: "deterministic-pattern-v1",
                promptVersion: promptVersion + "-extract_wisdom",
                inputHash: hash(request.contextFingerprint),
                promptHash: hash(promptVersion + "-extract_wisdom")
            )
        }

        if request.targetSection == "platform_native_rewrite" {
            let plat = request.targetPlatform ?? "B站"
            let adapted: String
            switch plat {
            case "YouTube":
                adapted = """
                [00:00-00:08 价值承诺 Hook · YouTube]
                今天只花 \(max(30, request.targetDurationSeconds)) 秒拆清「\(topic)」，看到最后你会拿到一套可直接复用的检查标准。

                [00:08-00:30 痛点共鸣 + 90s 小高潮预告]
                \(mythLine)

                [00:30-01:10 核心实验与证据展开]
                \(mechanismLine)

                [01:10-01:25 收束与评论区话题引导]
                你在实际制作里最常卡在哪一步？把你的参数发在评论区一起对照。
                """
            case "小红书", "抖音":
                adapted = """
                [00:00-00:03 首屏爆点视觉 + 一句话停顿]
                停！别划走——「\(topic)」\(myth.isEmpty ? "真正决定点击的只有首图这 4 个字" : myth)。

                [00:03-00:25 痛点直击]
                \(mechanismLine)

                [00:25-00:40 一句话落地结论 + 收藏引导]
                先点赞收藏这条对照清单，下次开拍前直接套用。
                """
            default:
                adapted = """
                [00:00-00:06 前5秒破局 + 弹幕留白点]
                是不是每次做「\(topic)」都觉得哪里不对？先打个问号——你可能从第一步的直觉就踩坑了。

                [00:06-00:30 硬核对照 · 误区拆解]
                \(mythLine)

                [00:30-01:05 机制实操（配合画中画/分屏演示）]
                \(mechanismLine)

                [01:05-01:20 干货总结 + 互动梗收尾]
                觉得这套对照表对下一期有用的话，欢迎一键三连存下备用。
                """
            }
            return GenerationResult(
                text: adapted,
                shots: [],
                provider: providerID,
                model: "deterministic-pattern-v1",
                promptVersion: promptVersion + "-platform-\(plat)",
                inputHash: hash(request.contextFingerprint),
                promptHash: hash(promptVersion + "-platform-\(plat)\n" + request.styleVoice)
            )
        }

        if request.targetSection == "hook_5s" {
            let cleanMyth = myth.replacingOccurrences(of: "大家", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let candidateHook: String
            if !cleanMyth.isEmpty {
                candidateHook = "别再\(cleanMyth)——「\(topic)」真正拉开差距的，恰恰是反向变量。"
            } else if !hook.isEmpty && !hook.hasPrefix("大多数人") {
                candidateHook = "关于「\(topic)」，你第 1 秒以为对的直觉，80% 都在拉低完播。"
            } else {
                candidateHook = "别再盲目拍「\(topic)」了：决定前 5 秒留存的其实只有一个动作。"
            }
            let trimmedHook = String(candidateHook.prefix(36))
            let firstShot = StoryboardShot(
                index: 1,
                shotType: "近景/强动作",
                visual: "0-2秒首帧立刻出现反常对照画面",
                voice: trimmedHook,
                seconds: 5,
                assetHint: "封面/首帧视觉"
            )
            return GenerationResult(
                text: trimmedHook,
                shots: [firstShot],
                provider: providerID,
                model: "deterministic-hook-v2",
                promptVersion: promptVersion + "-hook5s",
                inputHash: hash(request.contextFingerprint),
                promptHash: hash(promptVersion + "-hook5s\n" + request.styleVoice + "\n" + request.activeRules.joined(separator: "\n"))
            )
        }

        let text = """
        [00:00-00:05 前5秒钩子]
        \(opener)

        [00:05-00:25 误区与冲突]
        \(mythLine)

        [00:25-01:00 机制展开]
        \(mechanismLine)

        [01:00-01:15 收束与可验证行动]
        如果你下次再遇到类似场景，先检查这一个关键变量，再决定要不要继续。\(styleNote)\(rulesLine)
        """

        let shots = [
            StoryboardShot(index: 1, shotType: "近景/强动作", visual: "0-2秒首帧立刻出现对比画面或错觉反例", voice: opener, seconds: 5, assetHint: "封面/首帧视觉"),
            StoryboardShot(index: 2, shotType: "中景", visual: "摆出常见错误直觉与日常场景对照", voice: mythLine, seconds: 20, assetHint: "痛点场景/评论原话"),
            StoryboardShot(index: 3, shotType: "机制图解", visual: "拧动核心变量，演示结果如何随之变化", voice: mechanismLine, seconds: 35, assetHint: "实验数据/可视化图"),
            StoryboardShot(index: 4, shotType: "收尾", visual: "保留干净安全区字幕，给出一步验证动作", voice: "先检查关键变量，再决定下一步。", seconds: 15, assetHint: "片尾卡/行动提示"),
        ]

        return GenerationResult(
            text: text,
            shots: shots,
            provider: providerID,
            model: "deterministic-video-v2",
            promptVersion: promptVersion,
            inputHash: hash(request.contextFingerprint),
            promptHash: hash(promptVersion + "\n" + request.styleVoice + "\n" + request.activeRules.joined(separator: "\n"))
        )
    }

    private func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

final class OpenAICompatibleTextProvider {
    let endpoint: URL
    private let apiKey: String
    let model: String
    let providerID: String
    let promptVersion = "openai-compatible-video-v3-cached"
    private let deepSeek: DeepSeekClient?

    init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let endpointText = environment["MEDIA_WORKBENCH_LLM_ENDPOINT"], let endpoint = URL(string: endpointText),
              let apiKey = environment["MEDIA_WORKBENCH_LLM_API_KEY"], !apiKey.isEmpty,
              let model = environment["MEDIA_WORKBENCH_LLM_MODEL"], !model.isEmpty else { return nil }
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.model = model
        providerID = "openai-compatible"
        deepSeek = nil
    }

    init(deepSeekKey: String) {
        endpoint = IntegrationProvider.deepSeek.baseURL.appendingPathComponent("chat/completions")
        apiKey = deepSeekKey
        model = DeepSeekClient.model
        providerID = "deepseek"
        deepSeek = DeepSeekClient(key: deepSeekKey)
    }

    @available(macOS 13.0, *)
    func generate(_ request: GenerationRequest) async throws -> GenerationResult {
        // Deterministic static prefix first to maximize provider Prompt Cache hit rates.
        var systemParts = [
            "你是专业短视频/长视频编导与口播脚本助手。只输出可直接录制和编辑的中文口播脚本（包含 [00:00-00:05] 时间分段），禁止元解释与空洞开场套话。",
            "硬性要求：前 5 秒必须有强冲突或具体反常问题（15~35字）；前 30 秒内必须给出核心机制的第一次露面。",
        ]
        if !request.styleVoice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            systemParts.append("必须严格遵循以下风格卡：\n\(request.styleVoice)")
        }
        if !request.activeRules.isEmpty {
            systemParts.append("必须遵守以下复盘规则：\n- " + request.activeRules.prefix(12).joined(separator: "\n- "))
        }
        let systemPrompt = systemParts.joined(separator: "\n\n")

        // Token-bounded user context: truncate oversized research dumps beyond 2400 chars.
        let cleanBody = request.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundedBody: String
        if cleanBody.count > 2400 {
            boundedBody = String(cleanBody.prefix(2400)) + "\n…[已按 token 预算截断多余原文]"
        } else {
            boundedBody = cleanBody
        }

        let taskDirective: String = {
            switch request.targetSection {
            case "hook_5s":
                return "任务：仅重写 [00:00-00:05 前5秒钩子]（严格 15~35 字，不要重写全篇）"
            case "hook_matrix_3x":
                return "任务：应用 Fabric 式钩子矩阵，仅输出 3 组不同心理机制的 0~5s 钩子变体（1.反常识打断 2.痛点悬念 3.结果前置）+ 3 个高 CTR 备选标题，不要改写正文"
            case "extract_wisdom_broll":
                return "任务：像 Fabric extract_wisdom 一样压缩提炼下方原始材料，输出：[一句话核心论点]、[关键反直觉依据]、[3条可口播金句]、[3条 B-Roll 画面线索]，总字数控制在 350 字以内"
            case "platform_native_rewrite":
                let plat = request.targetPlatform ?? "B站"
                let cue = plat == "YouTube"
                    ? "强调前30秒兑现价值承诺与周期性小悬念循环"
                    : (plat == "B站" ? "强调弹幕互动吐槽留白与硬核节奏" : "强调前2秒首屏视觉抓手与短句强节奏")
                return "任务：面向「\(plat)」平台原生语境重写口播脚本与时间分段（\(cue)）"
            default:
                return "任务：生成完整口播脚本"
            }
        }()

        var userParts = [
            taskDirective,
            "标题：\(request.title)",
            "格式：\(request.format)",
            "目标时长：约 \(request.targetDurationSeconds) 秒",
        ]
        if let platform = request.targetPlatform, !platform.isEmpty {
            userParts.append("目标平台：\(platform)")
        }
        if !request.audienceMyth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            userParts.append("观众常见误区：\(request.audienceMyth)")
        }
        if !request.coreHook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            userParts.append("开头钩子方向：\(request.coreHook)")
        }
        if !boundedBody.isEmpty {
            userParts.append("参考素材与补充说明：\n\(boundedBody)")
        }
        let userInput = userParts.joined(separator: "\n")

        let text: String
        if let deepSeek {
            text = try await deepSeek.generateScript(system: systemPrompt, user: userInput)
        } else {
            text = try await generateCompatible(system: systemPrompt, user: userInput)
        }
        return GenerationResult(
            text: text,
            shots: [],
            provider: providerID,
            model: model,
            promptVersion: promptVersion,
            inputHash: hash(request.contextFingerprint),
            promptHash: hash(promptVersion + "\n" + systemPrompt + "\n" + userInput)
        )
    }

    private func generateCompatible(system: String, user: String) async throws -> String {
        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.65,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        var urlRequest = URLRequest(url: endpoint, timeoutInterval: IntegrationLimits.compatible)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let outgoing = urlRequest
        let (data, response) = try await IntegrationLimits.withTimeout(IntegrationLimits.compatible) {
            try await URLSession.shared.data(for: outgoing)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "MediaWorkbench.Generation", code: 1, userInfo: [NSLocalizedDescriptionKey: "模型服务返回错误：\(body.prefix(300))"])
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String, !text.isEmpty else {
            throw NSError(domain: "MediaWorkbench.Generation", code: 2, userInfo: [NSLocalizedDescriptionKey: "模型响应缺少 choices[0].message.content"])
        }
        return text
    }

    private func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Timeline Chapter & SRT Exporter (Pure Core)

enum ScriptTimelineExporter {
    static func exportChapters(script: String, wpm: Int) -> String {
        let ratePerSec = max(1.5, Double(max(120, wpm)) / 60.0)
        let lines = script.components(separatedBy: .newlines)
        var chapters: [String] = []
        var elapsedSec = 0

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
                let tag = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
                let parts = tag.split(separator: " ", maxSplits: 1).map(String.init)
                let title = parts.count > 1 ? parts[1] : tag
                let mmss: String
                if let dashFirst = parts.first?.split(separator: "-").first,
                   dashFirst.contains(":") {
                    mmss = String(dashFirst)
                } else {
                    mmss = formatMMSS(elapsedSec)
                }
                chapters.append("\(mmss) \(title)")
            } else {
                let chars = trimmed.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
                elapsedSec += max(1, Int(ceil(Double(chars) / ratePerSec)))
            }
        }
        if chapters.isEmpty {
            let nonEmpty = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            var sec = 0
            for (idx, line) in nonEmpty.prefix(8).enumerated() {
                let title = String(line.prefix(18)) + (line.count > 18 ? "…" : "")
                chapters.append("\(formatMMSS(sec)) 第\(idx + 1)部分：\(title)")
                sec += max(4, Int(ceil(Double(line.count) / ratePerSec)))
            }
        }
        return chapters.joined(separator: "\n")
    }

    static func exportSRT(script: String, wpm: Int) -> String {
        let ratePerSec = max(1.5, Double(max(120, wpm)) / 60.0)
        let spokenLines = script
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") && !$0.hasPrefix("---") && !$0.hasPrefix("•") }

        var segments: [String] = []
        for line in spokenLines {
            var buf = ""
            for ch in line {
                buf.append(ch)
                if "。！？!?;；".contains(ch) || buf.count >= 24 {
                    let clean = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { segments.append(clean) }
                    buf = ""
                }
            }
            let tail = buf.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { segments.append(tail) }
        }

        var cursorMs = 0
        var blocks: [String] = []
        for (idx, seg) in segments.enumerated() {
            let chars = seg.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
            let durMs = max(1200, Int((Double(chars) / ratePerSec * 1000.0).rounded()))
            let start = formatSRTTime(cursorMs)
            let end = formatSRTTime(cursorMs + durMs)
            blocks.append("\(idx + 1)\n\(start) --> \(end)\n\(seg)")
            cursorMs += durMs + 120
        }
        return blocks.joined(separator: "\n\n")
    }

    private static func formatMMSS(_ seconds: Int) -> String {
        String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    private static func formatSRTTime(_ ms: Int) -> String {
        let total = max(0, ms)
        let hours = total / 3_600_000
        let mins = (total % 3_600_000) / 60_000
        let secs = (total % 60_000) / 1000
        let millis = total % 1000
        return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, millis)
    }
}
