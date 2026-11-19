import Foundation

struct LatestEpisodeSummary: Equatable {
    struct PlatformStats: Equatable {
        let platform: String
        let views: Int?
        let likes: Int?
        let comments: Int?
        let shares: Int?
        let saves: Int?
        let url: String?
    }

    let itemID: String
    let title: String
    let publishedDay: String
    let coverPath: String?
    let platforms: [PlatformStats]
    let totalViews: Int?
    let previousTotalViews: Int?
    let followerGainOnPublishDay: Int?
}

struct PublishedWorkHistory {
    struct Publication {
        let itemID: String
        let date: Date

        fileprivate func precedes(_ other: Publication) -> Bool {
            (date, itemID) < (other.date, other.itemID)
        }
    }

    let latestRelease: Publication?
    let latestWork: Publication?
    let previousWork: Publication?
    let firstPublicationByItem: [String: Date]
    let releasesByItem: [String: [[String: Any]]]

    fileprivate init(items: [ContentItem], releases: [[String: Any]], before cutoff: Date) {
        let itemIDs = Set(items.lazy.map(\.id))
        var latestRelease: Publication?
        var publicationDates: [String: Date?] = [:]
        var firstPublicationByItem: [String: Date] = [:]
        var releasesByItem: [String: [[String: Any]]] = [:]
        for release in releases {
            guard let itemID = release["episodeId"] as? String, itemIDs.contains(itemID) else { continue }
            if let date = ReleaseEvidence.date(release["publishedAt"] as? String, memo: &publicationDates) {
                guard date < cutoff else { continue }
                let publication = Publication(itemID: itemID, date: date)
                if latestRelease.map({ $0.precedes(publication) }) ?? true {
                    latestRelease = publication
                }
                firstPublicationByItem[itemID] = min(firstPublicationByItem[itemID] ?? date, date)
            } else if !ReleaseEvidence.isPublished(release) {
                continue
            }
            releasesByItem[itemID, default: []].append(release)
        }

        var latestWork: Publication?
        var previousWork: Publication?
        for (itemID, date) in firstPublicationByItem {
            let publication = Publication(itemID: itemID, date: date)
            if latestWork.map({ $0.precedes(publication) }) ?? true {
                previousWork = latestWork
                latestWork = publication
            } else if previousWork.map({ $0.precedes(publication) }) ?? true {
                previousWork = publication
            }
        }
        self.latestRelease = latestRelease
        self.latestWork = latestWork
        self.previousWork = previousWork
        self.firstPublicationByItem = firstPublicationByItem
        self.releasesByItem = releasesByItem
    }
}

extension WorkspaceStore {
    func publishedWorkHistory(before cutoff: Date) -> PublishedWorkHistory {
        PublishedWorkHistory(items: items, releases: allReleases(), before: cutoff)
    }

    func latestEpisodeSummary(endingOn day: String) -> LatestEpisodeSummary? {
        guard let date = ReleaseEvidence.civilDay(day), let cutoff = ReleaseEvidence.cutoff(after: date) else { return nil }
        let history = publishedWorkHistory(before: cutoff)
        guard let work = history.latestWork, let item = items.first(where: { $0.id == work.itemID }) else { return nil }

        let platforms = publishedPlatformStats(itemID: work.itemID,
            releases: history.releasesByItem[work.itemID, default: []], before: cutoff)
        let previousTotalViews = history.previousWork.flatMap { previous in
            let samples = latestReleaseMetricSamples(itemID: previous.itemID,
                publishedReleases: history.releasesByItem[previous.itemID, default: []], before: cutoff, requiring: "views")
            let views = samples.compactMap { platform, sample in
                platform.isEmpty ? nil : ReleaseEvidence.count(sample.values["views"])
            }
            return ReleaseEvidence.sumCounts(views)
        }
        let publishedDay = ReleaseEvidence.day(work.date)
        let followerGain = Self.shiftDateString(publishedDay, byDays: -1).flatMap { priorDay in
            let totals = FollowerInsightData.followerTotals(accounts: accounts, snapshots: accountSnapshots,
                                                           dates: [publishedDay, priorDay])
            return FollowerInsightData.difference(from: totals[priorDay], to: totals[publishedDay])
        }
        return LatestEpisodeSummary(itemID: work.itemID, title: item.title, publishedDay: publishedDay,
                                    coverPath: quickLookCoverPath(for: item), platforms: platforms,
                                    totalViews: ReleaseEvidence.sumCounts(platforms.compactMap(\.views)),
                                    previousTotalViews: previousTotalViews, followerGainOnPublishDay: followerGain)
    }

    func publishedPlatformStats(itemID: String, releases: [[String: Any]], before cutoff: Date)
        -> [LatestEpisodeSummary.PlatformStats] {
        let candidates = Dictionary(grouping: releases, by: { $0["platform"] as? String ?? "" })
        let metrics = latestReleaseMetricSamples(itemID: itemID, candidates: candidates,
                                                 before: cutoff, preferring: "views")
        return candidates
            .compactMap { platform, releases -> LatestEpisodeSummary.PlatformStats? in
                guard !platform.isEmpty else { return nil }
                let sample = metrics[platform]
                let values = sample?.values
                let url = sample.flatMap { publishedReleaseURL($0.release) } ?? latestPublishedURL(in: releases)
                return LatestEpisodeSummary.PlatformStats(
                    platform: platform, views: ReleaseEvidence.count(values?["views"]),
                    likes: ReleaseEvidence.count(values?["likes"]), comments: ReleaseEvidence.count(values?["comments"]),
                    shares: ReleaseEvidence.count(values?["shares"]), saves: ReleaseEvidence.count(values?["saves"]), url: url
                )
            }
            .sorted {
                let lhs = $0.views ?? -1
                let rhs = $1.views ?? -1
                return lhs == rhs ? $0.platform < $1.platform : lhs > rhs
            }

    }

    private func publishedReleaseURL(_ release: [String: Any]) -> String? {
        for field in ["publishedUrl", "url"] {
            if let url = (release[field] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
                return url
            }
        }
        return nil
    }

    private func latestPublishedURL(in releases: [[String: Any]]) -> String? {
        releases.compactMap { release -> (date: Date, id: String, url: String)? in
            guard let url = publishedReleaseURL(release) else { return nil }
            return (ReleaseEvidence.publicationDate(release) ?? .distantPast, release["id"] as? String ?? "", url)
        }.max { ($0.date, $0.id, $0.url) < ($1.date, $1.id, $1.url) }?.url
    }
}
