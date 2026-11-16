import Foundation

struct CohortAgeBucketSummary: Equatable {
    let bucketLabel: String   // "D+1", "D+3", "D+7"
    let targetHours: Double
    let currentViews: Int?
    let currentLikes: Int?
    let currentEngagementRate: Double?
    let peerTitle: String?
    let peerViews: Int?
    let peerEngagementRate: Double?
    let viewsRatio: Double?
}

struct EpisodeCohortReview: Equatable {
    let itemID: String
    let title: String
    let brand: String
    let publishedAt: String?
    let buckets: [CohortAgeBucketSummary]
    let headlineText: String
}

enum CohortReviewEngine {
    static func parseFlexibleDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: s) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }

        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let df = DateFormatter()
            df.calendar = Calendar(identifier: .gregorian)
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    static func isActiveMetricRow(_ row: [String: Any]) -> Bool {
        let status = (row["status"] as? String ?? "active").lowercased()
        return status != "pending" && status != "rejected"
    }

    static func timestampKey(for row: [String: Any]) -> String {
        (row["observedAt"] as? String) ?? (row["capturedAt"] as? String) ?? ""
    }

    static func intMetric(_ values: [String: Any], key: String) -> Int {
        if let n = values[key] as? NSNumber { return n.intValue }
        return 0
    }
}

extension WorkspaceStore {
    /// Deduplicates daily and 6h cumulative samples: keeps only the latest snapshot per `(episodeId, platform, day)` and when aggregating lifetime cumulative totals keeps the latest snapshot per `(episodeId, platform)`.
    func deduplicatedCumulativeRows(for itemID: String? = nil, latestPerPlatform: Bool = true) -> [[String: Any]] {
        let all = (rawState["metricSnapshots"] as? [[String: Any]] ?? [])
            .filter { CohortReviewEngine.isActiveMetricRow($0) }
            .filter { row in
                guard let itemID else { return true }
                return (row["episodeId"] as? String) == itemID
            }

        var latestByBucket: [String: [String: Any]] = [:]
        var passthroughRows: [[String: Any]] = []

        for row in all {
            let ep = (row["episodeId"] as? String) ?? "unassigned"
            let plat = (row["platform"] as? String) ?? "通用"
            let ts = CohortReviewEngine.timestampKey(for: row)
            let kind = (row["metricKind"] as? String ?? "cumulative").lowercased()
            if !latestPerPlatform && kind == "delta" {
                passthroughRows.append(row)
                continue
            }
            let day = String(ts.prefix(10))
            let bucketKey = latestPerPlatform ? "\(ep)|\(plat)" : "\(ep)|\(plat)|\(day)"
            if let existing = latestByBucket[bucketKey] {
                if ts >= CohortReviewEngine.timestampKey(for: existing) {
                    latestByBucket[bucketKey] = row
                }
            } else {
                latestByBucket[bucketKey] = row
            }
        }

        return Array(latestByBucket.values) + passthroughRows
    }

    func computeCohortReview(for itemID: String) -> EpisodeCohortReview? {
        guard let item = items.first(where: { $0.id == itemID }) else { return nil }
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let row = rows.first { ($0["id"] as? String) == itemID }
        let brand = (row?["brand"] as? String) ?? "墨点实验室"

        let currentAnchor = resolveEpisodePublishedDate(itemID: itemID, row: row)
        let currentByBucket = aggregateAgeBuckets(for: itemID, anchorDate: currentAnchor)

        let peerItems = rows.compactMap { peerRow -> (id: String, title: String, brand: String, publishedAt: Date)? in
            guard let peerID = peerRow["id"] as? String, peerID != itemID else { return nil }
            let peerBrand = (peerRow["brand"] as? String) ?? "墨点实验室"
            guard let peerAnchor = resolveEpisodePublishedDate(itemID: peerID, row: peerRow) else { return nil }
            return (peerID, (peerRow["title"] as? String) ?? peerID, peerBrand, peerAnchor)
        }
        .sorted { $0.publishedAt > $1.publishedAt }

        let preferredPeers = peerItems.filter { $0.brand == brand }
        let candidatePeers = preferredPeers.isEmpty ? peerItems : preferredPeers

        let bucketSpecs: [(label: String, targetH: Double, minH: Double, maxH: Double)] = [
            ("D+1", 24, 6, 42),
            ("D+3", 72, 42, 108),
            ("D+7", 168, 108, 240),
        ]

        var buckets: [CohortAgeBucketSummary] = []
        for spec in bucketSpecs {
            let cur = currentByBucket[spec.label]
            var matchedPeerTitle: String?
            var matchedPeerStats: (views: Int, engRate: Double)?

            for peer in candidatePeers {
                let peerBuckets = aggregateAgeBuckets(for: peer.id, anchorDate: peer.publishedAt)
                if let pb = peerBuckets[spec.label], pb.views > 0 {
                    matchedPeerTitle = peer.title
                    matchedPeerStats = (pb.views, pb.engRate)
                    break
                }
            }

            let ratio: Double? = {
                guard let c = cur, let p = matchedPeerStats, p.views > 0 else { return nil }
                return Double(c.views) / Double(p.views)
            }()

            buckets.append(CohortAgeBucketSummary(
                bucketLabel: spec.label,
                targetHours: spec.targetH,
                currentViews: cur?.views,
                currentLikes: cur?.likes,
                currentEngagementRate: cur?.engRate,
                peerTitle: matchedPeerTitle,
                peerViews: matchedPeerStats?.views,
                peerEngagementRate: matchedPeerStats?.engRate,
                viewsRatio: ratio
            ))
        }

        let summaryParts: [String] = buckets.compactMap { b in
            guard let v = b.currentViews else { return nil }
            let vText = "\(b.bucketLabel): \(v)"
            if let r = b.viewsRatio {
                return "\(vText) (\(String(format: "%.2fx", r)) 对上期)"
            }
            return vText
        }
        let headline = summaryParts.isEmpty
            ? "尚无发布后 D+1 / D+3 / D+7 采样对比"
            : summaryParts.joined(separator: "  ·  ")

        return EpisodeCohortReview(
            itemID: item.id,
            title: item.title,
            brand: brand,
            publishedAt: currentAnchor.map { ISO8601DateFormatter().string(from: $0) },
            buckets: buckets,
            headlineText: headline
        )
    }

