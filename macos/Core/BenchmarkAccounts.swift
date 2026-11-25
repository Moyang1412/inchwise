import Foundation

/// 对标账号: accounts that aren't yours, followed to see how your videos compare — their followers day by day and
/// their newest videos. Kept apart from your own accounts (they never count in 今天, the menu bar, the widget or 复盘).
/// State: `benchmarkAccounts` (who), `benchmarkSnapshots[id]` (followers per day), `benchmarkWorks[id]` (newest page).
struct BenchmarkAccount: Equatable {
    let id: String
    let platform: String
    /// The platform's own ID for the account (B站 UID, 抖音 sec_uid, 小红书 user_id, YouTube channel ID).
    let binding: String
    var name: String
    let url: String?
    let addedAt: Date

    var row: [String: Any] {
        var row: [String: Any] = ["id": id, "platform": platform, "binding": binding, "name": name, "addedAt": addedAt.ISO8601Format()]
        if let url { row["url"] = url }
        return row
    }

    init(id: String, platform: String, binding: String, name: String, url: String?, addedAt: Date) {
        (self.id, self.platform, self.binding, self.name, self.url, self.addedAt) = (id, platform, binding, name, url, addedAt)
    }

    init?(_ entry: Any) {
        guard let row = entry as? [String: Any], let id = row["id"] as? String, let platform = row["platform"] as? String,
              let binding = row["binding"] as? String, !binding.isEmpty else { return nil }
        self.init(id: id, platform: platform, binding: binding, name: row["name"] as? String ?? binding, url: row["url"] as? String,
                  addedAt: CachedFollowerWork.date(row["addedAt"]) ?? Date(timeIntervalSince1970: 0))
    }

    static let limit = 20
    static let snapshotsKept = 180
    static let worksKept = 30

