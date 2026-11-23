import Foundation

enum IntegrationError: LocalizedError, Sendable {
    case missingKey(IntegrationProvider)
    case http(IntegrationProvider, Int)
    case malformed(IntegrationProvider)
    case toolFailure(IntegrationProvider)
    case offline(IntegrationProvider)
    case followerBudgetExhausted
    case message(String)

    var errorDescription: String? {
        switch self {
        case .missingKey(let provider):
            return "请先在服务设置中配置 \(provider.rawValue) API 密钥。"
        case .http(let provider, let status):
            let detail: String
            switch status {
            case 300...399: detail = "出于安全考虑，未跟随接口重定向。"
            case 400, 422: detail = "服务未接受输入。请检查文件格式、链接或文本。"
            case 401: detail = "密钥无效或已过期，请在服务设置中更换。"
            case 402: detail = "账户余额不足。"
            case 403: detail = "服务拒绝访问。请检查接口权限或输入内容。"
            case 404: detail = "未找到内容，或平台不允许读取。"
            case 408, 504: detail = provider == .tikHub ? "平台接口这次响应太慢，没有取到，可以稍后再试。" : "请求超时。请尝试更短的内容。"
            case 413: detail = "输入超过服务大小限制。"
            case 429: detail = "达到调用频率或并发限制，请稍后再试。"
            case 500...599: detail = "服务或上游平台暂不可用，请稍后再试。"
            default: detail = "请求未成功。"
            }
            return "\(provider.rawValue)（\(status)）：\(detail)"
        case .malformed(let provider): return "\(provider.rawValue) 没有返回可读取的结果。"
        case .toolFailure(let provider): return "\(provider.rawValue) 未完成处理。请检查输入或稍后再试。"
        case .offline(let provider): return "无法连接 \(provider.rawValue)。请检查网络连接。"
        case .followerBudgetExhausted: return "本月 \(FollowerAPI.monthlyBudgetText)预算已用完，未发送请求。"
        case .message(let message): return message
        }
    }
}

enum IntegrationLimits {
    static let followerBatch: TimeInterval = 60
    static let followerRequest: TimeInterval = 15
    /// A works list is a heavier call than a count: B站's 50-video page and 小红书's notes often take 15–40 s at
    /// TikHub, so 15 s gave up on them (logged as 408) on most refreshes. The batch gets room for a few slow ones.
    static let worksRequest: TimeInterval = 45
    static let worksBatch: TimeInterval = 300
    static let quick: TimeInterval = 30
    static let generation: TimeInterval = 90
    static let research: TimeInterval = 300
    static let compatible: TimeInterval = 60
    static let transcription: TimeInterval = 1_800

    @TaskLocal static var deadline: ContinuousClock.Instant?

    static func withTimeout<Result: Sendable>(_ seconds: TimeInterval,
                                              operation: @escaping @Sendable () async throws -> Result) async throws -> Result {
        let end = min(deadline ?? .now + .seconds(seconds), .now + .seconds(seconds))
        guard ContinuousClock.now < end else { throw URLError(.timedOut) }
        return try await withThrowingTaskGroup(of: Result.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await ContinuousClock().sleep(until: end)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            let result = try await group.next()!
            try Task.checkCancellation()
            guard ContinuousClock.now < end else { throw URLError(.timedOut) }
            return result
        }
    }
}

struct AccountRefreshReport<Value> {
    var succeeded: [String: Value] = [:]
    var failed: [String: String] = [:]
    var skippedByDeadline: [String] = []
    var skippedOffline: [String] = []
    var stoppedMessage: String?

