import Foundation

/// How a video's numbers grew after it went up: a dated sample each time its account's works are fetched (每天自动刷新
/// makes that daily), kept for its first 30 days — after that a video has mostly stopped growing.
/// Stored in state.json as `followerWorkHistory[accountID][workID] = [{at, views, likes, comments, shares, saves}]`.
struct WorkGrowthSample: Equatable {
    let at: Date
    let values: [String: Int]

    var row: [String: Any] {
        var row: [String: Any] = ["at": at.ISO8601Format()]
        for (key, value) in values { row[key] = value }
        return row
    }

    init(at: Date, values: [String: Int]) {
        self.at = at
        self.values = values
    }

    init?(_ entry: Any) {
        guard let row = entry as? [String: Any], let at = CachedFollowerWork.date(row["at"]) else { return nil }
        self.at = at
        values = row.compactMapValues { $0 as? Int }
    }
}

enum WorkGrowthHistory {
    static let stateKey = "followerWorkHistory"
    /// Samples are taken while a video is this young.
    static let window: TimeInterval = 30 * 86_400
    /// A fetch this soon after the last sample replaces it (a manual refresh after the daily one).
    static let mergeInterval: TimeInterval = 3 * 3_600
    static let maxSamples = 45
    /// A video whose newest sample is older than this is dropped from the history.
    static let keepFor: TimeInterval = 120 * 86_400

    /// The history after one fetch of an account's works. `values` are the counts as stored (hidden plays left out).
    static func adding(_ works: [(id: String, publishedAt: Date?, values: [String: Int])], at observedAt: Date,
                       to history: [String: Any]) -> [String: Any] {
        var next = history.filter { _, rows in
            guard let last = (rows as? [Any])?.last.flatMap(WorkGrowthSample.init) else { return false }
            return observedAt.timeIntervalSince(last.at) <= keepFor
        }
        for work in works {
            guard let published = work.publishedAt, !work.values.isEmpty else { continue }
            let age = observedAt.timeIntervalSince(published)
            guard age >= 0, age <= window else { continue }
            var samples = (next[work.id] as? [Any] ?? []).compactMap(WorkGrowthSample.init).filter { $0.at < observedAt }
            if let last = samples.last, observedAt.timeIntervalSince(last.at) < mergeInterval { samples.removeLast() }
            samples.append(WorkGrowthSample(at: observedAt, values: work.values))
            next[work.id] = samples.suffix(maxSamples).map(\.row)
        }
        return next
    }
}

/// One video's growth by one count (播放, or 赞 where plays are private): (age since publishing, cumulative count).
struct WorkGrowthCurve: Equatable {
    struct Point: Equatable { let age: TimeInterval; let value: Double }

    let points: [Point]

    /// A first sample this soon after publishing lets the curve start from 0 at publishing.
    static let anchorWithin: TimeInterval = 2 * 86_400

    init(points: [Point]) { self.points = points }

    init?(samples: [WorkGrowthSample], publishedAt: Date?, metric: String) {
        guard let publishedAt else { return nil }
        var points = samples.compactMap { sample -> Point? in
            guard let value = sample.values[metric] else { return nil }
            return Point(age: max(sample.at.timeIntervalSince(publishedAt), 0), value: Double(value))
        }.sorted { $0.age < $1.age }
        guard let first = points.first else { return nil }
        if first.age > 0, first.age <= Self.anchorWithin { points.insert(Point(age: 0, value: 0), at: 0) }
        self.points = points
    }

    var age: TimeInterval { points.last?.age ?? 0 }
    var latest: Double { points.last?.value ?? 0 }
    /// Real samples (not the 0 at publishing).
    var sampleCount: Int { points.filter { $0.age > 0 || $0.value > 0 }.count }

    /// The count at an age, read off the line between the samples around it; nil outside what was sampled.
    func value(at age: TimeInterval) -> Double? {
        guard let first = points.first, let last = points.last, age >= first.age, age <= last.age else { return nil }
        guard let upper = points.firstIndex(where: { $0.age >= age }) else { return nil }
        let b = points[upper]
        guard upper > 0, b.age > age else { return b.value }
        let a = points[upper - 1]
        return a.value + (b.value - a.value) * (age - a.age) / max(b.age - a.age, 1)
    }
}

/// This video's count against the account's other videos *at the same age* — what 「比平常」 on old totals can't say
/// about a video that's two days old.
struct WorkGrowthComparison: Equatable {
    let curve: WorkGrowthCurve
    /// The median of the peers at each age of the grid (nil where fewer than `minimumPeers` were sampled then).
    let medianCurve: [WorkGrowthCurve.Point]
    /// At this video's current age: the peers' median, and how many peers it was taken over.
    let medianNow: Double?
    let peersNow: Int

    static func make(for curve: WorkGrowthCurve, peers: [WorkGrowthCurve], gridSteps: Int = 24) -> WorkGrowthComparison {
        let span = max(curve.age, 1)
        let grid = (0...gridSteps).map { span * Double($0) / Double(gridSteps) }
        var medianCurve: [WorkGrowthCurve.Point] = []
        for age in grid {
            let values = peers.compactMap { $0.value(at: age) }
            if values.count >= WorkComparison.minimumPeers, let median = WorkComparison.median(values) {
                medianCurve.append(.init(age: age, value: median))
            }
        }
        let now = peers.compactMap { $0.value(at: curve.age) }
        let enough = now.count >= WorkComparison.minimumPeers
        return WorkGrowthComparison(curve: curve, medianCurve: medianCurve,
                                    medianNow: enough ? WorkComparison.median(now) : nil, peersNow: now.count)
    }

    /// 「发布 3 天」「发布 18 小时」
    static func ageText(_ age: TimeInterval) -> String {
        let hours = age / 3_600
        if hours < 48 { return "发布 \(max(Int(hours.rounded()), 1)) 小时" }
        return "发布 \(Int((age / 86_400).rounded())) 天"
    }
}

extension WorkspaceStore {
    func workGrowthSamples(accountID: String, workID: String) -> [WorkGrowthSample] {
        let account = (rawState[WorkGrowthHistory.stateKey] as? [String: Any])?[accountID] as? [String: Any]
        return (account?[workID] as? [Any] ?? []).compactMap(WorkGrowthSample.init)
    }

    /// The curve of every video of an account that has samples, by the count named (`views`, `likes`…).
    func workGrowthCurves(accountID: String, metric: String, works: [PublishedWork]) -> [String: WorkGrowthCurve] {
        var curves: [String: WorkGrowthCurve] = [:]
        for work in works where work.accountID == accountID {
            let samples = workGrowthSamples(accountID: accountID, workID: work.workID)
            if let curve = WorkGrowthCurve(samples: samples, publishedAt: work.publishedAt, metric: metric) { curves[work.id] = curve }
        }
        return curves
    }

    /// When the first sample anywhere was taken: 「从 11 月 23 日起记录」.
    var workGrowthStartedAt: Date? {
        let all = rawState[WorkGrowthHistory.stateKey] as? [String: Any] ?? [:]
        return all.values.compactMap { $0 as? [String: Any] }.flatMap(\.values)
            .compactMap { ($0 as? [Any])?.first.flatMap(WorkGrowthSample.init)?.at }.min()
    }
}
