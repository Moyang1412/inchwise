import Darwin
import Foundation

enum FollowerLookup {
    enum Failure: LocalizedError {
        case service(status: Int?, code: Int?, message: String?)
        case notFound
        case invalidLink

        var errorDescription: String? {
            switch self {
            case .service(let status, let code, let message):
                let details = [status.map { "HTTP \($0)" }, code.flatMap { $0 == status || $0 == 200 ? nil : "TikHub \($0)" }, message].compactMap { $0 }
                return details.isEmpty ? "TikHub 接口报错，请稍后重试。" : "TikHub 接口报错（\(details.joined(separator: " · "))）。"
            case .notFound:
                return "接口已响应，但没找到这个账号。请核对名称或账号 ID，或试试主页链接。"
            case .invalidLink:
                return "没认出抖音账号主页。请从抖音账号主页复制分享文本或主页链接。"
            }
        }
    }

    static func douyinLink(in value: String) -> URL? {
        guard let range = value.range(of: #"(?i)(?<![a-z0-9._@/\-])(?:https?://)?(?:v\.douyin\.com|(?:www\.)?douyin\.com)(?=[/?#\s]|$)[^\s<>“”‘’「」『』《》【】（）。，；：！？]*"#,
                                      options: .regularExpression) else { return nil }
        let match = String(value[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}\"'"))
        return integrationWebURL(match.contains("://") ? match : "https://" + match)
    }

    static func douyinHomepageCandidate(in value: String) -> FollowerCandidate? {
        guard let link = douyinLink(in: value), ["www.douyin.com", "douyin.com"].contains(link.host?.lowercased()),
              link.pathComponents.count == 3, link.pathComponents[1] == "user",
              let id = link.pathComponents.last, isSecID(id) else { return nil }
        return FollowerCandidate(id: id, name: id, handle: id, avatarURL: nil)
    }

    static func find(platform: String, input: String, key: String, workspaceRoot: URL,
                     transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> [FollowerCandidate] {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let spec = RequestContext(platform: platform, input: value, key: key, root: workspaceRoot, transport: transport)
        if platform == "抖音" {
            return try await findDouyin(spec)
        }
        if platform == "视频号" {
            return try await findWeChat(spec)
        }
        if platform == "TikTok" {
            return try await findTikTok(spec)
        }
        if platform == "B站", let uid = bilibiliUID(in: value) {
            // A UID (or space.bilibili.com/<uid>) names the account exactly: read its card instead of searching.
            return try await spec.fetch(FollowerAPI.bilibiliUserProfile, type: .uid, query: [.init(name: "uid", value: uid)]) { payload in
                let found = spec.candidates(payload).filter { $0.id == uid }
                if !found.isEmpty { return Array(found.prefix(1)) }
                let name = FollowerAPI.rows(payload).lazy.compactMap { FollowerAPI.text($0, ["name", "uname"]) }.first
                return name.map { [FollowerCandidate(id: uid, name: $0, handle: uid,
                                                     avatarURL: FollowerAPI.rows(payload).lazy.compactMap(FollowerAPI.avatar).first)] } ?? []
            }
        }
        guard let path = FollowerAPI.routes[platform]?.first else { throw IntegrationError.message("此平台尚未接入。") }
        var query = [URLQueryItem(name: "keyword", value: value)]
        if platform == "B站" { query.append(.init(name: "search_type", value: "user")) }
        if platform == "小红书" { query.append(.init(name: "page", value: "1")) }
        if platform == "YouTube" { query.append(.init(name: "need_format", value: "true")) }
        return try await spec.fetch(path, type: .nickname, query: query, select: spec.candidates)
    }

    private static func findDouyin(_ spec: RequestContext) async throws -> [FollowerCandidate] {
        if let link = douyinLink(in: spec.input) {
            if let candidate = douyinHomepageCandidate(in: spec.input) { return [candidate] }
            guard link.host?.lowercased() == "v.douyin.com", link.pathComponents.count == 2,
                  let slug = link.pathComponents.last, isSecID(slug),
                  let cleanURL = URL(string: "https://v.douyin.com/\(slug)/") else {
                throw spec.invalidLink()
            }
            return try await spec.fetch(FollowerAPI.douyinResolveHomepage, type: .link,
                                        query: [.init(name: "url", value: cleanURL.absoluteString)]) { payload in
                let candidates = spec.candidates(payload)
                if !candidates.isEmpty { return candidates }
                let rowIDs = FollowerAPI.rows(payload).compactMap { FollowerAPI.text($0, ["sec_uid", "sec_user_id"]) }
                let ids = (payload as? String).map { [$0] } ?? rowIDs
                guard let id = ids.first(where: isSecID) else { return [] }
                return [FollowerCandidate(id: id, name: id, handle: id, avatarURL: nil)]
            }
        }
        if spec.input.contains("://") { throw spec.invalidLink() }

        let uniqueID = spec.input.hasPrefix("@") ? String(spec.input.dropFirst()) : spec.input
        let isUniqueID = uniqueID.range(of: #"^[A-Za-z0-9_.]*[A-Za-z0-9][A-Za-z0-9_.]*$"#, options: .regularExpression) != nil
        let type: InputType = isUniqueID ? .uniqueID : .nickname
        if isUniqueID {
            do {
                return try await spec.fetch(FollowerAPI.douyinProfileByUniqueID, type: type,
                                            query: [.init(name: "unique_id", value: uniqueID)]) { payload in
                    Array(spec.candidates(payload).filter { candidate in
                        candidate.handle == candidate.id || candidate.handle.caseInsensitiveCompare(uniqueID) == .orderedSame
                    }.prefix(1))
                }
            } catch Failure.notFound {
                // A valid response without an exact account can still match a nickname.
            } catch Failure.service {
                // The exact-ID endpoint often times out (TikHub 408); searching the same 抖音号 still finds it.
            }
        }

        let keyword = isUniqueID ? uniqueID : spec.input
        // Search lists many people; the one whose 抖音号 or name is exactly what was typed goes first.
        let ranked = { (payload: Any) -> [FollowerCandidate] in Self.rankedExactFirst(spec.candidates(payload), for: keyword) }
        do {
            return try await spec.fetch(FollowerAPI.douyinSearch, type: type,
                                        body: ["keyword": keyword, "cursor": 0], select: ranked)
        } catch Failure.notFound {
            // v2 answered but listed nobody (it often does for exact nicknames): ask the older search once. If that
            // one errors, the honest answer is still "searched, not found".
            do {
                return try await spec.fetch(FollowerAPI.douyinSearchFallback, type: type,
                                            body: ["keyword": keyword, "cursor": 0, "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""],
                                            select: ranked)
            } catch IntegrationError.followerBudgetExhausted {
                throw IntegrationError.followerBudgetExhausted
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw Failure.notFound
            }
        } catch IntegrationError.followerBudgetExhausted {
            throw IntegrationError.followerBudgetExhausted
        } catch IntegrationError.offline {
            throw IntegrationError.offline(.tikHub)
        } catch IntegrationError.missingKey {
            throw IntegrationError.missingKey(.tikHub)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return try await spec.fetch(FollowerAPI.douyinSearchFallback, type: type,
                                        body: ["keyword": keyword, "cursor": 0, "search_id": "", "douyin_user_fans": "", "douyin_user_type": ""],
                                        select: ranked)
        }
    }

    /// Exact 抖音号 / name matches first, the rest in the platform's order.
    static func rankedExactFirst(_ candidates: [FollowerCandidate], for keyword: String) -> [FollowerCandidate] {
        let key = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        let exact = { (c: FollowerCandidate) in c.handle.lowercased() == key || c.name.lowercased() == key }
        return candidates.filter(exact) + candidates.filter { !exact($0) }
    }

    /// "602666692", "UID:602666692", "uid 602666692" or a space.bilibili.com/602666692 link.
    static func bilibiliUID(in value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"space\.bilibili\.com/(\d{1,20})"#, options: .regularExpression) {
            return String(text[range]).components(separatedBy: "/").last
        }
        let stripped = text.replacingOccurrences(of: #"(?i)^uid[\s:：]*"#, with: "", options: .regularExpression)
        return stripped.range(of: #"^\d{1,20}$"#, options: .regularExpression) != nil ? stripped : nil
    }

    static func isSecID(_ value: String) -> Bool {
        value.utf8.count <= 256 && value.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
    }

    enum InputType: String { case link, uniqueID = "unique_id", nickname, uid, videoLink = "video_link" }

    struct RequestContext {
        let platform: String
        let input: String
        let key: String
        let root: URL
        let transport: IntegrationHTTP.Transport

        func candidates(_ payload: Any) -> [FollowerCandidate] {
            FollowerAPI.accountCandidates(payload, platform: platform)
        }

        func invalidLink() -> Failure {
            log(.link, path: nil, response: Response(), failure: "invalid_link")
            return .invalidLink
        }

        func fetch(_ route: String, type: InputType, query: [URLQueryItem] = [], body: FollowerAPI.Row? = nil,
                   select: (Any) -> [FollowerCandidate]) async throws -> [FollowerCandidate] {
            let path = "/api/v1/" + route
            var response = Response()
            let sensitive = [key, input, input.hasPrefix("@") ? String(input.dropFirst()) : "",
                             FollowerLookup.douyinLink(in: input)?.lastPathComponent ?? ""]
            let sanitize = { (value: String) in redacted(value, removing: sensitive) }
            do {
                guard IntegrationCredentials.normalizedKey(key) != nil else { throw IntegrationError.missingKey(.tikHub) }
                let http = IntegrationHTTP(provider: .tikHub, key: key, transport: transport)
                let timeout = platform == "视频号" ? max(IntegrationLimits.followerRequest, 30) : IntegrationLimits.followerRequest
                let (data, httpResponse) = try await http.request(path, method: body == nil ? "GET" : "POST", query: query,
                                                                 body: try body.map { try JSONSerialization.data(withJSONObject: $0) },
                                                                 timeout: timeout, acceptHTTPErrorStatus: true)
                response.status = httpResponse.statusCode
                let envelope = (try? JSONSerialization.jsonObject(with: data)) as? FollowerAPI.Row
                let payload = envelope?["data"]
                let upstream = payload as? FollowerAPI.Row
                let detail = envelope?["detail"] as? FollowerAPI.Row ?? envelope?["error"] as? FollowerAPI.Row
                response.code = envelope.flatMap { code(in: $0, keys: ["code"]) } ?? detail.flatMap { code(in: $0, keys: ["code"]) }
                response.upstreamCode = upstream.flatMap { code(in: $0, keys: ["status_code", "statusCode", "code"]) }
                    ?? (upstream?["baseResponse"] as? FollowerAPI.Row).flatMap { code(in: $0, keys: ["ret"]) }
                let upstreamError = response.upstreamCode.map { ![0, 200].contains($0) } ?? false
                let messageKeys = ["message_zh", "message", "status_msg", "status_message", "detail"]
                let outerMessage = envelope.flatMap { FollowerAPI.text($0, messageKeys) }
                    ?? detail.flatMap { FollowerAPI.text($0, messageKeys) }
                let innerMessage = upstream.flatMap { FollowerAPI.text($0, messageKeys) }
                response.message = (upstreamError ? innerMessage ?? outerMessage : outerMessage ?? innerMessage).map(sanitize)
                response.keys = envelope?.keys.sorted().prefix(32).map(sanitize) ?? []
                let successfulHTTP = (200...299).contains(httpResponse.statusCode)
                if (route == FollowerAPI.douyinProfileByUniqueID || route == FollowerAPI.tiktokProfile),
                   successfulHTTP || httpResponse.statusCode == 404,
                   (response.upstreamCode == 10202 || [outerMessage, innerMessage].compactMap({ $0 }).contains(where: explainsMissingUniqueID)) {
                    throw Failure.notFound
                }
                guard successfulHTTP, response.code == 200, !upstreamError, let payload else {
                    throw response.serviceError(code: upstreamError ? response.upstreamCode : nil)
                }
                guard payload is FollowerAPI.Row || payload is [Any] || payload is NSNull
                        || (route == FollowerAPI.douyinResolveHomepage && payload is String) else {
                    throw response.serviceError(code: nil)
                }
                let result = select(payload)
                guard !result.isEmpty else {
                    response.structure = FollowerAPI.structureSample(payload, limit: 80)
                    throw Failure.notFound
                }
                return result
            } catch is CancellationError {
                throw CancellationError()
            } catch Failure.notFound {
                log(type, path: path, response: response, failure: "not_found")
                throw Failure.notFound
            } catch IntegrationError.followerBudgetExhausted {
                log(type, path: path, response: response, failure: "budget_exhausted")
                throw IntegrationError.followerBudgetExhausted
            } catch IntegrationError.missingKey {
                log(type, path: path, response: response, failure: "missing_key")
                throw IntegrationError.missingKey(.tikHub)
            } catch IntegrationError.offline {
                log(type, path: path, response: response, failure: "offline")
                throw IntegrationError.offline(.tikHub)
            } catch let error as Failure {
                log(type, path: path, response: response, failure: "service")
                throw error
            } catch {
                if case IntegrationError.http(_, let status) = error { response.status = status }
                log(type, path: path, response: response, failure: "service")
                let fallback = (error as? IntegrationError).map { sanitize($0.localizedDescription) }
                throw response.serviceError(code: nil, fallback: fallback)
            }
        }

        private func code(in row: FollowerAPI.Row, keys: [String]) -> Int? {
            FollowerAPI.text(row, keys).flatMap(Int.init)
        }

        private func explainsMissingUniqueID(_ message: String) -> Bool {
            let phrases = ["合法抖音号", "有效抖音号", "抖音号不合法", "抖音号无效", "抖音号不存在", "用户不存在",
                           "valid douyin id", "invalid unique_id", "invalid unique id", "user not found",
                           "user doesn't exist", "user not exist", "account doesn't exist"]
            return phrases.contains { message.localizedCaseInsensitiveContains($0) }
        }

        private func redacted(_ message: String, removing sensitive: [String]) -> String {
            let echo = sensitive.filter { !$0.isEmpty }.flatMap { value in
                [value, value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value]
            }
            let replaced = Set(echo).sorted { $0.count > $1.count }.reduce(message) { text, value in
                if value.utf8.count <= 4, value.utf8.allSatisfy({ $0 < 128 }) {
                    let literal = NSRegularExpression.escapedPattern(for: value)
                    let pattern = "(?<![A-Za-z0-9_])" + literal + "(?![A-Za-z0-9_])"
                    return text.replacingOccurrences(of: pattern, with: "[已省略]", options: [.regularExpression, .caseInsensitive])
                }
                return text.replacingOccurrences(of: value, with: "[已省略]", options: .caseInsensitive)
            }
            return String(replaced
                .replacingOccurrences(of: #"(?i)https?://[^\s<>\"'，。；]+"#, with: "[链接已省略]", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\b(?:bearer\s+|(?:api[_ -]?key|token|authorization|cookie)[\"']?\s*[:=]\s*[\"']?)[^\s,;\"']+"#,
                                      with: "[凭据已省略]", options: .regularExpression)
                .components(separatedBy: .controlCharacters).joined(separator: " ")
                .prefix(240))
        }

        private func log(_ type: InputType, path: String?, response: Response, failure: String) {
            let logs = root.appendingPathComponent("logs", isDirectory: true)
            let file = logs.appendingPathComponent("follower-lookup.jsonl")
            let entry: FollowerAPI.Row = ["time": ISO8601DateFormatter().string(from: Date()), "platform": platform,
                                          "inputType": type.rawValue, "path": path as Any? ?? NSNull(),
                                          "httpStatus": response.status as Any? ?? NSNull(), "tikhubCode": response.code as Any? ?? NSNull(),
                                          "upstreamCode": response.upstreamCode as Any? ?? NSNull(),
                                          "tikhubMessage": response.message as Any? ?? NSNull(), "responseKeys": response.keys,
                                          "structure": response.structure, "failure": failure]
            guard var line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
            line.append(0x0a)
            do { try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true) }
            catch { return }
            let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { return }
            defer { close(descriptor) }
            _ = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        }
    }

    private struct Response {
        var status: Int?
        var code: Int?
        var upstreamCode: Int?
        var message: String?
        var keys: [String] = []
        /// The payload's shape (key paths and types, no values) — what a "searched fine, found nothing" looked like.
        var structure: [String] = []

        func serviceError(code: Int?, fallback: String? = nil) -> Failure {
            .service(status: status, code: code ?? self.code, message: message ?? fallback)
        }
    }
}
