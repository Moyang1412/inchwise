import Foundation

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

}
