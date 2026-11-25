import Foundation

struct BenchmarkDownloadProgress: Sendable, Equatable {
    let fraction: Double?
    let stageText: String
}

struct BenchmarkDownloadedMedia: Sendable, Equatable {
    let videoFilename: String
    let coverFilename: String?
    let fileSizeBytes: Int64
    let title: String
    let author: String
    let summaryText: String
    let publishedAt: Date?
    let durationSeconds: Double?
    let views: Int?
    let likes: Int?
    let comments: Int?
    let shares: Int?
    let collects: Int?
}

struct BenchmarkDownloadCommandResult: Sendable {
    let exitCode: Int32
    let stderrTail: String
}

struct BenchmarkVideoMetadata: Sendable, Equatable {
    var title = ""
    var author = ""
    var summaryText = ""
    var publishedAt: Date?
    var durationSeconds: Double?
    var views: Int?
    var likes: Int?
    var comments: Int?
    var shares: Int?
    var collects: Int?
}

enum BenchmarkVideoDownloader {
    typealias Runner = @Sendable (_ executable: URL, _ arguments: [String], _ onLine: @escaping @Sendable (String) -> Void) async throws -> BenchmarkDownloadCommandResult
    typealias StreamFetch = @Sendable (
        _ url: URL,
        _ headers: [String: String],
        _ destinationPartURL: URL,
        _ progress: @escaping @Sendable (BenchmarkDownloadProgress) async -> Void
    ) async throws -> (contentType: String?, fileSizeBytes: Int64)

