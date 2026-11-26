import Darwin
import Foundation
import CoreFoundation

struct FollowerCandidate: Equatable, Sendable {
    let id: String
    let name: String
    let handle: String
    let avatarURL: URL?
    let followers: Int?
    let profileURL: URL?

    init(id: String, name: String, handle: String, avatarURL: URL? = nil,
         followers: Int? = nil, profileURL: URL? = nil) {
        self.id = id
        self.name = name
        self.handle = handle
        self.avatarURL = avatarURL
        self.followers = followers
        self.profileURL = profileURL
    }
}

struct FollowerWork: Equatable {
    let id: String
    let title: String
    let url: String?
    let publishedAt: Date?
    let views: Int?
    let likes: Int?
    let comments: Int?
    let shares: Int?
    let collects: Int?
    let coverURL: URL?

    init(id: String, title: String, url: String?, publishedAt: Date?,
         views: Int?, likes: Int?, comments: Int?, shares: Int? = nil,
         collects: Int? = nil, coverURL: URL? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.publishedAt = publishedAt
        self.views = MetricCeiling.clamp(views)
        self.likes = MetricCeiling.clamp(likes)
        self.comments = MetricCeiling.clamp(comments)
        self.shares = MetricCeiling.clamp(shares)
        self.collects = MetricCeiling.clamp(collects)
        self.coverURL = coverURL
    }
}

enum FollowerAPI {
    /// `shorts`: YouTube keeps Shorts in their own list, apart from the channel's videos.
    enum Operation { case search, profile, works, shorts }
    /// YouTube's Shorts list (channel_id, continuation_token); the videos route lists long-form videos only.
    static let youtubeShorts = "youtube/web/get_channel_short_videos"
    static let platforms = ["B站", "小红书", "抖音", "视频号", "YouTube", "TikTok"]
    static let douyinSearch = "douyin/search/fetch_user_search_v2"
    static let routes = [
        "B站": ["bilibili/app/fetch_search_by_type", "bilibili/web/fetch_user_relation_stat", "bilibili/web/fetch_user_post_videos"],
        "小红书": ["xiaohongshu/app_v2/search_users", "xiaohongshu/app_v2/get_user_info", "xiaohongshu/app_v2/get_user_posted_notes"],
        "抖音": [douyinSearch, "douyin/web/handler_user_profile", "douyin/web/fetch_user_post_videos"],
        "视频号": [wechatSearch, wechatProfile, wechatVideos],
        "YouTube": ["youtube/web_v2/search_channels", "youtube/web_v2/get_channel_description", "youtube/web_v2/get_channel_videos"],
        "TikTok": [tiktokSearch, tiktokProfile, tiktokVideos],
    ]
    static let douyinProfileByUniqueID = "douyin/web/handler_user_profile_v2"
    static let douyinSearchFallback = "douyin/search/fetch_user_search"
    static let douyinResolveHomepage = "douyin/web/get_sec_user_id"
    /// B站's refresh route (relation_stat) carries counts only, so its photo comes from the user card — fetched only
    /// for an account that has no photo yet.
    static let bilibiliUserProfile = "bilibili/web/fetch_user_profile"
    static let knownPaths = Set((routes.values.flatMap { $0 } + [
        "youtube/web_v2/get_channel_id", youtubeVideoInfo, youtubeShorts,
        douyinResolveHomepage, douyinProfileByUniqueID, douyinSearchFallback, bilibiliUserProfile,
        wechatChannelIDToUsername, wechatVideoDetail,
        "bilibili/web/fetch_one_video_v3", "douyin/web/fetch_one_video_by_share_url",
        "xiaohongshu/app_v2/get_image_note_detail", "tiktok/app/v3/fetch_one_video_by_share_url",
        "tikhub/user/get_user_info",
    ]).map { "/api/v1/" + $0 })

