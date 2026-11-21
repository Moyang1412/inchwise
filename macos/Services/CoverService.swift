import AVFoundation
import AppKit
import ImageIO
import Foundation

// MARK: - Video Cover Resolution, Frame Extraction & Poster Rendering

// imageCache (NSCache) is thread-safe; inFlightRemote is only accessed on main queue.
final class CoverService: @unchecked Sendable {
    static let shared = CoverService()

    private let imageCache = NSCache<NSString, NSImage>()
    /// Everyone waiting on a cover download, by item. A second request for the same item used to return without ever
    /// calling back, and 批量补封面's DispatchGroup then waited forever; now it joins the download already running.
    private var inFlightRemote: [String: [(Result<String, Error>) -> Void]] = [:]
    @MainActor private var thumbnails: [URL: NSCache<NSString, Thumbnail>] = [:]
    @MainActor private var pendingThumbnails = Set<String>()
    @MainActor private var pendingRefreshes = Set<URL>()

    private final class Thumbnail {
        let image: NSImage?
        init(_ image: NSImage?) { self.image = image }
    }

    private init() {
        imageCache.countLimit = 180
    }

    func coversDirectory(appRoot: URL) -> URL {
        appRoot.appendingPathComponent("covers", isDirectory: true)
    }

    func invalidateCache(for itemID: String) {
        imageCache.removeObject(forKey: itemID as NSString)
    }

