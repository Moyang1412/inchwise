import Darwin
import Foundation
import CoreFoundation

struct FollowerWork: Equatable {
    let id: String
    let title: String
    let url: String?
    let publishedAt: Date?
    let views: Int?
    let likes: Int?
    let comments: Int?
}

enum FollowerAPI {
    enum Operation { case search, profile, works }
    static let platforms = ["B站", "小红书", "抖音", "YouTube"]
    static let routes = [
        "B站": ["bilibili/app/fetch_search_by_type", "bilibili/web/fetch_user_relation_stat", "bilibili/web/fetch_user_post_videos"],
        "小红书": ["xiaohongshu/app_v2/search_users", "xiaohongshu/app_v2/get_user_info", "xiaohongshu/app_v2/get_user_posted_notes"],
        "抖音": ["douyin/search/fetch_user_search_v2", "douyin/web/handler_user_profile", "douyin/web/fetch_user_post_videos"],
        "YouTube": ["youtube/web_v2/search_channels", "youtube/web_v2/get_channel_description", "youtube/web_v2/get_channel_videos"]
    ]
    static let knownPaths = Set((routes.values.flatMap { $0 } + ["youtube/web_v2/get_channel_id", "douyin/web/get_sec_user_id", "bilibili/web/fetch_one_video_v3", "douyin/web/fetch_one_video_by_share_url", "xiaohongshu/app_v2/get_image_note_detail", "wechat_channels/v2/fetch_video_detail", "tiktok/app/v3/fetch_one_video_by_share_url"]).map { "/api/v1/" + $0 })

    static func resolve(_ platform: String, url: URL, key: String) async throws -> (String,String) {
        let path: String, field: String
        switch platform {
        case "YouTube": (path,field) = ("youtube/web_v2/get_channel_id","channel_url")
        case "抖音": (path,field) = ("douyin/web/get_sec_user_id","url")
        case "小红书": (path,field) = ("xiaohongshu/app_v2/get_user_info","share_text")
        default: throw IntegrationError.malformed(.tikHub)
        }
        let data = try await IntegrationHTTP(provider:.tikHub,key:key).request("/api/v1/" + path,method:"GET",query:[URLQueryItem(name:field,value:url.absoluteString)]).0
        guard let envelope = try JSONSerialization.jsonObject(with:data) as? Row, envelope["code"] as? Int == 200, let payload = envelope["data"] else { throw IntegrationError.malformed(.tikHub) }
        if platform == "抖音", let id = payload as? String, id.hasPrefix("MS4") { return (id,id) }
        let keys = platform == "YouTube" ? ["channel_id"] : platform == "小红书" ? ["user_id","userid"] : ["sec_uid","sec_user_id"]
        for item in rows(payload) { if let id = text(item,keys) { return (id,text(item,["nickname","name","title"]) ?? id) } }; throw IntegrationError.malformed(.tikHub)
    }

    static func avatar(_ row: Row) -> URL? {
        let raw = text(row,["avatar","upic","image","avatar_url","imageb"]) ?? ((row["avatar_thumb"] as? Row)?["url_list"] as? [String])?.first ?? ((row["thumbnails"] as? [Row])?.first?["url"] as? String)
        guard let raw, let url = URL(string:raw.hasPrefix("//") ? "https:"+raw : raw), url.scheme == "https", let host = url.host, ["hdslb.com","ytimg.com","ggpht.com","googleusercontent.com","douyinpic.com","douyincdn.com","byteimg.com","xhscdn.com"].contains(where:{ host == $0 || host.hasSuffix("." + $0) }) else { return nil }; return url
    }

