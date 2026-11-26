import Foundation

@MainActor
enum AccountWorksRefresher {
    /// What a refresh said, and whether it got anywhere: 每天自动刷新 tries again later when it didn't.
    struct Outcome: Equatable {
        var summary: String
        /// At least one account's works came in, or there was nothing to refresh.
        var settled: Bool
    }

    static func refresh(store: WorkspaceStore, accountIDs: [String]) async -> String {
        await run(store: store, accountIDs: accountIDs).summary
    }

    static func run(store: WorkspaceStore, accountIDs: [String]) async -> Outcome {
        do {
            let key = try store.integrationCredentials.credential(for: .tikHub)
            return await run(store: store, accountIDs: accountIDs, key: key,
                             transport: IntegrationHTTP.production,
                             youtubeRSSTransport: IntegrationHTTP.production)
        } catch {
            return Outcome(summary: error.localizedDescription, settled: false)
        }
    }

    static func refresh(store: WorkspaceStore, accountIDs: [String], key: String,
                        transport: @escaping IntegrationHTTP.Transport, observedAt: Date = Date(),
                        youtubeRSSTransport: IntegrationHTTP.Transport? = nil) async -> String {
        await run(store: store, accountIDs: accountIDs, key: key, transport: transport,
                  observedAt: observedAt, youtubeRSSTransport: youtubeRSSTransport).summary
    }

    static func run(store: WorkspaceStore, accountIDs: [String], key: String,
                    transport: @escaping IntegrationHTTP.Transport, observedAt: Date = Date(),
                    youtubeRSSTransport: IntegrationHTTP.Transport? = nil) async -> Outcome {
        var seen = Set<String>()
        let eligible = accountIDs.filter { accountID in
            guard seen.insert(accountID).inserted, let account = store.account(byID: accountID) else { return false }
            return account.enabled && FollowerRefreshCoordinator.binding(for: account, in: store) != nil
        }
        guard !eligible.isEmpty else { return Outcome(summary: "没有可刷新的已绑定账号。", settled: true) }
        let ids = eligible.filter { !store.refreshingWorkAccounts.contains($0) }
        guard !ids.isEmpty else { return Outcome(summary: "账号作品正在刷新。", settled: false) }
        store.refreshingWorkAccounts.formUnion(ids)
        defer { store.refreshingWorkAccounts.subtract(ids) }
        let stateID = store.snapshot.stateID
        var changed = false
        var partial: [String] = []
        defer { if changed { store.notify() } }
        do {
            let report = try await AccountRefreshReport<FollowerWorksSyncReport>.collect(ids, budget: IntegrationLimits.worksBatch,
                                                                                       acceptLate: true) { accountID in
                guard let account = store.account(byID: accountID), account.enabled,
                      let binding = FollowerRefreshCoordinator.binding(for: account, in: store) else {
                    throw IntegrationError.message("账号绑定已变化，请重新刷新。")
                }
                @MainActor func stillCurrent() -> Bool {
                    guard store.snapshot.stateID == stateID, let current = store.account(byID: accountID) else { return false }
                    return current.enabled && current.platform == account.platform
                        && FollowerRefreshCoordinator.binding(for: current, in: store) == binding
                }
                // Each list catches up from its newest page and fills in older pages until its history is complete
                // (see FollowerAPI.fetchWorksList).
                let videos = try await FollowerAPI.fetchWorksList(platform: account.platform, value: binding, key: key,
                                                                  state: store.followerWorksList(accountID: accountID, binding: binding),
                                                                  keep: WorkspaceStore.followerWorksKept, now: observedAt, transport: transport)
                // YouTube keeps Shorts in their own list. It failing keeps the videos and says so; a list that failed
                // or came back unreadable waits a day before the next try.
                var shorts: FollowerAPI.WorksListFetch?
                var shortsState = store.followerWorksList(accountID: accountID, list: Self.shortsList, binding: binding)
                if account.platform == "YouTube", shortsState.retryAfter.map({ $0 <= observedAt }) ?? true {
                    do {
                        shorts = try await FollowerAPI.fetchWorksList(.shorts, platform: account.platform, value: binding, key: key,
                                                                      state: shortsState, keep: WorkspaceStore.followerWorksKept,
                                                                      now: observedAt, transport: transport)
                        if let fetched = shorts { shortsState = fetched.state }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        shortsState.retryAfter = observedAt.addingTimeInterval(86_400)
                        partial.append("YouTube Shorts 这次没取到（\(error.localizedDescription)），视频已更新，明天再试")
                        store.appendDiagnostic("works", ["platform": "YouTube", "account": accountID, "list": "shorts",
                                                         "failure": error.localizedDescription])
                    }
                }
                var rssWorks: [FollowerWork] = []
                if account.platform == "YouTube", let rssTransport = youtubeRSSTransport {
                    rssWorks = await FollowerAPI.fetchYouTubeRSSWorks(channelID: binding, transport: rssTransport)
                }
                try Task.checkCancellation()
                guard stillCurrent() else { throw IntegrationError.message("账号绑定已变化，请重新刷新。") }
                // Videos and Shorts in one newest-first list (undated works after the dated ones).
                let works: [FollowerWork]
                if account.platform == "YouTube" {
                    works = FollowerAPI.mergeYouTubeWorks(videos: videos.works, shorts: shorts?.works ?? [], rss: rssWorks)
                } else {
                    var taken = Set<String>()
                    works = (videos.works + (shorts?.works ?? [])).filter { taken.insert($0.id).inserted }
                        .enumerated().sorted { a, b in
                            switch (a.element.publishedAt, b.element.publishedAt) {
                            case let (x?, y?) where x != y: return x > y
                            case (.some, nil): return true
                            case (nil, .some): return false
                            default: return a.offset < b.offset
                            }
                        }.map(\.element)
                }
                var lists = ["": videos.state]
                if account.platform == "YouTube" { lists[Self.shortsList] = shortsState }
                let report: FollowerWorksSyncReport
                if works.isEmpty {
                    store.recordFollowerWorksLists(accountID: accountID, lists)
                    throw IntegrationError.message("没有返回可显示的作品，保留上次结果。")
                } else {
                    report = try store.recordFollowerWorks(accountID: accountID, platform: account.platform, works: works,
                                                           observedAt: observedAt, lists: lists)
                }
                for (label, fetched) in [(account.platform + "作品", Optional(videos)), ("YouTube Shorts", shorts)] {
                    guard let fetched, let stopped = fetched.stopped else { continue }
                    partial.append("\(label)取到第 \(fetched.pages) 页停下（\(stopped)），下次刷新接着取")
                }
                // logs/works.jsonl: how many came in per list and with a cover; a list's first page shape when it
                // gave nothing, had no covers, or a first read found no next page (to read the cursor's name off it).
                let covered = works.filter { $0.coverURL != nil }.count
                var entry: [String: Any] = ["platform": account.platform, "account": accountID, "parsed": videos.works.count,
                                             "withCover": covered, "pages": videos.pages, "complete": videos.state.complete]
                if videos.works.isEmpty || covered == 0 || (videos.pages == 1 && !videos.state.complete) {
                    entry["structure"] = FollowerAPI.structureSample(videos.first)
                }
                if covered == 0 {
                    entry["imagePaths"] = Array(FollowerAPI.imageKeyPaths(videos.first).prefix(80))
                }
                if let shorts {
                    entry["shorts"] = shorts.works.count
                    entry["shortsPages"] = shorts.pages
                    if shorts.works.isEmpty || shorts.pages == 1 { entry["shortsStructure"] = FollowerAPI.structureSample(shorts.first) }
                }
                store.appendDiagnostic("works", entry)
                // The works list names its author (抖音 author, 小红书 user): a free photo for an account without one.
                if store.avatarFileURL(accountID: accountID) == nil, let avatar = FollowerAPI.authorAvatar(videos.first) {
                    store.recordAvatar(accountID: accountID, remoteURL: avatar)
                }
                changed = true
                return report
            }
            for (accountID, failure) in report.failed {
                store.appendDiagnostic("works", ["platform": store.account(byID: accountID)?.platform ?? "", "account": accountID,
                                                 "failure": failure])
            }
            let text = ([summary(report, alreadyRunning: eligible.count - ids.count)] + partial).filter { !$0.isEmpty }.joined(separator: "；")
            return Outcome(summary: text, settled: !report.succeeded.isEmpty)
        } catch is CancellationError {
            return Outcome(summary: changed ? "已取消，已完成的账号作品已保存。" : "已取消，保留上次作品。", settled: changed)
        } catch {
            return Outcome(summary: error.localizedDescription, settled: changed)
        }
    }

