import Foundation

struct DeepSeekClient: Sendable {
    static let model = "deepseek-flash"
    static let ocrExtensions = ["pdf", "doc", "docx", "ppt", "pptx", "png", "jpg", "jpeg", "webp", "gif", "bmp", "tif", "tiff"]
    static let textExtensions = ["txt", "md", "csv", "json", "xls", "xlsx", "epub", "mobi"]
    static let imageTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]

    enum Voice: String, CaseIterable {
        case stella, tide
        var title: String { self == .stella ? "Stella · 女声" : "Tide · 男声" }
    }

    struct SearchHit: Decodable {
        let title: String
        let url: String
        let snippet: String?
        let summary: String?
        let date: String?
    }

    struct Page: Decodable {
        let title: String
        let content: String
    }

    struct Source: Decodable {
        let url: String?
        let title: String?
        let imageURL: String?

        enum CodingKeys: String, CodingKey {
            case url, title
            case imageURL = "image_url"
        }
    }

    struct Answer {
        let text: String
        let citations: [Source]
        let imageResults: [Source]
        let completedCalls: Int
        let failedCalls: Int
        let truncated: Bool
    }

    struct OCRResult {
        let text: String
        let truncatedPages: [Int]
    }

    private let http: IntegrationHTTP

    init(key: String, transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) {
        http = IntegrationHTTP(provider: .deepSeek, key: key, transport: transport)
    }

    func search(_ query: String) async throws -> [SearchHit] {
        struct Response: Decodable { let results: [SearchHit] }
        let query = try bounded(query, max: 128, label: "关键词")
        let (data, _) = try await http.post("/v1/tools/search", json: ["query": query, "count": 10], timeout: IntegrationLimits.quick)
        return try http.decode(Response.self, from: data).results.filter { integrationWebURL($0.url) != nil }
    }

    func fetch(_ url: URL) async throws -> Page {
        guard integrationWebURL(url.absoluteString) != nil else { throw IntegrationError.message("请输入公开网页链接。") }
        let (data, _) = try await http.post("/v1/tools/fetch", json: ["url": url.absoluteString], timeout: IntegrationLimits.quick)
        let page = try http.decode(Page.self, from: data)
        guard !page.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw IntegrationError.toolFailure(.deepSeek)
        }
        return page
    }

    func research(_ question: String, deep: Bool, image: URL? = nil) async throws -> Answer {
        let question = try bounded(question, max: 8000, label: "问题")
        if let image {
            let file = try readFile(image, allowed: Set(Self.imageTypes.keys), maxMiB: 8)
            let type = Self.imageTypes[file.ext]!
            let imageBlock: [String: Any] = ["type": "image_url", "image_url": ["url": "data:\(type);base64,\(file.data.base64EncodedString())"]]
            return try await chat(content: [["type": "text", "text": question], imageBlock], deep: deep, web: true)
        }
        return try await chat(content: question, deep: deep, web: true)
    }

    func transcribeWAV(_ bytes: Data) async throws -> String {
        struct Response: Decodable { let text: String }
        guard bytes.count <= 8 * 1024 * 1024, WAVContainer.validated(bytes) != nil else {
            throw IntegrationError.message("识别需要有效的 WAV 音频，单段不超过 8 MiB。")
        }
        let response = try await http.upload("/v1/tools/asr", data: bytes, filename: "speech.wav", mediaType: "audio/wav", timeout: 120)
        return try http.decode(Response.self, from: response).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func recognizeText(in url: URL) async throws -> OCRResult {
        struct Response: Decodable {
            struct Page: Decodable { let index: Int; let text: String; let finish_reason: String }
            let page_count: Int
            let pages: [Page]
        }
        let file = try readFile(url, allowed: Set(Self.ocrExtensions))
        let response = try await http.upload("/v1/tools/ocr", data: file.data, filename: "document.\(file.ext)",
                                             fields: [("purpose", "text_recognition")], timeout: 300)
        let output = try http.decode(Response.self, from: response)
        let pages = output.pages.sorted { $0.index < $1.index }
        guard output.page_count > 0, pages.count == output.page_count,
              pages.enumerated().allSatisfy({ $0.offset == $0.element.index }),
              pages.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw IntegrationError.malformed(.deepSeek)
        }
        let pageText = pages.map { page in
            let text = page.text.replacingOccurrences(of: "<｜box｜>[^<]*<｜/box｜>|<｜/?ref｜>", with: "", options: .regularExpression)
            return pages.count == 1 ? text : "第 \(page.index + 1) 页\n\(text)"
        }
        return OCRResult(text: pageText.joined(separator: "\n\n"), truncatedPages: pages.filter { $0.finish_reason != "stop" }.map { $0.index + 1 })
    }

    func question(_ question: String, aboutDocument url: URL, richLayout: Bool) async throws -> Answer {
        struct Uploaded: Decodable { let id: String }
        let question = try bounded(question, max: 8000, label: "问题")
        let file = try readFile(url, allowed: Set(Self.ocrExtensions + Self.textExtensions))
        let purpose = Self.textExtensions.contains(file.ext) ? "user_data" : (richLayout ? "rich_layout_recognition" : "text_recognition")
        let data = try await http.upload("/files", data: file.data, filename: "document.\(file.ext)",
                                         fields: [("purpose", purpose), ("expires_after[anchor]", "created_at"), ("expires_after[seconds]", "3600")],
                                         timeout: 300)
        let fileRef = try http.decode(Uploaded.self, from: data)
        guard fileRef.id.hasPrefix("file-api-"), fileRef.id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw IntegrationError.malformed(.deepSeek) }
        do {
            let answer = try await chat(content: [["type": "file", "file_id": fileRef.id], ["type": "text", "text": question]], deep: false, web: false)
            try? await deleteFile(fileRef.id)
            return answer
        } catch {
            if !Task.isCancelled { try? await deleteFile(fileRef.id) }
            throw error
        }
    }

    func synthesize(_ text: String, voice: Voice) async throws -> Data {
        let text = try bounded(text, max: 5000, label: "朗读文本")
        let body = try JSONSerialization.data(withJSONObject: ["text": text, "voice_id": voice.rawValue, "format": "pcm"])
        guard body.count <= 64 * 1024 else { throw IntegrationError.message("朗读文本编码后超过 64 KiB。") }
        let (data, response) = try await http.request("/v1/tools/tts", method: "POST", body: body, timeout: 300)
        if response.mimeType == "application/json" {
            _ = try http.decode([String: String].self, from: data)
            throw IntegrationError.malformed(.deepSeek)
        }
        guard response.mimeType == "audio/pcm", !data.isEmpty, data.count.isMultiple(of: 2), data.count <= 30 * 60 * 24000 * 2 else {
            throw IntegrationError.message("DeepSeek 未返回有效的配音数据，请重试或缩短文本。")
        }
        return WAVContainer.encode(monoPCM16: data, sampleRate: 24000)
    }

    func generateScript(system: String, user: String) async throws -> String {
        let answer = try await chat(content: user, deep: false, web: false, system: system)
        guard !answer.truncated else { throw IntegrationError.message("DeepSeek 草稿被截断，未写入稿件。") }
        return answer.text
    }

    func testConnection() async throws -> String {
        let (data, _) = try await http.request("/models", method: "GET", timeout: IntegrationLimits.quick)
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IntegrationError.malformed(.deepSeek)
        }
        if let errorValue = envelope["error"], !(errorValue is NSNull) {
            struct Empty: Decodable {}
            _ = try http.decode(Empty.self, from: data)
            throw IntegrationError.toolFailure(.deepSeek)
        }
        guard let models = envelope["data"] as? [Any] else {
            throw IntegrationError.malformed(.deepSeek)
        }
        return "连接正常（可用模型 \(models.count) 个）"
    }

    private func deleteFile(_ id: String) async throws {
        _ = try await http.request("/files/\(id)", method: "DELETE", timeout: 8)
    }

    private func chat(content: Any, deep: Bool, web: Bool, system: String? = nil) async throws -> Answer {
        var messages: [[String: Any]] = []
        if let system { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": content])
        var payload: [String: Any] = [
            "model": Self.model, "messages": messages, "thinking": ["type": deep ? "enabled" : "disabled"],
            "safety_check": ["level": "high"], "stream": false, "max_tokens": deep ? 8192 : 4096,
        ]
        if web { payload["tools"] = [["type": "deepseek_web_search"], ["type": "deepseek_read_url"]] }
        let (data, _) = try await http.post("/chat/completions", json: payload, timeout: deep ? IntegrationLimits.research : IntegrationLimits.generation)
        let response = try http.decode(ChatResponse.self, from: data)
        guard let choice = response.choices.first else { throw IntegrationError.malformed(.deepSeek) }
        if choice.finish_reason == "content_filter" { throw IntegrationError.message("DeepSeek 内容审核未通过，未返回结果。") }
        guard let text = choice.message.content, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ["stop", "length"].contains(choice.finish_reason) else { throw IntegrationError.malformed(.deepSeek) }
        let calls = choice.message.server_tool_calls?.flatMap(\.calls) ?? []
        let completed = calls.filter { $0.status == "completed" }
        let images = completed.filter { ["image_search", "deep_image_search"].contains($0.kind) }.flatMap { $0.sources ?? [] }
        let citations = choice.message.annotations?.filter { $0.type == "url_citation" }.compactMap(\.url_citation) ?? []
        return Answer(text: text, citations: citations, imageResults: images, completedCalls: completed.count,
                      failedCalls: calls.count - completed.count, truncated: choice.finish_reason == "length")
    }

    private func readFile(_ url: URL, allowed: Set<String>, maxMiB: Int = 32) throws -> (data: Data, ext: String) {
        let ext = url.pathExtension.lowercased()
        guard url.isFileURL, allowed.contains(ext) else { throw IntegrationError.message("不支持此文件格式。") }
        let resolved = url.resolvingSymlinksInPath()
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let limit = maxMiB * 1024 * 1024
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= limit else {
            throw IntegrationError.message("请选择非空文件，最大 \(maxMiB) MiB。")
        }
        let handle = try FileHandle(forReadingFrom: resolved)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: limit + 1), !bytes.isEmpty, bytes.count <= limit else {
            throw IntegrationError.message("文件为空或超过 \(maxMiB) MiB。")
        }
        return (bytes, ext)
    }

    private func bounded(_ text: String, max: Int, label: String) throws -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.unicodeScalars.count <= max else {
            throw IntegrationError.message("\(label)须为 1～\(max) 个字符。")
        }
        return cleaned
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                struct Annotation: Decodable { let type: String; let url_citation: Source? }
                struct Step: Decodable {
                    struct Call: Decodable { let kind: String; let status: String; let sources: [Source]? }
                    let calls: [Call]
                }
                let content: String?
                let annotations: [Annotation]?
                let server_tool_calls: [Step]?
            }
            let message: Message
            let finish_reason: String
        }
        let choices: [Choice]
    }
}

