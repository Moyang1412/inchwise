import CoreFoundation
import Foundation

struct TikHubClient: Sendable {
    enum Platform: String, Sendable {
        case douyin = "抖音"
        case xiaohongshu = "小红书"
        case bilibili = "B站"
        case wechat = "视频号"
        case tiktok = "TikTok"
    }

    struct Link: Sendable {
        let url: URL
        let platform: Platform
    }

    struct VideoMetadata: Sendable, Equatable {
        let authorID: String?
        let authorName: String?
        let authorHandle: String?
        let authorAvatarURL: URL?
        let coverURL: URL?
        let noWatermarkVideoURL: URL?
        let videoStreamURLs: [URL]

        init(authorID: String? = nil, authorName: String? = nil, authorHandle: String? = nil,
             authorAvatarURL: URL? = nil, coverURL: URL? = nil, noWatermarkVideoURL: URL? = nil,
             videoStreamURLs: [URL] = []) {
            self.authorID = authorID
            self.authorName = authorName
            self.authorHandle = authorHandle
            self.authorAvatarURL = authorAvatarURL
            self.coverURL = coverURL
            let streams = videoStreamURLs.isEmpty ? (noWatermarkVideoURL.map { [$0] } ?? []) : videoStreamURLs
            self.videoStreamURLs = streams
            self.noWatermarkVideoURL = noWatermarkVideoURL ?? streams.first
        }
    }

    struct Post: Sendable {
        let link: Link
        let title: String
        let author: String?
        let description: String?
        let publishedAt: Date?
        let metrics: [(label: String, value: Int64)]
        let metadata: VideoMetadata

        init(link: Link, title: String, author: String?, description: String?,
             publishedAt: Date?, metrics: [(label: String, value: Int64)],
             metadata: VideoMetadata = .init()) {
            self.link = link
            self.title = title
            self.author = author
            self.description = description
            self.publishedAt = publishedAt
            self.metrics = metrics
            self.metadata = metadata
        }
    }

    private let http: IntegrationHTTP

    init(key: String, transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) {
        http = IntegrationHTTP(provider: .tikHub, key: key, transport: transport)
    }

