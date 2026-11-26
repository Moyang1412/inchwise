import Foundation

extension FollowerAPI {
    static let wechatSearch = "wechat_search/v2/fetch_search"
    static let wechatProfile = "wechat_channels/v2/fetch_user_profile"
    static let wechatVideos = "wechat_channels/v2/fetch_user_videos"
    static let wechatChannelIDToUsername = "wechat_channels/v2/fetch_channel_id_to_username"
    static let wechatVideoDetail = "wechat_channels/v2/fetch_video_detail"
    static let youtubeVideoInfo = "youtube/web_v2/get_video_info_v2"

    static func wechatRequestBody(operation: Operation, value: String, page: [String: String]) -> Row {
        switch operation {
        case .search:
            var body: Row = ["keyword": value, "business_type": "account", "raw": false]
            for (k, v) in page { body[k] = v }
            return body
        case .profile:
            return ["username": value, "raw": false]
        case .works, .shorts:
            return ["username": value, "last_buffer": page["last_buffer"] ?? "", "raw": false]
        }
    }

    static func isWeChatFinderUsername(_ value: String) -> Bool {
        value.hasPrefix("v2_") && value.hasSuffix("@finder") && value.count > 10
    }

    /// Parses WeChat Channels (`视频号`) candidates from `wechat_search/v2/fetch_search`, `fetch_user_profile`, or
    /// `fetch_channel_id_to_username`. Strictly filters `v2_...@finder` so `公众号` (`gh_...`) rows are excluded.
    static func wechatCandidates(_ payload: Any) -> [FollowerCandidate] {
        var candidates = [FollowerCandidate]()
        var indexByID = [String: Int]()
        let idKeys = ["username", "userName", "finderUsername", "finder_username"]
        let nameKeys = ["nickname", "nickName", "nick_name", "name", "title"]
        for row in rows(payload) {
            let subRows = [row] + ["contact", "jumpInfo", "noticeParam", "finderInfo"].compactMap { row[$0] as? Row }
            for item in subRows {
                guard let id = text(item, idKeys).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
                      isWeChatFinderUsername(id) else { continue }
                let rawName = text(item, nameKeys) ?? text(row, nameKeys)
                guard let name = rawName.map(stripMarkup), !name.isEmpty else { continue }
                let url = avatar(item) ?? avatar(row)
                let followerCount = ["fans_count", "fansCount", "follower_count", "fans"].lazy
                    .compactMap { workCount(item[$0] ?? row[$0]) }
                    .first(where: { $0 > 0 })
                if let index = indexByID[id] {
                    let earlier = candidates[index]
                    candidates[index] = FollowerCandidate(
                        id: id,
                        name: earlier.name,
                        handle: id,
                        avatarURL: earlier.avatarURL ?? url,
                        followers: earlier.followers ?? followerCount,
                        profileURL: earlier.profileURL
                    )
                } else {
                    indexByID[id] = candidates.count
                    candidates.append(FollowerCandidate(
                        id: id,
                        name: name,
                        handle: id,
                        avatarURL: url,
                        followers: followerCount,
                        profileURL: nil
                    ))
                }
            }
        }
        return candidates
    }

    static func wechatWorkItems(in payload: Row) -> [Row] {
        let all = rows(payload)
        let videoLists = all.compactMap { $0["videos"] as? [Row] }
        if !videoLists.isEmpty { return videoLists.flatMap { $0 } }
        let objectLists = all.compactMap { $0["object"] as? [Row] }
        if !objectLists.isEmpty { return objectLists.flatMap { $0 } }
        return all
    }

    static func wechatFlattenedWork(_ item: Row) -> Row {
        guard let desc = item["objectDesc"] as? Row else { return item }
        var merged = item
        if merged["title"] == nil, merged["desc"] == nil, let text = desc["description"] { merged["desc"] = text }
        if merged["media"] == nil, let media = desc["media"] { merged["media"] = media }
        return merged
    }

    static func wechatWorkCover(_ row: Row) -> URL? {
        let desc = row["objectDesc"] as? Row
        for source in [row, desc].compactMap({ $0 }) {
            if let tokenized = wechatTokenizedCover(in: source) {
                return tokenized
            }
        }
        let directCandidates: [Any?] = [
            row["thumb_url"], row["cover_url"], row["thumbUrl"], row["coverUrl"],
            row["cover_img_url"], row["full_thumb_url"], row["fullThumbUrl"],
            row["full_cover_url"], row["fullCoverUrl"],
            desc?["thumb_url"], desc?["cover_url"], desc?["thumbUrl"], desc?["coverUrl"],
            desc?["cover_img_url"], desc?["full_thumb_url"], desc?["fullThumbUrl"],
            desc?["full_cover_url"], desc?["fullCoverUrl"],
        ]
        if let direct = directCandidates.lazy.compactMap({ imageFromWorkValue($0) }).first {
            return direct
        }
        if let mediaCover = wechatMediaCover(row["media"]) ?? wechatMediaCover(desc?["media"]) {
            return mediaCover
        }
        return imageFromWorkValue(row["cover"])
    }