    /// A homepage link (or a bare B站 UID) read without the network. nil: a short link or @handle that only TikHub
    /// can turn into an ID (one request).
    static func parse(_ input: String, platform: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func first(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
        switch platform {
        case "B站": return first(#"(?:(?:^|//)(?:www\.)?)space\.bilibili\.com/(\d+)(?:[/?#]|$)"#) ?? (text.allSatisfy(\.isNumber) && !text.isEmpty ? text : nil)
        case "抖音": return first(#"(?:(?:^|//)(?:www\.)?)douyin\.com/user/(MS4[A-Za-z0-9_\-]+)(?:[/?#]|$)"#) ?? (text.range(of: #"^MS4[A-Za-z0-9_\-]+$"#, options: .regularExpression) != nil ? text : nil)
        case "小红书": return first(#"(?:(?:^|//)(?:www\.)?)xiaohongshu\.com/user/profile/([0-9a-f]{24})(?:[/?#]|$)"#) ?? (text.range(of: #"^[0-9a-f]{24}$"#, options: .regularExpression) != nil ? text : nil)
        case "YouTube": return first(#"(?:(?:^|//)(?:www\.)?)youtube\.com/channel/(UC[A-Za-z0-9_\-]{22})(?:[/?#]|$)"#) ?? (text.range(of: #"^UC[A-Za-z0-9_\-]{22}$"#, options: .regularExpression) != nil ? text : nil)
        case "TikTok": return text.range(of: #"^MS4[A-Za-z0-9_\-]+$"#, options: .regularExpression) != nil ? text : nil
        default: return nil
        }
    }
}

/// One benchmark as shown: its newest followers, the change over a week, and its newest videos.
struct BenchmarkSummary: Equatable {
    let account: BenchmarkAccount
    let followers: Int?
    let weekDelta: Int?
    let works: [FollowerWork]
    let worksFetchedAt: Date?

    /// The median plays (赞 where plays are private) of its newest videos at least a day old.
    func medianCount(now: Date = Date()) -> Double? {
        let settled = works.filter { work in
            guard let published = work.publishedAt else { return false }
            return now.timeIntervalSince(published) >= 86_400
        }
        let hidden = PublishedWork.platformsWithoutPublicPlays.contains(account.platform)
        let values = settled.compactMap { (hidden ? $0.likes : $0.views).map(Double.init) }
        return values.count >= 3 ? WorkComparison.median(values) : nil
    }

    var basis: String { PublishedWork.platformsWithoutPublicPlays.contains(account.platform) ? "赞" : "播放" }
}

@MainActor
extension WorkspaceStore {
    func benchmarkAccounts(platform: String? = nil) -> [BenchmarkAccount] {
        let all = (rawState["benchmarkAccounts"] as? [Any] ?? []).compactMap(BenchmarkAccount.init)
        return platform.map { wanted in all.filter { PanelUI.displayPlatformName($0.platform) == PanelUI.displayPlatformName(wanted) } } ?? all
    }

    func benchmarkSummary(_ account: BenchmarkAccount, now: Date = Date()) -> BenchmarkSummary {
        let rows = (rawState["benchmarkSnapshots"] as? [String: Any])?[account.id] as? [[String: Any]] ?? []
        let points = rows.compactMap { row -> (String, Int)? in
            guard let day = row["day"] as? String, let followers = row["followers"] as? Int else { return nil }
            return (day, followers)
        }.sorted { $0.0 < $1.0 }
        let weekAgoDate = WeeklyReport.calendar.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86_400)
        let weekAgo = FollowerAPI.day(weekAgoDate)
        let latest = points.last
        let baseline = points.last { $0.0 <= weekAgo }
        let delta = latest.flatMap { last in baseline.flatMap { base in base.0 < last.0 ? last.1 - base.1 : nil } }
        let cache = (rawState["benchmarkWorks"] as? [String: Any])?[account.id] as? [String: Any]
        let works = (cache?["works"] as? [Any] ?? []).compactMap { CachedFollowerWork($0)?.work }
        return BenchmarkSummary(account: account, followers: latest?.1, weekDelta: delta, works: works,
                                worksFetchedAt: CachedFollowerWork.date(cache?["fetchedAt"]))
    }

    @discardableResult
    func addBenchmark(platform: String, binding: String, name: String, url: String?, now: Date = Date()) throws -> BenchmarkAccount {
        var all = benchmarkAccounts()
        if let existing = all.first(where: { $0.platform == platform && $0.binding == binding }) { return existing }
        guard all.count < BenchmarkAccount.limit else { throw IntegrationError.message("对标账号最多 \(BenchmarkAccount.limit) 个。") }
        let account = BenchmarkAccount(id: "bench_" + UUID().uuidString.lowercased().prefix(12), platform: platform, binding: binding,
                                       name: name.isEmpty ? binding : name, url: url,
                                       addedAt: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)))   // as stored: whole seconds
        all.append(account)
        try saveBenchmarkState { $0["benchmarkAccounts"] = all.map(\.row) }
        return account
    }

    func removeBenchmark(id: String) throws {
        try saveBenchmarkState { state in
            state["benchmarkAccounts"] = (state["benchmarkAccounts"] as? [Any] ?? []).compactMap(BenchmarkAccount.init)
                .filter { $0.id != id }.map(\.row)
            for key in ["benchmarkSnapshots", "benchmarkWorks"] {
                var map = state[key] as? [String: Any] ?? [:]
                map[id] = nil
                state[key] = map
            }
        }
    }

    /// What one refresh brought: followers (one count a day, the newest wins), the name if it changed, and the
    /// newest videos (replacing the last page).
    func recordBenchmark(id: String, followers: Int?, name: String?, works: [FollowerWork]?, at now: Date = Date()) throws {
        try saveBenchmarkState { state in
            if let name, !name.isEmpty {
                state["benchmarkAccounts"] = (state["benchmarkAccounts"] as? [Any] ?? []).compactMap(BenchmarkAccount.init)
                    .map { account -> [String: Any] in var copy = account; if copy.id == id { copy.name = name }; return copy.row }
            }
            if let followers {
                var map = state["benchmarkSnapshots"] as? [String: Any] ?? [:]
                let day = FollowerAPI.day(now)
                var rows = (map[id] as? [[String: Any]] ?? []).filter { $0["day"] as? String != day }
                rows.append(["day": day, "followers": followers, "at": now.ISO8601Format()])
                map[id] = Array(rows.suffix(BenchmarkAccount.snapshotsKept))
                state["benchmarkSnapshots"] = map
            }
            if let works {
                var map = state["benchmarkWorks"] as? [String: Any] ?? [:]
                let rows = works.prefix(BenchmarkAccount.worksKept).enumerated().map { index, work in
                    CachedFollowerWork(work: work, fetchedAt: now, previousValues: nil, pageIndex: index).stateRow
                }
                map[id] = ["fetchedAt": now.ISO8601Format(), "works": rows]
                state["benchmarkWorks"] = map
            }
        }
    }

    private func saveBenchmarkState(_ change: (inout [String: Any]) -> Void) throws {
        let before = rawState
        var state = rawState
        change(&state)
        rawState = state
        do {
            try persist(reason: "benchmarks")
        } catch {
            rawState = before
            reloadFromDiskAfterFailure()
            throw error
        }
        notify()
    }
}