    static func day(_ date: Date = Date()) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.calendar = Calendar(identifier: .gregorian); format.timeZone = .current; format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    static func reserve(path: String, root: URL, date: Date = Date()) throws {
        guard knownPaths.contains(path) else { throw IntegrationError.message("接口费用上限未知，未发送请求。") }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lock = open(root.appendingPathComponent("budget.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw IntegrationError.message("预算记录不可读，未发送请求。") }; defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw IntegrationError.message("预算正在使用，未发送请求。") }; defer { flock(lock, LOCK_UN) }
        let file = root.appendingPathComponent(String(day(date).prefix(7)) + ".json")
        let used: Int
        do { used = try JSONDecoder().decode(Int.self, from: Data(contentsOf: file)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { used = 0 }
        guard (0..<100).contains(used) else { throw IntegrationError.message("本月 1 美元预算已用完，未发送请求。") }
        try JSONEncoder().encode(used + 1).write(to: file, options: .atomic)
    }

    typealias Row = [String: Any]
    static func request(_ operation: Operation, platform: String, value: String, key: String) async throws -> Row {
        guard let routes = routes[platform] else { throw IntegrationError.message("此平台尚未接入。") }
        let index = operation == .search ? 0 : operation == .profile ? 1 : 2
        let path = "/api/v1/" + routes[index]
        var params = [String: String]()
        if operation == .search {
            params["keyword"] = value
            if platform == "B站" { params["search_type"] = "user" }
            if platform == "小红书" { params["page"] = "1" }
        } else {
            let field = ["B站":"uid", "小红书":"user_id", "抖音":"sec_user_id", "YouTube":"channel_id"][platform]!
            params[field] = value
        }
        if platform == "YouTube" { params["need_format"] = "true" }
        let http = IntegrationHTTP(provider: .tikHub, key: key)
        let data: Data
        if platform == "抖音" && operation == .search { data = try await http.post(path, json: ["keyword":value,"cursor":0]).0 }
        else { data = try await http.request(path, method: "GET", query: params.map { URLQueryItem(name: $0.key, value: $0.value) }).0 }
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? Row, envelope["code"] as? Int == 200, let row = envelope["data"] as? Row else { throw IntegrationError.malformed(.tikHub) }
        if let code = row["code"] as? Int, code != 0 && code != 200 { throw IntegrationError.toolFailure(.tikHub) }
        return row
    }

    static func rows(_ value: Any) -> [Row] {
        if let array = value as? [Any] { return array.flatMap(rows) }
        guard let dict = value as? Row else { return [] }
        return [dict] + dict.values.flatMap(rows)
    }
    static func text(_ row: Row, _ keys: [String]) -> String? {
        for key in keys {
            if let text = row[key] as? String, !text.isEmpty { return text }
            if let number = row[key] as? NSNumber { return number.stringValue }
        }; return nil
    }
    static func candidates(_ row: Row, platform: String) -> [(String,String,String)] {
        let ids = ["B站":["mid"],"抖音":["sec_uid"],"小红书":["user_id","userid","id"],"YouTube":["channel_id"]][platform] ?? []
        var seen = Set<String>()
        return rows(row).compactMap { item in
            guard let id = text(item, ids), let name = text(item,["nickname","nick_name","uname","name","title"]), seen.insert(id).inserted else { return nil }
            return (id,name,text(item,["handle","unique_id","red_id","redid"]) ?? id)
        }
    }
    static func followers(_ row: Row, platform: String) throws -> Int {
        let keys = ["YouTube":["subscriber_count"],"B站":["follower"],"抖音":["follower_count"],"小红书":["fans","fans_count","fansCount","fans_num"]][platform] ?? []
        for item in rows(row) {
            guard var raw = text(item,keys) else { continue }
            for suffix in ["位订阅者","位訂閱者"," subscribers"," subscriber"] where raw.hasSuffix(suffix) { raw.removeLast(suffix.count) }
            raw = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
            let multipliers = ["K":1000.0,"M":1000000.0,"万":10000.0,"亿":100000000.0]
            if let last = raw.last, let multiplier = multipliers[String(last).uppercased()], let amount = Double(raw.dropLast()), amount >= 0, amount * multiplier < Double(Int.max) { return Int((amount * multiplier).rounded()) }
            if let count = Int(raw), count >= 0 { return count }
        }; throw IntegrationError.message("接口未返回可用的粉丝数，已保留原数据。")
    }
    static func works(_ row: Row) -> [(String,String)] {
        var seen = Set<String>()
        return rows(row).compactMap { item in
            guard let id = text(item,["bvid","aweme_id","note_id","video_id","id"]), let title = text(item,["title","display_title","desc"]), seen.insert(id).inserted else { return nil }; let stats = item["statistics"] as? Row ?? item; let metrics = [("播放",["play","play_count","view_count"]),("赞",["digg_count","liked_count"]),("评论",["comment","comment_count"])].compactMap { label,keys in text(stats,keys).map { label + " " + $0 } }; return (id,([title]+metrics).joined(separator:" · "))
        }
    }
}

extension FollowerAPI {
    static func workStats(_ row: Row, platform: String) -> [FollowerWork] {
        let idKeys: [String], titleKeys: [String], dateKeys: [String]
        switch platform {
        case "B站": (idKeys, titleKeys, dateKeys) = (["bvid"], ["title"], ["created", "pubdate", "ctime"])
        case "抖音": (idKeys, titleKeys, dateKeys) = (["aweme_id"], ["desc", "title"], ["create_time"])
        case "小红书": (idKeys, titleKeys, dateKeys) = (["note_id", "noteId"], ["display_title", "displayTitle", "title", "desc"], ["time", "create_time", "createTime"])
        case "YouTube": (idKeys, titleKeys, dateKeys) = (["video_id"], ["title"], ["published_at", "published_time"])
        default: return []
        }
        var seen = Set<String>()
        let payloadRows = rows(row)
        let noteLists = platform == "小红书" ? payloadRows.compactMap { $0["notes"] as? [Row] } : []
        let items = noteLists.isEmpty ? payloadRows : noteLists.flatMap { $0 }
        return items.compactMap { item in
            let content = platform == "小红书" ? (item["note_card"] as? Row ?? item) : item
            let noteID = platform == "小红书" && (!noteLists.isEmpty || item["note_card"] is Row) ? text(item, ["note_id", "id"]) : nil
            guard let id = text(content, idKeys) ?? noteID,
                  let title = text(content, titleKeys)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, seen.insert(id).inserted else { return nil }
            let sources = [content["statistics"], content["stat"], content["interact_info"]].compactMap { $0 as? Row } + [content]
            func count(_ keys: [String]) -> Int? {
                sources.lazy.compactMap { source in keys.lazy.compactMap { workCount(source[$0]) }.first }.first
            }
            let url = [content, item].lazy.compactMap { source in
                text(source, ["url", "share_url", "note_url", "short_link"]) ?? (source["share_info"] as? Row).flatMap { text($0, ["share_url"]) }
            }.first
            return FollowerWork(
                id: id, title: title, url: url,
                publishedAt: (dateKeys + ["publishedAt"]).lazy.compactMap { workDate(content[$0], allowEpoch: true) }.first,
                views: count(["view_count", "play_count", "play", "view", "short_view_count"]),
                likes: count(["digg_count", "liked_count", "like_count", "like", "likes"]),
                comments: count(["comment_count", "comment", "reply", "comments"])
            )
        }
    }

    private static func workCount(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        guard var raw = text(["count": value ?? NSNull()], ["count"])?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        for suffix in ["次观看", "次觀看", " views", " view"] where raw.hasSuffix(suffix) { raw.removeLast(suffix.count) }
        raw = raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        if let count = Int(raw), count >= 0 { return count }
        let multipliers = ["K": 1_000.0, "M": 1_000_000.0, "万": 10_000.0, "萬": 10_000.0, "亿": 100_000_000.0, "億": 100_000_000.0]
        guard let suffix = raw.last, let multiplier = multipliers[String(suffix).uppercased()],
              let amount = Double(raw.dropLast()), amount >= 0 else { return nil }
        return Int(exactly: (amount * multiplier).rounded())
    }

    static func workDate(_ value: Any?, allowEpoch: Bool = false) -> Date? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        guard let raw = text(["date": value ?? NSNull()], ["date"]) else { return nil }
        if allowEpoch, let epoch = Double(raw), epoch.isFinite, epoch > 0 {
            return Date(timeIntervalSince1970: epoch >= 100_000_000_000 ? epoch / 1000 : epoch)
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: raw)
    }
}
