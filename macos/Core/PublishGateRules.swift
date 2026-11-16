import Foundation

enum PlatformLintSeverity: String, Codable {
    case blocker
    case warning
}

struct PlatformGateFinding: Equatable {
    let platform: String
    let severity: PlatformLintSeverity
    let code: String
    let message: String
    let field: String
}

enum PublishGateRules {
    static let allTargetPlatforms = ["B站", "小红书", "抖音", "视频号", "YouTube", "X", "Instagram"]
    static let utmEnabledPlatforms: Set<String> = ["B站", "YouTube", "X"]
    static let strictDomesticShortPlatforms: Set<String> = ["小红书", "抖音", "视频号"]

    private static let urlRegex = try! NSRegularExpression(pattern: #"https?://[^\s\)\]>\"'”’，。；：]+"#, options: [.caseInsensitive])
    private static let wechatRegex = try! NSRegularExpression(pattern: #"(?i)(微信|加\s*(?:v|微)|v\s*信|(?<![A-Za-z])(?:wx|vx)(?![A-Za-z])|微\s*信\s*号)"#)
    private static let leadPromoRegex = try! NSRegularExpression(pattern: #"(?i)(知识站|课程站|文档库|飞书|主页.{0,8}(?:搜|看|找)|评论区.{0,8}(?:链接|资料|课程|网盘|私信|领(?!先|导)|拿(?!掉|着|出|起))|点链接|戳链接|(?<![A-Za-z])LEAD(?![A-Za-z]))"#)
    private static let aiModelRegex = try! NSRegularExpression(pattern: #"(?<![A-Za-z])(Claude|Codex|ChatGPT|GPT(?:-?\d+(?:\.\d+)?)?|Gemini|Anthropic|OpenAI|DeepSeek)(?![A-Za-z])"#, options: [.caseInsensitive])
    private static let crossPlatformRegex = try! NSRegularExpression(pattern: #"(?i)(B\s*站|哔哩|bilibili|bili_|_bili|小红书|小红薯|红薯|抖音|douyin|tiktok|youtube|油管|快手|微博|视频号|知乎|(?<![A-Za-z])xhs(?![A-Za-z]))"#)

    /// X/Twitter weighted character counter: every http(s) URL counts as 23, CJK/Kana/Hangul/fullwidth/emoji counts as 2, ASCII counts as 1.
    static func xWeight(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let ns = text as NSString
        let matches = urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var stripped = text
        for m in matches.reversed() {
            if let range = Range(m.range, in: stripped) {
                stripped.removeSubrange(range)
            }
        }
        var total = matches.count * 23
        for ch in stripped {
            total += isDoubleWeightCharacter(ch) ? 2 : 1
        }
        return total
    }

    private static func isDoubleWeightCharacter(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if scalar.properties.isEmojiPresentation || v >= 0x1F000 {
                return true
            }
            if (0x1100...0x11FF).contains(v)
                || (0x2E80...0x9FFF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0xFE10...0xFE6F).contains(v)
                || (0xFF00...0xFFEF).contains(v)
                || (0x20000...0x2FFFF).contains(v) {
                return true
            }
        }
        return false
    }

    /// Appends normalized `utm_campaign=<issueCode>` onto HTTP(S) URLs for long-form link platforms without touching already tagged URLs.
    static func normalizeUTMCampaignURLs(in text: String, issueCode: String, platform: String) -> String {
        let cleanIssue = issueCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanIssue.isEmpty, utmEnabledPlatforms.contains(platform), !text.isEmpty else {
            return text
        }
        let encodedIssue = cleanIssue.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cleanIssue
        let ns = text as NSString
        let matches = urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var output = text
        for match in matches.reversed() {
            guard let swiftRange = Range(match.range, in: output) else { continue }
            let rawURL = String(output[swiftRange])
            if rawURL.localizedCaseInsensitiveContains("utm_campaign=") { continue }

            let hashParts = rawURL.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let base = String(hashParts[0])
            let fragment = hashParts.count > 1 ? "#\(hashParts[1])" : ""
            let sep = base.contains("?") ? "&" : "?"
            let updated = "\(base)\(sep)utm_campaign=\(encodedIssue)\(fragment)"
            output.replaceSubrange(swiftRange, with: updated)
        }
        return output
    }

    static func detectDomesticPromoViolations(text: String) -> [(code: String, detail: String)] {
        guard !text.isEmpty else { return [] }
        let full = NSRange(location: 0, length: (text as NSString).length)
        var out: [(code: String, detail: String)] = []
        if urlRegex.firstMatch(in: text, range: full) != nil || text.localizedCaseInsensitiveContains("www.") {
            out.append(("domestic_url", "检测到外部链接，国内短视频平台限制站外 URL"))
        }
        if wechatRegex.firstMatch(in: text, range: full) != nil {
            out.append(("domestic_wechat", "检测到微信号或导流微信词汇，易触发限流或下架"))
        }
        if leadPromoRegex.firstMatch(in: text, range: full) != nil {
            out.append(("domestic_lead", "检测到「知识站/课程站/评论区领链接」等引流短语"))
        }
        return out
    }

    static func detectMatches(regex: NSRegularExpression, in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        var hits: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            let key = token.lowercased()
            if seen.insert(key).inserted {
                hits.append(token)
            }
        }
        return hits
    }

    static func detectAIModelWords(text: String) -> [String] {
        detectMatches(regex: aiModelRegex, in: text)
    }

    static func detectCrossPlatformNames(text: String) -> [String] {
        detectMatches(regex: crossPlatformRegex, in: text)
    }

    @MainActor
    static func resolveRuleSwitches(for item: ContentItem, store: WorkspaceStore?) -> (modelWarning: Bool, crossPlatformWarning: Bool) {
        var crossBan = item.tags.contains { ["无平台名", "去平台名", "禁平台名", "cross-platform-ban"].contains($0.lowercased()) || $0 == "无平台名" || $0 == "禁平台名" }
        var modelWarn = true
        if let store {
            for r in store.writingRules() where (r["enabled"] as? Bool ?? true) {
                let text = "\((r["name"] as? String) ?? "") \((r["rule"] as? String) ?? "")"
                if text.contains("平台名") || text.contains("跨平台") {
                    crossBan = true
                }
                if text.contains("停用模型词警告") {
                    modelWarn = false
                }
            }
            if let style = store.styleCards().first(where: { ($0["id"] as? String) == store.activeStyleID() }) {
                let avoid = (style["avoid"] as? [String] ?? []) + (style["forbiddenPhrases"] as? [String] ?? [])
                if avoid.contains(where: { $0.contains("平台名") || $0.contains("B站") || $0.contains("抖音") }) {
                    crossBan = true
                }
            }
        }
        return (modelWarn, crossBan)
    }

    static func evaluatePlatformGate(
        item: ContentItem,
        platform: String,
        title: String,
        body: String,
        tags: [String],
        durationSec: Int?,
        videoSizeBytes: UInt64?,
        faststart: MP4FaststartReport?,
        hasCover: Bool,
        hasVideo: Bool,
        strictForPublishBundle: Bool,
        enableModelWarning: Bool,
        enableCrossPlatformWarning: Bool
    ) -> [PlatformGateFinding] {
        var findings: [PlatformGateFinding] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = [cleanTitle, cleanBody, tags.joined(separator: " ")].joined(separator: "\n")

        if platform == "视频号" {
            let count = cleanTitle.count
            if count > 0 && (count < 6 || count > 16) {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: strictForPublishBundle ? .blocker : .warning,
                    code: "channels_short_title",
                    message: "视频号短标题须为 6–16 字（当前 \(count) 字，超限无法填入短标题框）",
                    field: "title"
                ))
            }
        }

        if platform == "X" {
            let tweetText = cleanTitle.isEmpty ? cleanBody : (cleanBody.isEmpty ? cleanTitle : "\(cleanTitle)\n\n\(cleanBody)")
            let weight = xWeight(tweetText)
            if weight > 280 {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: strictForPublishBundle ? .blocker : .warning,
                    code: "x_weight_exceeded",
                    message: "X 权重字数 \(weight) 超过 280（汉字/全角/Emoji 计 2，链接计 23）",
                    field: "body"
                ))
            }
        }

