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

struct CohortReviewInput: Sendable {
    struct Work: Sendable {
        let id: String
        let title: String
        let brand: String
        let scheduledAt: String?
    }

    struct Release: Sendable {
        let episodeID: String
        let publishedAt: String
    }

    struct Metric: Sendable {
        let episodeID: String
        let timestamp: String
        let platform: String
        let views: Int
        let likes: Int
        let engagement: Int
    }

    let itemID: String
    let title: String
    let works: [Work]
    let releases: [Release]
    let metrics: [Metric]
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

    // "…:00.250Z" sorts before "…:00Z" as text, and "+08:00" names the same instant as "Z" with another date.
    /// `a` was observed no earlier than `b`. Plain UTC stamps of one shape (the common case, thousands of rows)
    /// compare as text; anything else — fractional seconds, an offset — by time.
    static func isAtLeastAsNew(_ a: [String: Any], than b: [String: Any]) -> Bool {
        let ta = timestampKey(for: a), tb = timestampKey(for: b)
        if ta.utf8.count == tb.utf8.count, ta.hasSuffix("Z"), tb.hasSuffix("Z"), !ta.contains("."), !tb.contains(".") { return ta >= tb }
        if let da = WorkspaceStore.snapshotTime(ta), let db = WorkspaceStore.snapshotTime(tb) { return da >= db }
        return ta >= tb
    }

    /// The UTC calendar day the row was observed on, whatever offset its stamp was written with.
    static func dayKey(_ row: [String: Any]) -> String {
        let ts = timestampKey(for: row)
        if ts.hasSuffix("Z") || ts.count == 10 { return String(ts.prefix(10)) }
        guard let date = WorkspaceStore.snapshotTime(ts) else { return String(ts.prefix(10)) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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
            let kind = (row["metricKind"] as? String ?? "cumulative").lowercased()
            if kind != "cumulative" {
                if !latestPerPlatform && kind == "delta" { passthroughRows.append(row) }
                continue
            }
            let day = CohortReviewEngine.dayKey(row)
            let bucketKey = latestPerPlatform ? "\(ep)|\(plat)" : "\(ep)|\(plat)|\(day)"
            if let existing = latestByBucket[bucketKey] {
                if CohortReviewEngine.isAtLeastAsNew(row, than: existing) {
                    latestByBucket[bucketKey] = row
                }
            } else {
                latestByBucket[bucketKey] = row
            }
        }

        return Array(latestByBucket.values) + passthroughRows
    }

    func computeCohortReview(for itemID: String) -> EpisodeCohortReview? {
        cohortReviewInput(for: itemID).map(CohortReviewEngine.compute)
    }

    func cohortReviewInput(for itemID: String) -> CohortReviewInput? {
        guard let item = items.first(where: { $0.id == itemID }) else { return nil }
        let works = (rawState["items"] as? [[String: Any]] ?? []).compactMap { row -> CohortReviewInput.Work? in
            guard let id = row["id"] as? String else { return nil }
            return .init(id: id, title: row["title"] as? String ?? id,
                         brand: row["brand"] as? String ?? "墨点实验室", scheduledAt: row["scheduledAt"] as? String)
        }
        let releases = allReleases().compactMap { row -> CohortReviewInput.Release? in
            guard let id = row["episodeId"] as? String, let date = row["publishedAt"] as? String else { return nil }
            return .init(episodeID: id, publishedAt: date)
        }
        let metrics = (rawState["metricSnapshots"] as? [[String: Any]] ?? []).compactMap { row -> CohortReviewInput.Metric? in
            guard let id = row["episodeId"] as? String, CohortReviewEngine.isActiveMetricRow(row) else { return nil }
            let values = row["values"] as? [String: Any] ?? [:]
            let likes = CohortReviewEngine.intMetric(values, key: "likes")
            let engagement = ["comments", "shares", "saves"].reduce(likes) { $0 + CohortReviewEngine.intMetric(values, key: $1) }
            return .init(episodeID: id, timestamp: CohortReviewEngine.timestampKey(for: row),
                         platform: row["platform"] as? String ?? "通用", views: CohortReviewEngine.intMetric(values, key: "views"),
                         likes: likes, engagement: engagement)
        }
        return .init(itemID: itemID, title: item.title, works: works, releases: releases, metrics: metrics)
    }
}

