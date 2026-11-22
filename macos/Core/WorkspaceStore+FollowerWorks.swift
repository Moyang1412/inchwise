import Foundation

struct FollowerWorksSyncReport: Equatable {
    let fetched: Int
    let matched: Int
    let snapshotsWritten: Int
    let duplicates: Int
    let unmatchedWorkIDs: [String]
}

extension WorkspaceStore {
    func followerWorks(accountID: String) -> [FollowerWork] {
        let rows = ownedFollowerWorks(accountID: accountID)
        let page = rows.compactMap { entry -> (Int, Any)? in
            guard let row = entry as? [String: Any], let index = row["pageIndex"] as? Int else { return nil }
            return (index, entry)
        }
        let ordered = page.isEmpty ? rows : page.sorted { $0.0 < $1.0 }.map { $0.1 }
        return ordered.prefix(20).compactMap { CachedFollowerWork($0)?.work }
    }

    func linkedItemID(platform: String, workID: String) -> String? {
        followerRelease(platform: platform, workID: workID, accountID: nil)?["episodeId"] as? String
    }

    /// Cached works belong to the platform and binding they were fetched for. After the account's platform or
    /// binding changes they're hidden (not deleted: changing it back shows them again), and its next fetch replaces them.
    func followerWorksOwner(accountID: String, platform: String) -> String {
        let bindings = rawState["platformBindings"] as? [String: [String: String]] ?? [:]
        let account = self.account(byID: accountID).map { found -> AccountRecord in var copy = found; copy.platform = platform; return copy }
        return Self.worksOwner(platform: platform, binding: account.flatMap { FollowerRefreshCoordinator.binding(for: $0, bindings: bindings) })
    }

    private static func worksOwner(platform: String, binding: String?) -> String { platform + ":" + (binding ?? "") }

    /// The owner as first recorded (saved bindings only, before a built-in default counted): works fetched then
    /// for an account still bound the same way stay its own.
    private static func savedBindingOwner(_ account: AccountRecord, bindings: [String: [String: String]]) -> String {
        let saved = bindings[account.id]
        return worksOwner(platform: account.platform, binding: saved?["platform"] == account.platform ? saved?["id"] : nil)
    }

    /// Whether an account's cached works are its own (read once for many accounts). Works cached before owners were
    /// recorded count as its own.
    func followerWorksOwnership() -> (AccountRecord) -> Bool {
        let owners = rawState["followerWorksOwners"] as? [String: String] ?? [:]
        let bindings = rawState["platformBindings"] as? [String: [String: String]] ?? [:]
        return { account in
            owners[account.id].map { owner in
                owner == Self.worksOwner(platform: account.platform, binding: FollowerRefreshCoordinator.binding(for: account, bindings: bindings))
                    || owner == Self.savedBindingOwner(account, bindings: bindings)
            } ?? true
        }
    }

    /// An account's cached works, or none when they came from a platform or binding it no longer has.
    private func ownedFollowerWorks(accountID: String) -> [Any] {
        let rows = (rawState["followerWorks"] as? [String: Any])?[accountID] as? [Any] ?? []
        guard !rows.isEmpty, let account = account(byID: accountID) else { return rows }
        return followerWorksOwnership()(account) ? rows : []
    }

    /// Works kept per account: enough for a full history fetched page by page (it was the 50 newest).
    static let followerWorksKept = 500

    /// A works list's paging state (`list` "" for an account's works, "#shorts" for YouTube's Shorts). A list
    /// recorded for another binding (the account was rebound) starts over.
    func followerWorksList(accountID: String, list: String = "", binding: String) -> FollowerAPI.WorksListState {
        guard let row = (rawState["followerWorksLists"] as? [String: Any])?[accountID + list] as? [String: Any],
              row["binding"] as? String == binding else { return FollowerAPI.WorksListState(binding: binding) }
        return FollowerAPI.WorksListState(binding: binding, seen: row["seen"] as? [String] ?? [],
                                          complete: row["complete"] as? Bool ?? false,
                                          resume: row["resume"] as? [String: String],
                                          retryAfter: CachedFollowerWork.date(row["retryAfter"]))
    }

