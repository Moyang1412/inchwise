import Foundation

extension FollowerAPI {
    static let tiktokSearch = "tiktok/app/v3/fetch_user_search_result"
    static let tiktokProfile = "tiktok/web/fetch_user_profile"
    static let tiktokVideos = "tiktok/app/v3/fetch_user_post_videos"

    static func tiktokRequestQuery(operation: Operation, value: String, page: [String: String]) -> [String: String] {
        var params: [String: String]
        switch operation {
        case .search:
            params = [
                "keyword": value,
                "offset": page["offset"] ?? "0",
                "count": page["count"] ?? "20",
            ]
        case .profile:
            if value.hasPrefix("MS4") {
                params = ["secUid": value]
            } else {
                let handle = value.hasPrefix("@") ? String(value.dropFirst()) : value
                params = ["uniqueId": handle]
            }
        case .works, .shorts:
            let field = value.hasPrefix("MS4") ? "sec_user_id" : "unique_id"
            let normalized = value.hasPrefix("@") ? String(value.dropFirst()) : value
            params = [
                field: normalized,
                "max_cursor": "0",
                "count": "20",
            ]
        }
        params.merge(page) { $1 }
        return params
    }

    static func tiktokCandidateRows(_ row: Row, idKeys: [String]) -> [Row] {
        var variants: [Row] = []
        if let user = row["user"] as? Row {
            var merged = row.merging(user) { _, inner in inner }
            if let stats = row["stats"] as? Row {
                merged = merged.merging(stats) { current, incoming in current is NSNull ? incoming : current }
                for (k, v) in stats where merged[k] == nil { merged[k] = v }
            }
            if let statsV2 = row["statsV2"] as? Row {
                for (k, v) in statsV2 where merged[k] == nil { merged[k] = v }
            }
            variants.append(merged)
        }
        if let userInfo = row["user_info"] as? Row {
            variants.append(row.merging(userInfo) { _, inner in inner })
        }
        if variants.isEmpty {
            return [row]
        }
        let outerID = text(row, idKeys)
        let filtered = variants.filter { variant in
            guard let outerID, let childID = text(variant, idKeys) else { return true }
            return outerID == childID
        }
        return filtered + [row]
    }

    static func tiktokWorkCover(_ row: Row) -> URL? {
        let video = row["video"] as? Row
        let imagePost = row["image_post_info"] as? Row
        return [
            video?["cover"],
            video?["origin_cover"],
            video?["cover_original_scale"],
            video?["dynamic_cover"],
            video?["ai_dynamic_cover"],
            video?["animated_cover"],
            video?["big_thumbs"],
            imagePost?["image_post_cover"],
            imagePost?["images"],
            row["cover"],
            row["cover_url"],
            row["coverUrl"],
        ]
            .lazy
            .compactMap { imageFromWorkValue($0) }
            .first
    }

    static func tiktokWorkShareURL(content: Row, item: Row, id: String) -> String? {
        let author = (content["author"] as? Row) ?? (item["author"] as? Row)
        guard let handle = author.flatMap({ text($0, ["unique_id", "uniqueId"]) })?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !handle.isEmpty else {
            return nil
        }
        let clean = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        return "https://www.tiktok.com/@\(clean)/video/\(id)"
    }

    static func tiktokNextWorksPage(_ all: [Row]) -> [String: String]? {
        guard let holder = all.first(where: { $0["max_cursor"] != nil }), truthy(holder["has_more"]),
              let cursor = text(holder, ["max_cursor"]), cursor != "0" else { return nil }
        return ["max_cursor": cursor]
    }

    static func isTikTokHandle(_ value: String) -> Bool {
        guard value.range(of: #"^(?=.*[A-Za-z0-9])[A-Za-z0-9_.]{2,32}$"#, options: .regularExpression) != nil else {
            return false
        }
        return !(value.hasPrefix("MS4") && value.count > 24)
    }

    static func tiktokHomepageHandle(in value: String) -> String? {
        guard let range = value.range(of: #"https?://[^\s<>\x{3000}-\x{303F}，。！？；：“”‘’「」『』【】《》()（）\[\]"]+"#,
                                      options: [.regularExpression, .caseInsensitive]) else { return nil }
        let raw = String(value[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}\"'"))
        guard let url = integrationWebURL(raw),
              let host = url.host?.lowercased(),
              host == "tiktok.com" || host.hasSuffix(".tiktok.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1, parts[0].hasPrefix("@") else { return nil }
        let handle = String(parts[0].dropFirst())
        guard isTikTokHandle(handle) else { return nil }
        return handle
    }

    static func tiktokResolveProfile(value: String, key: String,
                                     transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> (String, String) {
        let row = try await request(.profile, platform: "TikTok", value: value, key: key, transport: transport)
        if let candidate = accountCandidates(row, platform: "TikTok").first {
            return (candidate.id, candidate.name)
        }
        for item in rows(row) {
            if let id = text(item, ["secUid", "sec_uid", "sec_user_id"]), !id.isEmpty {
                let name = text(item, ["nickname", "uniqueId", "unique_id", "name"]) ?? id
                return (id, name)
            }
        }
        throw IntegrationError.malformed(.tikHub)
    }

    static func tiktokResolve(url: URL, key: String,
                              transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> (String, String) {
        if let handle = tiktokHomepageHandle(in: url.absoluteString) {
            return try await tiktokResolveProfile(value: handle, key: key, transport: transport)
        }
        if let link = try? TikHubClient.link(in: url.absoluteString), link.platform == .tiktok {
            let post = try await TikHubClient(key: key, transport: transport).post(link)
            guard let id = post.metadata.authorID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                throw IntegrationError.malformed(.tikHub)
            }
            let name = post.metadata.authorName ?? post.author ?? post.metadata.authorHandle ?? id
            return (id, name)
        }
        throw IntegrationError.malformed(.tikHub)
    }
}