        if strictDomesticShortPlatforms.contains(platform) {
            for v in detectDomesticPromoViolations(text: combined) {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: strictForPublishBundle ? .blocker : .warning,
                    code: v.code,
                    message: "\(platform)：\(v.detail)",
                    field: "body"
                ))
            }
        }

        if platform == "YouTube", (combined.contains("<") || combined.contains(">")) {
            findings.append(PlatformGateFinding(
                platform: platform,
                severity: strictForPublishBundle ? .blocker : .warning,
                code: "youtube_angle_brackets",
                message: "YouTube 标题和简介禁止出现尖括号 < 或 >",
                field: "body"
            ))
        }

        if platform == "Instagram" {
            if let dur = durationSec, dur > 1200 {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: strictForPublishBundle ? .blocker : .warning,
                    code: "ig_duration_limit",
                    message: "Instagram Reels 时长 \(dur)s 超过 1200s 上限，请先裁剪或跳过 IG",
                    field: "video"
                ))
            }
            let oneGB: UInt64 = 1_073_741_824
            if let bytes = videoSizeBytes, bytes > oneGB {
                let mb = Double(bytes) / (1024 * 1024)
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: strictForPublishBundle ? .blocker : .warning,
                    code: "ig_size_limit",
                    message: String(format: "Instagram 成片体积 %.0f MB 超过 1GB 上限，请转码为 成片-ig.mp4", mb),
                    field: "video"
                ))
            }
        }

        if strictForPublishBundle {
            if !hasVideo {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: .blocker,
                    code: "missing_video",
                    message: "缺少可发布成片视频资产",
                    field: "video"
                ))
            }
            if !hasCover {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: .blocker,
                    code: "missing_cover",
                    message: "缺少已上传或派生封面图",
                    field: "cover"
                ))
            }
        }

        if let fs = faststart, fs.isMP4 && !fs.isFaststart {
            findings.append(PlatformGateFinding(
                platform: platform,
                severity: strictForPublishBundle ? .blocker : .warning,
                code: "mp4_not_faststart",
                message: fs.summary,
                field: "video"
            ))
        }

        if enableModelWarning {
            let modelHits = detectAIModelWords(text: combined)
            if !modelHits.isEmpty {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: .warning,
                    code: "ai_model_keywords",
                    message: "文案包含海外模型/厂商词（\(modelHits.joined(separator: "、"))），建议按平台习惯斟酌表述",
                    field: "body"
                ))
            }
        }

        if enableCrossPlatformWarning {
            let platHits = detectCrossPlatformNames(text: combined)
            if !platHits.isEmpty {
                findings.append(PlatformGateFinding(
                    platform: platform,
                    severity: .warning,
                    code: "cross_platform_name",
                    message: "检测到跨平台名称（\(platHits.joined(separator: "、"))），可能触发防引流限流",
                    field: "body"
                ))
            }
        }

        return findings
    }
}