    @discardableResult
    func recordFollowerWorks(accountID: String, platform: String, works: [FollowerWork], observedAt: Date = Date(),
                             lists: [String: FollowerAPI.WorksListState] = [:]) throws -> FollowerWorksSyncReport {
        guard !works.isEmpty else { throw IntegrationError.message("没有返回可显示的作品，保留上次结果。") }
        let timestamp = observedAt.ISO8601Format()
        let minute = floor(observedAt.timeIntervalSince1970 / 60)
        var snapshots = rawState["metricSnapshots"] as? [[String: Any]] ?? []
        let initialCount = snapshots.count
        var matched = 0
        var duplicates = 0
        var unmatchedWorkIDs = [String]()

        let releases = allReleases()
        let releaseMatches = FollowerReleaseMatches(releases: releases, workIDsByPlatform: [platform: Set(works.map(\.id))])
        // This minute's samples by release, read once (a page-by-page history can bring hundreds of works).
        var thisMinute: [String: [[String: Int]]] = [:]
        for row in snapshots {
            guard let releaseID = row["releaseId"] as? String, let values = row["values"] as? [String: Int],
                  let date = CachedFollowerWork.date(row["observedAt"]), floor(date.timeIntervalSince1970 / 60) == minute else { continue }
            thisMinute[releaseID, default: []].append(values)
        }
        for work in works {
            guard let index = releaseMatches.index(platform: platform, workID: work.id, accountID: accountID),
                  case let release = releases[index],
                  let releaseID = release["id"] as? String, let episodeID = release["episodeId"] as? String else {
                unmatchedWorkIDs.append(work.id)
                continue
            }
            matched += 1
            let values = followerMetricValues(work, platform: platform)
            guard !values.isEmpty else { continue }
            if thisMinute[releaseID]?.contains(values) == true {
                duplicates += 1
                continue
            }
            thisMinute[releaseID, default: []].append(values)
            // accountId follows the release: a release without one would otherwise hide this snapshot from post-review.
            var snapshot: [String: Any] = [
                "id": "metric:\(UUID().uuidString.lowercased())",
                "episodeId": episodeID, "releaseId": releaseID, "platform": platform,
                "values": values, "metricKind": "cumulative", "observedAt": timestamp, "capturedAt": timestamp,
                "sourceKind": "tikhub_follower_works", "sourceRef": "tikhub:\(platform):\(work.id)",
                "rawHash": "sha256:" + hashText(CachedFollowerWork.metricHashInput(platform: platform, observedAt: timestamp, metricValues: values)),
            ]
            if let releaseAccountID = release["accountId"] as? String { snapshot["accountId"] = releaseAccountID }
            snapshots.append(snapshot)
        }

        let previousState = rawState
        var cache = rawState["followerWorks"] as? [String: Any] ?? [:]
        let owner = followerWorksOwner(accountID: accountID, platform: platform)
        var owners = rawState["followerWorksOwners"] as? [String: String] ?? [:]
        // Works from another platform or binding are replaced, not merged in.
        let sameOwner = owners[accountID].map { $0 == owner } ?? true
        let existing = sameOwner ? cache[accountID] as? [Any] ?? [] : []
        let rows = mergeFollowerWorks(existing, works: works, observedAt: observedAt)
        cache[accountID] = rows
        // A dated sample per young video, for 复盘's growth curve. A rebound account starts its history over.
        let published = Dictionary(rows.compactMap(CachedFollowerWork.init).map { ($0.work.id, $0.work.publishedAt) },
                                   uniquingKeysWith: { first, _ in first })
        var histories = rawState[WorkGrowthHistory.stateKey] as? [String: Any] ?? [:]
        let ownHistory = sameOwner ? histories[accountID] as? [String: Any] ?? [:] : [:]
        histories[accountID] = WorkGrowthHistory.adding(
            works.map { ($0.id, $0.publishedAt ?? published[$0.id].flatMap { $0 }, followerMetricValues($0, platform: platform)) },
            at: observedAt, to: ownHistory)
        rawState[WorkGrowthHistory.stateKey] = histories
        owners[accountID] = owner
        rawState["followerWorks"] = cache
        rawState["followerWorksOwners"] = owners
        rawState["metricSnapshots"] = snapshots
        if !lists.isEmpty { writeFollowerWorksLists(accountID: accountID, lists) }
        do {
            try persist(reason: "record_follower_works")
        } catch {
            rawState = previousState
            reloadFromDiskAfterFailure()
            throw error
        }
        let retainedIDs = Set(rows.compactMap { $0["id"] as? String })
        for work in works where retainedIDs.contains(work.id) {
            if let coverURL = work.coverURL { recordWorkCover(platform: platform, workID: work.id, remoteURL: coverURL) }
        }
        return FollowerWorksSyncReport(fetched: works.count, matched: matched, snapshotsWritten: snapshots.count - initialCount,
                                       duplicates: duplicates, unmatchedWorkIDs: unmatchedWorkIDs)
    }