    @MainActor
    /// `acceptLate`: a fetch that finished just past the deadline still counts (works refresh saves inside its
    /// fetch, so dropping it would report saved work as skipped). Follower counts are committed afterwards and
    /// keep the stricter rule.
    static func collect(_ ids: [String], budget: TimeInterval = IntegrationLimits.followerBatch, acceptLate: Bool = false,
                        fetch: (String) async throws -> Value) async throws -> Self {
        let localEnd = ContinuousClock.now + .seconds(budget)
        let end = min(IntegrationLimits.deadline ?? localEnd, localEnd)
        return try await IntegrationLimits.$deadline.withValue(end) {
            var result = Self()
            for (index, id) in ids.enumerated() {
                try Task.checkCancellation()
                guard ContinuousClock.now < end else { result.skippedByDeadline = Array(ids[index...]); break }
                do {
                    let value = try await fetch(id)
                    guard acceptLate || ContinuousClock.now < end else { result.skippedByDeadline = Array(ids[index...]); break }
                    result.succeeded[id] = value
                    guard ContinuousClock.now < end else { result.skippedByDeadline = Array(ids[(index + 1)...]); break }
                }
                catch {
                    try Task.checkCancellation()
                    if error is CancellationError { throw error }
                    if ContinuousClock.now >= end { result.skippedByDeadline = Array(ids[index...]); break }
                    if case IntegrationError.offline = error {
                        result.failed[id] = error.localizedDescription
                        result.skippedOffline = Array(ids.dropFirst(index + 1))
                        break
                    }
                    if case IntegrationError.followerBudgetExhausted = error {
                        result.stoppedMessage = error.localizedDescription
                        break
                    }
                    result.failed[id] = error.localizedDescription
                }
            }
            try Task.checkCancellation()
            return result
        }
    }
}

struct IntegrationHTTP: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    let provider: IntegrationProvider
    private let key: String
    private let transport: Transport

    init(provider: IntegrationProvider, key: String, transport: @escaping Transport = Self.production) {
        self.provider = provider
        self.key = key
        self.transport = transport
    }

    static let production: Transport = { request in
        if let url = request.url, url.host == "api.tikhub.io" {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try FollowerAPI.reserve(path: url.path, root: try FollowerAPI.budgetRootForRequest(support: support))
        }
        return try await session.data(for: request)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 360
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    func request(_ path: String, method: String, query: [URLQueryItem] = [], body: Data? = nil,
                 contentType: String = "application/json", timeout: TimeInterval = IntegrationLimits.generation,
                 acceptHTTPErrorStatus: Bool = false) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        var components = URLComponents(url: provider.baseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw IntegrationError.malformed(provider) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        let outgoing = request
        do {
            (data, response) = try await IntegrationLimits.withTimeout(timeout) { try await transport(outgoing) }
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            if error.code == .timedOut { throw IntegrationError.http(provider, 408) }
            if [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                .networkConnectionLost, .internationalRoamingOff, .dataNotAllowed].contains(error.code) {
                throw IntegrationError.offline(provider)
            }
            throw IntegrationError.message("无法连接 \(provider.rawValue)。请检查网络连接。")
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw IntegrationError.malformed(provider) }
        guard acceptHTTPErrorStatus || (200...299).contains(http.statusCode) else { throw IntegrationError.http(provider, http.statusCode) }
        return (data, http)
    }

    func post(_ path: String, json: [String: Any], timeout: TimeInterval = IntegrationLimits.generation) async throws -> (Data, HTTPURLResponse) {
        try await request(path, method: "POST", body: JSONSerialization.data(withJSONObject: json), timeout: timeout)
    }

    func upload(_ path: String, data: Data, filename: String, mediaType: String = "application/octet-stream",
                fields: [(String, String)] = [], timeout: TimeInterval) async throws -> Data {
        let boundary = "Inchwise-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mediaType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return try await request(path, method: "POST", body: body,
                                 contentType: "multipart/form-data; boundary=\(boundary)", timeout: timeout).0
    }

    func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data), let error = envelope.error {
            if error.code == "gateway_timeout_error" { throw IntegrationError.http(provider, 504) }
            throw IntegrationError.toolFailure(provider)
        }
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw IntegrationError.malformed(provider) }
        return value
    }

    private struct ErrorEnvelope: Decodable {
        struct Failure: Decodable { let code: String? }
        let error: Failure?
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func integrationWebURL(_ text: String) -> URL? {
    guard text.utf8.count <= 8192, !text.contains(where: \.isWhitespace),
          let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
          let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
    return url
}