enum WAVContainer {
    static func encode(monoPCM16 bytes: Data, sampleRate: UInt32) -> Data {
        var result = Data("RIFF".utf8)
        func appendLittleEndian<Integer: FixedWidthInteger>(_ value: Integer) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { result.append(contentsOf: $0) }
        }
        appendLittleEndian(UInt32(bytes.count + 36))
        result.append(Data("WAVEfmt ".utf8))
        appendLittleEndian(UInt32(16))
        appendLittleEndian(UInt16(1))
        appendLittleEndian(UInt16(1))
        appendLittleEndian(sampleRate)
        appendLittleEndian(sampleRate * 2)
        appendLittleEndian(UInt16(2))
        appendLittleEndian(UInt16(16))
        result.append(Data("data".utf8))
        appendLittleEndian(UInt32(bytes.count))
        result.append(bytes)
        return result
    }

    static func validated(_ data: Data) -> Data? {
        guard data.count >= 46, data.startIndex == 0, data[0..<4] == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8) else { return nil }
        func length(at offset: Int) -> Int {
            Int(data[offset]) | Int(data[offset + 1]) << 8 | Int(data[offset + 2]) << 16 | Int(data[offset + 3]) << 24
        }
        guard length(at: 4) == data.count - 8 else { return nil }
        var offset = 12
        var hasFormat = false
        while offset <= data.count - 8 {
            let chunk = data[offset..<(offset + 4)]
            let declaredSize = length(at: offset + 4)
            let payload = offset + 8
            guard declaredSize <= data.count - payload else { return nil }
            if chunk == Data("data".utf8) {
                return hasFormat && declaredSize > 0 && declaredSize.isMultiple(of: 2) ? data : nil
            }
            if chunk == Data("fmt ".utf8), declaredSize >= 16 {
                hasFormat = data[payload] == 1 && data[payload + 1] == 0 && data[payload + 14] == 16 && data[payload + 15] == 0
            }
            offset = payload + declaredSize + declaredSize % 2
        }
        return nil
    }
}
