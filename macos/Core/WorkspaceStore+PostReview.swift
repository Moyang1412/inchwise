import Foundation

struct PostReviewEntry {
    let item: ContentItem
    let platform: String
    let publishedAt: Date
    let views: Int?
    let ageHours: Double?
}

extension WorkspaceStore {
    func postReviewEntries(platform: String, accountID: String?, days: Int, now: Date = Date()) -> [PostReviewEntry] {
        let releases = (rawState["releases"] as? [[String: Any]] ?? []).filter { $0["platform"] as? String == platform }
        let published = Dictionary(grouping: releases, by: { $0["episodeId"] as? String ?? "" })
        let snapshots = Dictionary(grouping: (rawState["metricSnapshots"] as? [[String: Any]] ?? []).filter {
            $0["platform"] as? String == platform && CohortReviewEngine.isActiveMetricRow($0) &&
                ($0["metricKind"] as? String ?? "cumulative").lowercased() == "cumulative"
        }, by: { $0["episodeId"] as? String ?? "" })
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return items.compactMap { item in
            guard let releases = published[item.id], releases.count == 1, let release = releases.first,
                  accountID == nil || release["accountId"] as? String == accountID,
                  let date = CohortReviewEngine.parseFlexibleDate(release["publishedAt"] as? String),
                  date >= cutoff, date <= now else { return nil }
            let samples: [(age: Double, views: Int)] = (snapshots[item.id] ?? []).compactMap { row in
                if let releaseID = row["releaseId"] as? String, releaseID != release["id"] as? String { return nil }
                if let sampleAccount = row["accountId"] as? String, sampleAccount != release["accountId"] as? String { return nil }
                guard let observed = CohortReviewEngine.parseFlexibleDate(row["observedAt"] as? String), observed <= now,
                      let views = (row["values"] as? [String: Any])?["views"] as? NSNumber, views.intValue >= 0 else { return nil }
                let age = observed.timeIntervalSince(date) / 3600
                return (18...30).contains(age) ? (age, views.intValue) : nil
            }
            let nearest = samples.min { left, right in
                let leftDistance = abs(left.age - 24)
                let rightDistance = abs(right.age - 24)
                return leftDistance == rightDistance ? left.age > right.age : leftDistance < rightDistance
            }
            return PostReviewEntry(item: item, platform: platform, publishedAt: date, views: nearest?.views, ageHours: nearest?.age)
        }.sorted { left, right in
            if left.views != right.views { return (left.views ?? -1) > (right.views ?? -1) }
            return left.publishedAt > right.publishedAt
        }
    }

    func postReviewConclusion(itemID: String) -> [String: String] {
        (rawState["items"] as? [[String: Any]] ?? []).first { $0["id"] as? String == itemID }?["postReviewConclusion"] as? [String: String] ?? [:]
    }

    func postReviewSourceID(itemID: String) -> String? {
        guard let sourceID = (rawState["items"] as? [[String: Any]] ?? []).first(where: { $0["id"] as? String == itemID })?["sourceReviewItemID"] as? String,
              items.contains(where: { $0.id == sourceID }) else { return nil }
        return sourceID
    }

    @discardableResult
    func savePostReviewConclusion(itemID: String, evidence: String, judgment: String, nextStep: String) throws -> Bool {
        let values = ["evidence": evidence, "judgment": judgment, "nextStep": nextStep]
            .mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard values.values.allSatisfy({ !$0.isEmpty }), var rows = rawState["items"] as? [[String: Any]],
              let index = rows.firstIndex(where: { $0["id"] as? String == itemID }) else { return false }
        rows[index]["postReviewConclusion"] = values
        rows[index]["updatedAt"] = ISO8601DateFormatter().string(from: Date())
        rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
        rawState["items"] = rows
        do {
            try persist(reason: "save_post_review_conclusion")
        } catch {
            reloadFromDiskAfterFailure()
            throw error
        }
        rebuildItems()
        statusMessage = "已保存复盘结论"
        errorMessage = nil
        notify()
        return true
    }
}