    func resolveLocalCoverURL(for item: ContentItem, appRoot: URL) -> URL? {
        if let rel = item.coverImagePath, !rel.isEmpty {
            let candidate = rel.hasPrefix("/")
                ? URL(fileURLWithPath: rel)
                : appRoot.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let dir = coversDirectory(appRoot: appRoot)
        for ext in ["jpg", "jpeg", "png", "webp", "heic"] {
            let direct = dir.appendingPathComponent("\(item.id).\(ext)")
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
        }
        return nil
    }

    func loadCoverImage(for item: ContentItem, appRoot: URL) -> NSImage? {
        if let cached = imageCache.object(forKey: item.id as NSString) {
            return cached
        }
        if let url = resolveLocalCoverURL(for: item, appRoot: appRoot),
           let img = NSImage(contentsOf: url) {
            imageCache.setObject(img, forKey: item.id as NSString)
            return img
        }
        return nil
    }

    @MainActor
    func thumbnail(for item: ContentItem, appRoot: URL, fallback: () -> [URL], refresh: @escaping @MainActor () -> Void) -> NSImage? {
        let cache: NSCache<NSString, Thumbnail>
        if let existing = thumbnails[appRoot] { cache = existing }
        else {
            cache = NSCache()
            cache.countLimit = 500
            cache.totalCostLimit = 64_000_000
            if thumbnails.count >= 8 { thumbnails.removeAll() }
            thumbnails[appRoot] = cache
        }
        let key = "\(item.id):\(item.objectRevision):\(item.linkedAssetCount):\(item.coverImagePath ?? "")"
        if let known = cache.object(forKey: key as NSString) { return known.image }
        let pendingKey = appRoot.path + "/" + key
        guard pendingThumbnails.insert(pendingKey).inserted else { return nil }
        let candidates = fallback()
        LocalFileRead.queue.async { [self] in
            let urls = (resolveLocalCoverURL(for: item, appRoot: appRoot).map { [$0] } ?? []) + candidates
            let bitmap = urls.lazy.compactMap { LocalFileRead.image($0, maxPixels: 1_280) }.first
            DispatchQueue.main.async {
                self.pendingThumbnails.remove(pendingKey)
                let image = bitmap.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                let cost = bitmap.map { $0.bytesPerRow * $0.height } ?? 0
                self.thumbnails[appRoot]?.setObject(Thumbnail(image), forKey: key as NSString, cost: cost)
                guard image != nil, self.pendingRefreshes.insert(appRoot).inserted else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(75))
                    self.pendingRefreshes.remove(appRoot)
                    refresh()
                }
            }
        }
        return nil
    }

    func saveCoverImageFile(itemID: String, sourceURL: URL, appRoot: URL) throws -> String {
        let dir = coversDirectory(appRoot: appRoot)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.lowercased()
        if ["mkv", "webm"].contains(ext) {
            throw NSError(domain: "MediaWorkbench.Cover", code: 415, userInfo: [NSLocalizedDescriptionKey: "暂不支持 \(ext) 视频格式抽取封面（请使用 mp4 / mov / m4v）"])
        }
        let videoExts: Set<String> = ["mp4", "mov", "m4v"]
        if videoExts.contains(ext) {
            return try extractFrame(itemID: itemID, videoURL: sourceURL, seconds: 0.5, appRoot: appRoot)
        }

        // Only a picture that decodes becomes a cover; any other kind of image is re-encoded as PNG rather than copied
        // under a .png name it doesn't have.
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw NSError(domain: "MediaWorkbench.Cover", code: 415, userInfo: [NSLocalizedDescriptionKey: "这个文件不是能打开的图片"])
        }
        let keepsFormat = ["jpg", "jpeg", "png", "webp", "heic"].contains(ext)
        let dest = dir.appendingPathComponent("\(itemID).\(keepsFormat ? ext : "png")")
        if sourceURL.standardizedFileURL != dest.standardizedFileURL {
            let temp = dir.appendingPathComponent(".\(itemID)-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: temp) }
            if keepsFormat {
                try FileManager.default.copyItem(at: sourceURL, to: temp)
            } else {
                guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw NSError(domain: "MediaWorkbench.Cover", code: 500, userInfo: [NSLocalizedDescriptionKey: "无法编码封面 PNG"])
                }
                try png.write(to: temp)
            }
            try installCover(temp, at: dest)
        }
        // The old cover goes only once the new one is in place: a failed copy (a missing source, a full disk) keeps it.
        removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)
        invalidateCache(for: itemID)
        return "covers/\(dest.lastPathComponent)"
    }

    /// Puts a finished file at `dest` in one step, replacing what's there.
    private func installCover(_ temp: URL, at dest: URL) throws {
        if FileManager.default.fileExists(atPath: dest.path) {
            _ = try FileManager.default.replaceItemAt(dest, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: dest)
        }
    }

    func extractFrame(itemID: String, videoURL: URL, seconds: Double = 0.5, appRoot: URL) throws -> String {
        let dir = coversDirectory(appRoot: appRoot)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(itemID).jpg")

        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = NSSize(width: 1280, height: 1280)

        let targetTime = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        var cgImage: CGImage?
        if let cg = try? generator.copyCGImage(at: targetTime, actualTime: nil) {
            cgImage = cg
        } else if let cg0 = try? generator.copyCGImage(at: .zero, actualTime: nil) {
            cgImage = cg0
        }

        if let cgImage {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
                throw NSError(domain: "MediaWorkbench.Cover", code: 500, userInfo: [NSLocalizedDescriptionKey: "无法编码封面 JPEG"])
            }
            try jpeg.write(to: dest, options: .atomic)
            removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)
            invalidateCache(for: itemID)
            return "covers/\(dest.lastPathComponent)"
        }

        // Fallback to ffmpeg if installed
        if let ffmpeg = MediaToolchainService.shared.findBinary("ffmpeg") {
            let proc = Process()
            proc.executableURL = ffmpeg
            let temp = dir.appendingPathComponent(".\(itemID)-\(UUID().uuidString).jpg")
            defer { try? FileManager.default.removeItem(at: temp) }
            proc.arguments = ["-nostdin", "-loglevel", "error", "-y", "-ss", String(format: "%.2f", max(0, seconds)), "-i", videoURL.path, "-frames:v", "1", "-q:v", "2", temp.path]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            if Self.runBounded(proc, timeout: 30), proc.terminationStatus == 0, FileManager.default.fileExists(atPath: temp.path) {
                try installCover(temp, at: dest)
                removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)
                invalidateCache(for: itemID)
                return "covers/\(dest.lastPathComponent)"
            }
        }

        throw NSError(domain: "MediaWorkbench.Cover", code: 422, userInfo: [NSLocalizedDescriptionKey: "未能从视频中抽取封面帧"])
    }

    func fetchRemoteCover(
        itemID: String,
        sourceURLString: String?,
        explicitCoverURL: String?,
        appRoot: URL,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let key = itemID
        if inFlightRemote[key] != nil {
            inFlightRemote[key]?.append(completion)
            return
        }
        inFlightRemote[key] = [completion]
        let finish: (Result<String, Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async {
                let waiters = self?.inFlightRemote.removeValue(forKey: key) ?? []
                waiters.forEach { $0(result) }
            }
        }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                let candidateImageURL = try await self.resolveImageURL(sourceURLString: sourceURLString, explicitCoverURL: explicitCoverURL)
                guard let candidateImageURL else {
                    throw NSError(domain: "MediaWorkbench.Cover", code: 404, userInfo: [NSLocalizedDescriptionKey: "该链接暂未返回可抓取封面图"])
                }
                let data = try await self.downloadBytes(url: candidateImageURL)
                guard let image = NSImage(data: data), !image.representations.isEmpty else {
                    throw NSError(domain: "MediaWorkbench.Cover", code: 415, userInfo: [NSLocalizedDescriptionKey: "下载的封面数据不是有效图片"])
                }
                let dir = self.coversDirectory(appRoot: appRoot)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent("\(itemID).jpg")
                self.removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)
                if let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) {
                    try jpg.write(to: dest, options: .atomic)
                } else {
                    try data.write(to: dest, options: .atomic)
                }
                self.invalidateCache(for: itemID)
                finish(.success("covers/\(dest.lastPathComponent)"))
            } catch {
                finish(.failure(error))
            }
        }
    }

    private func normalizedRemoteURL(_ rawString: String) -> URL? {
        guard let initial = URL(string: rawString) else { return nil }
        let host = initial.host?.lowercased() ?? ""
        if rawString.hasPrefix("http://"), host != "127.0.0.1", host != "localhost" {
            return URL(string: "https://" + rawString.dropFirst("http://".count))
        }
        return initial
    }

    private func resolveImageURL(sourceURLString: String?, explicitCoverURL: String?) async throws -> URL? {
        if let exp = explicitCoverURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exp.isEmpty,
           let url = normalizedRemoteURL(exp) {
            return url
        }
        guard let raw = sourceURLString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        var lastNetworkError: Error?

        // YouTube (watch?v=, youtu.be/, /shorts/)
        if raw.contains("youtube.com") || raw.contains("youtu.be") {
            if let vid = extractYouTubeID(from: raw) {
                return URL(string: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg")
            }
            if let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let oembed = URL(string: "https://www.youtube.com/oembed?url=\(encoded)&format=json") {
                do {
                    let data = try await downloadBytes(url: oembed)
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let thumb = obj["thumbnail_url"] as? String {
                        return URL(string: thumb)
                    }
                } catch { lastNetworkError = error }
            }
        }

        // Bilibili BV API
        if raw.contains("bilibili.com"), let bvid = extractBilibiliBV(from: raw) {
            if let api = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)") {
                do {
                    let data = try await downloadBytes(url: api)
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let inner = obj["data"] as? [String: Any],
                       var pic = inner["pic"] as? String {
                        if pic.hasPrefix("http://") { pic = "https://" + pic.dropFirst("http://".count) }
                        return URL(string: pic)
                    }
                } catch { lastNetworkError = error }
            }
        }

        // TikTok oEmbed + og:image fallback
        if raw.contains("tiktok.com"),
           let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let oembed = URL(string: "https://www.tiktok.com/oembed?url=\(encoded)") {
            do {
                let data = try await downloadBytes(url: oembed)
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let thumb = obj["thumbnail_url"] as? String, !thumb.isEmpty {
                    return URL(string: thumb)
                }
            } catch { lastNetworkError = error }
        }

        // Generic HTML og:image / twitter:image fallback
        if let pageURL = URL(string: raw) {
            do {
                let htmlData = try await downloadBytes(url: pageURL)
                if let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .ascii),
                   let og = extractMetaImage(from: html) {
                    let normalized = og.hasPrefix("//") ? "https:\(og)" : og
                    return URL(string: normalized)
                }
            } catch { lastNetworkError = error }
        }

        // yt-dlp universal extractor fallback (Bilibili/YouTube/Douyin/XHS/etc.)
        if let meta = MediaToolchainService.shared.extractURLMetadataSync(urlString: raw),
           let thumb = meta.thumbnailURL {
            return thumb
        }
        if let lastNetworkError {
            throw lastNetworkError
        }
        return nil
    }

    func downloadBytes(url: URL, timeoutSeconds: TimeInterval = 8) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let result: (Data, URLResponse)
        do {
            result = try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                group.addTask {
                    try await URLSession.shared.data(for: req)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(max(0.05, timeoutSeconds) * 1_000_000_000))
                    throw NSError(
                        domain: "MediaWorkbench.Cover",
                        code: NSURLErrorTimedOut,
                        userInfo: [NSLocalizedDescriptionKey: "请求远程封面超时（\(String(format: "%.1f", timeoutSeconds))s）：\(url.host ?? url.absoluteString)"]
                    )
                }
                guard let first = try await group.next() else {
                    throw NSError(domain: "MediaWorkbench.Cover", code: NSURLErrorUnknown, userInfo: [NSLocalizedDescriptionKey: "请求远程封面失败"])
                }
                group.cancelAll()
                return first
            }
        } catch let urlErr as URLError where urlErr.code == .timedOut {
            throw NSError(
                domain: "MediaWorkbench.Cover",
                code: NSURLErrorTimedOut,
                userInfo: [NSLocalizedDescriptionKey: "请求远程封面超时（\(String(format: "%.1f", timeoutSeconds))s）：\(url.host ?? url.absoluteString)"]
            )
        }
        if let http = result.1 as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(
                domain: "MediaWorkbench.Cover",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "远程封面请求失败（HTTP \(http.statusCode)）：\(url.host ?? url.absoluteString)"]
            )
        }
        guard !result.0.isEmpty else {
            throw NSError(domain: "MediaWorkbench.Cover", code: 204, userInfo: [NSLocalizedDescriptionKey: "远程封面返回空响应（HTTP 200 无内容）"])
        }
        return result.0
    }

    private func removePreviousCovers(itemID: String, dir: URL, keeping keepName: String) {
        for ext in ["jpg", "jpeg", "png", "webp", "heic"] {
            let name = "\(itemID).\(ext)"
            if name != keepName {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
    }

    private func extractYouTubeID(from urlStr: String) -> String? {
        if let r = urlStr.range(of: #"(?:/shorts/|youtu\.be/|[?&]v=)([A-Za-z0-9_-]{6,})"#, options: .regularExpression) {
            let match = String(urlStr[r])
            return match.split(whereSeparator: { $0 == "/" || $0 == "=" }).last.map(String.init)
        }
        return nil
    }

    private func extractBilibiliBV(from urlStr: String) -> String? {
        if let r = urlStr.range(of: #"BV[0-9A-Za-z]{8,}"#, options: .regularExpression) {
            return String(urlStr[r])
        }
        return nil
    }

    private func extractMetaImage(from html: String) -> String? {
        let patterns = [
            #"property=["']og:image["'][^>]*content=["']([^"']+)["']"#,
            #"content=["']([^"']+)["'][^>]*property=["']og:image["']"#,
            #"name=["']twitter:image["'][^>]*content=["']([^"']+)["']"#,
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range])
            }
        }
        return nil
    }

    /// Runs `process` and waits at most `timeout` seconds; false if it would not start or had to be stopped.
    static func runBounded(_ process: Process, timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }
        guard done.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
            return false
        }
        return true
    }

    /// Generates a 1920x1080 16:9 blurred-background cover from a 4:3 (or portrait) cover image.
    /// Uses local ffmpeg when available and falls back to CoreGraphics/AppKit soft downscale-blur compositing.
    func deriveBlurred16x9Cover(from4x3URL sourceURL: URL, to destURL: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { return false }
        try? fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if let ffmpeg = MediaToolchainService.shared.findBinary("ffmpeg") {
            let proc = Process()
            proc.executableURL = ffmpeg
            proc.arguments = [
                "-nostdin", "-loglevel", "error", "-y", "-i", sourceURL.path,
                "-filter_complex", "[0:v]scale=1920:1080:force_original_aspect_ratio=increase,crop=1920:1080,boxblur=40:2,eq=brightness=-0.06[bg];[0:v]scale=1920:1080:force_original_aspect_ratio=decrease[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2",
                "-frames:v", "1", destURL.path,
            ]
            // Output goes nowhere: two pipes nobody read let ffmpeg fill one and wait, while the main thread waited for
            // ffmpeg — 导出发布包 froze for good. Bounded too, then the CoreGraphics path below takes over.
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            if Self.runBounded(proc, timeout: 20), proc.terminationStatus == 0, fm.fileExists(atPath: destURL.path) {
                return true
            }
        }

        guard let sourceImage = NSImage(contentsOf: sourceURL),
              let cgSource = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }

        let targetW = 1920
        let targetH = 1080
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // 1. Downscale onto tiny canvas to produce smooth multi-pass blur without external deps.
        let blurW = 48
        let blurH = 27
        guard let blurCtx = CGContext(
            data: nil,
            width: blurW,
            height: blurH,
            bitsPerComponent: 8,
            bytesPerRow: blurW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        blurCtx.interpolationQuality = .high
        blurCtx.draw(cgSource, in: CGRect(x: 0, y: 0, width: blurW, height: blurH))
        guard let tinyBlurred = blurCtx.makeImage() else { return false }

        // 2. Compose 1920x1080: blurred background + subtle dark scrim + sharp centered foreground.
        guard let outCtx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: targetW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        outCtx.interpolationQuality = .high
        outCtx.draw(tinyBlurred, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        outCtx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.25))
        outCtx.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))

        let srcW = CGFloat(cgSource.width)
        let srcH = CGFloat(cgSource.height)
        if srcW > 0 && srcH > 0 {
            let scale = min(CGFloat(targetW) / srcW, CGFloat(targetH) / srcH)
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawRect = CGRect(x: (CGFloat(targetW) - drawW) / 2.0, y: (CGFloat(targetH) - drawH) / 2.0, width: drawW, height: drawH)
            outCtx.draw(cgSource, in: drawRect)
        }

        guard let outCG = outCtx.makeImage() else { return false }
        let rep = NSBitmapImageRep(cgImage: outCG)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try pngData.write(to: destURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