    static func resolve(_ platform: String, url: URL, key: String,
                        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> (String,String) {
        if platform == "TikTok" {
            return try await tiktokResolve(url: url, key: key, transport: transport)
        }
        let path: String, field: String
        switch platform {
        case "YouTube": (path,field) = ("youtube/web_v2/get_channel_id","channel_url")
        case "抖音": (path,field) = (douyinResolveHomepage,"url")
        case "小红书": (path,field) = ("xiaohongshu/app_v2/get_user_info","share_text")
        default: throw IntegrationError.malformed(.tikHub)
        }
        let data = try await IntegrationHTTP(provider:.tikHub,key:key,transport:transport).request("/api/v1/" + path,method:"GET",query:[URLQueryItem(name:field,value:url.absoluteString)],timeout: IntegrationLimits.followerRequest).0
        guard let envelope = try JSONSerialization.jsonObject(with:data) as? Row, envelope["code"] as? Int == 200, let payload = envelope["data"] else { throw IntegrationError.malformed(.tikHub) }
        if platform == "抖音", let id = payload as? String, id.hasPrefix("MS4") { return (id,id) }
        let keys = platform == "YouTube" ? ["channel_id"] : platform == "小红书" ? ["user_id","userid"] : ["sec_uid","sec_user_id"]
        for item in rows(payload) { if let id = text(item,keys) { return (id,text(item,["nickname","name","title"]) ?? id) } }; throw IntegrationError.malformed(.tikHub)
    }

    static func avatar(_ row: Row) -> URL? {
        let keys = ["avatar", "upic", "face", "image", "avatar_url", "head_url", "headUrl",
                    "imageb", "images", "avatar_hd", "avatar_thumb", "avatar_medium",
                    "avatar_larger", "avatarLarger", "avatarMedium", "avatarThumb",
                    "profile_image_url", "thumbnails"]
        let urls = keys.flatMap { key -> [String] in
            if let value = row[key] as? String { return [value] }
            if let images = row[key] as? [Row] { return images.compactMap { text($0, ["url", "url_default", "url_size_large"]) } }
            if let strings = row[key] as? [String] { return strings }
            guard let object = row[key] as? Row else { return [] }
            let urlList = (object["url_list"] as? [Any] ?? []).compactMap { $0 as? String }
            return urlList + (text(object, ["url"]).map { [$0] } ?? [])
        }
        return urls.lazy.compactMap(allowedImageURL).first
    }

    /// The author's photo inside a works list (抖音 `author`, 小红书 `user`, B站 `owner`, 视频号 `contact`) — never a video's own cover.
    static func authorAvatar(_ payload: Any) -> URL? {
        for row in rows(payload) {
            for key in ["author", "user", "owner", "user_info", "contact"] {
                if let author = row[key] as? Row, let url = avatar(author) { return url }
            }
        }
        return nil
    }

    static func bilibiliAvatar(uid: String, key: String, transport: @escaping IntegrationHTTP.Transport) async throws -> URL? {
        let http = IntegrationHTTP(provider: .tikHub, key: key, transport: transport)
        let data = try await http.request("/api/v1/" + bilibiliUserProfile, method: "GET", query: [URLQueryItem(name: "uid", value: uid)],
                                          timeout: IntegrationLimits.followerRequest).0
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? Row, envelope["code"] as? Int == 200 else {
            throw IntegrationError.malformed(.tikHub)
        }
        return rows(envelope).lazy.compactMap(avatar).first
    }

    /// Key paths in a response that look like they hold a photo, each with its shape — `str@host`, `list`, `obj` —
    /// logged when none was usable. Never the values themselves (no paths, queries or ids).
    static func imageKeyPaths(_ value: Any, prefix: String = "", depth: Int = 0) -> [String] {
        guard depth < 7 else { return [] }
        if let array = value as? [Any] { return array.prefix(1).flatMap { imageKeyPaths($0, prefix: prefix + "[0]", depth: depth + 1) } }
        guard let dict = value as? Row else { return [] }
        return dict.keys.sorted().flatMap { key -> [String] in
            let path = prefix.isEmpty ? key : prefix + "." + key
            let lower = key.lowercased()
            let looksLikeImage = ["avatar", "face", "image", "icon", "thumb", "pic", "head", "cover", "url"].contains { lower.contains($0) }
            let hit = looksLikeImage ? [path + ":" + shape(dict[key])] : []
            return hit + imageKeyPaths(dict[key] as Any, prefix: path, depth: depth + 1)
        }
    }

    /// The structure of a response (key paths, first list element only), for "it came back but nothing parsed".
    static func structureSample(_ value: Any, prefix: String = "", depth: Int = 0, limit: Int = 60) -> [String] {
        guard depth < 5 else { return [] }
        var out: [String] = []
        if let array = value as? [Any] {
            out.append((prefix.isEmpty ? "[]" : prefix) + ":list(\(array.count))")
            if let first = array.first { out += structureSample(first, prefix: prefix + "[0]", depth: depth + 1, limit: limit) }
        } else if let dict = value as? Row {
            for key in dict.keys.sorted() {
                let path = prefix.isEmpty ? key : prefix + "." + key
                if dict[key] is Row || dict[key] is [Any] { out += structureSample(dict[key] as Any, prefix: path, depth: depth + 1, limit: limit) }
                else if let embedded = embeddedJSON(dict[key]) { out += structureSample(embedded, prefix: path + "{}", depth: depth + 1, limit: limit) }
                else if dict[key] == nil || dict[key] is NSNull { continue } // nulls only crowd out the fields that matter
                else { out.append(path + ":" + shape(dict[key])) }
            }
        }
        return Array(out.prefix(limit))
    }

    private static func shape(_ value: Any?) -> String {
        switch value {
        case let text as String:
            if text.hasPrefix("MS4w") { return "str(sec_uid)" }
            if !text.isEmpty, text.allSatisfy(\.isNumber) { return "str(digits)" }
            if let url = URL(string: text.hasPrefix("//") ? "https:" + text : text), let host = url.host { return "str@" + host }
            return text.isEmpty ? "empty" : "str"
        case is NSNumber: return "num"
        case let list as [Any]: return "list(\(list.count))"
        case is Row: return "obj"
        case nil, is NSNull: return "null"
        default: return "other"
        }
    }

    static func allowedImageURL(_ raw: String) -> URL? {
        let domains = ["hdslb.com", "ytimg.com", "ggpht.com", "googleusercontent.com", "douyinpic.com", "douyincdn.com", "byteimg.com",
                       "xhscdn.com", "xhscdn.net", "xiaohongshu.com", "rednotecdn.com",
                       "qpic.cn", "qlogo.cn", "finder.video.qq.com", "tc.qq.com",
                       "tiktokcdn.com", "tiktokcdn-us.com", "tiktokcdn-eu.com", "tiktokcdn-in.com",
                       "tiktokcdn-sg.com", "tiktokcdn-ap.com", "tiktokv.com", "tiktokv.eu", "tiktokv.us",
                       "tiktok.com", "musical.ly", "muscdn.com", "ibytedtos.com", "ibyteimg.com",
                       "byteoversea.com", "ttwstatic.com"]
        // Platform CDNs (B站 face, 小红书 avatars) still hand out http:// links; the same file is served over https.
        let secured = raw.hasPrefix("//") ? "https:" + raw : raw.lowercased().hasPrefix("http://") ? "https://" + raw.dropFirst(7) : raw
        guard let url = integrationWebURL(secured),
              url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return url
    }

    /// One formatter for the whole app (it was made anew on every call, dozens of times a redraw). It follows the
    /// Mac's time zone as it changes; formatting is thread-safe.
    private static let dayFormatter: DateFormatter = {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = .autoupdatingCurrent; format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    static func day(_ date: Date = Date()) -> String { dayFormatter.string(from: date) }

    /// TikHub requests allowed per calendar month: 5,000 at about US$0.01 each, a US$50 ceiling.
    static let monthlyRequestLimit = 5_000
    static let monthlyBudgetText = "50 美元"

    static func budgetRootForRequest(support: URL) throws -> URL {
        let location = DataLocations.budget(support: support)
        if location.conflict {
            let old = support.appendingPathComponent("CutLoomBudget").path
            let new = support.appendingPathComponent("Inchwise/budget").path
            throw IntegrationError.message("发现两份额度记录，为了不超支已暂停查询：\(old) 和 \(new)。保留一份后再试。")
        }
        return location.url
    }

    static func reserve(path: String, root: URL, date: Date = Date()) throws {
        guard knownPaths.contains(path) else { throw IntegrationError.message("接口费用上限未知，未发送请求。") }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let lock = open(root.appendingPathComponent("budget.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw IntegrationError.message("预算记录不可读，未发送请求。") }; defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw IntegrationError.message("预算正在使用，未发送请求。") }; defer { flock(lock, LOCK_UN) }
        let file = root.appendingPathComponent(String(day(date).prefix(7)) + ".json")
        let used: Int
        do { used = try JSONDecoder().decode(Int.self, from: Data(contentsOf: file)) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { used = 0 }
        guard (0..<monthlyRequestLimit).contains(used) else { throw IntegrationError.followerBudgetExhausted }
        try JSONEncoder().encode(used + 1).write(to: file, options: .atomic)
    }

    typealias Row = [String: Any]
    /// `page` holds a later works page's cursor (see `nextWorksPage`); it replaces the first page's defaults.
    static func request(_ operation: Operation, platform: String, value: String, key: String, page: [String: String] = [:],
                        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> Row {
        guard let routes = routes[platform], operation != .shorts || platform == "YouTube" else { throw IntegrationError.message("此平台尚未接入。") }
        let index = operation == .search ? 0 : operation == .profile ? 1 : 2
        let path = "/api/v1/" + (operation == .shorts ? youtubeShorts : routes[index])
        let http = IntegrationHTTP(provider: .tikHub, key: key, transport: transport)
        let baseTimeout = operation == .works || operation == .shorts ? IntegrationLimits.worksRequest : IntegrationLimits.followerRequest
        let timeout = platform == "视频号" ? max(baseTimeout, 30) : baseTimeout
        let data: Data
        if platform == "视频号" {
            let body = wechatRequestBody(operation: operation, value: value, page: page)
            data = try await http.post(path, json: body, timeout: timeout).0
        } else if platform == "抖音" && operation == .search {
            data = try await http.post(path, json: ["keyword": value, "cursor": 0], timeout: timeout).0
        } else if platform == "TikTok" {
            let params = tiktokRequestQuery(operation: operation, value: value, page: page)
            data = try await http.request(path, method: "GET", query: params.map { URLQueryItem(name: $0.key, value: $0.value) }, timeout: timeout).0
        } else {
            var params = [String: String]()
            if operation == .search {
                params["keyword"] = value
                if platform == "B站" { params["search_type"] = "user" }
                if platform == "小红书" { params["page"] = "1" }
            } else {
                guard let field = ["B站": "uid", "小红书": "user_id", "抖音": "sec_user_id", "YouTube": "channel_id"][platform] else {
                    throw IntegrationError.message("此平台尚未接入。")
                }
                params[field] = value
            }
            if operation == .works && platform == "B站" {
                params["pn"] = "1"
                params["ps"] = "50"
                params["order"] = "pubdate"
            }
            if operation == .works && platform == "抖音" {
                params["max_cursor"] = "0"
                params["count"] = "20"
            }
            if platform == "YouTube" && operation != .shorts { params["need_format"] = "true" }
            params.merge(page) { $1 }
            data = try await http.request(path, method: "GET", query: params.map { URLQueryItem(name: $0.key, value: $0.value) }, timeout: timeout).0
        }
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? Row, envelope["code"] as? Int == 200, let row = envelope["data"] as? Row else { throw IntegrationError.malformed(.tikHub) }
        if let code = nonBoolInt(row["code"]), code != 0 && code != 200 { throw IntegrationError.toolFailure(.tikHub) }
        if platform == "TikTok",
           let statusCode = nonBoolInt(row["statusCode"]) ?? nonBoolInt(row["status_code"]),
           statusCode != 0 && statusCode != 200 {
            throw IntegrationError.toolFailure(.tikHub)
        }
        if let base = row["baseResponse"] as? Row, let ret = nonBoolInt(base["ret"]), ret != 0 { throw IntegrationError.toolFailure(.tikHub) }
        return row
    }

    static func nonBoolInt(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.intValue
        }
        if let text = value as? String {
            return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    static func rows(_ value: Any) -> [Row] {
        if let array = value as? [Any] { return array.flatMap(rows) }
        guard let dict = value as? Row else { return [] }
        // 抖音's older search puts each user card in a JSON string (`dynamic_patch.raw_data`).
        let embedded = embeddedJSON(dict["raw_data"]).map(rows) ?? []
        return [dict] + dict.values.flatMap(rows) + embedded
    }

    /// A JSON object or list carried as a string, parsed; nil for anything else.
    static func embeddedJSON(_ value: Any?) -> Any? {
        guard let text = value as? String, text.count > 1, let first = text.first, first == "{" || first == "[",
              let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
    static func text(_ row: Row, _ keys: [String]) -> String? {
        for key in keys {
            if let text = row[key] as? String, !text.isEmpty { return text }
            if let number = row[key] as? NSNumber { return number.stringValue }
        }; return nil
    }
    static func candidates(_ row: Row, platform: String) -> [(String,String,String)] {
        accountCandidates(row, platform: platform).map { ($0.id, $0.name, $0.handle) }
    }

    static func accountCandidates(_ payload: Any, platform: String) -> [FollowerCandidate] {
        if platform == "视频号" { return wechatCandidates(payload) }
        let idKeys = ["B站": ["mid"], "抖音": ["sec_uid", "sec_user_id"], "TikTok": ["sec_uid", "sec_user_id", "secUid"],
                      "小红书": ["user_id", "userid", "id"], "YouTube": ["channel_id"]][platform] ?? []
        let nameKeys = ["nickname", "nickName", "nick_name", "uname", "name", "title"]
        let handleKeys = ["handle", "unique_id", "uniqueId", "short_id", "red_id", "redid"]
        var candidates = [FollowerCandidate]()
        var indexByID = [String: Int]()
        for row in rows(payload) {
            for item in candidateRows(row, idKeys: idKeys, platform: platform) {
                // B站's app search lists users with `goto: author` and the mid in `param`.
                let bilibiliParam = platform == "B站" && (item["goto"] as? String == "author" || item["type"] as? String == "bili_user")
                    ? text(item, ["param"]) : nil
                // 抖音's v2 search names the sec_uid `user_id`; a numeric user_id can't load a profile, so it's skipped.
                let douyinUserID = platform == "抖音" ? text(item, ["user_id"]).flatMap { $0.hasPrefix("MS4w") ? $0 : nil } : nil
                guard let id = text(item, idKeys) ?? bilibiliParam ?? douyinUserID,
                      let name = text(item, nameKeys).map(stripMarkup), !name.isEmpty else { continue }
                let handle = handleKeys.lazy.compactMap { text(item, [$0]) }.first(where: { $0 != "0" }) ?? id
                let url = avatar(item)
                let followerCount = ["followerCount", "follower_count", "fans", "fans_count", "fansCount", "fans_cnt", "subscriber_count"]
                    .lazy.compactMap { workCount(item[$0]) }.first
                if let index = indexByID[id] {
                    let earlier = candidates[index]
                    candidates[index] = FollowerCandidate(id: id, name: earlier.name,
                                                         handle: earlier.handle == id ? handle : earlier.handle,
                                                         avatarURL: earlier.avatarURL ?? url,
                                                         followers: earlier.followers ?? followerCount,
                                                         profileURL: earlier.profileURL)
                } else {
                    indexByID[id] = candidates.count
                    candidates.append(FollowerCandidate(id: id, name: name, handle: handle, avatarURL: url, followers: followerCount))
                }
            }
        }
        return candidates
    }

    /// Search results wrap the matched part in tags (`<em class="keyword">墨点</em>实验室`).
    static func stripMarkup(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func candidateRows(_ row: Row, idKeys: [String], platform: String) -> [Row] {
        if platform == "TikTok" { return tiktokCandidateRows(row, idKeys: idKeys) }
        guard platform == "抖音" else { return [row] }
        let id = text(row, idKeys)
        let children = ["user_info", "user"].compactMap { row[$0] as? Row }
        guard children.count == 1, let child = children.first else { return [row] }
        let nested = candidateRows(child, idKeys: idKeys, platform: platform).compactMap { variant -> Row? in
            if let id, let childID = text(variant, idKeys), id != childID { return nil }
            return row.merging(variant) { _, inner in inner }
        }
        return nested + [row]
    }
    static func followers(_ row: Row, platform: String) throws -> Int {
        let keys = ["YouTube": ["subscriber_count"], "B站": ["follower"], "抖音": ["follower_count"],
                    "TikTok": ["followerCount", "follower_count", "fans"],
                    "小红书": ["fans", "fans_count", "fansCount", "fans_num"],
                    "视频号": ["fans_count", "fansCount", "follower_count", "fans"]][platform] ?? []
        var sawZero = false
        for item in rows(row) {
            guard var raw = text(item, keys) else { continue }
            for suffix in ["位订阅者", "位訂閱者", " subscribers", " subscriber"] where raw.hasSuffix(suffix) { raw.removeLast(suffix.count) }
            raw = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
            let multipliers = ["K": 1000.0, "M": 1000000.0, "万": 10000.0, "亿": 100000000.0]
            let parsed: Int?
            if let last = raw.last, let multiplier = multipliers[String(last).uppercased()], let amount = Double(raw.dropLast()), amount >= 0, amount * multiplier < Double(Int.max) {
                parsed = Int((amount * multiplier).rounded())
            } else if let count = Int(raw), count >= 0 {
                parsed = count
            } else {
                parsed = nil
            }
            if let count = parsed {
                // WeChat Channels public profiles hide total followers and return placeholder 0; keep searching for a
                // real non-zero count and never overwrite/seed real follower metrics with placeholder 0.
                if platform == "视频号" && count == 0 {
                    sawZero = true
                    continue
                }
                return count
            }
        }
        if platform == "视频号" && sawZero {
            throw IntegrationError.message("视频号公开主页隐藏粉丝数，请点「扫码采粉丝…」用浏览器助手采集或手动录入；作品列表仍自动更新。")
        }
        throw IntegrationError.message("接口未返回可用的粉丝数，已保留原数据。")
    }
    static func works(_ row: Row) -> [(String,String)] {
        var seen = Set<String>()
        return rows(row).compactMap { item in
            guard let id = text(item,["bvid","aweme_id","note_id","video_id","id"]), let title = text(item,["title","display_title","desc"]), seen.insert(id).inserted else { return nil }; let stats = item["statistics"] as? Row ?? item; let metrics = [("播放",["play","play_count","view_count"]),("赞",["digg_count","liked_count"]),("评论",["comment","comment_count"])].compactMap { label,keys in text(stats,keys).map { label + " " + $0 } }; return (id,([title]+metrics).joined(separator:" · "))
        }
    }
}

extension FollowerAPI {
    /// `now`: when the list was fetched — YouTube gives "18小时前" rather than a date, so dates are counted back from it.
    static func workStats(_ row: Row, platform: String, now: Date = Date()) -> [FollowerWork] {
        let idKeys: [String], titleKeys: [String], dateKeys: [String]
        switch platform {
        case "B站": (idKeys, titleKeys, dateKeys) = (["bvid"], ["title"], ["created", "pubdate", "ctime"])
        case "抖音", "TikTok": (idKeys, titleKeys, dateKeys) = (["aweme_id"], ["desc", "title"], ["create_time"])
        case "小红书": (idKeys, titleKeys, dateKeys) = (["note_id", "noteId"], ["display_title", "displayTitle", "title", "desc"], ["time", "create_time", "createTime"])
        case "视频号": (idKeys, titleKeys, dateKeys) = (["id", "object_id", "objectId"], ["title", "desc", "description", "short_title"], ["create_time", "createtime", "createTime"])
        case "YouTube": (idKeys, titleKeys, dateKeys) = (["video_id", "videoId"], ["title", "headline"],
                                                     ["published_at", "published_time", "publishedTimeText", "published_time_text", "publish_time", "upload_date", "date"])
        default: return []
        }
        var seen = Set<String>()
        let payloadRows = rows(row)
        let noteLists = platform == "小红书" ? payloadRows.compactMap { $0["notes"] as? [Row] } : []
        let items: [Row]
        if platform == "视频号" {
            items = wechatWorkItems(in: row)
        } else {
            items = noteLists.isEmpty ? payloadRows : noteLists.flatMap { $0 }
        }
        return items.compactMap { item in
            let content = platform == "小红书" ? (item["note_card"] as? Row ?? item)
                : platform == "视频号" ? wechatFlattenedWork(item) : item
            let noteID = platform == "小红书" && (!noteLists.isEmpty || item["note_card"] is Row) ? text(item, ["note_id", "id"]) : nil
            guard let id = text(content, idKeys) ?? noteID,
                  let title = (text(content, titleKeys) ?? richText(content, titleKeys))?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, seen.insert(id).inserted else { return nil }
            let sources = [content["statistics"], content["stat"], content["interact_info"]].compactMap { $0 as? Row } + [content]
            func count(_ keys: [String]) -> Int? {
                sources.lazy.compactMap { source in keys.lazy.compactMap { workCount(source[$0]) }.first }.first
            }
            let url = [content, item].lazy.compactMap { source in
                text(source, ["url", "share_url", "note_url", "short_link"]) ?? (source["share_info"] as? Row).flatMap { text($0, ["share_url"]) }
            }.first
                ?? (platform == "TikTok" ? tiktokWorkShareURL(content: content, item: item, id: id) : nil)
                ?? (platform == "YouTube" && text(content, ["type"])?.uppercased() == "SHORTS" ? "https://www.youtube.com/shorts/\(id)" : nil)
            return FollowerWork(
                id: id, title: title, url: url,
                publishedAt: (dateKeys + ["publishedAt"]).lazy.compactMap { workDate(content[$0], allowEpoch: true, now: now) }.first,
                views: count(["view_count", "play_count", "play", "view", "short_view_count", "number_of_views", "read_count", "readCount"]),
                likes: count(["digg_count", "liked_count", "like_count", "likeCount", "like", "likes"]),
                comments: count(["comment_count", "commentCount", "comments_count", "comment", "reply", "comments"]),
                shares: count(["share_count", "shared_count", "shareCount", "sharedCount", "share", "shares", "forward_count", "forwardCount"]),
                collects: count(["collect_count", "collected_count", "collectCount", "collectedCount", "favorite", "favorite_count", "favorites", "saves", "fav_count", "favCount"]),
                coverURL: workCover(content, platform: platform) ?? workCover(item, platform: platform)
            )
        }
    }

    /// YouTube's renderer shape: `title: { runs: [{ text }] }` or `{ simpleText }`.
    private static func richText(_ row: Row, _ keys: [String]) -> String? {
        for key in keys {
            guard let object = row[key] as? Row else { continue }
            if let simple = object["simpleText"] as? String, !simple.isEmpty { return simple }
            if let runs = object["runs"] as? [Row] {
                let joined = runs.compactMap { $0["text"] as? String }.joined()
                if !joined.isEmpty { return joined }
            }
        }
        return nil
    }

    private static func workCover(_ row: Row, platform: String) -> URL? {
        if platform == "视频号" { return wechatWorkCover(row) }
        let candidates: [Any?]
        switch platform {
        case "B站": candidates = [row["pic"], row["cover"]]
        case "抖音", "TikTok":
            return tiktokWorkCover(row)
        case "小红书": candidates = [row["cover"], row["cover_url"], row["cover_info"], row["images_list"], row["images"], row["image_list"]]
        case "YouTube": candidates = [row["thumbnail"], row["thumbnails"]]
        default: return nil
        }
        return candidates.lazy.compactMap { imageFromWorkValue($0) }.first
    }

    static func imageFromWorkValue(_ value: Any?) -> URL? {
        if let raw = value as? String { return allowedImageURL(raw) }
        if let entries = value as? [Any] { return entries.lazy.compactMap { imageFromWorkValue($0) }.first }
        guard let row = value as? Row else { return nil }
        return ["url_size_large", "url", "url_default", "url_pre", "thumb_url", "cover_url", "thumbUrl", "coverUrl",
                "cover_img_url", "full_thumb_url", "display_image", "origin_cover", "img_url", "img_urls",
                "url_list", "urlList", "info_list"].lazy
            .compactMap { imageFromWorkValue(row[$0]) }.first
    }

    static func workCount(_ value: Any?) -> Int? {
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

    static func workDate(_ value: Any?, allowEpoch: Bool = false, now: Date = Date()) -> Date? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        if let object = value as? Row, let simple = object["simpleText"] as? String { return workDate(simple, allowEpoch: allowEpoch, now: now) }
        guard let raw = text(["date": value ?? NSNull()], ["date"])?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        // 「20261120」 (YouTube's upload_date) is a day, not 20 million seconds after 1970 — as seconds it would be 1970.
        if raw.count == 8, raw.allSatisfy(\.isASCII), raw.allSatisfy(\.isNumber), let year = Int(raw.prefix(4)), (1990...2100).contains(year) {
            let plain = DateFormatter()
            plain.locale = Locale(identifier: "en_US_POSIX")
            plain.timeZone = .current
            plain.dateFormat = "yyyyMMdd"
            plain.isLenient = false
            // A 13th month or 32nd day is a bad date, not a count of seconds: nil, so the next field gets its turn.
            return plain.date(from: raw)
        }
        if allowEpoch, let epoch = Double(raw), epoch.isFinite, epoch > 0 {
            return Date(timeIntervalSince1970: epoch >= 100_000_000_000 ? epoch / 1000 : epoch)
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        if let date = formatter.date(from: raw) { return date }
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd", "yyyyMMdd", "MMM d, yyyy"] {
            let plain = DateFormatter()
            plain.locale = Locale(identifier: "en_US_POSIX")
            plain.timeZone = .current
            plain.dateFormat = format
            if let date = plain.date(from: raw) { return date }
        }
        return relativeDate(raw, now: now)
    }

    /// "3 天前", "3天前", "2 周前", "1 个月前", "5 小时前", "昨天", "3 days ago", "Streamed 2 weeks ago" — what YouTube's
    /// list gives instead of a date. Day-precise at best, which is all the calendar needs.
    static func relativeDate(_ raw: String, now: Date = Date()) -> Date? {
        let text = raw.lowercased()
        let calendar = Calendar.current
        if text.contains("昨天") || text.contains("yesterday") { return calendar.date(byAdding: .day, value: -1, to: now) }
        if text.contains("今天") || text.contains("刚刚") || text.contains("just now") || text == "today" { return now }
        guard let range = text.range(of: #"\d+"#, options: .regularExpression), let amount = Int(text[range]) else { return nil }
        let units: [(Calendar.Component, Int, [String])] = [
            (.minute, 1, ["分钟", "minute"]), (.hour, 1, ["小时", "hour"]), (.day, 1, ["天", "day"]),
            (.day, 7, ["周", "星期", "week"]), (.month, 1, ["个月", "月", "month"]), (.year, 1, ["年", "year"]),
        ]
        guard text.contains("前") || text.contains("ago"),
              let unit = units.first(where: { $0.2.contains { text.contains($0) } }) else { return nil }
        return calendar.date(byAdding: unit.0, value: -amount * unit.1, to: now)
    }
}
