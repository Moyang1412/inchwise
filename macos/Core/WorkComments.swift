import Foundation

/// One comment as the browser helper read it from the platform: who, when, what, and its 楼中楼.
struct WorkComment: Decodable, Equatable {
    let id: String
    let author: String
    let text: String
    let time: Date?
    /// YouTube says only 「2周前」: `time` is that far back from the pull, not the minute it was posted.
    let timeApproximate: Bool?
    let timeText: String?
    let likes: Int?
    let ip: String?
    let replyTotal: Int?
    let replies: [WorkComment]?
}

/// A work's comments as the last pull saved them (`comments/<account>/<work>.json` in 积微's folder).
struct WorkCommentFile: Decodable, Equatable {
    let platform: String
    let accountId: String
    let workId: String
    let fetchedAt: Date
    let total: Int?
    let truncated: Bool
    let closed: Bool?
    let comments: [WorkComment]

    var replyCount: Int { comments.reduce(0) { $0 + ($1.replies?.count ?? 0) } }
}

enum WorkComments {
    /// The platforms the browser helper can read comments on, as 积微 names them, and its own names for them.
    static let sidecarSlugs = ["B站": "bilibili", "抖音": "douyin", "小红书": "xhs", "YouTube": "youtube"]

    static func slug(for platform: String) -> String? { sidecarSlugs[PanelUI.displayPlatformName(platform)] }

    /// The same file name the sidecar writes (`comments.mjs` safeName), never 「.」 or 「..」.
    static func safeName(_ text: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")
        let mapped = String(text.map { allowed.contains($0) ? $0 : "_" }.prefix(120))
        if mapped.isEmpty { return "_" }
        // 「.」 and 「..」 would point outside the comments folder.
        return mapped.allSatisfy { $0 == "." } ? String(repeating: "_", count: mapped.count) : mapped
    }

    static func fileURL(root: URL, accountID: String, workID: String) -> URL {
        root.appendingPathComponent("comments", isDirectory: true)
            .appendingPathComponent(safeName(accountID), isDirectory: true)
            .appendingPathComponent(safeName(workID) + ".json")
    }

    static func load(root: URL, accountID: String, workID: String) -> WorkCommentFile? {
        loadStamped(root: root, accountID: accountID, workID: workID)?.file
    }

    /// The file and when it last changed. 复盘 redraws a work's page often (a note saved, a cover landed): the same file
    /// is decoded once, until it is pulled again.
    static func loadStamped(root: URL, accountID: String, workID: String) -> (file: WorkCommentFile, stamp: String)? {
        let url = fileURL(root: root, accountID: accountID, workID: workID)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate else { return nil }
        let stamp = "\(modified.timeIntervalSince1970)|\(values.fileSize ?? -1)"
        loadLock.lock()
        let hit = loaded[url.path]
        loadLock.unlock()
        if let hit, hit.stamp == stamp { return (hit.file, stamp) }
        guard let data = try? Data(contentsOf: url), let file = decode(data) else { return nil }
        loadLock.lock()
        if loaded.count > 24 { loaded.removeAll() }
        loaded[url.path] = (stamp, file)
        loadLock.unlock()
        return (file, stamp)
    }
    nonisolated(unsafe) private static var loaded: [String: (stamp: String, file: WorkCommentFile)] = [:]
    private static let loadLock = NSLock()

    static func decode(_ data: Data) -> WorkCommentFile? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { container in
            let text = try container.singleValueContainer().decode(String.self)
            if let date = isoFractional.date(from: text) ?? isoPlain.date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: "bad date \(text)"))
        }
        return try? decoder.decode(WorkCommentFile.self, from: data)
    }

    /// Most-liked first (what the audience agreed with), then newest.
    static func ordered(_ comments: [WorkComment]) -> [WorkComment] {
        comments.sorted { a, b in
            let (la, lb) = (a.likes ?? 0, b.likes ?? 0)
            if la != lb { return la > lb }
            return (a.time ?? .distantPast) > (b.time ?? .distantPast)
        }
    }

    /// What one `hub comments` run did, in words, for the work or brand it was run for.
    static func summary(from output: String) -> String? {
        guard let start = output.range(of: "{")?.lowerBound,
              let data = String(output[start...]).data(using: .utf8),
              let byBrand = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var files = 0, comments = 0, truncated = 0
        var problems: [String] = []
        for key in byBrand.keys.sorted() {
            guard let result = byBrand[key] as? [String: Any] else { continue }
            let brand = result["accountBrand"] as? String ?? key
            if result["noAccounts"] as? Bool == true {
                problems.append("\(brand)：积微里没有能拉评论的平台账号（B站、抖音、小红书、YouTube）")
                continue
            }
            let platforms = result["platforms"] as? [String: Any] ?? [:]
            for slug in platforms.keys.sorted() {
                guard let item = platforms[slug] as? [String: Any] else { continue }
                files += item["files"] as? Int ?? 0
                comments += item["comments"] as? Int ?? 0
                truncated += item["truncated"] as? Int ?? 0
                let name = SidecarCollectReport.platformNames[slug] ?? slug
                for error in (item["errors"] as? [String] ?? []).prefix(3) { problems.append("\(name) · \(error)") }
            }
        }
        var lines = [files == 0 ? "没有拉到评论。" : "拉到 \(files) 条作品的 \(comments) 条评论（含楼中楼）。"]
        if truncated > 0 { lines.append("\(truncated) 条作品评论太多，只拉了最新的一部分。") }
        lines += problems.prefix(6)
        return lines.joined(separator: "\n")
    }

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let isoPlain = ISO8601DateFormatter()
}