extension CohortReviewEngine {
    private typealias DatedMetric = (metric: CohortReviewInput.Metric, date: Date)
    private typealias BucketStats = (views: Int, likes: Int, engRate: Double)
    private static let windows: [(label: String, targetH: Double, minH: Double, maxH: Double)] = [
        ("D+1", 24, 6, 42), ("D+3", 72, 42, 108), ("D+7", 168, 108, 240),
    ]

    static func compute(_ input: CohortReviewInput) -> EpisodeCohortReview {
        var parsedDates: [String: Date?] = [:]
        func date(_ text: String?) -> Date? {
            guard let text else { return nil }
            if let cached = parsedDates[text] { return cached }
            let parsed = parseFlexibleDate(text)
            parsedDates.updateValue(parsed, forKey: text)
            return parsed
        }
        var published: [String: Date] = [:]
        for release in input.releases {
            guard let parsed = date(release.publishedAt) else { continue }
            published[release.episodeID] = min(published[release.episodeID] ?? parsed, parsed)
        }
        var metrics: [String: [DatedMetric]] = [:]
        var earliestMetric: [String: Date] = [:]
        for metric in input.metrics {
            guard let parsed = date(metric.timestamp) else { continue }
            metrics[metric.episodeID, default: []].append((metric, parsed))
            earliestMetric[metric.episodeID] = min(earliestMetric[metric.episodeID] ?? parsed, parsed)
        }
        let itemID = input.itemID
        let current = input.works.first { $0.id == itemID }
        let brand = current?.brand ?? "墨点实验室"
        let currentAnchor = published[itemID] ?? date(current?.scheduledAt) ?? earliestMetric[itemID]
        let currentByBucket = aggregateAgeBuckets(metrics[itemID] ?? [], anchorDate: currentAnchor)
        let peerItems = input.works.compactMap { work -> (id: String, title: String, brand: String, publishedAt: Date)? in
            guard work.id != itemID, let anchor = published[work.id] ?? date(work.scheduledAt) ?? earliestMetric[work.id] else { return nil }
            return (work.id, work.title, work.brand, anchor)
        }
        .sorted { $0.publishedAt > $1.publishedAt }

        let preferredPeers = peerItems.filter { $0.brand == brand }
        let candidatePeers = preferredPeers.isEmpty ? peerItems : preferredPeers

        var peerMatches: [String: (title: String, stats: BucketStats)] = [:]
        for peer in candidatePeers {
            for (label, stats) in aggregateAgeBuckets(metrics[peer.id] ?? [], anchorDate: peer.publishedAt)
                where stats.views > 0 && peerMatches[label] == nil {
                peerMatches[label] = (peer.title, stats)
            }
            if peerMatches.count == windows.count { break }
        }

        var buckets: [CohortAgeBucketSummary] = []
        for spec in windows {
            let cur = currentByBucket[spec.label]
            let matchedPeerTitle = peerMatches[spec.label]?.title
            let matchedPeerStats = peerMatches[spec.label]?.stats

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
            itemID: itemID,
            title: input.title,
            brand: brand,
            publishedAt: currentAnchor.map { ISO8601DateFormatter().string(from: $0) },
            buckets: buckets,
            headlineText: headline
        )
    }

    private static func aggregateAgeBuckets(_ snaps: [DatedMetric], anchorDate: Date?) -> [String: BucketStats] {
        guard let anchorDate, !snaps.isEmpty else { return [:] }
        var result: [String: BucketStats] = [:]
        for window in windows {
            var bestPerPlatform: [String: (diff: Double, metric: CohortReviewInput.Metric)] = [:]
            for (metric, date) in snaps {
                let hours = date.timeIntervalSince(anchorDate) / 3600
                guard hours >= window.minH && hours <= window.maxH else { continue }
                let diff = abs(hours - window.targetH)
                if let best = bestPerPlatform[metric.platform], best.diff <= diff { continue }
                bestPerPlatform[metric.platform] = (diff, metric)
            }
            guard !bestPerPlatform.isEmpty else { continue }
            let views = bestPerPlatform.values.reduce(0) { $0 + $1.metric.views }
            let likes = bestPerPlatform.values.reduce(0) { $0 + $1.metric.likes }
            let engagement = bestPerPlatform.values.reduce(0) { $0 + $1.metric.engagement }
            result[window.label] = (views, likes, views > 0 ? Double(engagement) / Double(views) * 100 : 0)
        }
        return result
    }
}

extension WorkspaceStore {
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

}
