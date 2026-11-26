import Foundation

/// Fetches 对标账号: per account one profile request (followers, name) and one works request (its newest page) —
/// two TikHub requests each, through the same monthly budget as everything else.
@MainActor
enum BenchmarkRefresher {
    static let requestsPerAccount = 2
    private(set) static var running = false

    struct Outcome: Equatable {
        var summary: String
        var updated: Int
        var failed: Int
    }

    static func refresh(store: WorkspaceStore, ids: [String]? = nil) async -> Outcome {
        guard store.integrationCredentials.usesKeychain else {
            return Outcome(summary: "独立工作区不联网。", updated: 0, failed: 0)
        }
        do {
            let key = try store.integrationCredentials.credential(for: .tikHub)
            return await refresh(store: store, ids: ids, key: key,
                                 transport: IntegrationHTTP.production,
                                 youtubeRSSTransport: IntegrationHTTP.production)
        } catch {
            return Outcome(summary: error.localizedDescription, updated: 0, failed: 0)
        }
    }

    static func refresh(store: WorkspaceStore, ids: [String]?, key: String, transport: @escaping IntegrationHTTP.Transport,
                        now: Date = Date(),
                        youtubeRSSTransport: IntegrationHTTP.Transport? = nil) async -> Outcome {
        let accounts = store.benchmarkAccounts().filter { ids?.contains($0.id) ?? true }
        guard !accounts.isEmpty else { return Outcome(summary: "没有对标账号。", updated: 0, failed: 0) }
        guard !running else { return Outcome(summary: "对标账号正在刷新。", updated: 0, failed: 0) }
        running = true
        defer { running = false }
        var updated = 0
        var problems: [String] = []
        for account in accounts {
            do {
                var followers: Int?
                var name: String?
                do {
                    let profile = try await FollowerAPI.request(.profile, platform: account.platform, value: account.binding, key: key, transport: transport)
                    followers = try FollowerAPI.followers(profile, platform: account.platform)
                    name = FollowerAPI.rows(profile).lazy.compactMap { FollowerAPI.text($0, ["nickname", "uname", "name", "title"]) }.first
                }
                let page = try await FollowerAPI.request(.works, platform: account.platform, value: account.binding, key: key, transport: transport)
                var works = FollowerAPI.workStats(page, platform: account.platform, now: now)
                if account.platform == "YouTube" {
                    let shortsWorks: [FollowerWork]
                    if let shortsPage = try? await FollowerAPI.request(.shorts, platform: account.platform, value: account.binding, key: key, transport: transport) {
                        shortsWorks = FollowerAPI.workStats(shortsPage, platform: account.platform, now: now)
                    } else {
                        shortsWorks = []
                    }
                    let rssWorks: [FollowerWork]
                    if let rssTransport = youtubeRSSTransport {
                        rssWorks = await FollowerAPI.fetchYouTubeRSSWorks(channelID: account.binding, transport: rssTransport)
                    } else {
                        rssWorks = []
                    }
                    works = FollowerAPI.mergeYouTubeWorks(videos: works, shorts: shortsWorks, rss: rssWorks)
                }
                if name == nil { name = FollowerAPI.rows(page).lazy.compactMap { FollowerAPI.text($0, ["author", "nickname"]) }.first }
                try store.recordBenchmark(id: account.id, followers: followers, name: name, works: works, at: now)
                updated += 1
            } catch is CancellationError {
                break
            } catch {
                problems.append("\(account.name)：\(error.localizedDescription)")
            }
        }
        var summary = updated > 0 ? "已刷新 \(updated) 个对标账号" : "对标账号没有刷新成功"
        if let first = problems.first { summary += problems.count == 1 ? "；\(first)" : "；\(problems.count) 个失败，\(first)" }
        return Outcome(summary: summary, updated: updated, failed: problems.count)
    }

    /// Turns a link only TikHub can read (短链接, @handle) into the account's ID: one request.
    static func resolve(_ input: String, platform: String, store: WorkspaceStore,
                        keyOverride: String? = nil,
                        transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production) async throws -> (id: String, name: String) {
        if keyOverride == nil {
            guard store.integrationCredentials.usesKeychain else { throw IntegrationError.message("独立工作区不联网。") }
        }
        guard platform != "B站" else { throw IntegrationError.message("B站请粘贴 space.bilibili.com/数字 这样的主页链接，或直接填 UID。") }
        let key = try keyOverride ?? store.integrationCredentials.credential(for: .tikHub)
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if platform == "TikTok" {
            if let url = URL(string: trimmed), url.scheme?.hasPrefix("http") == true {
                return try await FollowerAPI.resolve(platform, url: url, key: key, transport: transport)
            }
            if trimmed.hasPrefix("MS4") && trimmed.range(of: #"^MS4[A-Za-z0-9_\-]{8,}$"#, options: .regularExpression) != nil {
                return try await FollowerAPI.tiktokResolveProfile(value: trimmed, key: key, transport: transport)
            }
            let handle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
            if FollowerAPI.isTikTokHandle(handle),
               let url = URL(string: "https://www.tiktok.com/@\(handle)") {
                return try await FollowerAPI.resolve(platform, url: url, key: key, transport: transport)
            }
            let candidates = try await FollowerLookup.resolveInput(platform: platform, input: trimmed, key: key, workspaceRoot: store.appRoot, transport: transport)
            guard let first = candidates.first else { throw IntegrationError.message("没找到对应的 TikTok 账号。") }
            return (first.id, first.name)
        }
        if platform == "YouTube" && trimmed.hasPrefix("@") {
            guard trimmed.range(of: #"^@[A-Za-z0-9_.\-]{1,64}$"#, options: .regularExpression) != nil,
                  let handleURLString = FollowerLookup.youtubeHandleHomepageURL(in: trimmed),
                  let handleURL = URL(string: handleURLString) else {
                throw IntegrationError.message("没认出这个 YouTube @handle。请填写如 @mkbhd，或粘贴完整主页链接。")
            }
            return try await FollowerAPI.resolve(platform, url: handleURL, key: key, transport: transport)
        }
        guard let url = URL(string: trimmed), url.scheme?.hasPrefix("http") == true else {
            throw IntegrationError.message("没认出这个链接。请粘贴对方主页的完整链接。")
        }
        let (id, name) = try await FollowerAPI.resolve(platform, url: url, key: key, transport: transport)
        return (id, name)
    }
}