    static func findBinary(_ name: String) -> URL? {
        var directories = [NSHomeDirectory() + "/homebrew/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        directories += ProcessInfo.processInfo.environment["PATH", default: ""].split(separator: ":").map(String.init)
        return directories.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static var hasYTDLP: Bool { findBinary("yt-dlp") != nil }

    static func parseProgressLine(_ line: String) -> BenchmarkDownloadProgress? {
        if let match = line.range(of: #"\[download\]\s+(\d+(?:\.\d+)?)%"#, options: .regularExpression) {
            let text = String(line[match])
            let percent = text.split(separator: "%").first.flatMap { Double($0.split(separator: " ").last ?? "") } ?? 0
            return BenchmarkDownloadProgress(fraction: max(0, min(1, percent / 100)), stageText: "下载 \(String(format: "%.1f", percent))%")
        }
        if line.localizedCaseInsensitiveContains("[merger]") { return BenchmarkDownloadProgress(fraction: nil, stageText: "正在合并视频") }
        if line.localizedCaseInsensitiveContains("[extractaudio]") || line.localizedCaseInsensitiveContains("[ffmpeg]") {
            return BenchmarkDownloadProgress(fraction: nil, stageText: "正在处理媒体")
        }
        return nil
    }

    static func parseInfoJSON(_ data: Data) -> BenchmarkVideoMetadata {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return BenchmarkVideoMetadata() }
        func string(_ keys: [String]) -> String {
            for key in keys where (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                return (object[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return ""
        }
        func number(_ keys: [String]) -> Int? {
            for key in keys {
                if let value = object[key] as? Int { return value }
                if let value = object[key] as? NSNumber { return value.intValue }
            }
            return nil
        }
        var result = BenchmarkVideoMetadata()
        result.title = string(["title"])
        result.author = string(["uploader", "channel", "creator"])
        result.summaryText = string(["description"])
        if let seconds = (object["duration"] as? NSNumber)?.doubleValue ?? object["duration"] as? Double, seconds.isFinite, seconds >= 0 { result.durationSeconds = seconds }
        result.views = number(["view_count"]); result.likes = number(["like_count"]); result.comments = number(["comment_count"])
        result.shares = number(["repost_count"]); result.collects = number(["collect_count", "favorite_count"])
        if let timestamp = (object["timestamp"] as? NSNumber)?.doubleValue ?? object["timestamp"] as? Double, timestamp > 0 {
            result.publishedAt = Date(timeIntervalSince1970: timestamp > 100_000_000_000 ? timestamp / 1000 : timestamp)
        } else if let upload = object["upload_date"] as? String, upload.range(of: #"^\d{8}$"#, options: .regularExpression) != nil {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "yyyyMMdd"
            result.publishedAt = formatter.date(from: upload)
        }
        return result
    }

    static func download(videoID: String, link: BenchmarkVideoLink, destinationDirectory: URL, tikHubKey: String? = nil,
                         tikHubTransport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production,
                         prefetchedPost: TikHubClient.Post? = nil,
                         progress: @escaping @Sendable (BenchmarkDownloadProgress) async -> Void,
                         runner: Runner? = nil,
                         streamFetch: StreamFetch? = nil,
                         ytDLPPathLookup: (@Sendable () -> String?)? = nil) async throws -> BenchmarkDownloadedMedia {
        guard videoID.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil else {
            throw IntegrationError.message("对标视频编号无效。")
        }
        guard link.url.scheme?.lowercased() == "https" else { throw IntegrationError.message("下载链接必须使用 HTTPS。") }

        let files = FileManager.default
        try files.createDirectory(at: destinationDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = destinationDirectory.appendingPathComponent(".staging-\(videoID)-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }

        let trimmedKey = tikHubKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedPost: TikHubClient.Post? = prefetchedPost
        var attemptedTikHub = false
        var tikHubFailure: String?

        // Step 1: TikHub no-watermark direct stream engine (when key is configured and platform supports TikHub).
        if let trimmedKey, !trimmedKey.isEmpty, let tikPlatform = TikHubClient.Platform(rawValue: link.platform) {
            attemptedTikHub = true
            await progress(BenchmarkDownloadProgress(fraction: nil, stageText: "正在解析无水印直链…"))
            if resolvedPost == nil {
                do {
                    resolvedPost = try await TikHubClient(key: trimmedKey, transport: tikHubTransport)
                        .post(TikHubClient.Link(url: link.url, platform: tikPlatform))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    tikHubFailure = error.localizedDescription
                }
            }
            if let post = resolvedPost {
                let streams = post.metadata.videoStreamURLs
                if streams.isEmpty {
                    tikHubFailure = "TikHub 未返回可用的视频直链"
                } else {
                    let headers = streamRequestHeaders(for: link.platform)
                    for (index, streamURL) in streams.enumerated() {
                        try Task.checkCancellation()
                        let partURL = staging.appendingPathComponent("tikhub-\(index).mp4.part")
                        do {
                            await progress(BenchmarkDownloadProgress(fraction: nil, stageText: "正在通过 TikHub 直链下载…"))
                            let fetched = try await (streamFetch ?? defaultStreamFetch)(streamURL, headers, partURL, progress)
                            try Task.checkCancellation()
                            let validated = try validateStreamFile(at: partURL, contentType: fetched.contentType,
                                                                   sourceURL: streamURL, declaredSize: fetched.fileSizeBytes)
                            let finalVideo = destinationDirectory.appendingPathComponent("\(videoID).\(validated.ext)")
                            try atomicMove(partURL, to: finalVideo, files: files)
                            secure(finalVideo)
                            let coverFilename = await downloadCoverBestEffort(
                                from: post.metadata.coverURL, platform: link.platform,
                                videoID: videoID, staging: staging, destinationDirectory: destinationDirectory
                            )
                            var metadata = BenchmarkVideoMetadata()
                            merge(post: post, into: &metadata)
                            await progress(BenchmarkDownloadProgress(fraction: 1, stageText: "下载完成"))
                            return BenchmarkDownloadedMedia(
                                videoFilename: finalVideo.lastPathComponent, coverFilename: coverFilename,
                                fileSizeBytes: validated.size, title: metadata.title, author: metadata.author,
                                summaryText: metadata.summaryText, publishedAt: metadata.publishedAt,
                                durationSeconds: metadata.durationSeconds, views: metadata.views,
                                likes: metadata.likes, comments: metadata.comments,
                                shares: metadata.shares, collects: metadata.collects
                            )
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            try? files.removeItem(at: partURL)
                            tikHubFailure = error.localizedDescription
                        }
                    }
                }
            }
        }

        // Step 2: yt-dlp engine / fallback.
        try Task.checkCancellation()
        let executable: URL
        if runner != nil {
            executable = URL(fileURLWithPath: "/usr/bin/yt-dlp")
        } else if let foundPath = (ytDLPPathLookup ?? { findBinary("yt-dlp")?.path })(), !foundPath.isEmpty {
            executable = URL(fileURLWithPath: foundPath)
        } else {
            if let tikHubFailure {
                throw IntegrationError.message("TikHub 直链下载失败（\(tikHubFailure)），且本机未找到 yt-dlp。可运行 brew install yt-dlp 安装，或直接导入本地视频。")
            }
            throw IntegrationError.message("没有找到 yt-dlp。可在终端运行 brew install yt-dlp 安装，或直接导入本地视频。")
        }

        var arguments = ["--no-playlist", "--no-warnings", "--newline", "--progress", "--max-filesize", "500M", "--socket-timeout", "30", "--retries", "2", "--write-info-json", "--write-thumbnail"]
        if let ffmpeg = findBinary("ffmpeg") {
            arguments += ["--ffmpeg-location", ffmpeg.deletingLastPathComponent().path, "--convert-thumbnails", "jpg", "--merge-output-format", "mp4"]
        }
        arguments += ["-f", "bv*[ext=mp4][height<=1080]+ba[ext=m4a]/b[ext=mp4][height<=1080]/bv*[height<=1080]+ba/b[height<=1080]/best", "-o", staging.appendingPathComponent("video.%(ext)s").path, "--", link.url.absoluteString]
        await progress(BenchmarkDownloadProgress(fraction: nil, stageText: "准备下载"))
        let result: BenchmarkDownloadCommandResult
        do {
            result = try await (runner ?? processRunner)(executable, arguments) { line in
                if let parsed = parseProgressLine(line) { Task { await progress(parsed) } }
            }
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .timedOut { throw IntegrationError.message("下载超时，请检查网络后重试。") }
        guard result.exitCode == 0 else { throw translateFailure(result.stderrTail) }
        try Task.checkCancellation()
        let entries = try files.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        let imageExtensions = Set(["jpg", "jpeg", "png", "webp"])
        let videoExtensions = Set(["mp4", "mov", "m4v", "mkv", "webm", "avi"])
        guard let videoSource = entries.filter({ videoExtensions.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasSuffix(".part") })
            .filter({ (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first else {
            throw IntegrationError.message("yt-dlp 没有产出可用的视频文件。")
        }
        let size = Int64((try videoSource.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard size > 0, size <= maxVideoBytes else { throw IntegrationError.message("下载的视频为空或超过 500 MiB。") }
        let finalVideo = destinationDirectory.appendingPathComponent("\(videoID).\(videoSource.pathExtension.lowercased())")
        try atomicMove(videoSource, to: finalVideo, files: files)
        secure(finalVideo)
        let coverSource = entries.first { imageExtensions.contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        var coverFilename: String?
        if let coverSource {
            let cover = destinationDirectory.appendingPathComponent("\(videoID).\(coverSource.pathExtension.lowercased())")
            try atomicMove(coverSource, to: cover, files: files); secure(cover); coverFilename = cover.lastPathComponent
        }
        let infoSource = entries.first { $0.pathExtension.lowercased() == "json" && $0.lastPathComponent.hasSuffix(".info.json") }
        var metadata = infoSource.flatMap { try? BenchmarkVideoMetadata.parse(try Data(contentsOf: $0)) } ?? BenchmarkVideoMetadata()
        if resolvedPost == nil, !attemptedTikHub, let trimmedKey, !trimmedKey.isEmpty, link.platform != "YouTube" {
            resolvedPost = await tikHubPost(key: trimmedKey, link: link, transport: tikHubTransport)
        }
        if let post = resolvedPost {
            merge(post: post, into: &metadata)
        }
        await progress(BenchmarkDownloadProgress(fraction: 1, stageText: "下载完成"))
        return BenchmarkDownloadedMedia(videoFilename: finalVideo.lastPathComponent, coverFilename: coverFilename, fileSizeBytes: size,
                                       title: metadata.title, author: metadata.author, summaryText: metadata.summaryText, publishedAt: metadata.publishedAt,
                                       durationSeconds: metadata.durationSeconds, views: metadata.views, likes: metadata.likes, comments: metadata.comments,
                                       shares: metadata.shares, collects: metadata.collects)
    }

    private static func merge(post: TikHubClient.Post, into metadata: inout BenchmarkVideoMetadata) {
        if metadata.title.isEmpty { metadata.title = post.title }
        if metadata.author.isEmpty { metadata.author = post.author ?? "" }
        if metadata.summaryText.isEmpty { metadata.summaryText = post.description ?? "" }
        if metadata.publishedAt == nil { metadata.publishedAt = post.publishedAt }
        for metric in post.metrics {
            switch metric.label {
            case "播放", "浏览": if metadata.views == nil { metadata.views = Int(metric.value) }
            case "点赞": if metadata.likes == nil { metadata.likes = Int(metric.value) }
            case "评论": if metadata.comments == nil { metadata.comments = Int(metric.value) }
            case "分享": if metadata.shares == nil { metadata.shares = Int(metric.value) }
            case "收藏": if metadata.collects == nil { metadata.collects = Int(metric.value) }
            default: break
            }
        }
    }

    private static func translateFailure(_ stderr: String) -> IntegrationError {
        let text = stderr.lowercased()
        if text.contains("login") || text.contains("cookie") || text.contains("sign in") { return .message("平台要求登录或 Cookie，yt-dlp 无法直接下载这条视频。") }
        if text.contains("not found") || text.contains("private video") || text.contains("video unavailable") { return .message("视频不存在、已删除或当前不可访问。") }
        if text.contains("max-filesize") || text.contains("too large") { return .message("视频超过 500 MiB 大小限制。") }
        if text.contains("timed out") || text.contains("timeout") { return .message("下载超时，请检查网络后重试。") }
        return .message("视频下载失败，请检查链接或稍后重试。")
    }

    static func atomicMove(_ source: URL, to destination: URL, files: FileManager) throws {
        if files.fileExists(atPath: destination.path) { _ = try files.replaceItemAt(destination, withItemAt: source, backupItemName: nil, options: .usingNewMetadataOnly) }
        else { try files.moveItem(at: source, to: destination) }
    }

    static func secure(_ url: URL) { try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: url.path) }

    private static func tikHubPost(key: String, link: BenchmarkVideoLink, transport: @escaping IntegrationHTTP.Transport) async -> TikHubClient.Post? {
        guard let platform = TikHubClient.Platform(rawValue: link.platform) else { return nil }
        return try? await TikHubClient(key: key, transport: transport).post(TikHubClient.Link(url: link.url, platform: platform))
    }

    private static let processRunner: Runner = { executable, arguments, onLine in
        let process = Process(); process.executableURL = executable; process.arguments = arguments; process.standardInput = FileHandle.nullDevice
        let output = Pipe(); let error = Pipe(); process.standardOutput = output; process.standardError = error
        let state = RunningProcess(process)
        let run = {
            do { try process.run() } catch { return BenchmarkDownloadCommandResult(exitCode: -1, stderrTail: error.localizedDescription) }
            state.markRunning()
            let group = DispatchGroup()
            let stdout = StreamReader(handle: output.fileHandleForReading, onLine: onLine, keepTail: false)
            let stderr = StreamReader(handle: error.fileHandleForReading, onLine: onLine, keepTail: true)
            group.enter(); DispatchQueue.global(qos: .utility).async { stdout.read(); group.leave() }
            group.enter(); DispatchQueue.global(qos: .utility).async { stderr.read(); group.leave() }
            process.waitUntilExit(); group.wait()
            state.markTerminated()
            return BenchmarkDownloadCommandResult(exitCode: process.terminationStatus, stderrTail: stderr.tailText)
        }
        return try await withTaskCancellationHandler(operation: {
            try await IntegrationLimits.withTimeout(600) { await Task.detached(priority: .userInitiated, operation: run).value }
        }, onCancel: { state.terminate() })
    }
}

private final class RunningProcess: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var hasStarted = false
    private var hasTerminated = false

    init(_ process: Process) { self.process = process }

    func markRunning() { lock.lock(); hasStarted = true; lock.unlock() }
    func markTerminated() { lock.lock(); hasTerminated = true; lock.unlock() }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        guard hasStarted, !hasTerminated, process.isRunning else { return }
        process.terminate()
    }
}

private final class StreamReader: @unchecked Sendable {
    private let handle: FileHandle
    private let onLine: @Sendable (String) -> Void
    private let keepTail: Bool
    private var tail = ""
    private let lock = NSLock()
    private var lastLine = ""

    init(handle: FileHandle, onLine: @escaping @Sendable (String) -> Void, keepTail: Bool) {
        self.handle = handle; self.onLine = onLine; self.keepTail = keepTail
    }

    var tailText: String { lock.lock(); defer { lock.unlock() }; return tail }

    func read() {
        var buffer = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            emitLines(in: &buffer)
        }
        if !buffer.isEmpty { emit(String(data: buffer, encoding: .utf8) ?? "") }
    }

    private func emitLines(in buffer: inout Data) {
        while let index = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = String(data: buffer[..<index], encoding: .utf8) ?? ""
            emit(line)
            var next = buffer.index(after: index)
            while next < buffer.endIndex && (buffer[next] == 0x0A || buffer[next] == 0x0D) { next = buffer.index(after: next) }
            buffer.removeSubrange(..<next)
        }
    }

    private func emit(_ line: String) {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lock.lock()
        if clean == lastLine { lock.unlock(); return }
        lastLine = clean
        if keepTail { tail = String((tail + clean + "\n").suffix(4000)) }
        lock.unlock()
        onLine(clean)
    }
}

private extension BenchmarkVideoMetadata {
    static func parse(_ data: Data) throws -> BenchmarkVideoMetadata { BenchmarkVideoDownloader.parseInfoJSON(data) }
}
