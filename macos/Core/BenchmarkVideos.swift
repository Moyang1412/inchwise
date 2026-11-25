import Foundation

enum BenchmarkVideoDownloadState: String, Codable, Equatable, Sendable {
    case pending
    case downloading
    case ready
    case failed
}

struct BenchmarkVideoLink: Equatable, Sendable {
    let url: URL
    let platform: String
    let canonicalID: String?

    static func extract(from input: String) throws -> BenchmarkVideoLink {
        guard input.utf8.count <= 8192 else { throw IntegrationError.message("分享文案太长，请只粘贴作品链接。") }
        let pattern = #"https?://[^\s<>\x{3000}-\x{303F}，。！？；：“”‘’「」『』【】《》()（）\[\]"]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            throw IntegrationError.message("未识别到受支持的视频链接（支持抖音、TikTok、B站、小红书、YouTube、视频号）。")
        }
        let range = NSRange(input.startIndex..., in: input)
        let candidates = regex.matches(in: input, range: range).compactMap { match -> BenchmarkVideoLink? in
            guard let matchRange = Range(match.range, in: input) else { return nil }
            var raw = String(input[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!"))
            while let last = raw.last, ".,;!".contains(last) { raw.removeLast() }
            return parse(raw)
        }
        guard let first = candidates.first else {
            throw IntegrationError.message("未识别到受支持的视频链接（支持抖音、TikTok、B站、小红书、YouTube、视频号）。")
        }
        let identities = Set(candidates.map { link in
            "\(link.platform)|\(link.canonicalID ?? link.url.absoluteString)"
        })
        guard identities.count == 1 else {
            throw IntegrationError.message("一次只添加一个视频，请保留要学习的那条链接。")
        }
        return first
    }

    private static func parse(_ raw: String) -> BenchmarkVideoLink? {
        guard raw.utf8.count <= 8192, let original = URL(string: raw),
              let scheme = original.scheme?.lowercased(), scheme == "http" || scheme == "https",
              original.user == nil, original.password == nil,
              original.port == nil || (scheme == "http" ? original.port == 80 : original.port == 443),
              let host = original.host?.lowercased(), !host.isEmpty else { return nil }
        var components = URLComponents(url: original, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        if components?.port == 80 { components?.port = nil }
        guard let normalized = components?.url else { return nil }
        let path = normalized.path
        let query = URLComponents(url: normalized, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func domain(_ name: String) -> Bool { host == name || host.hasSuffix(".\(name)") }
        func nonEmptyPath() -> Bool { path != "/" && !path.isEmpty }
        func firstMatch(_ pattern: String, _ source: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
                  match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: source) else { return nil }
            return String(source[range])
        }
        if host == "v.douyin.com" && nonEmptyPath() { return .init(url: normalized, platform: "抖音", canonicalID: nil) }
        if domain("douyin.com") {
            if let id = firstMatch(#"^/(?:video|note)/([0-9]+)(?:/|$)"#, path) { return .init(url: normalized, platform: "抖音", canonicalID: id) }
            if let id = query.first(where: { $0.name.lowercased() == "modal_id" })?.value, id.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil {
                return .init(url: normalized, platform: "抖音", canonicalID: id)
            }
        }
        if domain("iesdouyin.com"), let id = firstMatch(#"^/share/video/([0-9]+)(?:/|$)"#, path) {
            return .init(url: normalized, platform: "抖音", canonicalID: id)
        }
        if host == "b23.tv" && nonEmptyPath() || host == "bili2233.cn" && nonEmptyPath() {
            return .init(url: normalized, platform: "B站", canonicalID: nil)
        }
        if domain("bilibili.com"), let id = firstMatch(#"^/video/(BV[A-Za-z0-9]+|av[0-9]+)(?:/|$)"#, path) {
            return .init(url: normalized, platform: "B站", canonicalID: id)
        }
        if (host == "xhslink.com" || host == "xhslink.cn") && nonEmptyPath() {
            return .init(url: normalized, platform: "小红书", canonicalID: nil)
        }
        if domain("xiaohongshu.com") {
            if let id = firstMatch(#"^/explore/([^/?#]+)(?:/|$)"#, path) { return .init(url: normalized, platform: "小红书", canonicalID: id) }
            if let id = firstMatch(#"^/discovery/item/([^/?#]+)(?:/|$)"#, path) { return .init(url: normalized, platform: "小红书", canonicalID: id) }
            if let id = firstMatch(#"^/user/profile/[^/?#]+/([^/?#]+)(?:/|$)"#, path) { return .init(url: normalized, platform: "小红书", canonicalID: id) }
        }
        if host == "youtu.be", let id = firstMatch(#"^/([A-Za-z0-9_-]{1,64})(?:/|$)"#, path) {
            return .init(url: normalized, platform: "YouTube", canonicalID: id)
        }
        if domain("youtube.com") {
            if path == "/watch", let id = query.first(where: { $0.name == "v" })?.value,
               id.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil {
                return .init(url: normalized, platform: "YouTube", canonicalID: id)
            }
            if let id = firstMatch(#"^/(?:shorts|live)/([A-Za-z0-9_-]{1,64})(?:/|$)"#, path) {
                return .init(url: normalized, platform: "YouTube", canonicalID: id)
            }
        }
        if ["vm.tiktok.com", "vt.tiktok.com"].contains(host) && nonEmptyPath() {
            return .init(url: normalized, platform: "TikTok", canonicalID: nil)
        }
        if domain("tiktok.com") {
            if let id = firstMatch(#"^/@[^/?#]+/video/([0-9]+)(?:/|$)"#, path) {
                return .init(url: normalized, platform: "TikTok", canonicalID: id)
            }
            if let id = firstMatch(#"^/video/([0-9]+)(?:/|$)"#, path) {
                return .init(url: normalized, platform: "TikTok", canonicalID: id)
            }
            if path.lowercased().hasPrefix("/t/") && nonEmptyPath() {
                return .init(url: normalized, platform: "TikTok", canonicalID: nil)
            }
        }
        if host == "weixin.qq.com", let id = firstMatch(#"^/sph/([^/?#]+)(?:/|$)"#, path) {
            return .init(url: normalized, platform: "视频号", canonicalID: id)
        }
        return nil
    }
}

struct BenchmarkTimestamp: Equatable, Sendable {
    let seconds: Int
    let label: String
    let snippet: String

    static func formatClock(seconds: Double) -> String {
        let safe = seconds.isFinite && seconds > 0 ? seconds : 0
        let total = Int(safe.rounded(.down))
        if total < 3600 { return String(format: "%02d:%02d", total / 60, total % 60) }
        return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
    }

    static func format(seconds: Double) -> String { "[\(formatClock(seconds: seconds))]" }

    static func extract(from text: String) -> [BenchmarkTimestamp] {
        let pattern = #"[\[【](\d{1,3}):(\d{2})(?::(\d{2}))?[\]】]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let first = Int(nsText.substring(with: match.range(at: 1))),
                  let secondPart = Int(nsText.substring(with: match.range(at: 2))) else { return nil }
            let hasHour = match.range(at: 3).location != NSNotFound
            let hour: Int
            let minute: Int
            let second: Int
            if hasHour {
                hour = first; minute = secondPart; second = Int(nsText.substring(with: match.range(at: 3))) ?? -1
                guard minute < 60, second >= 0, second < 60 else { return nil }
            } else {
                hour = 0; minute = first; second = secondPart
                guard second < 60 else { return nil }
            }
            let total = hour * 3600 + minute * 60 + second
            guard let fullRange = Range(match.range, in: text) else { return nil }
            let lineEnd = text[fullRange.upperBound...].firstIndex(of: "\n") ?? text.endIndex
            let snippet = String(text[fullRange.upperBound..<lineEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            return BenchmarkTimestamp(seconds: total, label: formatClock(seconds: Double(total)), snippet: String(snippet.prefix(24)))
        }
    }
}

struct BenchmarkVideo: Equatable, Sendable {
    let id: String
    var platform: String
    var sourceURL: String
    var canonicalID: String?
    var author: String
    var title: String
    var summaryText: String
    var publishedAt: Date?
    var views: Int?
    var likes: Int?
    var comments: Int?
    var shares: Int?
    var collects: Int?
    var durationSeconds: Double?
    var localVideoFilename: String?
    var coverFilename: String?
    var fileSizeBytes: Int64?
    var downloadState: BenchmarkVideoDownloadState
    var downloadError: String?
    var notes: String
    var transcript: String
    var aiBreakdown: String
    var sourceBenchmarkAccountID: String?
    let addedAt: Date
    var updatedAt: Date

    static let limit = 200
    static let platforms = Set(["抖音", "B站", "小红书", "YouTube", "TikTok", "视频号"])

    init(id: String, platform: String, sourceURL: String, canonicalID: String? = nil, author: String = "", title: String = "",
         summaryText: String = "", publishedAt: Date? = nil, views: Int? = nil, likes: Int? = nil, comments: Int? = nil,
         shares: Int? = nil, collects: Int? = nil, durationSeconds: Double? = nil, localVideoFilename: String? = nil,
         coverFilename: String? = nil, fileSizeBytes: Int64? = nil, downloadState: BenchmarkVideoDownloadState = .pending,
         downloadError: String? = nil, notes: String = "", transcript: String = "", aiBreakdown: String = "",
         sourceBenchmarkAccountID: String? = nil, addedAt: Date, updatedAt: Date) {
        self.id = id; self.platform = platform; self.sourceURL = sourceURL; self.canonicalID = canonicalID; self.author = author
        self.title = title; self.summaryText = summaryText; self.publishedAt = publishedAt; self.views = views; self.likes = likes
        self.comments = comments; self.shares = shares; self.collects = collects; self.durationSeconds = durationSeconds
        self.localVideoFilename = localVideoFilename; self.coverFilename = coverFilename; self.fileSizeBytes = fileSizeBytes
        self.downloadState = downloadState; self.downloadError = downloadError; self.notes = notes; self.transcript = transcript
        self.aiBreakdown = aiBreakdown; self.sourceBenchmarkAccountID = sourceBenchmarkAccountID; self.addedAt = addedAt; self.updatedAt = updatedAt
    }

    static func isSafeFilename(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 128 && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
            && !name.contains("..") && name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    var row: [String: Any] {
        var value: [String: Any] = ["id": id, "platform": platform, "sourceURL": sourceURL, "author": author, "title": title,
            "summaryText": summaryText, "downloadState": downloadState.rawValue, "notes": notes, "transcript": transcript,
            "aiBreakdown": aiBreakdown, "addedAt": Self.dateString(addedAt), "updatedAt": Self.dateString(updatedAt)]
        let optional: [(String, Any?)] = [("canonicalID", canonicalID), ("publishedAt", publishedAt.map(Self.dateString)), ("views", views), ("likes", likes),
            ("comments", comments), ("shares", shares), ("collects", collects), ("durationSeconds", durationSeconds),
            ("localVideoFilename", localVideoFilename), ("coverFilename", coverFilename), ("fileSizeBytes", fileSizeBytes),
            ("downloadError", downloadError), ("sourceBenchmarkAccountID", sourceBenchmarkAccountID)]
        for (key, item) in optional where item != nil { value[key] = item! }
        return value
    }

    init?(_ entry: Any) {
        guard let row = entry as? [String: Any], let id = row["id"] as? String,
              id.range(of: #"^bvid_[a-z0-9]{12}$"#, options: .regularExpression) != nil,
              let platform = row["platform"] as? String, Self.platforms.contains(platform),
              let sourceURL = row["sourceURL"] as? String, !sourceURL.isEmpty else { return nil }
        let added = Self.date(row["addedAt"]) ?? Date(timeIntervalSince1970: 0)
        let state = BenchmarkVideoDownloadState(rawValue: row["downloadState"] as? String ?? "pending") ?? .pending
        let local = (row["localVideoFilename"] as? String).flatMap(Self.isSafeFilename) == true ? row["localVideoFilename"] as? String : nil
        let cover = (row["coverFilename"] as? String).flatMap(Self.isSafeFilename) == true ? row["coverFilename"] as? String : nil
        self.init(id: id, platform: platform, sourceURL: sourceURL, canonicalID: row["canonicalID"] as? String, author: row["author"] as? String ?? "",
                  title: row["title"] as? String ?? "", summaryText: row["summaryText"] as? String ?? "", publishedAt: Self.date(row["publishedAt"]),
                  views: Self.int(row["views"]), likes: Self.int(row["likes"]), comments: Self.int(row["comments"]), shares: Self.int(row["shares"]),
                  collects: Self.int(row["collects"]), durationSeconds: Self.double(row["durationSeconds"]), localVideoFilename: local, coverFilename: cover,
                  fileSizeBytes: Self.int64(row["fileSizeBytes"]), downloadState: state, downloadError: row["downloadError"] as? String,
                  notes: row["notes"] as? String ?? "", transcript: row["transcript"] as? String ?? "", aiBreakdown: row["aiBreakdown"] as? String ?? "",
                  sourceBenchmarkAccountID: row["sourceBenchmarkAccountID"] as? String, addedAt: added, updatedAt: Self.date(row["updatedAt"]) ?? added)
    }

    private static func dateString(_ date: Date) -> String { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))) }
    private static func date(_ value: Any?) -> Date? { (value as? String).flatMap { ISO8601DateFormatter().date(from: $0) } ?? (value as? Date) }
    private static func int(_ value: Any?) -> Int? { if let value = value as? Int { return value }; return (value as? NSNumber).map { $0.intValue } }
    private static func int64(_ value: Any?) -> Int64? { if let value = value as? Int64 { return value }; return (value as? NSNumber).map { $0.int64Value } }
    private static func double(_ value: Any?) -> Double? { if let value = value as? Double { return value }; return (value as? NSNumber).map { $0.doubleValue } }
}

@MainActor
extension WorkspaceStore {
    var benchmarkVideosDirectory: URL { appRoot.appendingPathComponent("benchmarks/videos", isDirectory: true) }

    func ensureBenchmarkVideosDirectory() throws -> URL {
        try fileManager.createDirectory(at: benchmarkVideosDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        securePermissions(benchmarkVideosDirectory, directory: true)
        return benchmarkVideosDirectory
    }

    func benchmarkVideoFileURL(for video: BenchmarkVideo) -> URL? { safeBenchmarkFileURL(video.localVideoFilename) }
    func benchmarkCoverFileURL(for video: BenchmarkVideo) -> URL? { safeBenchmarkFileURL(video.coverFilename) }

    func benchmarkVideoHasLocalFile(_ video: BenchmarkVideo) -> Bool {
        guard let url = benchmarkVideoFileURL(for: video) else { return false }
        let resolved = url.resolvingSymlinksInPath()
        guard isInsideBenchmarkDirectory(resolved) else { return false }
        return (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    func benchmarkVideos(platform: String? = nil) -> [BenchmarkVideo] {
        let rows = (rawState["benchmarkVideos"] as? [Any] ?? []).compactMap(BenchmarkVideo.init)
        return rows.filter { platform == nil || $0.platform == platform }.sorted {
            if $0.addedAt != $1.addedAt { return $0.addedAt > $1.addedAt }
            return $0.id < $1.id
        }
    }

    func benchmarkVideo(id: String) -> BenchmarkVideo? { benchmarkVideos().first { $0.id == id } }

    func findBenchmarkVideo(sourceURL: String, canonicalID: String?, platform: String) -> BenchmarkVideo? {
        benchmarkVideos().first { video in
            video.sourceURL == sourceURL || (video.platform == platform && canonicalID != nil && video.canonicalID == canonicalID)
        }
    }

    @discardableResult
    func addBenchmarkVideo(platform: String, sourceURL: String, canonicalID: String? = nil, author: String = "", title: String = "",
                           summaryText: String = "", publishedAt: Date? = nil, views: Int? = nil, likes: Int? = nil,
                           comments: Int? = nil, shares: Int? = nil, collects: Int? = nil, sourceBenchmarkAccountID: String? = nil,
                           now: Date = Date()) throws -> BenchmarkVideo {
        guard BenchmarkVideo.platforms.contains(platform) else { throw IntegrationError.message("不支持的对标视频平台。") }
        if var existing = findBenchmarkVideo(sourceURL: sourceURL, canonicalID: canonicalID, platform: platform) {
            var changed = false
            func fill(_ current: inout String, _ incoming: String) { if current.isEmpty && !incoming.isEmpty { current = incoming; changed = true } }
            func fill<T>(_ current: inout T?, _ incoming: T?) { if current == nil, let incoming { current = incoming; changed = true } }
            fill(&existing.author, author); fill(&existing.title, title); fill(&existing.summaryText, summaryText); fill(&existing.canonicalID, canonicalID)
            fill(&existing.publishedAt, publishedAt); fill(&existing.views, views); fill(&existing.likes, likes); fill(&existing.comments, comments)
            fill(&existing.shares, shares); fill(&existing.collects, collects); fill(&existing.sourceBenchmarkAccountID, sourceBenchmarkAccountID)
            if changed { existing.updatedAt = now; try saveBenchmarkVideoState { state in state["benchmarkVideos"] = (state["benchmarkVideos"] as? [Any] ?? []).compactMap(BenchmarkVideo.init).map { $0.id == existing.id ? existing.row : $0.row } } }
            return existing
        }
        guard benchmarkVideos().count < BenchmarkVideo.limit else { throw IntegrationError.message("对标视频最多 \(BenchmarkVideo.limit) 条。") }
        let timestamp = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        let id = "bvid_" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
        let video = BenchmarkVideo(id: id, platform: platform, sourceURL: sourceURL, canonicalID: canonicalID, author: author, title: title,
                                   summaryText: summaryText, publishedAt: publishedAt, views: views, likes: likes, comments: comments,
                                   shares: shares, collects: collects, sourceBenchmarkAccountID: sourceBenchmarkAccountID, addedAt: timestamp, updatedAt: timestamp)
        try saveBenchmarkVideoState { state in
            state["benchmarkVideos"] = (state["benchmarkVideos"] as? [Any] ?? []) + [video.row]
        }
        return video
    }

    @discardableResult
    func updateBenchmarkVideo(id: String, now: Date = Date(), _ mutate: (inout BenchmarkVideo) -> Void) throws -> BenchmarkVideo {
        guard var video = benchmarkVideo(id: id) else { throw IntegrationError.message("找不到对标视频。") }
        mutate(&video)
        for name in [video.localVideoFilename, video.coverFilename].compactMap({ $0 }) where !BenchmarkVideo.isSafeFilename(name) {
            throw IntegrationError.message("本地文件名不安全，未保存。")
        }
        video.updatedAt = now
        try saveBenchmarkVideoState { state in
            state["benchmarkVideos"] = (state["benchmarkVideos"] as? [Any] ?? []).compactMap(BenchmarkVideo.init).map { $0.id == id ? video.row : $0.row }
        }
        return video
    }

    @discardableResult
    func attachLocalBenchmarkVideo(id: String, from externalFileURL: URL, now: Date = Date()) throws -> BenchmarkVideo {
        guard var video = benchmarkVideo(id: id) else { throw IntegrationError.message("找不到对标视频。") }
        guard externalFileURL.isFileURL else { throw IntegrationError.message("请选择本地视频文件。") }
        let source = externalFileURL.resolvingSymlinksInPath()
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let size = Int64(values.fileSize ?? 0)
        let ext = source.pathExtension.lowercased()
        guard values.isRegularFile == true, size > 0, size <= 500 * 1024 * 1024, ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) else {
            throw IntegrationError.message("请选择非空的视频文件，格式支持 MP4、MOV、M4V、MKV、WebM，最大 500 MiB。")
        }
        _ = try ensureBenchmarkVideosDirectory()
        let temporary = benchmarkVideosDirectory.appendingPathComponent(".\(id)-\(UUID().uuidString).part")
        let destination = benchmarkVideosDirectory.appendingPathComponent("\(id).\(ext)")
        try fileManager.copyItem(at: source, to: temporary); securePermissions(temporary, directory: false)
        let oldDestination = fileManager.fileExists(atPath: destination.path) ? benchmarkVideosDirectory.appendingPathComponent(".\(id)-old-\(UUID().uuidString).part") : nil
        if let oldDestination { try fileManager.moveItem(at: destination, to: oldDestination) }
        do {
            try fileManager.moveItem(at: temporary, to: destination); securePermissions(destination, directory: false)
            video.localVideoFilename = destination.lastPathComponent; video.fileSizeBytes = size; video.downloadState = .ready; video.downloadError = nil; video.updatedAt = now
            try saveBenchmarkVideoState { state in state["benchmarkVideos"] = (state["benchmarkVideos"] as? [Any] ?? []).compactMap(BenchmarkVideo.init).map { $0.id == id ? video.row : $0.row } }
            cleanupBenchmarkVideoFiles(id: id, keeping: destination.lastPathComponent)
            if let oldDestination { try? fileManager.removeItem(at: oldDestination) }
            return video
        } catch {
            try? fileManager.removeItem(at: destination); try? fileManager.removeItem(at: temporary)
            if let oldDestination, fileManager.fileExists(atPath: oldDestination.path) { try? fileManager.moveItem(at: oldDestination, to: destination) }
            throw error
        }
    }

    func removeBenchmarkVideoLocalFile(id: String, now: Date = Date()) throws {
        guard let video = benchmarkVideo(id: id) else { throw IntegrationError.message("找不到对标视频。") }
        let oldURL = benchmarkVideoFileURL(for: video)
        let hasFile = oldURL.flatMap { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true ? $0 : nil }
        _ = try updateBenchmarkVideo(id: id, now: now) { item in item.localVideoFilename = nil; item.fileSizeBytes = nil; item.downloadState = .pending; item.downloadError = nil }
        if let hasFile { try fileManager.removeItem(at: hasFile) }
    }

    func deleteBenchmarkVideo(id: String, deleteLocalFiles: Bool = true) throws {
        guard let video = benchmarkVideo(id: id) else { throw IntegrationError.message("找不到对标视频。") }
        let videoURL = benchmarkVideoFileURL(for: video); let coverURL = benchmarkCoverFileURL(for: video)
        try saveBenchmarkVideoState { state in state["benchmarkVideos"] = (state["benchmarkVideos"] as? [Any] ?? []).compactMap(BenchmarkVideo.init).filter { $0.id != id }.map(\.row) }
        if deleteLocalFiles { for url in [videoURL, coverURL].compactMap({ $0 }) { try? fileManager.removeItem(at: url) } }
    }

    private func safeBenchmarkFileURL(_ filename: String?) -> URL? {
        guard let filename, BenchmarkVideo.isSafeFilename(filename) else { return nil }
        let directory = benchmarkVideosDirectory.standardizedFileURL
        let candidate = directory.appendingPathComponent(filename, isDirectory: false).standardizedFileURL
        guard candidate.deletingLastPathComponent() == directory, candidate != directory else { return nil }
        if fileManager.fileExists(atPath: candidate.path) && !isInsideBenchmarkDirectory(candidate.resolvingSymlinksInPath()) { return nil }
        return candidate
    }

    private func isInsideBenchmarkDirectory(_ url: URL) -> Bool {
        let directory = benchmarkVideosDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(directory + "/")
    }

    func cleanupBenchmarkVideoFiles(id: String, keeping: String) {
        guard let files = try? fileManager.contentsOfDirectory(at: benchmarkVideosDirectory, includingPropertiesForKeys: nil) else { return }
        let videoExtensions = Set(["mp4", "mov", "m4v", "mkv", "webm", "avi"])
        for file in files where file.lastPathComponent.hasPrefix(id + ".") && file.lastPathComponent != keeping
            && videoExtensions.contains(file.pathExtension.lowercased()) {
            try? fileManager.removeItem(at: file)
        }
    }

    private func saveBenchmarkVideoState(_ change: (inout [String: Any]) -> Void) throws {
        let before = rawState; var state = rawState; change(&state); rawState = state
        do { try persist(reason: "benchmark_videos") }
        catch { rawState = before; reloadFromDiskAfterFailure(); throw error }
        notify()
    }
}
