import Foundation

extension FollowerLookup {
    static func findTikTok(_ spec: RequestContext) async throws -> [FollowerCandidate] {
        let value = spec.input

        // 1. Video / short link reverse lookup (vm.tiktok.com, vt.tiktok.com, tiktok.com/t/..., tiktok.com/@.../video/..., tiktok.com/video/...)
        if let link = try? TikHubClient.link(in: value), link.platform == .tiktok {
            do {
                return try await reverseLookupViaTikHub(link, key: spec.key, transport: spec.transport)
            } catch IntegrationError.message(let msg) where msg.contains("TikHub 未返回可读") {
                let host = link.url.host?.lowercased() ?? ""
                let isShort = ["vm.tiktok.com", "vt.tiktok.com"].contains(host) || link.url.path.lowercased().hasPrefix("/t/")
                if isShort {
                    throw IntegrationError.message("未能从该短链读取视频或作者；若这是主页短链，请改用 @handle 或完整主页链接（tiktok.com/@...）。")
                }
                throw IntegrationError.message(msg)
            }
        }

        // 2. Homepage URL: https://www.tiktok.com/@handle
        if let handle = FollowerAPI.tiktokHomepageHandle(in: value) {
            return try await fetchTikTokProfile(query: [URLQueryItem(name: "uniqueId", value: handle)],
                                                fallbackHandle: handle, type: .link, spec: spec)
        }

        // 3. Direct secUid (MS4...)
        if value.hasPrefix("MS4") && isSecID(value) {
            return try await fetchTikTokProfile(query: [URLQueryItem(name: "secUid", value: value)],
                                                fallbackHandle: nil, type: .uid, spec: spec)
        }

        if value.contains("://") {
            throw IntegrationError.message("没认出 TikTok 链接。请粘贴 tiktok.com/@... 主页链接、vm.tiktok.com / vt.tiktok.com 视频链接，或直接输入 @handle / 昵称。")
        }

        // 4. @handle or ASCII handle-shaped input -> uniqueId profile first, fallback to keyword search
        let trimmedHandle = value.hasPrefix("@") ? String(value.dropFirst()) : value
        let isHandleShaped = FollowerAPI.isTikTokHandle(trimmedHandle)
        if isHandleShaped {
            do {
                let found = try await fetchTikTokProfile(query: [URLQueryItem(name: "uniqueId", value: trimmedHandle)],
                                                         fallbackHandle: trimmedHandle, type: .uniqueID, spec: spec)
                if !found.isEmpty { return found }
            } catch Failure.notFound, Failure.service {
                // Fall back to user search below when uniqueId misses or times out.
            }
        }

        // 5. Keyword / nickname search
        let keyword = isHandleShaped ? trimmedHandle : value
        let searchQuery = [
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "count", value: "20"),
        ]
        return try await spec.fetch(FollowerAPI.tiktokSearch, type: .nickname, query: searchQuery) { payload in
            let candidates = spec.candidates(payload).map { candidate in
                let url = candidate.profileURL ?? canonicalProfileURL(platform: "TikTok", id: candidate.id, handle: candidate.handle)
                return FollowerCandidate(id: candidate.id, name: candidate.name, handle: candidate.handle,
                                         avatarURL: candidate.avatarURL, followers: candidate.followers, profileURL: url)
            }
            return Self.rankedExactFirst(candidates, for: keyword)
        }
    }

    private static func fetchTikTokProfile(
        query: [URLQueryItem],
        fallbackHandle: String?,
        type: InputType,
        spec: RequestContext
    ) async throws -> [FollowerCandidate] {
        try await spec.fetch(FollowerAPI.tiktokProfile, type: type, query: query) { payload in
            let found = spec.candidates(payload).map { candidate in
                let url = candidate.profileURL ?? canonicalProfileURL(platform: "TikTok", id: candidate.id, handle: candidate.handle)
                return FollowerCandidate(id: candidate.id, name: candidate.name, handle: candidate.handle,
                                         avatarURL: candidate.avatarURL, followers: candidate.followers, profileURL: url)
            }
            if !found.isEmpty { return Array(found.prefix(1)) }
            for row in FollowerAPI.rows(payload) {
                if let secUid = FollowerAPI.text(row, ["secUid", "sec_uid", "sec_user_id"]), !secUid.isEmpty {
                    let handle = FollowerAPI.text(row, ["uniqueId", "unique_id"]) ?? fallbackHandle ?? secUid
                    let name = FollowerAPI.text(row, ["nickname", "name"]) ?? handle
                    let fans = (payload as? FollowerAPI.Row).flatMap { try? FollowerAPI.followers($0, platform: "TikTok") }
                        ?? (try? FollowerAPI.followers(row, platform: "TikTok"))
                    return [FollowerCandidate(
                        id: secUid,
                        name: name,
                        handle: handle,
                        avatarURL: FollowerAPI.avatar(row),
                        followers: fans,
                        profileURL: canonicalProfileURL(platform: "TikTok", id: secUid, handle: handle)
                    )]
                }
            }
            return []
        }
    }
}
