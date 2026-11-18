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
        let cache = rawState["followerWorks"] as? [String: Any] ?? [:]
        let rows = cache[accountID] as? [Any] ?? []
        return rows.compactMap { entry in
            if let row = entry as? [String: Any], let id = row["id"] as? String, let title = row["title"] as? String {
                let isLegacy = row["fetchedAt"] == nil
                return FollowerWork(id: id, title: isLegacy ? legacyFollowerTitle(title) : title, url: row["url"] as? String,
                                    publishedAt: FollowerAPI.workDate(row["publishedAt"]), views: row["views"] as? Int,
                                    likes: row["likes"] as? Int, comments: row["comments"] as? Int)
            }
            guard let pair = entry as? [String], pair.count == 2 else { return nil }
            return FollowerWork(id: pair[0], title: legacyFollowerTitle(pair[1]), url: nil, publishedAt: nil,
                                views: nil, likes: nil, comments: nil)
        }
    }

    func linkedItemID(platform: String, workID: String) -> String? {
        followerRelease(platform: platform, workID: workID, accountID: nil)?["episodeId"] as? String
    }

    @discardableResult
    func recordFollowerWorks(accountID: String, platform: String, works: [FollowerWork], observedAt: Date = Date()) throws -> FollowerWorksSyncReport {
        guard !works.isEmpty else { throw IntegrationError.message("没有返回可显示的作品，保留上次结果。") }
        let formatter = ISO8601DateFormatter()
        let timestamp = formatter.string(from: observedAt)
        let minute = floor(observedAt.timeIntervalSince1970 / 60)
        var snapshots = rawState["metricSnapshots"] as? [[String: Any]] ?? []
        let initialCount = snapshots.count
        var matched = 0
        var duplicates = 0
        var unmatchedWorkIDs = [String]()

        for work in works {
            guard let release = followerRelease(platform: platform, workID: work.id, accountID: accountID),
                  let releaseID = release["id"] as? String, let episodeID = release["episodeId"] as? String else {
                unmatchedWorkIDs.append(work.id)
                continue
            }
            matched += 1
            let values = followerMetricValues(work)
            guard !values.isEmpty else { continue }
            if snapshots.contains(where: { row in
                guard row["releaseId"] as? String == releaseID, row["values"] as? [String: Int] == values,
                      let date = FollowerAPI.workDate(row["observedAt"]) else { return false }
                return floor(date.timeIntervalSince1970 / 60) == minute
            }) {
                duplicates += 1
                continue
            }
            // accountId follows the release: a release without one would otherwise hide this snapshot from post-review.
            var snapshot: [String: Any] = [
                "id": "metric:\(UUID().uuidString.lowercased())",
                "episodeId": episodeID, "releaseId": releaseID, "platform": platform,
                "values": values, "metricKind": "cumulative", "observedAt": timestamp, "capturedAt": timestamp,
                "sourceKind": "tikhub_follower_works", "sourceRef": "tikhub:\(platform):\(work.id)",
                "rawHash": "sha256:" + hashText(canonicalMetricHashInput(platform: platform, observedAt: timestamp, metricValues: values, curve: [])),
            ]
            if let releaseAccountID = release["accountId"] as? String { snapshot["accountId"] = releaseAccountID }
            snapshots.append(snapshot)
        }

        let previousState = rawState
        var cache = rawState["followerWorks"] as? [String: Any] ?? [:]
        cache[accountID] = works.prefix(20).map { work -> [String: Any] in
            var row: [String: Any] = followerMetricValues(work)
            row["id"] = work.id
            row["title"] = work.title
            row["url"] = work.url
            row["fetchedAt"] = timestamp
            if let publishedAt = work.publishedAt {
                formatter.formatOptions.insert(.withFractionalSeconds)
                row["publishedAt"] = formatter.string(from: publishedAt)
                formatter.formatOptions.remove(.withFractionalSeconds)
            }
            return row
        }
        rawState["followerWorks"] = cache
        rawState["metricSnapshots"] = snapshots
        do {
            try persist(reason: "record_follower_works")
        } catch {
            rawState = previousState
            reloadFromDiskAfterFailure()
            throw error
        }
        return FollowerWorksSyncReport(fetched: works.count, matched: matched, snapshotsWritten: snapshots.count - initialCount,
                                       duplicates: duplicates, unmatchedWorkIDs: unmatchedWorkIDs)
    }

    private func followerRelease(platform: String, workID: String, accountID: String?) -> [String: Any]? {
        guard !workID.isEmpty else { return nil }
        let releases = rawState["releases"] as? [[String: Any]] ?? []
        let matches = releases.lazy.filter { release in
            guard release["platform"] as? String == platform else { return false }
            if let accountID, let releaseAccountID = release["accountId"] as? String, releaseAccountID != accountID { return false }
            return release["externalId"] as? String == workID || (release["url"] as? String)?.contains(workID) == true
        }.prefix(2)
        return matches.count == 1 ? matches.first : nil
    }

    private func followerMetricValues(_ work: FollowerWork) -> [String: Int] {
        ["views": work.views, "likes": work.likes, "comments": work.comments].compactMapValues { $0 }
    }

    private func legacyFollowerTitle(_ title: String) -> String {
        title.replacingOccurrences(of: #"(?: · (?:播放|赞|评论) [^·]+)+$"#, with: "", options: .regularExpression)
    }
}
