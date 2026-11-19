import Foundation

struct WorksRetrospective: Equatable {
    struct Work: Equatable {
        let itemID: String
        let title: String
        let publishedDay: String
        let coverPath: String?
        let platforms: [LatestEpisodeSummary.PlatformStats]
        let totalViews: Int?
        let engagements: Int?
        let engagementRate: Double?
        let followerGainOnPublishDay: Int?
        let hasConclusion: Bool
    }

    struct Period: Equatable {
        let startDay: String
        let endDay: String
        let workCount: Int
        let totalViews: Int?
        let medianViews: Int?
        let engagementRate: Double?
        let followerGain: Int?

        fileprivate static let empty = Period(startDay: "", endDay: "", workCount: 0, totalViews: nil,
                                               medianViews: nil, engagementRate: nil, followerGain: nil)
    }

    let current: Period
    let previous: Period
    let works: [Work]
}

extension WorkspaceStore {
    /// With no day count, the current period starts on the earliest first publication and has no comparison period.
    func worksRetrospective(days: Int?, endingOn day: String) -> WorksRetrospective {
        guard let end = ReleaseEvidence.civilDay(day), let cutoff = ReleaseEvidence.cutoff(after: end),
              days.map({ $0 > 0 }) ?? true else {
            return WorksRetrospective(current: .empty, previous: .empty, works: [])
        }

        let history = publishedWorkHistory(before: cutoff)
        let currentDays: ClosedRange<String>
        let previousDays: ClosedRange<String>?
        if let days {
            guard let start = Self.shiftDateString(day, byDays: 1 - days), start <= day,
                  let previousEnd = Self.shiftDateString(start, byDays: -1), previousEnd < start,
                  let previousStart = Self.shiftDateString(previousEnd, byDays: 1 - days),
                  previousStart <= previousEnd, ReleaseEvidence.civilDay(previousStart) != nil else {
                return WorksRetrospective(current: .empty, previous: .empty, works: [])
            }
            currentDays = start...day
            previousDays = previousStart...previousEnd
        } else {
            let start = history.firstPublicationByItem.values.min().map(ReleaseEvidence.day) ?? day
            currentDays = start...day
            previousDays = nil
        }

        let hasPublishedWorks = !history.firstPublicationByItem.isEmpty
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var publicationDays: [Date: String] = [:]
        var current: [(item: ContentItem, date: Date, day: String)] = []
        var previousMetrics: [RetrospectiveMetrics] = []
        for (itemID, date) in history.firstPublicationByItem {
            let publishedDay = publicationDays[date] ?? ReleaseEvidence.day(date)
            publicationDays[date] = publishedDay
            if currentDays.contains(publishedDay), let item = itemsByID[itemID] {
                current.append((item, date, publishedDay))
            } else if previousDays?.contains(publishedDay) == true {
                let platforms = publishedPlatformStats(itemID: itemID,
                    releases: history.releasesByItem[itemID, default: []], before: cutoff)
                previousMetrics.append(RetrospectiveMetrics(platforms: platforms))
            }
        }
        current.sort { ($0.date, $0.item.id) > ($1.date, $1.item.id) }

        let currentBaseline = Self.shiftDateString(currentDays.lowerBound, byDays: -1)
        let previousBaseline = previousDays.flatMap { Self.shiftDateString($0.lowerBound, byDays: -1) }
        var followerDates = Set([day, currentBaseline, previousDays?.upperBound, previousBaseline].compactMap { $0 })
        var priorDayByPublication: [String: String] = [:]
        for publishedDay in Set(current.map(\.day)) {
            priorDayByPublication[publishedDay] = Self.shiftDateString(publishedDay, byDays: -1)
            followerDates.insert(publishedDay)
        }
        followerDates.formUnion(priorDayByPublication.values)
        let followerTotals = hasPublishedWorks
            ? FollowerInsightData.followerTotals(accounts: accounts, snapshots: accountSnapshots, dates: followerDates)
            : [:]

        let covers = quickLookCoverPaths(for: current.map(\.item))
        let conclusions = current.isEmpty ? [] : postReviewConclusionIDs()
        let works = current.map { publication -> WorksRetrospective.Work in
            let item = publication.item
            let platforms = publishedPlatformStats(itemID: item.id,
                releases: history.releasesByItem[item.id, default: []], before: cutoff)
            let metrics = RetrospectiveMetrics(platforms: platforms)
            let prior = priorDayByPublication[publication.day].flatMap { followerTotals[$0] }
            let followerGain = FollowerInsightData.difference(from: prior, to: followerTotals[publication.day])
            return WorksRetrospective.Work(itemID: item.id, title: item.title, publishedDay: publication.day,
                coverPath: covers[item.id], platforms: platforms, totalViews: metrics.views,
                engagements: metrics.engagements, engagementRate: metrics.workEngagementRate,
                followerGainOnPublishDay: followerGain, hasConclusion: conclusions.contains(item.id))
        }

        let currentPeriod = RetrospectiveMetrics.period(currentDays,
            metrics: works.map { RetrospectiveMetrics(views: $0.totalViews, engagements: $0.engagements) },
            followerGain: FollowerInsightData.difference(from: currentBaseline.flatMap { followerTotals[$0] },
                                                        to: followerTotals[day]))
        let previousPeriod = previousDays.map { days in
            RetrospectiveMetrics.period(days, metrics: previousMetrics,
                followerGain: FollowerInsightData.difference(from: previousBaseline.flatMap { followerTotals[$0] },
                                                            to: followerTotals[days.upperBound]))
        }
        return WorksRetrospective(current: currentPeriod, previous: previousPeriod ?? .empty, works: works)
    }

    private func postReviewConclusionIDs() -> Set<String> {
        Set((rawState["items"] as? [[String: Any]] ?? []).compactMap { row in
            guard let conclusion = row["postReviewConclusion"] as? [String: String], !conclusion.isEmpty else { return nil }
            return row["id"] as? String
        })
    }
}

private struct RetrospectiveMetrics {
    let views: Int?
    let engagements: Int?

    init(views: Int?, engagements: Int?) {
        self.views = views
        self.engagements = engagements
    }

    init(platforms: [LatestEpisodeSummary.PlatformStats]) {
        views = ReleaseEvidence.sumCounts(platforms.compactMap(\.views))
        engagements = ReleaseEvidence.sumCounts(platforms.flatMap { [$0.likes, $0.comments, $0.shares, $0.saves].compactMap { $0 } })
    }

    var workEngagementRate: Double? {
        guard let views, let engagements, views > 0, engagements > 0 else { return nil }
        return min(1, Double(engagements) / Double(views))
    }

    static func period(_ days: ClosedRange<String>, metrics: [Self], followerGain: Int?) -> WorksRetrospective.Period {
        let views = metrics.compactMap(\.views).sorted()
        var pairedViews = 0.0
        var pairedEngagements = 0.0
        for metric in metrics {
            if let views = metric.views, let engagements = metric.engagements {
                pairedViews += Double(views)
                pairedEngagements += Double(engagements)
            }
        }
        let median: Int?
        if views.isEmpty {
            median = nil
        } else {
            let upper = views[views.count / 2]
            let lower = views[(views.count - 1) / 2]
            median = lower + (upper - lower) / 2
        }
        return WorksRetrospective.Period(startDay: days.lowerBound, endDay: days.upperBound, workCount: metrics.count,
            totalViews: ReleaseEvidence.sumCounts(views), medianViews: median,
            engagementRate: pairedViews > 0 ? pairedEngagements / pairedViews : nil, followerGain: followerGain)
    }
}
