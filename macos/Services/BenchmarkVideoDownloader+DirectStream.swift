import Darwin
import Foundation

extension BenchmarkVideoDownloader {
    static let maxVideoBytes: Int64 = 500 * 1024 * 1024
    static let maxCoverBytes: Int64 = 20 * 1024 * 1024

    static func streamRequestHeaders(for platform: String) -> [String: String] {
        let referer: String
        switch platform {
        case "抖音": referer = "https://www.douyin.com/"
        case "TikTok": referer = "https://www.tiktok.com/"
        case "小红书": referer = "https://www.xiaohongshu.com/"
        case "视频号": referer = "https://channels.weixin.qq.com/"
        case "B站": referer = "https://www.bilibili.com/"
        default: referer = ""
        }
        var headers = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            "Accept": "*/*",
        ]
        if !referer.isEmpty { headers["Referer"] = referer }
        return headers
    }

    static func validateStreamFile(at fileURL: URL, contentType: String?, sourceURL: URL, declaredSize: Int64) throws -> (size: Int64, ext: String) {
        if let contentType = contentType?.lowercased() {
            let rejectedMimes = ["text/html", "application/json", "application/xml", "text/xml", "text/plain"]
            if rejectedMimes.contains(where: { contentType.contains($0) }) {
                throw IntegrationError.message("直链返回了非视频内容（\(contentType)）")
            }
        }
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let actualSize = Int64(values.fileSize ?? Int(declaredSize))
        guard values.isRegularFile == true, actualSize > 0, actualSize <= maxVideoBytes else {
            throw IntegrationError.message("直链视频为空或超过 500 MiB。")
        }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        let headData = (try? handle.read(upToCount: 256)) ?? Data()
        let prefix = String(decoding: headData, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            .lowercased()
        if prefix.hasPrefix("<html") || prefix.hasPrefix("<!doctype") || prefix.hasPrefix("<?xml")
            || prefix.hasPrefix("{") || prefix.hasPrefix("[") {
            throw IntegrationError.message("直链返回了网页或 JSON 报错内容。")
        }
        let ext = inferredVideoExtension(contentType: contentType, sourceURL: sourceURL)
        return (actualSize, ext)
    }

    static func inferredVideoExtension(contentType: String?, sourceURL: URL) -> String {
        let lowerType = contentType?.lowercased() ?? ""
        if lowerType.contains("video/quicktime") { return "mov" }
        if lowerType.contains("video/webm") { return "webm" }
        if lowerType.contains("video/x-matroska") { return "mkv" }
        if lowerType.contains("video/x-m4v") { return "m4v" }
        if lowerType.contains("video/mp4") { return "mp4" }
        let ext = sourceURL.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) { return ext }
        return "mp4"
    }

    static func inferredImageExtension(contentType: String?, sourceURL: URL) -> String? {
        let lowerType = contentType?.lowercased() ?? ""
        if lowerType.contains("image/jpeg") || lowerType.contains("image/jpg") { return "jpg" }
        if lowerType.contains("image/png") { return "png" }
        if lowerType.contains("image/webp") { return "webp" }
        let ext = sourceURL.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp"].contains(ext) { return ext == "jpeg" ? "jpg" : ext }
        if lowerType.contains("image/") { return "jpg" }
        return nil
    }

    static func isSafeCDNURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), !host.isEmpty,
              !isBlockedHost(host) else {
            return false
        }
        return true
    }

    static func isBlockedHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]").union(.whitespacesAndNewlines)).lowercased()
        if let zoneIndex = host.firstIndex(of: "%") {
            host = String(host[..<zoneIndex])
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.isEmpty || host.contains(where: \.isWhitespace) || host == "localhost"
            || host == "localhost.localdomain" || host.hasSuffix(".localhost.localdomain")
            || host.hasSuffix(".local") || host.hasSuffix(".internal") || host.hasSuffix(".localhost") {
            return true
        }
        var ptonIPv4 = in_addr()
        if inet_pton(AF_INET, host, &ptonIPv4) == 1 && isBlockedIPv4Address(ptonIPv4) {
            return true
        }
        var atonIPv4 = in_addr()
        if inet_aton(host, &atonIPv4) == 1 && isBlockedIPv4Address(atonIPv4) {
            return true
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
            let isLoopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
            let isUnspecified = bytes.allSatisfy { $0 == 0 }
            let isUniqueLocal = (bytes[0] & 0xFE) == 0xFC
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
            let isSiteLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0xC0
            let isMulticast = bytes[0] == 0xFF
            let isNAT64LocalUse = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B
                && bytes[4] == 0x00 && bytes[5] == 0x01
            let isDiscardOnly = bytes[0] == 0x01 && bytes[1] == 0x00 && bytes[2..<8].allSatisfy { $0 == 0 }
            let isDocumentation = bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8
            if isLoopback || isUnspecified || isUniqueLocal || isLinkLocal || isSiteLocal || isMulticast
                || isNAT64LocalUse || isDiscardOnly || isDocumentation {
                return true
            }
            let isIPv4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            let isIPv4Compatible = bytes[0..<12].allSatisfy { $0 == 0 } && bytes[12..<16].contains(where: { $0 != 0 })
            let isIPv4Translated = bytes[0..<8].allSatisfy { $0 == 0 } && bytes[8] == 0xFF && bytes[9] == 0xFF
                && bytes[10] == 0 && bytes[11] == 0
            let isNAT64WellKnown = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B
                && bytes[4..<12].allSatisfy { $0 == 0 }
            if isIPv4Mapped || isIPv4Compatible || isIPv4Translated || isNAT64WellKnown {
                return isBlockedIPv4(bytes[12], bytes[13], bytes[14], bytes[15])
            }
        }
        return false
    }

    private static func isBlockedIPv4Address(_ addr: in_addr) -> Bool {
        let value = UInt32(bigEndian: addr.s_addr)
        return isBlockedIPv4(
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        )
    }

    private static func isBlockedIPv4(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Bool {
        if b0 == 0 || b0 == 10 || b0 == 127 { return true }
        if b0 == 169 && b1 == 254 { return true }
        if b0 == 172 && (16...31).contains(b1) { return true }
        if b0 == 192 && b1 == 168 { return true }
        if b0 == 100 && (64...127).contains(b1) { return true }
        if b0 >= 224 { return true }
        return false
    }

    static let defaultStreamFetch: StreamFetch = { url, headers, destinationPartURL, progress in
        guard isSafeCDNURL(url) else {
            throw IntegrationError.message("直链地址不安全，已拦截。")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.httpMethod = "GET"
        for (key, value) in headers where key.caseInsensitiveCompare("Authorization") != .orderedSame {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let delegate = DirectStreamRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else {
            throw IntegrationError.message("直链响应无效。")
        }
        guard (200...299).contains(http.statusCode) else {
            throw IntegrationError.message("直链返回 HTTP \(http.statusCode)")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")
        if let mime = contentType?.lowercased(),
           ["text/html", "application/json", "application/xml", "text/xml", "text/plain"].contains(where: { mime.contains($0) }) {
            throw IntegrationError.message("直链返回了非视频内容（\(mime)）")
        }
        let expectedLength = http.expectedContentLength
        if expectedLength > maxVideoBytes {
            throw IntegrationError.message("直链视频超过 500 MiB 大小限制。")
        }
        FileManager.default.createFile(atPath: destinationPartURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let handle = try FileHandle(forWritingTo: destinationPartURL)
        defer { try? handle.close() }

        var written: Int64 = 0
        var chunk = Data()
        chunk.reserveCapacity(65_536)
        var lastReport: Int64 = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            chunk.append(byte)
            if chunk.count >= 65_536 {
                written += Int64(chunk.count)
                guard written <= maxVideoBytes else {
                    throw IntegrationError.message("直链视频超过 500 MiB 大小限制。")
                }
                try handle.write(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                if written - lastReport >= 262_144 {
                    lastReport = written
                    let fraction = expectedLength > 0 ? min(0.99, Double(written) / Double(expectedLength)) : nil
                    let stage = fraction.map { String(format: "直链下载 %.1f%%", $0 * 100) } ?? "正在通过 TikHub 直链下载…"
                    await progress(BenchmarkDownloadProgress(fraction: fraction, stageText: stage))
                }
            }
        }
        if !chunk.isEmpty {
            written += Int64(chunk.count)
            guard written <= maxVideoBytes else {
                throw IntegrationError.message("直链视频超过 500 MiB 大小限制。")
            }
            try handle.write(contentsOf: chunk)
        }
        return (contentType, written)
    }

    static func downloadCoverBestEffort(from coverURL: URL?, platform: String, videoID: String, staging: URL, destinationDirectory: URL) async -> String? {
        guard let coverURL,
              FollowerAPI.allowedImageURL(coverURL.absoluteString) != nil,
              isSafeCDNURL(coverURL) else { return nil }
        var request = URLRequest(url: coverURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        for (key, value) in streamRequestHeaders(for: platform) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let delegate = DirectStreamRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request, delegate: delegate),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              !data.isEmpty, Int64(data.count) <= maxCoverBytes,
              let ext = inferredImageExtension(contentType: http.value(forHTTPHeaderField: "Content-Type"), sourceURL: coverURL) else {
            return nil
        }
        let part = staging.appendingPathComponent("cover.\(ext)")
        let target = destinationDirectory.appendingPathComponent("\(videoID).\(ext)")
        do {
            try data.write(to: part, options: .atomic)
            try atomicMove(part, to: target, files: FileManager.default)
            secure(target)
            return target.lastPathComponent
        } catch {
            return nil
        }
    }
}

private final class DirectStreamRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var redirectCounts: [Int: Int] = [:]
    private let maxRedirects = 5

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let targetURL = request.url, BenchmarkVideoDownloader.isSafeCDNURL(targetURL) else {
            completionHandler(nil)
            return
        }
        lock.lock()
        let count = redirectCounts[task.taskIdentifier, default: 0] + 1
        redirectCounts[task.taskIdentifier] = count
        lock.unlock()
        guard count <= maxRedirects else {
            completionHandler(nil)
            return
        }
        var sanitized = request
        sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(sanitized)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        redirectCounts.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
    }
}
