import Foundation

struct AICommentInsight: Codable, Equatable, Sendable {
    let praisePoints: [String]
    let painPoints: [String]
    let topicIdeas: [String]
    let nextImprovement: String
    let analyzedCommentCount: Int
    let generatedAt: Date
}

enum CommentInsightAIService {
    static func sanitizedPayload(
        for comments: [WorkComment],
        maxComments: Int = 80,
        maxCharacters: Int = 8_000
    ) -> (lines: [String], count: Int) {
        let ordered = WorkComments.ordered(comments)
        var lines: [String] = []
        var totalChars = 0
        var count = 0

        func appendLine(_ line: String) -> Bool {
            guard count < maxComments else { return false }
            let nextChars = totalChars + line.count + (lines.isEmpty ? 0 : 1)
            guard nextChars <= maxCharacters else { return false }
            lines.append(line)
            totalChars = nextChars
            count += 1
            return true
        }

        for comment in ordered {
            let text = comment.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let likesPart = (comment.likes ?? 0) > 0 ? "赞 \(comment.likes ?? 0)" : "评论"
            // Never include `author` or `ip` — comments and names stay strictly on this Mac.
            guard appendLine("[\(likesPart)] \(String(text.prefix(240)))") else { break }
            for reply in (comment.replies ?? []).prefix(3) {
                let replyText = reply.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !replyText.isEmpty else { continue }
                if !appendLine("  - [回复] \(String(replyText.prefix(160)))") { break }
            }
        }
        return (lines, count)
    }

    static func summarize(
        work: PublishedWork,
        comments: [WorkComment],
        store: WorkspaceStore,
        keyOverride: String? = nil,
        deepSeekTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production,
        now: Date = Date()
    ) async throws -> AICommentInsight {
        let payload = sanitizedPayload(for: comments)
        guard payload.count > 0 else {
            throw IntegrationError.message("暂无可分析的评论文本。")
        }
        let key: String
        if let keyOverride, !keyOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            key = keyOverride
        } else {
            key = try await MainActor.run {
                try store.integrationCredentials.credential(for: .deepSeek)
            }
        }

        let system = """
        你是短视频评论区分析助手。请仅基于提供的匿名评论内容做事实性归纳，不编造评论里没有的信息，不输出任何用户昵称或 IP。
        请严格返回单个 JSON 对象（不要使用多余解释），格式如下：
        {"praisePoints":["..."],"painPoints":["..."],"topicIdeas":["..."],"nextImprovement":"..."}
        要求：
        - praisePoints：1~3 条观众认可/夸赞的点；没有则返回空数组 []
        - painPoints：1~3 条观众吐槽、质疑或没看懂的点；没有则返回空数组 []
        - topicIdeas：1~3 条从高频追问提炼的下期选题建议；没有则返回空数组 []
        - nextImprovement：1 句具体可执行的「下次怎么改」建议（不超过 120 字）
        """
        let user = """
        作品标题：\(work.title)
        平台：\(work.platform)
        评论样本（共 \(payload.count) 条，已脱敏）：
        \(payload.lines.joined(separator: "\n"))
        """
        let raw = try await DeepSeekClient(key: key, transport: deepSeekTransport).generateScript(system: system, user: user)
        return try parseResponse(raw, analyzedCount: payload.count, now: now)
    }

    static func parseResponse(_ raw: String, analyzedCount: Int, now: Date = Date()) throws -> AICommentInsight {
        struct RawInsight: Decodable {
            let praisePoints: [String]?
            let painPoints: [String]?
            let topicIdeas: [String]?
            let nextImprovement: String?
        }

        func buildInsight(from decoded: RawInsight) -> AICommentInsight? {
            let cleanList: ([String]?) -> [String] = { items in
                (items ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            let praise = cleanList(decoded.praisePoints)
            let pain = cleanList(decoded.painPoints)
            let topics = cleanList(decoded.topicIdeas)
            let improvement = (decoded.nextImprovement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !praise.isEmpty || !pain.isEmpty || !topics.isEmpty || !improvement.isEmpty else {
                return nil
            }
            return AICommentInsight(
                praisePoints: praise,
                painPoints: pain,
                topicIdeas: topics,
                nextImprovement: improvement,
                analyzedCommentCount: analyzedCount,
                generatedAt: now
            )
        }

        func extractBalancedObject(from start: String.Index, in text: String) -> String? {
            var depth = 0
            var inString = false
            var escaped = false
            var idx = start
            while idx < text.endIndex {
                let ch = text[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(text[start...idx])
                        }
                    }
                }
                idx = text.index(after: idx)
            }
            return nil
        }

        func decodeFirstValid(in text: String) -> AICommentInsight? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = trimmed.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(RawInsight.self, from: data),
               let insight = buildInsight(from: decoded) {
                return insight
            }
            var idx = trimmed.startIndex
            while idx < trimmed.endIndex {
                if trimmed[idx] == "{",
                   let candidate = extractBalancedObject(from: idx, in: trimmed),
                   let data = candidate.data(using: .utf8),
                   let decoded = try? JSONDecoder().decode(RawInsight.self, from: data),
                   let insight = buildInsight(from: decoded) {
                    return insight
                }
                idx = trimmed.index(after: idx)
            }
            return nil
        }

        if let regex = try? NSRegularExpression(pattern: #"```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n)?([\s\S]*?)```"#) {
            let nsRaw = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: nsRaw.length))
            for match in matches where match.numberOfRanges > 1 {
                let body = nsRaw.substring(with: match.range(at: 1))
                if let insight = decodeFirstValid(in: body) {
                    return insight
                }
            }
        }
        if let insight = decodeFirstValid(in: raw) {
            return insight
        }
        throw IntegrationError.malformed(.deepSeek)
    }
}