    static func link(in text: String) throws -> Link {
        guard text.utf8.count <= 8192 else { throw IntegrationError.message("分享文案太长，请只粘贴作品链接。") }
        let pattern = try NSRegularExpression(pattern: #"https?://[^\s<>\x{3000}-\x{303F}，。！？；：“”‘’「」『』【】《》()（）\[\]"]+"#, options: [.caseInsensitive])
        let links = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> Link? in
            guard let range = Range(match.range, in: text) else { return nil }
            let cleaned = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}\"'"))
            guard let parsed = integrationWebURL(cleaned),
                  let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = parsed.host?.lowercased() else { return nil }
            if scheme == "https" {
                guard parsed.port == nil || parsed.port == 443 else { return nil }
            } else {
                guard parsed.port == nil || parsed.port == 80 else { return nil }
            }
            let path = parsed.path.lowercased()
            let platform: Platform
            func inDomain(_ domain: String) -> Bool { host == domain || host.hasSuffix(".\(domain)") }
            let hasPath = !path.isEmpty && path != "/"
            if (host == "v.douyin.com" && hasPath)
                || (inDomain("iesdouyin.com") && path.hasPrefix("/share/video/"))
                || (inDomain("douyin.com") && (path.hasPrefix("/video/") || path.hasPrefix("/note/")
                                               || (parsed.query?.lowercased().contains("modal_id=") == true))) {
                platform = .douyin
            } else if ((inDomain("xhslink.com") || inDomain("xhslink.cn")) && hasPath)
                        || (inDomain("xiaohongshu.com") && (path.hasPrefix("/explore/") || path.hasPrefix("/discovery/item/")
                                                            || (path.hasPrefix("/user/profile/") && parsed.pathComponents.count >= 5))) {
                platform = .xiaohongshu
            } else if ((host == "b23.tv" || host == "bili2233.cn") && hasPath)
                        || (inDomain("bilibili.com") && path.hasPrefix("/video/")) {
                platform = .bilibili
            } else if host == "weixin.qq.com" && path.hasPrefix("/sph/") && path.count > 5 {
                platform = .wechat
            } else if (["vm.tiktok.com", "vt.tiktok.com"].contains(host) && hasPath)
                        || (inDomain("tiktok.com") && (path.hasPrefix("/t/") || path.hasPrefix("/video/") || (path.hasPrefix("/@") && path.contains("/video/")))) {
                platform = .tiktok
            } else {
                return nil
            }
            let finalURL: URL
            if scheme == "http" {
                if parsed.port == nil, cleaned.lowercased().hasPrefix("http://"),
                   let upgraded = integrationWebURL("https://" + cleaned.dropFirst(7)) {
                    finalURL = upgraded
                } else {
                    var comps = URLComponents(url: parsed, resolvingAgainstBaseURL: false)
                    comps?.scheme = "https"
                    if comps?.port == 80 { comps?.port = nil }
                    guard let upgraded = comps?.url else { return nil }
                    finalURL = upgraded
                }
            } else {
                finalURL = parsed
            }
            return Link(url: finalURL, platform: platform)
        }
        guard let link = links.first else {
            throw IntegrationError.message("未识别到受支持的 HTTPS 作品链接（小红书、抖音、B站、视频号或 TikTok）。")
        }
        guard links.allSatisfy({ $0.url == link.url }) else {
            throw IntegrationError.message("一次只查询一个作品，请保留要查询的那条链接。")
        }
        return link
    }

    func post(_ link: Link) async throws -> Post {
        let data: Data
        let url = link.url.absoluteString
        switch link.platform {
        case .douyin:
            data = try await get("/api/v1/douyin/web/fetch_one_video_by_share_url", field: "share_url", url: url)
        case .xiaohongshu:
            data = try await get("/api/v1/xiaohongshu/app_v2/get_image_note_detail", field: "share_text", url: url)
        case .bilibili:
            data = try await get("/api/v1/bilibili/web/fetch_one_video_v3", field: "url", url: url)
        case .wechat:
            data = try await http.post("/api/v1/wechat_channels/v2/fetch_video_detail", json: ["share_url": url, "raw": false], timeout: max(IntegrationLimits.quick, 30)).0
        case .tiktok:
            data = try await get("/api/v1/tiktok/app/v3/fetch_one_video_by_share_url", field: "share_url", url: url)
        }
        return try parse(data, link: link)
    }

    private func get(_ path: String, field: String, url: String) async throws -> Data {
        try await http.request(path, method: "GET", query: [URLQueryItem(name: field, value: url)]).0
    }

    private func parse(_ data: Data, link: Link) throws -> Post {
        guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? Object,
              let code = count(envelope["code"]) else { throw IntegrationError.malformed(.tikHub) }
        if code != 200 {
            if (400...599).contains(code) { throw IntegrationError.http(.tikHub, Int(code)) }
            throw IntegrationError.toolFailure(.tikHub)
        }
        guard let root = envelope["data"] as? Object, !root.isEmpty,
              !hasError(root) else { throw unavailable }

        let item: Object
        let author: String?
        let authorID: String?
        let authorHandle: String?
        let authorAvatarURL: URL?
        let coverURL: URL?
        let videoStreamURLs: [URL]
        let time: Any?
        let fields: [(String, Any?)]
        var extraDescription: String?
        switch link.platform {
        case .douyin, .tiktok:
            item = (root["aweme_detail"] as? Object) ?? (root["aweme_info"] as? Object) ?? (root["item"] as? Object)
                ?? (root["aweme_details"] as? [Object])?.first ?? (root["aweme_list"] as? [Object])?.first
                ?? (root["item_list"] as? [Object])?.first ?? root
            guard item["aweme_id"] != nil || item["item_id"] != nil else { throw unavailable }
            let authorRow = item["author"] as? Object
            author = string(authorRow?["nickname"]) ?? string(item["author"])
            authorID = string(authorRow?["sec_uid"]) ?? string(authorRow?["sec_user_id"])
            authorHandle = string(authorRow?["unique_id"]) ?? string(authorRow?["short_id"])
            authorAvatarURL = authorRow.flatMap(FollowerAPI.avatar)
            let video = item["video"] as? Object
            coverURL = FollowerAPI.imageFromWorkValue(video?["cover"]) ?? FollowerAPI.imageFromWorkValue(video?["origin_cover"])
            videoStreamURLs = douyinTikTokStreamURLs(video: video)
            time = item["create_time"]
            let stats = item["statistics"] as? Object ?? [:]
            fields = [("播放", stats["play_count"]), ("点赞", stats["digg_count"]), ("评论", stats["comment_count"]),
                      ("收藏", stats["collect_count"]), ("分享", stats["share_count"])]
        case .xiaohongshu:
            let payload = (root["data"] as? [Object])?.first ?? (root["data"] as? Object) ?? root
            guard !hasError(payload) else { throw unavailable }
            item = (payload["note_list"] as? [Object])?.first ?? (payload["note"] as? Object) ?? payload
            guard item["id"] != nil || item["note_id"] != nil else { throw unavailable }
            let userRow = item["user"] as? Object
            author = string(userRow?["nickname"])
            authorID = userRow.flatMap { FollowerAPI.text($0, ["user_id", "userid", "id"]) }
            authorHandle = string(userRow?["red_id"]) ?? string(userRow?["redid"])
            authorAvatarURL = userRow.flatMap(FollowerAPI.avatar)
            coverURL = FollowerAPI.imageFromWorkValue(item["cover"])
                ?? FollowerAPI.imageFromWorkValue(item["images_list"])
                ?? FollowerAPI.imageFromWorkValue(item["image_list"])
            videoStreamURLs = xiaohongshuStreamURLs(item: item)
            time = item["time"] ?? item["publish_time"]
            let stats = (item["interact_info"] as? Object) ?? item
            fields = [("浏览", item["view_count"]), ("点赞", stats["liked_count"]), ("评论", stats["comments_count"] ?? stats["comment_count"]),
                      ("收藏", stats["collected_count"]), ("分享", stats["shared_count"] ?? stats["share_count"])]
        case .bilibili:
            let payload = (root["data"] as? Object) ?? root
            guard !hasError(payload) else { throw unavailable }
            item = (payload["View"] as? Object) ?? (payload["view"] as? Object) ?? (payload["video_info"] as? Object) ?? payload
            guard item["bvid"] != nil || item["aid"] != nil else { throw unavailable }
            let ownerRow = item["owner"] as? Object
            author = string(ownerRow?["name"])
            authorID = ownerRow.flatMap { FollowerAPI.text($0, ["mid"]) }
            authorHandle = authorID
            authorAvatarURL = ownerRow.flatMap(FollowerAPI.avatar)
            coverURL = FollowerAPI.imageFromWorkValue(item["pic"]) ?? FollowerAPI.imageFromWorkValue(item["cover"])
            videoStreamURLs = []
            time = item["pubdate"]
            let stats = item["stat"] as? Object ?? [:]
            fields = [("播放", stats["view"]), ("点赞", stats["like"]), ("评论", stats["reply"]), ("收藏", stats["favorite"]),
                      ("分享", stats["share"]), ("投币", stats["coin"]), ("弹幕", stats["danmaku"])]
        case .wechat:
            item = root
            guard item["id"] != nil || item["object_id"] != nil || item["objectId"] != nil else { throw unavailable }
            let contactRow = item["contact"] as? Object
            let objectDesc = item["objectDesc"] as? Object
            author = string(item["nickname"]) ?? string(contactRow?["nickname"])
            authorID = string(item["username"]) ?? string(contactRow?["username"])
            authorHandle = authorID
            authorAvatarURL = FollowerAPI.avatar(item) ?? contactRow.flatMap(FollowerAPI.avatar)
            coverURL = FollowerAPI.wechatWorkCover(item)
            videoStreamURLs = wechatMediaURLs(item["media"]) + wechatMediaURLs(objectDesc?["media"])
            extraDescription = string(objectDesc?["description"])
            time = item["create_time"] ?? item["createtime"] ?? objectDesc?["createTime"]
            fields = [("浏览", item["read_count"]), ("点赞", item["like_count"]), ("评论", item["comment_count"]),
                      ("收藏", item["fav_count"]), ("分享", item["forward_count"])]
        }
        guard !hasError(item) else { throw unavailable }
        let description = string(item["desc"]) ?? string(item["description"]) ?? extraDescription
        let title = string(item["title"]) ?? string(item["short_title"]) ?? string(item["preview_title"])
            ?? description?.split(whereSeparator: \.isNewline).first.map(String.init)
        guard let title = title ?? author.map({ "\($0)的\(link.platform.rawValue)作品" }) else { throw unavailable }
        let dedupedStreams = deduplicatedURLs(videoStreamURLs)
        let metadata = VideoMetadata(authorID: authorID, authorName: author, authorHandle: authorHandle,
                                     authorAvatarURL: authorAvatarURL, coverURL: coverURL,
                                     noWatermarkVideoURL: dedupedStreams.first, videoStreamURLs: dedupedStreams)
        return Post(link: link, title: String(title.prefix(160)), author: author, description: description, publishedAt: date(time),
                    metrics: fields.compactMap { label, value in count(value).flatMap { $0 < 0 ? nil : (label, $0) } },
                    metadata: metadata)
    }

    private typealias Object = [String: Any]

    private var unavailable: IntegrationError { .message("TikHub 未返回可读的作品详情。作品可能已删除、受限，或平台暂未提供数据。") }

    private func hasError(_ object: Object) -> Bool {
        if object["success"] as? Bool == false || (object["filter_detail"] as? Object)?.isEmpty == false
            || string(object["filter_detail"]) != nil { return true }
        if let status = count(object["status_code"]), status != 0 && status != 200 { return true }
        if let status = count(object["code"]), status != 0 && status != 200 { return true }
        if let base = object["baseResponse"] as? Object, let ret = count(base["ret"]), ret != 0 { return true }
        return false
    }

    private func string(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func count(_ value: Any?) -> Int64? {
        if let text = value as? String { return Int64(text.trimmingCharacters(in: .whitespaces)) }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return Int64(number.stringValue) }
        return nil
    }

    static func httpsUpgradeURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.hasPrefix("//") {
            candidate = "https:" + trimmed
        } else if trimmed.lowercased().hasPrefix("http://") {
            candidate = "https://" + trimmed.dropFirst(7)
        } else {
            candidate = trimmed
        }
        guard let url = integrationWebURL(candidate),
              url.scheme?.lowercased() == "https",
              url.port == nil || url.port == 443 else { return nil }
        return url
    }

    private func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString).inserted }
    }

    private func douyinTikTokStreamURLs(video: Object?) -> [URL] {
        guard let video else { return [] }
        var out: [URL] = []
        for key in ["play_addr", "play_addr_h264", "play_addr_bytevc1"] {
            if let list = (video[key] as? Object)?["url_list"] as? [Any] {
                out += list.compactMap { ($0 as? String).flatMap(Self.httpsUpgradeURL) }
            }
        }
        if let bitRates = video["bit_rate"] as? [Object] {
            for rate in bitRates {
                if let list = (rate["play_addr"] as? Object)?["url_list"] as? [Any] {
                    out += list.compactMap { ($0 as? String).flatMap(Self.httpsUpgradeURL) }
                }
            }
        }
        return out
    }

    private func xiaohongshuStreamURLs(item: Object) -> [URL] {
        var out: [URL] = []
        let video = item["video"] as? Object
        if let stream = (video?["media"] as? Object)?["stream"] as? Object {
            for codec in ["h264", "h265"] {
                let entries = (stream[codec] as? [Object]) ?? (stream[codec] as? Object).map { [$0] } ?? []
                for entry in entries {
                    if let master = string(entry["master_url"]).flatMap(Self.httpsUpgradeURL) { out.append(master) }
                    if let backups = entry["backup_urls"] as? [Any] {
                        out += backups.compactMap { ($0 as? String).flatMap(Self.httpsUpgradeURL) }
                    }
                }
            }
        }
        for raw in [string(video?["url"]), string((item["video_info"] as? Object)?["url"])].compactMap({ $0 }) {
            if let url = Self.httpsUpgradeURL(raw) { out.append(url) }
        }
        return out
    }

    private func wechatMediaURLs(_ media: Any?) -> [URL] {
        let imageExts = Set(["jpg", "jpeg", "png", "webp", "gif"])
        let rows: [Object] = (media as? [Object]) ?? (media as? Object).map { [$0] } ?? []
        var out: [URL] = []
        for row in rows {
            for key in ["full_url", "video_url", "url"] {
                guard let raw = string(row[key]), let url = Self.httpsUpgradeURL(raw) else { continue }
                let ext = url.pathExtension.lowercased()
                guard !imageExts.contains(ext) else { continue }
                out.append(url)
            }
        }
        return out
    }

    private func date(_ value: Any?) -> Date? {
        if let stamp = count(value), stamp > 0 {
            let seconds = stamp >= 100_000_000_000 ? Double(stamp) / 1000 : Double(stamp)
            return seconds <= 4_102_444_800 ? Date(timeIntervalSince1970: seconds) : nil
        }
        return string(value).flatMap { ISO8601DateFormatter().date(from: $0) }
    }
}