    /// Saves list states (keyed by list suffix) into the state about to be persisted; drops the stand-ins the
    /// first paging version kept.
    private func writeFollowerWorksLists(accountID: String, _ lists: [String: FollowerAPI.WorksListState]) {
        var all = rawState["followerWorksLists"] as? [String: Any] ?? [:]
        for (list, state) in lists {
            var row: [String: Any] = ["binding": state.binding, "seen": state.seen, "complete": state.complete]
            if let resume = state.resume { row["resume"] = resume }
            if let retry = state.retryAfter { row["retryAfter"] = retry.ISO8601Format() }
            all[accountID + list] = row
        }
        rawState["followerWorksLists"] = all
        rawState["followerWorksComplete"] = nil
        rawState["followerWorksResume"] = nil
    }

    /// Saves list states on their own (a list that failed or was skipped, with no works to record).
    func recordFollowerWorksLists(accountID: String, _ lists: [String: FollowerAPI.WorksListState]) {
        let previous = rawState
        writeFollowerWorksLists(accountID: accountID, lists)
        do { try persist(reason: "record_follower_works_lists") } catch { rawState = previous; reloadFromDiskAfterFailure() }
    }

    private func followerRelease(platform: String, workID: String, accountID: String?) -> [String: Any]? {
        let releases = allReleases()
        let matches = FollowerReleaseMatches(releases: releases, workIDsByPlatform: [platform: [workID]])
        return matches.index(platform: platform, workID: workID, accountID: accountID).map { releases[$0] }
    }

    /// 抖音 and 小红书 send 0 plays for every video whose count they hide: that 0 is "unknown", and stored as a real
    /// count it would replace the last plays anyone actually saw.
    private func followerMetricValues(_ work: FollowerWork, platform: String) -> [String: Int] {
        let hiddenPlays = work.views == 0 && PublishedWork.platformsWithoutPublicPlays.contains(platform)
        return ["views": hiddenPlays ? nil : work.views, "likes": work.likes, "comments": work.comments,
                "shares": work.shares, "saves": work.collects].compactMapValues { $0 }
    }