    /// Extracts cover/thumbnail URLs from WeChat `media` dictionaries/arrays, combining `cover_url` + `cover_url_token`
    /// (and `thumb_url` + `thumb_url_token`) before falling back, while rejecting video stream URLs.
    static func wechatMediaCover(_ value: Any?) -> URL? {
        if let entries = value as? [Any] {
            return entries.lazy.compactMap { wechatMediaCover($0) }.first
        }
        if let raw = value as? String {
            guard let url = allowedImageURL(raw), !isLikelyWeChatVideoStreamURL(url) else { return nil }
            return url
        }
        guard let row = value as? Row else { return nil }
        if let tokenized = wechatTokenizedCover(in: row) {
            return tokenized
        }
        let thumbKeys = ["full_cover_url", "fullCoverUrl", "full_thumb_url", "fullThumbUrl",
                         "thumb_url", "cover_url", "thumbUrl", "coverUrl",
                         "cover_img_url", "thumb", "cover"]
        if let thumb = thumbKeys.lazy.compactMap({ imageFromWorkValue(row[$0]) }).first {
            return thumb
        }
        let fallbackKeys = ["url_size_large", "url_default", "url_pre", "url", "url_list", "urlList", "info_list"]
        return fallbackKeys.lazy.compactMap { wechatMediaCover(row[$0]) }.first
    }

    /// Combines WeChat CDN cover URLs (`wxapp.tc.qq.com` / `finder.video.qq.com`) with their separate token field
    /// (`cover_url_token` / `thumb_url_token`) when the token is not already embedded in the base URL.
    private static func wechatTokenizedCover(in row: Row) -> URL? {
        let pairs: [(urlKey: String, tokenKey: String)] = [
            ("cover_url", "cover_url_token"),
            ("coverUrl", "coverUrlToken"),
            ("thumb_url", "thumb_url_token"),
            ("thumbUrl", "thumbUrlToken"),
        ]
        for pair in pairs {
            guard let rawBase = text(row, [pair.urlKey])?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawBase.isEmpty else { continue }
            let rawToken = text(row, [pair.tokenKey])?.trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = appendWeChatToken(base: rawBase, token: rawToken)
            if let url = allowedImageURL(combined) {
                return url
            }
        }
        return nil
    }

    private static func appendWeChatToken(base: String, token: String?) -> String {
        guard let token, !token.isEmpty else { return base }
        let lowerBase = base.lowercased()
        if lowerBase.contains("token=") || base.contains(token) { return base }
        let hasQuery = base.contains("?")
        if token.hasPrefix("&") {
            return hasQuery ? (base + token) : (base + "?" + token.dropFirst())
        }
        if token.hasPrefix("?") {
            return hasQuery ? (base + "&" + token.dropFirst()) : (base + token)
        }
        if token.contains("=") {
            return base + (hasQuery ? "&" : "?") + token
        }
        return base + (hasQuery ? "&token=" : "?token=") + token
    }

    private static func isLikelyWeChatVideoStreamURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "m3u8", "mov", "flv", "webm", "avi", "mkv"].contains(ext) { return true }
        let lower = url.absoluteString.lowercased()
        if lower.contains(".mp4") || lower.contains(".m3u8") { return true }
        if let host = url.host?.lowercased(),
           (host == "finder.video.qq.com" || host == "wxapp.tc.qq.com" || host.hasSuffix(".tc.qq.com")),
           !["jpg", "jpeg", "png", "webp", "gif"].contains(ext) {
            return true
        }
        return false
    }

    static func wechatNextWorksPage(_ all: [Row]) -> [String: String]? {
        for holder in all {
            let hasMore = truthy(holder["up_continue"]) || truthy(holder["upContinueFlag"]) || truthy(holder["has_more"])
            guard hasMore,
                  let cursor = text(holder, ["last_buffer", "lastBuffer"]),
                  !cursor.isEmpty else { continue }
            return ["last_buffer": cursor]
        }
        return nil
    }
}
