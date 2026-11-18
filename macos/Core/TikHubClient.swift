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

    struct Post: Sendable {
        let link: Link
        let title: String
        let author: String?
        let description: String?
        let publishedAt: Date?
        let metrics: [(label: String, value: Int64)]
    }

    private let http: IntegrationHTTP

    init(key: String, transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) {
        http = IntegrationHTTP(provider: .tikHub, key: key, transport: transport)
    }

    static func link(in text: String) throws -> Link {
        guard text.utf8.count <= 8192 else { throw IntegrationError.message("分享文案太长，请只粘贴作品链接。") }
        let pattern = try NSRegularExpression(pattern: #"https?://[^\s<>\x{3000}-\x{303F}，。！？；：“”‘’「」『』【】《》()（）\[\]"]+"#, options: [.caseInsensitive])
        let links = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match -> Link? in
            guard let range = Range(match.range, in: text),
                  let url = integrationWebURL(String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ",;!"))),
                  url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
                  let host = url.host?.lowercased() else { return nil }
            let path = url.path.lowercased()
            let platform: Platform
            func inDomain(_ domain: String) -> Bool { host == domain || host.hasSuffix(".\(domain)") }
            let hasPath = !path.isEmpty && path != "/"
            if (host == "v.douyin.com" && hasPath) || (inDomain("douyin.com") && (path.hasPrefix("/video/") || path.hasPrefix("/note/"))) {
                platform = .douyin
            } else if ((inDomain("xhslink.com") || inDomain("xhslink.cn")) && hasPath)
                        || (inDomain("xiaohongshu.com") && (path.hasPrefix("/explore/") || path.hasPrefix("/discovery/item/"))) {
                platform = .xiaohongshu
            } else if (host == "b23.tv" && hasPath) || (inDomain("bilibili.com") && path.hasPrefix("/video/")) {
                platform = .bilibili
            } else if host == "weixin.qq.com" && path.hasPrefix("/sph/") && path.count > 5 {
                platform = .wechat
            } else if (["vm.tiktok.com", "vt.tiktok.com"].contains(host) && hasPath)
                        || (inDomain("tiktok.com") && (path.hasPrefix("/t/") || (path.hasPrefix("/@") && path.contains("/video/")))) {
                platform = .tiktok
            } else {
                return nil
            }
            return Link(url: url, platform: platform)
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
            data = try await http.post("/api/v1/wechat_channels/v2/fetch_video_detail", json: ["share_url": url, "raw": false]).0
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
        let time: Any?
        let fields: [(String, Any?)]
        switch link.platform {
        case .douyin, .tiktok:
            item = (root["aweme_detail"] as? Object) ?? (root["aweme_info"] as? Object) ?? (root["item"] as? Object)
                ?? (root["aweme_details"] as? [Object])?.first ?? (root["aweme_list"] as? [Object])?.first
                ?? (root["item_list"] as? [Object])?.first ?? root
            guard item["aweme_id"] != nil || item["item_id"] != nil else { throw unavailable }
            author = string((item["author"] as? Object)?["nickname"]) ?? string(item["author"])
            time = item["create_time"]
            let stats = item["statistics"] as? Object ?? [:]
            fields = [("播放", stats["play_count"]), ("点赞", stats["digg_count"]), ("评论", stats["comment_count"]),
                      ("收藏", stats["collect_count"]), ("分享", stats["share_count"])]
        case .xiaohongshu:
            let payload = (root["data"] as? [Object])?.first ?? (root["data"] as? Object) ?? root
            guard !hasError(payload) else { throw unavailable }
            item = (payload["note_list"] as? [Object])?.first ?? (payload["note"] as? Object) ?? payload
            guard item["id"] != nil || item["note_id"] != nil else { throw unavailable }
            author = string((item["user"] as? Object)?["nickname"])
            time = item["time"] ?? item["publish_time"]
            let stats = (item["interact_info"] as? Object) ?? item
            fields = [("浏览", item["view_count"]), ("点赞", stats["liked_count"]), ("评论", stats["comments_count"] ?? stats["comment_count"]),
                      ("收藏", stats["collected_count"]), ("分享", stats["shared_count"] ?? stats["share_count"])]
        case .bilibili:
            let payload = (root["data"] as? Object) ?? root
            guard !hasError(payload) else { throw unavailable }
            item = (payload["View"] as? Object) ?? (payload["view"] as? Object) ?? (payload["video_info"] as? Object) ?? payload
            guard item["bvid"] != nil || item["aid"] != nil else { throw unavailable }
            author = string((item["owner"] as? Object)?["name"])
            time = item["pubdate"]
            let stats = item["stat"] as? Object ?? [:]
            fields = [("播放", stats["view"]), ("点赞", stats["like"]), ("评论", stats["reply"]), ("收藏", stats["favorite"]),
                      ("分享", stats["share"]), ("投币", stats["coin"]), ("弹幕", stats["danmaku"])]
        case .wechat:
            item = root
            guard item["id"] != nil || item["object_id"] != nil || item["objectId"] != nil else { throw unavailable }
            author = string(item["nickname"])
            time = item["create_time"]
            fields = [("浏览", item["read_count"]), ("点赞", item["like_count"]), ("评论", item["comment_count"]),
                      ("收藏", item["fav_count"]), ("分享", item["forward_count"])]
        }
        guard !hasError(item) else { throw unavailable }
        let description = string(item["desc"]) ?? string(item["description"])
        let title = string(item["title"]) ?? string(item["short_title"]) ?? string(item["preview_title"])
            ?? description?.split(whereSeparator: \.isNewline).first.map(String.init)
        guard let title = title ?? author.map({ "\($0)的\(link.platform.rawValue)作品" }) else { throw unavailable }
        return Post(link: link, title: String(title.prefix(160)), author: author, description: description, publishedAt: date(time),
                    metrics: fields.compactMap { label, value in count(value).flatMap { $0 < 0 ? nil : (label, $0) } })
    }

    private typealias Object = [String: Any]

    private var unavailable: IntegrationError { .message("TikHub 未返回可读的作品详情。作品可能已删除、受限，或平台暂未提供数据。") }

    private func hasError(_ object: Object) -> Bool {
        if object["success"] as? Bool == false || (object["filter_detail"] as? Object)?.isEmpty == false
            || string(object["filter_detail"]) != nil { return true }
        if let status = count(object["status_code"]), status != 0 && status != 200 { return true }
        if let status = count(object["code"]), status != 0 && status != 200 { return true }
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

    private func date(_ value: Any?) -> Date? {
        if let stamp = count(value), stamp > 0 {
            let seconds = stamp >= 100_000_000_000 ? Double(stamp) / 1000 : Double(stamp)
            return seconds <= 4_102_444_800 ? Date(timeIntervalSince1970: seconds) : nil
        }
        return string(value).flatMap { ISO8601DateFormatter().date(from: $0) }
    }
}