    private func mergeFollowerWorks(_ existing: [Any], works: [FollowerWork], observedAt: Date) -> [[String: Any]] {
        let previous = existing.compactMap(CachedFollowerWork.init)
        let byID = Dictionary(previous.map { ($0.work.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var merged: [CachedFollowerWork] = []
        for (index, work) in works.enumerated() where seen.insert(work.id).inserted {
            let old = byID[work.id]
            let entry: CachedFollowerWork
            if let old, let oldFetch = old.fetchedAt, oldFetch > observedAt {
                entry = old.onPage(index)
            } else {
                let previousSample = old.flatMap { old in
                    old.fetchedAt == observedAt ? old.previousValues : followerMetricValues(old.work, platform: "")
                }
                entry = CachedFollowerWork(work: FollowerWork(id: work.id, title: work.title, url: work.url ?? old?.work.url,
                        publishedAt: work.publishedAt ?? old?.work.publishedAt, views: work.views, likes: work.likes,
                        comments: work.comments, shares: work.shares, collects: work.collects),
                    fetchedAt: observedAt, previousValues: previousSample, pageIndex: index)
            }
            merged.append(entry)
        }
        merged += previous.filter { seen.insert($0.work.id).inserted }.map { $0.onPage(nil) }
        return merged.sorted(by: CachedFollowerWork.recentFirst).prefix(Self.followerWorksKept).map(\.stateRow)
    }
}

struct CachedFollowerWork {
    let work: FollowerWork
    let fetchedAt: Date?
    let previousValues: [String: Int]?
    let pageIndex: Int?

    private static let fractionalISO = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let standardISO = Date.ISO8601FormatStyle()

    init(work: FollowerWork, fetchedAt: Date?, previousValues: [String: Int]?, pageIndex: Int?) {
        self.work = work
        self.fetchedAt = fetchedAt
        self.previousValues = previousValues
        self.pageIndex = pageIndex
    }

    init?(_ entry: Any) {
        if let row = entry as? [String: Any], let id = row["id"] as? String, !id.isEmpty, let title = row["title"] as? String {
            let actualTitle = row["fetchedAt"] == nil && row["pageIndex"] == nil ? Self.legacyTitle(title) : title
            work = FollowerWork(id: id, title: actualTitle, url: row["url"] as? String, publishedAt: Self.date(row["publishedAt"]),
                                views: row["views"] as? Int, likes: row["likes"] as? Int, comments: row["comments"] as? Int,
                                shares: row["shares"] as? Int, collects: (row["collects"] ?? row["saves"]) as? Int)
            fetchedAt = Self.date(row["fetchedAt"])
            previousValues = row["previousValues"] as? [String: Int]
            pageIndex = row["pageIndex"] as? Int
        } else if let pair = entry as? [String], pair.count == 2, !pair[0].isEmpty {
            work = FollowerWork(id: pair[0], title: Self.legacyTitle(pair[1]), url: nil,
                                publishedAt: nil, views: nil, likes: nil, comments: nil)
            fetchedAt = nil
            previousValues = nil
            pageIndex = nil
        } else {
            return nil
        }
    }

    static func date(_ value: Any?) -> Date? {
        if let epoch = value as? Double, epoch.isFinite { return Date(timeIntervalSince1970: epoch) }
        guard let text = value as? String else { return nil }
        let style = text.contains(".") ? fractionalISO : standardISO
        return try? style.parse(text)
    }

    private static func legacyTitle(_ title: String) -> String {
        guard title.contains(" · ") else { return title }
        return title.replacingOccurrences(of: #"(?: · (?:播放|赞|评论) [^·]+)+$"#, with: "", options: .regularExpression)
    }

    var stateRow: [String: Any] {
        var row: [String: Any] = ["id": work.id, "title": work.title]
        row["url"] = work.url
        row["publishedAt"] = work.publishedAt?.timeIntervalSince1970
        row["fetchedAt"] = fetchedAt?.timeIntervalSince1970
        row["views"] = work.views
        row["likes"] = work.likes
        row["comments"] = work.comments
        row["shares"] = work.shares
        row["collects"] = work.collects
        row["pageIndex"] = pageIndex
        row["previousValues"] = previousValues
        return row
    }

    func onPage(_ index: Int?) -> CachedFollowerWork {
        CachedFollowerWork(work: work, fetchedAt: fetchedAt, previousValues: previousValues, pageIndex: index)
    }

    static func recentFirst(_ left: CachedFollowerWork, _ right: CachedFollowerWork) -> Bool {
        let leftDate = left.work.publishedAt ?? Date.distantPast
        let rightDate = right.work.publishedAt ?? Date.distantPast
        if leftDate != rightDate { return leftDate > rightDate }
        if left.pageIndex != right.pageIndex { return (left.pageIndex ?? .max) < (right.pageIndex ?? .max) }
        return (left.fetchedAt ?? Date.distantPast) > (right.fetchedAt ?? Date.distantPast)
    }

    /// What a metric row's hash covers (kept identical to the pre-3.0 ingest, with an empty retention curve).
    static func metricHashInput(platform: String, observedAt: String, metricValues: [String: Any]) -> String {
        let valsDesc = metricValues.keys.sorted().map { k -> String in
            let v = metricValues[k]
            if v is NSNull { return "\(k)=null" }
            return "\(k)=\(String(describing: v ?? ""))"
        }.joined(separator: "&")
        return "\(platform)|\(observedAt)|\(valsDesc)|"
    }
}
