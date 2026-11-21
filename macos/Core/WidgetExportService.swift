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

    private func buildWidgetLatestEpisode() -> [String: Any]? {
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let publishedIDs = Set(allReleases().filter {
            ($0["status"] as? String) == "published" || !((($0["publishedUrl"] as? String) ?? "").isEmpty)
        }.compactMap { $0["episodeId"] as? String })

        let candidates = rows.filter { row in
            guard let id = row["id"] as? String else { return false }
            let st = (row["status"] as? String) ?? ""
            return st == "published" || publishedIDs.contains(id) || !(deduplicatedCumulativeRows(for: id).isEmpty)
        }
        guard let picked = candidates.first, let epID = picked["id"] as? String else { return nil }

        let latestMetrics = deduplicatedCumulativeRows(for: epID, latestPerPlatform: true)
        var totalViews = 0
        var totalLikes = 0
        var byPlatform: [[String: Any]] = []
        for m in latestMetrics {
            let vals = m["values"] as? [String: Any] ?? [:]
            let v = CohortReviewEngine.intMetric(vals, key: "views")
            let l = CohortReviewEngine.intMetric(vals, key: "likes")
            totalViews += v
            totalLikes += l
            byPlatform.append([
                "platform": (m["platform"] as? String) ?? "通用",
                "views": v,
                "likes": l,
                "observedAt": CohortReviewEngine.timestampKey(for: m),
            ])
        }

        let coverPath = resolveWidgetCoverFilePath(for: epID, itemRow: picked)
        let cohort = computeCohortReview(for: epID)

        let issueStr: String? = (picked["issueCode"] as? String) ?? extractIssueCode(from: picked)
        let issueVal: Any = issueStr as Any? ?? NSNull()
        let coverVal: Any = coverPath as Any? ?? NSNull()
        let headlineVal: Any = cohort?.headlineText as Any? ?? NSNull()

        return [
            "itemId": epID,
            "issueCode": issueVal,
            "title": (picked["title"] as? String) ?? "",
            "brand": (picked["brand"] as? String) ?? "墨点实验室",
            "coverPath": coverVal,
            "totalViews": totalViews,
            "totalLikes": totalLikes,
            "platforms": byPlatform.sorted { ($0["views"] as? Int ?? 0) > ($1["views"] as? Int ?? 0) },
            "cohortHeadline": headlineVal,
        ]
    }

    private func resolveWidgetCoverFilePath(for itemID: String, itemRow: [String: Any]) -> String? {
        if let rel = itemRow["coverImagePath"] as? String, !rel.isEmpty {
            let full = appRoot.appendingPathComponent(rel)
            if fileManager.fileExists(atPath: full.path) { return full.path }
        }
        if let covers = itemRow["covers"] as? [String: String] {
            for key in ["16x9", "4x3", "3x4", "9x16"] {
                if let path = covers[key], fileManager.fileExists(atPath: path) {
                    return path
                }
            }
        }
        return nil
    }
}
