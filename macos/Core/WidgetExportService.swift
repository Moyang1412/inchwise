import Foundation

extension WorkspaceStore {
    /// Exports a read-only multi-brand widget summary built strictly from ACTIVE/APPROVED records.
    /// Pending or rejected account snapshots and unapproved inbox proposals are never exposed.
    /// 「今日」 is today against yesterday, 「周」 the newest count against one from a week before it — each only when
    /// those days were actually recorded. (Any two last samples used to show as today's gain, for days on end.)
    func exportWidgetSummaryJSON(today: String = FollowerAPI.day()) -> String {
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let yesterday = Self.shiftDateString(today, byDays: -1)
        let enabledAccounts = accounts.filter(\.enabled)

        var brandOrder: [String] = []
        for acc in enabledAccounts where !brandOrder.contains(acc.brand) {
            brandOrder.append(acc.brand)
        }

        let brandsPayload: [[String: Any]] = brandOrder.map { brandName in
            let brandAccounts = enabledAccounts.filter { $0.brand == brandName }
            var totalFollowers = 0
            var totalTodayDelta = 0
            var totalWeekDelta = 0
            var hasTodayDelta = false
            var hasWeekDelta = false
            var platformRows: [[String: Any]] = []

            for acc in brandAccounts {
                let activeSnaps = accountSnapshots
                    .filter { $0.accountId == acc.id && $0.status == AccountSnapshotStatus.active.rawValue }
                    .sorted { $0.date < $1.date }

                let latest = activeSnaps.last
                if let l = latest {
                    totalFollowers += l.followers
                }
                let todayDelta: Int? = {
                    guard let l = latest, l.date == today,
                          let prev = activeSnaps.last(where: { $0.date == yesterday }) else { return nil }
                    return l.followers - prev.followers
                }()
                if let d = todayDelta {
                    totalTodayDelta += d
                    hasTodayDelta = true
                }

                let weekDelta: Int? = {
                    guard let l = latest,
                          let cutoffDate = Self.shiftDateString(l.date, byDays: -7),
                          let baseline = activeSnaps.last(where: { $0.date <= cutoffDate }),
                          baseline.id != l.id else {
                        return nil
                    }
                    return l.followers - baseline.followers
                }()
                if let w = weekDelta {
                    totalWeekDelta += w
                    hasWeekDelta = true
                }

                platformRows.append([
                    "accountId": acc.id,
                    "platform": acc.platform,
                    "displayName": acc.displayName,
                    "followers": latest?.followers ?? NSNull(),
                    "todayDelta": todayDelta ?? NSNull(),
                    "weekDelta": weekDelta ?? NSNull(),
                    "date": latest?.date ?? NSNull(),
                ])
            }

            return [
                "brand": brandName,
                "totalFollowers": totalFollowers,
                "todayDelta": hasTodayDelta ? totalTodayDelta : NSNull(),
                "weekDelta": hasWeekDelta ? totalWeekDelta : NSNull(),
                "platforms": platformRows,
            ]
        }

        let combinedTotalFollowers = brandsPayload.compactMap { $0["totalFollowers"] as? Int }.reduce(0, +)
        let latestEpisodePayload = buildWidgetLatestEpisode()

        let root: [String: Any] = [
            "schemaVersion": "cutloom-widget.v1",
            "generatedAt": nowISO,
            "activeOnly": true,
            "totalFollowers": combinedTotalFollowers,
            "brands": brandsPayload,
            "latestEpisode": latestEpisodePayload ?? NSNull(),
            "siteConversion": NSNull(),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    func exportAccountsJSON() -> String {
        let accountDicts = accounts.map { acc in
            [
                "id": acc.id,
                "brand": acc.brand,
                "platform": acc.platform,
                "displayName": acc.displayName,
                "url": acc.url,
                "enabled": acc.enabled,
                "notes": acc.notes,
            ] as [String: Any]
        }
        let payload: [String: Any] = [
            "ok": true,
            "schemaVersion": "cutloom-accounts.v1",
            "accounts": accountDicts,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    /// Each account's works as 复盘 lists them, for the browser helper's comment pull: which videos to open.
    func exportAccountWorksJSON() -> String {
        var byAccount: [String: [[String: Any]]] = [:]
        var order: [String] = []
        // Per account, not the deduplicated list: an old duplicate binding mustn't leave an enabled account empty.
        for account in accounts where account.enabled {
            let works = publishedWorks(accountID: account.id)
            guard !works.isEmpty, byAccount[account.id] == nil else { continue }
            order.append(account.id)
            byAccount[account.id] = works.map { work in
                var row: [String: Any] = ["id": work.workID, "title": work.title, "platform": work.platform]
                if let url = work.url { row["url"] = url }
                if let comments = work.comments { row["comments"] = comments }
                if let publishedAt = work.publishedAt { row["publishedAt"] = publishedAt.ISO8601Format() }
                return row
            }
        }
        let payload: [String: Any] = [
            "ok": true,
            "schemaVersion": "inchwise-account-works.v1",
            "accounts": order.map { ["accountId": $0, "works": byAccount[$0] ?? []] as [String: Any] },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// 最新一期 on the widget: the newest published work on any enabled account, with its own numbers.
    private func buildWidgetLatestEpisode() -> [String: Any]? {
        let enabled = Set(accounts.filter(\.enabled).map(\.id))
        // Filter before the fold: a disabled account's copy of a work must not stand in for the enabled one.
        guard let work = publishedWorksOnEveryAccount()
            .filter({ enabled.contains($0.accountID) && $0.publishedAt != nil })
            .max(by: { ($0.publishedAt!, $0.id) < ($1.publishedAt!, $1.id) }) else { return nil }
        // The sidecar serves this file to the phone: only a real file inside covers/works, links resolved.
        let coversRoot = appRoot.appendingPathComponent("covers/works", isDirectory: true).resolvingSymlinksInPath().path + "/"
        let coverPath = work.coverFileURL.map { $0.resolvingSymlinksInPath().path }
            .flatMap { $0.hasPrefix(coversRoot) && fileManager.fileExists(atPath: $0) ? $0 : nil }
        return [
            "itemId": work.id,
            "issueCode": NSNull(),
            "title": work.title,
            "brand": work.brand,
            "coverPath": coverPath ?? NSNull(),
            "totalViews": work.views ?? 0,
            "totalLikes": work.likes ?? 0,
            "platforms": [["platform": work.platform, "views": work.views ?? 0, "likes": work.likes ?? 0]],
            "cohortHeadline": NSNull(),
        ]
    }
}