    func exportCohortReviewJSON(itemID: String? = nil) -> String {
        let targetID = itemID ?? selectedID ?? items.first?.id
        var payload: [String: Any] = [
            "schemaVersion": "cutloom-cohort-review.v1",
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let targetID, let review = computeCohortReview(for: targetID) {
            let publishedVal: Any = review.publishedAt ?? NSNull()
            payload["episode"] = [
                "itemId": review.itemID,
                "title": review.title,
                "brand": review.brand,
                "publishedAt": publishedVal,
                "headline": review.headlineText,
                "buckets": review.buckets.map { b -> [String: Any] in
                    let curViews: Any = b.currentViews ?? NSNull()
                    let curLikes: Any = b.currentLikes ?? NSNull()
                    let curEng: Any = b.currentEngagementRate ?? NSNull()
                    let pTitle: Any = b.peerTitle ?? NSNull()
                    let pViews: Any = b.peerViews ?? NSNull()
                    let pEng: Any = b.peerEngagementRate ?? NSNull()
                    let vRatio: Any = b.viewsRatio ?? NSNull()
                    return [
                        "bucket": b.bucketLabel,
                        "targetHours": b.targetHours,
                        "currentViews": curViews,
                        "currentLikes": curLikes,
                        "currentEngagementRate": curEng,
                        "peerTitle": pTitle,
                        "peerViews": pViews,
                        "peerEngagementRate": pEng,
                        "viewsRatio": vRatio,
                    ]
                },
            ]
        } else {
            payload["episode"] = NSNull()
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private func resolveEpisodePublishedDate(itemID: String, row: [String: Any]?) -> Date? {
        let rels = releaseRecords(for: itemID)
        let pubDates = rels.compactMap { CohortReviewEngine.parseFlexibleDate($0["publishedAt"] as? String) }.sorted()
        if let first = pubDates.first { return first }
        if let sched = CohortReviewEngine.parseFlexibleDate(row?["scheduledAt"] as? String) { return sched }
        let snapDates = (rawState["metricSnapshots"] as? [[String: Any]] ?? [])
            .filter { ($0["episodeId"] as? String) == itemID && CohortReviewEngine.isActiveMetricRow($0) }
            .compactMap { CohortReviewEngine.parseFlexibleDate(CohortReviewEngine.timestampKey(for: $0)) }
            .sorted()
        return snapDates.first
    }

    private func aggregateAgeBuckets(for itemID: String, anchorDate: Date?) -> [String: (views: Int, likes: Int, engRate: Double)] {
        guard let anchorDate else { return [:] }
        let snaps = (rawState["metricSnapshots"] as? [[String: Any]] ?? [])
            .filter { ($0["episodeId"] as? String) == itemID && CohortReviewEngine.isActiveMetricRow($0) }
        guard !snaps.isEmpty else { return [:] }

        let windows: [(label: String, targetH: Double, minH: Double, maxH: Double)] = [
            ("D+1", 24, 6, 42),
            ("D+3", 72, 42, 108),
            ("D+7", 168, 108, 240),
        ]

        var result: [String: (views: Int, likes: Int, engRate: Double)] = [:]
        for w in windows {
            var bestPerPlatform: [String: (diff: Double, views: Int, likes: Int, eng: Int)] = [:]
            for s in snaps {
                guard let obs = CohortReviewEngine.parseFlexibleDate(CohortReviewEngine.timestampKey(for: s)) else { continue }
                let hours = obs.timeIntervalSince(anchorDate) / 3600.0
                guard hours >= w.minH && hours <= w.maxH else { continue }
                let plat = (s["platform"] as? String) ?? "通用"
                let vals = s["values"] as? [String: Any] ?? [:]
                let views = CohortReviewEngine.intMetric(vals, key: "views")
                let likes = CohortReviewEngine.intMetric(vals, key: "likes")
                let comments = CohortReviewEngine.intMetric(vals, key: "comments")
                let shares = CohortReviewEngine.intMetric(vals, key: "shares")
                let saves = CohortReviewEngine.intMetric(vals, key: "saves")
                let eng = likes + comments + shares + saves
                let diff = abs(hours - w.targetH)
                if let cur = bestPerPlatform[plat], cur.diff <= diff { continue }
                bestPerPlatform[plat] = (diff, views, likes, eng)
            }
            if !bestPerPlatform.isEmpty {
                let totalV = bestPerPlatform.values.map(\.views).reduce(0, +)
                let totalL = bestPerPlatform.values.map(\.likes).reduce(0, +)
                let totalE = bestPerPlatform.values.map(\.eng).reduce(0, +)
                let rate = totalV > 0 ? (Double(totalE) / Double(totalV) * 100.0) : 0
                result[w.label] = (totalV, totalL, rate)
            }
        }
        return result
    }
}
