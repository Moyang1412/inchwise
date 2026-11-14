import AVFoundation
import AppKit
import Foundation

// MARK: - Video Cover Resolution, Frame Extraction & Poster Rendering

final class CoverService {
    static let shared = CoverService()

    private let imageCache = NSCache<NSString, NSImage>()
    private var inFlightRemote = Set<String>()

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

    func saveCoverImageFile(itemID: String, sourceURL: URL, appRoot: URL) throws -> String {
        let dir = coversDirectory(appRoot: appRoot)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]
        if videoExts.contains(ext) {
            return try extractFrame(itemID: itemID, videoURL: sourceURL, seconds: 0.5, appRoot: appRoot)
        }

        let targetExt = ["jpg", "jpeg", "png", "webp", "heic"].contains(ext) ? ext : "png"
        let dest = dir.appendingPathComponent("\(itemID).\(targetExt)")
        removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)
        if sourceURL.standardizedFileURL != dest.standardizedFileURL {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
        }
        invalidateCache(for: itemID)
        return "covers/\(dest.lastPathComponent)"
    }

    func extractFrame(itemID: String, videoURL: URL, seconds: Double = 0.5, appRoot: URL) throws -> String {
        let dir = coversDirectory(appRoot: appRoot)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(itemID).jpg")
        removePreviousCovers(itemID: itemID, dir: dir, keeping: dest.lastPathComponent)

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
            invalidateCache(for: itemID)
            return "covers/\(dest.lastPathComponent)"
        }

        // Fallback to ffmpeg if installed (supports mkv/webm etc.)
        let ffmpegCandidates = ["/Users/milo/homebrew/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        if let ffmpegPath = ffmpegCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ffmpegPath)
            proc.arguments = ["-y", "-ss", String(format: "%.2f", max(0, seconds)), "-i", videoURL.path, "-frames:v", "1", "-q:v", "2", dest.path]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: dest.path) {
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
        if inFlightRemote.contains(key) { return }
        inFlightRemote.insert(key)

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            defer {
                DispatchQueue.main.async { self.inFlightRemote.remove(key) }
            }
            do {
                let candidateImageURL = try self.resolveImageURL(sourceURLString: sourceURLString, explicitCoverURL: explicitCoverURL)
                guard let candidateImageURL else {
                    throw NSError(domain: "MediaWorkbench.Cover", code: 404, userInfo: [NSLocalizedDescriptionKey: "该链接暂未返回可抓取封面图"])
                }
                let data = try self.downloadBytes(url: candidateImageURL)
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
                DispatchQueue.main.async {
                    completion(.success("covers/\(dest.lastPathComponent)"))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    private func resolveImageURL(sourceURLString: String?, explicitCoverURL: String?) throws -> URL? {
        if let exp = explicitCoverURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exp.isEmpty,
           let url = URL(string: exp.hasPrefix("http://") ? exp.replacingOccurrences(of: "http://", with: "https://") : exp) {
            return url
        }
        guard let raw = sourceURLString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        // YouTube (watch?v=, youtu.be/, /shorts/)
        if raw.contains("youtube.com") || raw.contains("youtu.be") {
            if let vid = extractYouTubeID(from: raw) {
                return URL(string: "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg")
            }
            if let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let oembed = URL(string: "https://www.youtube.com/oembed?url=\(encoded)&format=json"),
               let data = try? downloadBytes(url: oembed),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let thumb = obj["thumbnail_url"] as? String {
                return URL(string: thumb)
            }
        }

        // Bilibili BV API
        if raw.contains("bilibili.com"), let bvid = extractBilibiliBV(from: raw) {
            if let api = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(bvid)"),
               let data = try? downloadBytes(url: api),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let inner = obj["data"] as? [String: Any],
               var pic = inner["pic"] as? String {
                if pic.hasPrefix("http://") { pic = "https://" + pic.dropFirst("http://".count) }
                return URL(string: pic)
            }
        }

        // TikTok oEmbed + og:image fallback
        if raw.contains("tiktok.com"),
           let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let oembed = URL(string: "https://www.tiktok.com/oembed?url=\(encoded)"),
           let data = try? downloadBytes(url: oembed),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let thumb = obj["thumbnail_url"] as? String, !thumb.isEmpty {
            return URL(string: thumb)
        }

        // Generic HTML og:image / twitter:image fallback
        if let pageURL = URL(string: raw),
           let htmlData = try? downloadBytes(url: pageURL),
           let html = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .ascii) {
            if let og = extractMetaImage(from: html) {
                let normalized = og.hasPrefix("//") ? "https:\(og)" : og
                return URL(string: normalized)
            }
        }

        // yt-dlp universal extractor fallback (Bilibili/YouTube/Douyin/XHS/etc.)
        if let meta = MediaToolchainService.shared.extractURLMetadataSync(urlString: raw),
           let thumb = meta.thumbnailURL {
            return thumb
        }
        return nil
    }

    private func downloadBytes(url: URL) throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        var outData: Data?
        var outErr: Error?
        URLSession.shared.dataTask(with: req) { data, _, err in
            outData = data
            outErr = err
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 9)
        if let outErr { throw outErr }
        guard let outData, !outData.isEmpty else {
            throw NSError(domain: "MediaWorkbench.Cover", code: 204, userInfo: [NSLocalizedDescriptionKey: "空响应"])
        }
        return outData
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
}
