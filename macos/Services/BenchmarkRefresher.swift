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
            return await refresh(store: store, ids: ids, key: key, transport: IntegrationHTTP.production)
        } catch {
            return Outcome(summary: error.localizedDescription, updated: 0, failed: 0)
        }
    }

    static func refresh(store: WorkspaceStore, ids: [String]?, key: String, transport: @escaping IntegrationHTTP.Transport,
                        now: Date = Date()) async -> Outcome {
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
                let works = FollowerAPI.workStats(page, platform: account.platform, now: now)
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
    static func resolve(_ input: String, platform: String, store: WorkspaceStore) async throws -> (id: String, name: String) {
        guard store.integrationCredentials.usesKeychain else { throw IntegrationError.message("独立工作区不联网。") }
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true else {
            throw IntegrationError.message("没认出这个链接。请粘贴对方主页的完整链接。")
        }
        guard platform != "B站" else { throw IntegrationError.message("B站请粘贴 space.bilibili.com/数字 这样的主页链接，或直接填 UID。") }
        let key = try store.integrationCredentials.credential(for: .tikHub)
        let (id, name) = try await FollowerAPI.resolve(platform, url: url, key: key)
        return (id, name)
    }
}
