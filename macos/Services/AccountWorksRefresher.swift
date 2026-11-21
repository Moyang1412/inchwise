import Foundation

@MainActor
enum AccountWorksRefresher {
    static func refresh(store: WorkspaceStore, accountIDs: [String]) async -> String {
        do {
            let key = try store.integrationCredentials.credential(for: .tikHub)
            return await refresh(store: store, accountIDs: accountIDs, key: key, transport: IntegrationHTTP.production)
        } catch {
            return error.localizedDescription
        }
    }

    static func refresh(store: WorkspaceStore, accountIDs: [String], key: String,
                        transport: @escaping IntegrationHTTP.Transport, observedAt: Date = Date()) async -> String {
        var seen = Set<String>()
        let eligible = accountIDs.filter { accountID in
            guard seen.insert(accountID).inserted, let account = store.account(byID: accountID) else { return false }
            return account.enabled && FollowerRefreshCoordinator.binding(for: account, in: store) != nil
        }
        guard !eligible.isEmpty else { return "没有可刷新的已绑定账号。" }
        let ids = eligible.filter { !store.refreshingWorkAccounts.contains($0) }
        guard !ids.isEmpty else { return "账号作品正在刷新。" }
        store.refreshingWorkAccounts.formUnion(ids)
        defer { store.refreshingWorkAccounts.subtract(ids) }
        let stateID = store.snapshot.stateID
        var changed = false
        var partial: [String] = []
        defer { if changed { store.notify() } }
        do {
            let report = try await AccountRefreshReport<FollowerWorksSyncReport>.collect(ids, budget: IntegrationLimits.worksBatch) { accountID in
                guard let account = store.account(byID: accountID), account.enabled,
                      let binding = FollowerRefreshCoordinator.binding(for: account, in: store) else {
                    throw IntegrationError.message("账号绑定已变化，请重新刷新。")
                }
                // An account whose history was never fetched to the end (or was rebound since) follows every page,
                // picking up where an earlier fetch stopped; after that a refresh reads on only past a page of new posts.
                let allPages = store.followerWorksComplete(accountID: accountID) != binding
                let known = Set(((store.rawState["followerWorks"] as? [String: Any])?[accountID] as? [Any] ?? [])
                    .compactMap { ($0 as? [String: Any])?["id"] as? String })
                let fetched = try await FollowerAPI.worksPages(platform: account.platform, value: binding, key: key, allPages: allPages,
                                                              known: known, resume: store.followerWorksResume(accountID: accountID, binding: binding),
                                                              keep: WorkspaceStore.followerWorksKept, now: observedAt, transport: transport)
                let response = fetched.first
                // YouTube lists Shorts apart from videos: one more list, tracked on its own. Its failing (or the
                // route being refused) keeps the videos and says so; it does not fail the account.
                var shorts: FollowerAPI.WorksPages?
                var shortsAllPages = false
                if account.platform == "YouTube" {
                    shortsAllPages = store.followerWorksComplete(accountID: accountID, list: Self.shortsList) != binding
                    do {
                        shorts = try await FollowerAPI.worksPages(.shorts, platform: account.platform, value: binding, key: key,
                                                                  allPages: shortsAllPages, known: known,
                                                                  resume: store.followerWorksResume(accountID: accountID, binding: binding, list: Self.shortsList),
                                                                  keep: WorkspaceStore.followerWorksKept, now: observedAt, transport: transport)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try Task.checkCancellation()
                        partial.append("YouTube Shorts 这次没取到（\(error.localizedDescription)），视频已更新")
                        store.appendDiagnostic("works", ["platform": "YouTube", "account": accountID, "list": "shorts",
                                                         "failure": error.localizedDescription])
                    }
                }
                var seenIDs = Set<String>()
                let works = (fetched.works + (shorts?.works ?? [])).filter { seenIDs.insert($0.id).inserted }
                try Task.checkCancellation()
                guard store.snapshot.stateID == stateID, let current = store.account(byID: accountID),
                      current.enabled, current.platform == account.platform,
                      FollowerRefreshCoordinator.binding(for: current, in: store) == binding else {
                    throw IntegrationError.message("账号绑定已变化，请重新刷新。")
                }
                var history: [WorkspaceStore.FollowerWorksHistory] = []
                if allPages { history.append(.init(binding: binding, complete: fetched.complete, resume: fetched.resumeAt)) }
                if let shorts, shortsAllPages {
                    history.append(.init(binding: binding, complete: shorts.complete, resume: shorts.resumeAt, list: Self.shortsList))
                }
                let report = try store.recordFollowerWorks(accountID: accountID, platform: account.platform, works: works,
                                                           observedAt: observedAt, history: history)
                if let stopped = shorts?.stopped {
                    partial.append("YouTube Shorts 取到第 \(shorts?.pages ?? 1) 页停下（\(stopped)），下次刷新接着取")
                }
                if let stopped = fetched.stopped {
                    partial.append("\(account.platform)作品取到第 \(fetched.pages) 页停下（\(stopped)），下次刷新接着取")
                }
                // logs/works.jsonl: how many parsed and how many had a usable cover; the response's shape when either is 0.
                let covered = works.filter { $0.coverURL != nil }.count
                var entry: [String: Any] = ["platform": account.platform, "account": accountID, "parsed": works.count, "withCover": covered,
                                             "pages": fetched.pages, "complete": fetched.complete]
                // …and when a full fetch found no next page, so the page cursor's name can be read off it.
                if works.isEmpty || covered == 0 || (allPages && fetched.pages == 1) { entry["structure"] = FollowerAPI.structureSample(response) }
                if let shorts {
                    entry["shorts"] = shorts.works.count
                    entry["shortsPages"] = shorts.pages
                    if shorts.works.isEmpty || (shortsAllPages && shorts.pages == 1) { entry["shortsStructure"] = FollowerAPI.structureSample(shorts.first) }
                }
                store.appendDiagnostic("works", entry)
                // The works list names its author (抖音 author, 小红书 user): a free photo for an account without one.
                if store.avatarFileURL(accountID: accountID) == nil, let avatar = FollowerAPI.authorAvatar(response) {
                    store.recordAvatar(accountID: accountID, remoteURL: avatar)
                }
                changed = true
                return report
            }
            for (accountID, failure) in report.failed {
                store.appendDiagnostic("works", ["platform": store.account(byID: accountID)?.platform ?? "", "account": accountID,
                                                 "failure": failure])
            }
            return ([summary(report, alreadyRunning: eligible.count - ids.count)] + partial).filter { !$0.isEmpty }.joined(separator: "；")
        } catch is CancellationError {
            return changed ? "已取消，已完成的账号作品已保存。" : "已取消，保留上次作品。"
        } catch {
            return error.localizedDescription
        }
    }

    /// YouTube's Shorts list is tracked under this suffix of the account's ID.
    static let shortsList = "#shorts"

    /// Accounts whose whole works history is still to be fetched (their next refresh follows every page).
    static func needsFullFetch(_ accountIDs: [String], store: WorkspaceStore) -> Int {
        accountIDs.filter { id in
            guard let account = store.account(byID: id) else { return false }
            let binding = FollowerRefreshCoordinator.binding(for: account, in: store)
            return store.followerWorksComplete(accountID: id) != binding
                || (account.platform == "YouTube" && store.followerWorksComplete(accountID: id, list: shortsList) != binding)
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