    /// YouTube's Shorts list is tracked under this suffix of the account's ID.
    static let shortsList = "#shorts"

    /// Accounts with a list whose history is still to be filled in (their next refresh reads older pages).
    static func needsFullFetch(_ accountIDs: [String], store: WorkspaceStore, now: Date = Date()) -> Int {
        accountIDs.filter { id in
            guard let account = store.account(byID: id), let binding = FollowerRefreshCoordinator.binding(for: account, in: store) else { return false }
            let lists = account.platform == "YouTube" ? ["", shortsList] : [""]
            return lists.contains { list in
                let state = store.followerWorksList(accountID: id, list: list, binding: binding)
                return !state.complete && (state.retryAfter.map { $0 <= now } ?? true)
            }
        }.count
    }

    /// Requests one ordinary refresh of these accounts takes: one page each, two for YouTube (videos and Shorts).
    static func requestsPerRefresh(_ accountIDs: [String], store: WorkspaceStore) -> Int {
        accountIDs.reduce(0) { $0 + (store.account(byID: $1)?.platform == "YouTube" ? 2 : 1) }
    }

    private static func summary(_ report: AccountRefreshReport<FollowerWorksSyncReport>, alreadyRunning: Int) -> String {
        let reports = report.succeeded.values
        var parts: [String] = []
        if !reports.isEmpty {
            let count = reports.reduce(0) { $0 + $1.fetched }
            let matched = reports.reduce(0) { $0 + $1.matched }
            let samples = reports.reduce(0) { $0 + $1.snapshotsWritten }
            parts.append("已刷新 \(reports.count) 个账号，共 \(count) 条作品，关联 \(matched) 条，新写入 \(samples) 条指标")
        }
        if let error = report.failed.sorted(by: { $0.key < $1.key }).first?.value {
            parts.append(report.failed.count == 1 ? error : "\(report.failed.count) 个账号失败，\(error)")
        }
        if !report.skippedByDeadline.isEmpty { parts.append("\(report.skippedByDeadline.count) 个账号超时，可稍后重试") }
        if !report.skippedOffline.isEmpty { parts.append("网络不可用，跳过 \(report.skippedOffline.count) 个账号") }
        if let stopped = report.stoppedMessage { parts.append(stopped) }
        if alreadyRunning > 0 { parts.append("\(alreadyRunning) 个账号正在刷新") }
        return parts.joined(separator: "；")
    }
}
