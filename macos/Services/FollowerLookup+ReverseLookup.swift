import Foundation

extension FollowerLookup {
    /// 3-in-1 account resolution for `AccountConnectSheet`:
    /// (1) single-video share link reverse lookup, (2) homepage URL / direct ID, (3) nickname / `@handle` search.
    static func resolveInput(
        platform: String,
        input: String,
        key: String,
        workspaceRoot: URL,
        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production
    ) async throws -> [FollowerCandidate] {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw IntegrationError.message("请输入主页链接、单条作品链接、账号 ID 或昵称。")
        }
        let spec = RequestContext(platform: platform, input: value, key: key, root: workspaceRoot, transport: transport)

        switch platform {
        case "视频号":
            return try await findWeChat(spec)
        case "B站":
            if bilibiliUID(in: value) != nil {
                return try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
            }
            if let link = try? TikHubClient.link(in: value), link.platform == .bilibili {
                return try await reverseLookupViaTikHub(link, key: key, transport: transport)
            }
            return try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
        case "抖音":
            if let candidate = douyinHomepageCandidate(in: value) {
                return [candidate]
            }
            if let link = try? TikHubClient.link(in: value), link.platform == .douyin {
                if link.url.host?.lowercased() == "v.douyin.com" {
                    do {
                        let direct = try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
                        if !direct.isEmpty { return direct }
                    } catch Failure.notFound, Failure.invalidLink, Failure.service {
                        // A v.douyin.com short link can point to a single video rather than a homepage.
                    }
                }
                return try await reverseLookupViaTikHub(link, key: key, transport: transport)
            }
            return try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
        case "小红书":
            if let userID = xiaohongshuHomepageUserID(in: value) {
                return try await spec.fetch("xiaohongshu/app_v2/get_user_info", type: .uid,
                                            query: [URLQueryItem(name: "user_id", value: userID)]) { payload in
                    let found = spec.candidates(payload)
                    if !found.isEmpty { return found }
                    let name = FollowerAPI.rows(payload).lazy.compactMap { FollowerAPI.text($0, ["nickname", "name"]) }.first
                    return name.map {
                        [FollowerCandidate(id: userID, name: $0, handle: userID,
                                           avatarURL: FollowerAPI.rows(payload).lazy.compactMap(FollowerAPI.avatar).first)]
                    } ?? []
                }
            }
            if let link = try? TikHubClient.link(in: value), link.platform == .xiaohongshu {
                do {
                    return try await reverseLookupViaTikHub(link, key: key, transport: transport)
                } catch {
                    if link.url.host?.lowercased().contains("xhslink") == true {
                        return try await resolveXHSUserShareLink(link.url, spec: spec)
                    }
                    throw error
                }
            }
            if let url = firstURL(in: value), url.host?.lowercased().contains("xhslink") == true {
                return try await resolveXHSUserShareLink(url, spec: spec)
            }
            return try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
        case "YouTube":
            if let videoURL = youtubeVideoURL(in: value) {
                return try await reverseLookupYouTubeVideo(videoURL, spec: spec)
            }
            if let channelID = youtubeChannelID(in: value) {
                return try await lookupYouTubeChannelByID(channelID, spec: spec)
            }
            if let channelURL = youtubeHandleHomepageURL(in: value) {
                return try await spec.fetch("youtube/web_v2/get_channel_id", type: .link,
                                            query: [URLQueryItem(name: "channel_url", value: channelURL)]) { payload in
                    let found = spec.candidates(payload)
                    if !found.isEmpty { return found }
                    for row in FollowerAPI.rows(payload) {
                        if let cid = FollowerAPI.text(row, ["channel_id", "channelId"]) {
                            let title = FollowerAPI.text(row, ["title", "name", "channel_name"]) ?? cid
                            return [FollowerCandidate(id: cid, name: title, handle: cid, avatarURL: FollowerAPI.avatar(row))]
                        }
                    }
                    return []
                }
            }
            return try await find(platform: platform, input: value, key: key, workspaceRoot: workspaceRoot, transport: transport)
        case "TikTok":
            return try await findTikTok(spec)
        default:
            throw IntegrationError.message("此平台暂不支持自动查找。")
        }
    }

    static func findWeChat(_ spec: RequestContext) async throws -> [FollowerCandidate] {
        let value = spec.input
        if FollowerAPI.isWeChatFinderUsername(value) {
            return try await spec.fetch(FollowerAPI.wechatProfile, type: .uid,
                                        body: ["username": value, "raw": false]) { payload in
                let found = FollowerAPI.wechatCandidates(payload)
                if !found.isEmpty { return found }
                let row = (payload as? FollowerAPI.Row) ?? [:]
                let name = FollowerAPI.text(row, ["nickname", "nickName", "name"]) ?? value
                let fans = try? FollowerAPI.followers(row, platform: "视频号")
                return [FollowerCandidate(id: value, name: name, handle: value,
                                           avatarURL: FollowerAPI.avatar(row), followers: fans)]
            }
        }
        if let link = try? TikHubClient.link(in: value), link.platform == .wechat {
            return try await reverseLookupViaTikHub(link, key: spec.key, transport: spec.transport)
        }
        if let channelID = wechatChannelID(in: value) {
            return try await spec.fetch(FollowerAPI.wechatChannelIDToUsername, type: .link,
                                        body: ["channel_id": channelID, "raw": false]) { payload in
                let found = FollowerAPI.wechatCandidates(payload)
                if !found.isEmpty { return found }
                for row in FollowerAPI.rows(payload) {
                    if let username = FollowerAPI.text(row, ["username", "userName"]),
                       FollowerAPI.isWeChatFinderUsername(username) {
                        let name = FollowerAPI.text(row, ["nickname", "nickName", "name"]) ?? username
                        return [FollowerCandidate(id: username, name: name, handle: username, avatarURL: FollowerAPI.avatar(row))]
                    }
                }
                return []
            }
        }
        if value.contains("://") {
            throw IntegrationError.message("没认出视频号链接。请粘贴微信视频号分享链接（https://weixin.qq.com/sph/...）或昵称。")
        }
        return try await spec.fetch(FollowerAPI.wechatSearch, type: .nickname,
                                    body: ["keyword": value, "business_type": "account", "raw": false]) { payload in
            Self.rankedExactFirst(FollowerAPI.wechatCandidates(payload), for: value)
        }
    }

    /// Enriches a candidate with live follower count and avatar URL when the search/reverse-lookup response omitted them.
    static func enrichCandidate(
        _ candidate: FollowerCandidate,
        platform: String,
        key: String,
        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production
    ) async -> FollowerCandidate {
        let profileURL = candidate.profileURL ?? canonicalProfileURL(platform: platform, id: candidate.id, handle: candidate.handle)
        if candidate.followers != nil && candidate.avatarURL != nil {
            return FollowerCandidate(id: candidate.id, name: candidate.name, handle: candidate.handle,
                                     avatarURL: candidate.avatarURL, followers: candidate.followers, profileURL: profileURL)
        }
        var followers = candidate.followers
        var avatar = candidate.avatarURL
        var name = candidate.name
        var handle = candidate.handle

        if let profile = try? await FollowerAPI.request(.profile, platform: platform, value: candidate.id, key: key, transport: transport) {
            if followers == nil {
                followers = try? FollowerAPI.followers(profile, platform: platform)
            }
            if let first = FollowerAPI.accountCandidates(profile, platform: platform).first(where: { $0.id == candidate.id })
                ?? FollowerAPI.accountCandidates(profile, platform: platform).first {
                if name == candidate.id || name.isEmpty { name = first.name }
                if handle == candidate.id && !first.handle.isEmpty { handle = first.handle }
                avatar = avatar ?? first.avatarURL
            }
            avatar = avatar ?? FollowerAPI.avatar(profile) ?? FollowerAPI.rows(profile).lazy.compactMap(FollowerAPI.avatar).first
        }
        if platform == "B站", avatar == nil {
            avatar = try? await FollowerAPI.bilibiliAvatar(uid: candidate.id, key: key, transport: transport)
        }
        return FollowerCandidate(
            id: candidate.id,
            name: name,
            handle: handle,
            avatarURL: avatar,
            followers: followers,
            profileURL: profileURL
        )
    }

    static func canonicalProfileURL(platform: String, id: String, handle: String) -> URL? {
        switch platform {
        case "B站":
            return URL(string: "https://space.bilibili.com/\(id)")
        case "小红书":
            return URL(string: "https://www.xiaohongshu.com/user/profile/\(id)")
        case "抖音":
            return URL(string: "https://www.douyin.com/user/\(id)")
        case "YouTube":
            if handle.hasPrefix("@") { return URL(string: "https://www.youtube.com/\(handle)") }
            return URL(string: "https://www.youtube.com/channel/\(id)")
        case "TikTok":
            let clean = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
            guard !clean.isEmpty, !clean.hasPrefix("MS4") else { return nil }
            return URL(string: "https://www.tiktok.com/@\(clean)")
        default:
            return nil
        }
    }

    // MARK: - Reverse Lookup Helpers

    static func reverseLookupViaTikHub(
        _ link: TikHubClient.Link,
        key: String,
        transport: @escaping IntegrationHTTP.Transport
    ) async throws -> [FollowerCandidate] {
        guard IntegrationCredentials.normalizedKey(key) != nil else { throw IntegrationError.missingKey(.tikHub) }
        let post = try await TikHubClient(key: key, transport: transport).post(link)
        let meta = post.metadata
        guard let authorID = meta.authorID?.trimmingCharacters(in: .whitespacesAndNewlines), !authorID.isEmpty else {
            throw IntegrationError.message("已解析到作品「\(post.title)」，但接口未返回作者主页 ID，请改用主页链接或昵称搜索。")
        }
        if link.platform == .wechat && !FollowerAPI.isWeChatFinderUsername(authorID) {
            throw IntegrationError.message("作品接口未返回视频号账号 ID（v2_...@finder），请尝试其他视频号分享链接或扫码登录视频号助手。")
        }
        let name = meta.authorName ?? post.author ?? authorID
        let handle = meta.authorHandle ?? authorID
        let platform = link.platform.rawValue
        return [FollowerCandidate(
            id: authorID,
            name: name,
            handle: handle,
            avatarURL: meta.authorAvatarURL,
            followers: nil,
            profileURL: canonicalProfileURL(platform: platform, id: authorID, handle: handle)
        )]
    }

    private static func reverseLookupYouTubeVideo(_ videoURL: String, spec: RequestContext) async throws -> [FollowerCandidate] {
        try await spec.fetch(FollowerAPI.youtubeVideoInfo, type: .videoLink,
                             query: [URLQueryItem(name: "video_url", value: videoURL),
                                     URLQueryItem(name: "need_format", value: "true")]) { payload in
            for row in FollowerAPI.rows(payload) {
                guard let cid = FollowerAPI.text(row, ["channel_id", "channelId"]), !cid.isEmpty else { continue }
                let name = FollowerAPI.text(row, ["channel_name", "author", "channel_title", "name"]) ?? cid
                let handle = FollowerAPI.text(row, ["channel_handle", "handle"]) ?? cid
                let fans = ["channel_follower_count", "subscriber_count", "follower_count"]
                    .lazy.compactMap { FollowerAPI.workCount(row[$0]) }.first
                let profileURL = FollowerAPI.text(row, ["channel_url"]).flatMap(integrationWebURL)
                    ?? canonicalProfileURL(platform: "YouTube", id: cid, handle: handle)
                return [FollowerCandidate(id: cid, name: name, handle: handle,
                                           avatarURL: FollowerAPI.avatar(row), followers: fans, profileURL: profileURL)]
            }
            return []
        }
    }

    private static func lookupYouTubeChannelByID(_ channelID: String, spec: RequestContext) async throws -> [FollowerCandidate] {
        do {
            return try await spec.fetch("youtube/web_v2/get_channel_description", type: .uid,
                                        query: [URLQueryItem(name: "channel_id", value: channelID),
                                                URLQueryItem(name: "need_format", value: "true")]) { payload in
                let found = spec.candidates(payload)
                if !found.isEmpty { return found }
                for row in FollowerAPI.rows(payload) {
                    let title = FollowerAPI.text(row, ["title", "name", "channel_name", "author"])
                    let fans = try? FollowerAPI.followers(row, platform: "YouTube")
                    if title != nil || fans != nil {
                        return [FollowerCandidate(id: channelID, name: title ?? channelID, handle: channelID,
                                                   avatarURL: FollowerAPI.avatar(row), followers: fans,
                                                   profileURL: canonicalProfileURL(platform: "YouTube", id: channelID, handle: channelID))]
                    }
                }
                return []
            }
        } catch Failure.notFound {
            return [FollowerCandidate(id: channelID, name: channelID, handle: channelID,
                                      profileURL: canonicalProfileURL(platform: "YouTube", id: channelID, handle: channelID))]
        }
    }

    private static func resolveXHSUserShareLink(_ url: URL, spec: RequestContext) async throws -> [FollowerCandidate] {
        try await spec.fetch("xiaohongshu/app_v2/get_user_info", type: .link,
                             query: [URLQueryItem(name: "share_text", value: url.absoluteString)]) { payload in
            let found = spec.candidates(payload)
            if !found.isEmpty { return found }
            for row in FollowerAPI.rows(payload) {
                if let uid = FollowerAPI.text(row, ["user_id", "userid"]) {
                    let name = FollowerAPI.text(row, ["nickname", "name"]) ?? uid
                    return [FollowerCandidate(id: uid, name: name, handle: uid, avatarURL: FollowerAPI.avatar(row))]
                }
            }
            return []
        }
    }

    // MARK: - Link Pattern Recognizers

    static func firstURL(in value: String) -> URL? {
        guard let range = value.range(of: #"https?://[^\s<>\x{3000}-\x{303F}，。！？；：“”‘’「」『』【】《》()（）\[\]"]+"#,
                                      options: [.regularExpression, .caseInsensitive]) else { return nil }
        let raw = String(value[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}\"'"))
        return integrationWebURL(raw)
    }

    static func xiaohongshuHomepageUserID(in value: String) -> String? {
        guard let url = firstURL(in: value), let host = url.host?.lowercased(),
              host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 3, parts[0] == "user", parts[1] == "profile" else { return nil }
        let id = parts[2]
        return id.range(of: #"^[0-9a-fA-F]{12,32}$"#, options: .regularExpression) != nil ? id : nil
    }

    static func wechatChannelID(in value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^sph[A-Za-z0-9_-]{6,64}$"#, options: .regularExpression) != nil {
            return trimmed
        }
        return nil
    }

    static func youtubeVideoURL(in value: String) -> String? {
        guard let url = firstURL(in: value), let host = url.host?.lowercased() else { return nil }
        let path = url.path
        if host == "youtu.be", path.count > 1 { return url.absoluteString }
        if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            if path.hasPrefix("/watch"), url.query?.contains("v=") == true { return url.absoluteString }
            if path.hasPrefix("/shorts/") || path.hasPrefix("/live/") { return url.absoluteString }
        }
        return nil
    }

    static func youtubeChannelID(in value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^UC[A-Za-z0-9_-]{20,30}$"#, options: .regularExpression) != nil {
            return trimmed
        }
        guard let url = firstURL(in: value), let host = url.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 2, parts[0] == "channel", parts[1].hasPrefix("UC") { return parts[1] }
        return nil
    }

    static func youtubeHandleHomepageURL(in value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@"), trimmed.count > 1, !trimmed.contains(where: \.isWhitespace) {
            return "https://www.youtube.com/\(trimmed)"
        }
        guard let url = firstURL(in: value), let host = url.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if let first = parts.first, first.hasPrefix("@") {
            return "https://www.youtube.com/\(first)"
        }
        return nil
    }
}
