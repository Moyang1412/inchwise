import Foundation

struct PublishedWork: Equatable, Identifiable {
    var id: String { platform + ":" + workID }
    let accountID: String
    let brand: String
    let platform: String
    let workID: String
    let title: String
    let url: String?
    let publishedAt: Date?
    let coverFileURL: URL?
    let views: Int?
    let likes: Int?
    let comments: Int?
    let shares: Int?
    let collects: Int?
    let viewsDelta: Int?
    let fetchedAt: Date?
    let linkedItemID: String?
    let hasReview: Bool
    /// What the platform sent besides the title: 抖音's text after its title line (see `WorkTitle`). nil elsewhere.
    var caption: String? = nil

    /// 抖音, 小红书 and 视频号 don't publish plays to anyone but the author: their lists may say 0 for videos.
    static let platformsWithoutPublicPlays: Set<String> = ["抖音", "小红书", "视频号"]
}

struct CalendarPublishEntry: Equatable {
    enum State: Equatable { case published, scheduled }
    let day: String
    let time: Date?
    let accountID: String?
    let brand: String
    let platform: String
    let title: String
    let state: State
    let workID: String?
    let itemID: String?
    var scheduleID: String? = nil
}

struct PublishedWorksIndex {
    let revision: Int
    let imageRevision: Int
    let works: [PublishedWork]
    let allAccounts: [PublishedWork]
    let indexByID: [String: Int]
    let matchedReleaseIndices: Set<Int>
}

struct PublishCalendarIndex {
    let revision: Int
    let timeZone: TimeZone
    let entries: [CalendarPublishEntry]
}

private struct PublicationTarget: Hashable {
    let itemID: String
    let platform: String
}

private struct BrandPlatform: Hashable {
    let brand: String
    let platform: String
}

private struct CalendarDayMemo {
    let calendar: Calendar
    var lastDay: (interval: DateInterval, label: String)?

    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    mutating func day(_ date: Date) -> String {
        if let lastDay, date >= lastDay.interval.start, date < lastDay.interval.end { return lastDay.label }
        let label = ReleaseEvidence.day(date)
        lastDay = calendar.dateInterval(of: .day, for: date).map { ($0, label) }
        return label
    }
}

extension WorkspaceStore {
    /// The brand a pre-3.0 item belonged to: its own field, else the rule its publish bundles used.
    static func legacyBrand(for item: ContentItem, row: [String: Any]) -> String {
        if let brand = row["brand"] as? String, !brand.isEmpty { return brand }
        if item.title.contains("莫扬") || item.tags.contains("我的世界") { return "莫扬" }
        return "墨点实验室"
    }

    /// Every account's own rows, before works shared by two accounts are folded into one.
    func publishedWorksOnEveryAccount() -> [PublishedWork] {
        publishedWorksIndex().allAccounts
    }

    func publishedWorks(accountID: String) -> [PublishedWork] {
        publishedWorksIndex().allAccounts.filter { $0.accountID == accountID }
    }

    func publishedWorks(brand: String) -> [PublishedWork] {
        publishedWorksIndex().works.filter { $0.brand == brand }
    }

    func allPublishedWorks() -> [PublishedWork] {
        publishedWorksIndex().works
    }

    func publishedWork(id: String) -> PublishedWork? {
        let cache = publishedWorksIndex()
        return cache.indexByID[id].map { cache.works[$0] }
    }

    func calendarEntries(fromDay: String, toDay: String) -> [CalendarPublishEntry] {
        guard fromDay <= toDay, ReleaseEvidence.civilDay(fromDay) != nil, ReleaseEvidence.civilDay(toDay) != nil else { return [] }
        let days = fromDay...toDay
        return publishCalendarIndex().entries.filter { days.contains($0.day) }
    }

    private func publishedWorksIndex() -> PublishedWorksIndex {
        if let cache = publishedWorksCache, cache.revision == snapshot.revision, cache.imageRevision == remoteImageRevision {
            return cache
        }
        let worksState = rawState["followerWorks"] as? [String: Any] ?? [:]
        let owns = followerWorksOwnership()
        let reviews = rawState["workReviews"] as? [String: Any] ?? [:]
        let releases = allReleases()
        let covers = workCoverFileURLs()
        var workIDsByPlatform: [String: Set<String>] = [:]
        let accountsAndWorks = accounts.compactMap { account -> (AccountRecord, [CachedFollowerWork])? in
            guard let entries = worksState[account.id] as? [Any], !entries.isEmpty, owns(account) else { return nil }
            let works = entries.prefix(Self.followerWorksKept).compactMap(CachedFollowerWork.init)
            if !releases.isEmpty { workIDsByPlatform[account.platform, default: []].formUnion(works.map { $0.work.id }) }
            return (account, works)
        }
        let matches = FollowerReleaseMatches(releases: releases, workIDsByPlatform: workIDsByPlatform)
        var matchedReleaseIndices = Set<Int>()
        var works: [PublishedWork] = []
        var orderByAccount: [String: [String: Int]] = [:]
        for (account, entries) in accountsAndWorks {
            for (offset, entry) in entries.enumerated() {
                let work = entry.work
                let id = account.platform + ":" + work.id
                let releaseIndex = matches.index(platform: account.platform, workID: work.id, accountID: account.id)
                let release = releaseIndex.map { releases[$0] }
                let publishedAt = work.publishedAt ?? release.flatMap(ReleaseEvidence.publicationDate)
                // 抖音 and 小红书 send 0 plays for every video they don't let you see the count of: unknown, not zero.
                let private0 = work.views == 0 && PublishedWork.platformsWithoutPublicPlays.contains(account.platform)
                let views = private0 ? nil : work.views
                var viewsDelta: Int?
                if let views, let prior = entry.previousValues?["views"] {
                    let (delta, overflow) = views.subtractingReportingOverflow(prior)
                    if !overflow { viewsDelta = delta }
                }
                if let releaseIndex, publishedAt != nil { matchedReleaseIndices.insert(releaseIndex) }
                if publishedAt == nil { orderByAccount[account.id, default: [:]][work.id] = entry.pageIndex ?? offset }
                let url = work.url ?? release?["publishedUrl"] as? String ?? release?["url"] as? String
                    ?? publishedWorkURL(platform: account.platform, workID: work.id)
                let named = WorkTitle.split(work.title, platform: account.platform)
                works.append(PublishedWork(accountID: account.id, brand: account.brand, platform: account.platform,
                    workID: work.id, title: named.title, url: url,
                    publishedAt: publishedAt, coverFileURL: covers.isEmpty ? nil : covers[workCoverFileKey(platform: account.platform, workID: work.id)],
                    views: views, likes: work.likes, comments: work.comments, shares: work.shares, collects: work.collects,
                    viewsDelta: viewsDelta, fetchedAt: entry.fetchedAt, linkedItemID: release?["episodeId"] as? String,
                    hasReview: reviews[id] != nil, caption: named.caption))
            }
        }
        works.sort { lhs, rhs in
            let leftDate = lhs.publishedAt ?? Date.distantPast
            let rightDate = rhs.publishedAt ?? Date.distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            let leftFetch = lhs.fetchedAt ?? Date.distantPast
            let rightFetch = rhs.fetchedAt ?? Date.distantPast
            if leftFetch != rightFetch { return leftFetch > rightFetch }
            if lhs.accountID != rhs.accountID { return lhs.accountID < rhs.accountID }
            if lhs.publishedAt == nil {
                return orderByAccount[lhs.accountID]?[lhs.workID, default: .max] ?? .max
                    < orderByAccount[rhs.accountID]?[rhs.workID, default: .max] ?? .max
            }
            return lhs.workID < rhs.workID
        }
        var indexByID: [String: Int] = [:]
        indexByID.reserveCapacity(works.count)
        var duplicates: [Int] = []
        for (offset, work) in works.enumerated() {
            let id = work.id
            if indexByID[id] != nil {
                duplicates.append(offset)
            } else {
                indexByID[id] = offset - duplicates.count
            }
        }
        var unique = works
        if !duplicates.isEmpty {
            // Duplicate bindings can exist in older workspaces. Filter once without dropping account-specific rows.
            let positions = Set(duplicates)
            unique = works.enumerated().compactMap { positions.contains($0.offset) ? nil : $0.element }
        }
        let cache = PublishedWorksIndex(revision: snapshot.revision, imageRevision: remoteImageRevision, works: unique,
              allAccounts: works, indexByID: indexByID,
              matchedReleaseIndices: matchedReleaseIndices)
        publishedWorksCache = cache
        return cache
    }

    private func publishedWorkURL(platform: String, workID: String) -> String? {
        let bytes = workID.utf8
        func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
        func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        switch platform {
        case "B站" where bytes.count == 12 && workID.hasPrefix("BV") && bytes.allSatisfy({ isDigit($0) || isLetter($0) }):
            return "https://www.bilibili.com/video/" + workID
        case "抖音" where (15...22).contains(bytes.count) && bytes.allSatisfy(isDigit):
            return "https://www.douyin.com/video/" + workID
        case "TikTok" where (15...22).contains(bytes.count) && bytes.allSatisfy(isDigit):
            return "https://www.tiktok.com/video/" + workID
        case "小红书" where bytes.count == 24 && bytes.allSatisfy({ isDigit($0) || (65...70).contains($0) || (97...102).contains($0) }):
            return "https://www.xiaohongshu.com/explore/" + workID
        case "YouTube" where bytes.count == 11 && bytes.allSatisfy({ isDigit($0) || isLetter($0) || $0 == 45 || $0 == 95 }):
            return "https://www.youtube.com/watch?v=" + workID
        default: return nil
        }
    }

    private func publishCalendarIndex() -> PublishCalendarIndex {
        let timeZone = TimeZone.current
        if let cache = publishCalendarCache, cache.revision == snapshot.revision, cache.timeZone == timeZone {
            return cache
        }
        let works = publishedWorksIndex()
        var days = CalendarDayMemo(timeZone: timeZone)
        var entries: [CalendarPublishEntry] = []
        var publishedAccounts: [PublicationTarget: Set<String>] = [:]
        for work in works.works {
            guard let date = work.publishedAt else { continue }
            entries.append(CalendarPublishEntry(day: days.day(date), time: date, accountID: work.accountID,
                brand: work.brand, platform: work.platform, title: work.title, state: .published, workID: work.id, itemID: nil))
            if let itemID = work.linkedItemID {
                publishedAccounts[PublicationTarget(itemID: itemID, platform: work.platform), default: []].insert(work.accountID)
            }
        }
        entries += calendarReleaseEntries(publishedAccounts: publishedAccounts, matchedReleases: works.matchedReleaseIndices, days: &days)
        entries += calendarScheduleEntries(publishedWorks: works.works)
        entries.sort {
            ($0.day, $0.time ?? .distantPast, $0.platform, $0.accountID ?? "", $0.workID ?? $0.itemID ?? $0.scheduleID ?? "")
                < ($1.day, $1.time ?? .distantPast, $1.platform, $1.accountID ?? "", $1.workID ?? $1.itemID ?? $1.scheduleID ?? "")
        }
        let cache = PublishCalendarIndex(revision: snapshot.revision, timeZone: timeZone, entries: entries)
        publishCalendarCache = cache
        return cache
    }

    private func calendarReleaseEntries(publishedAccounts: [PublicationTarget: Set<String>], matchedReleases: Set<Int>,
                                        days: inout CalendarDayMemo) -> [CalendarPublishEntry] {
        let releases = allReleases()
        guard releases.count > matchedReleases.count else { return [] }
        let accountsByID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let accountsByBrand = Dictionary(grouping: accounts.filter(\.enabled)) { BrandPlatform(brand: $0.brand, platform: $0.platform) }
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rowsByID = Dictionary((rawState["items"] as? [[String: Any]] ?? []).compactMap { row -> (String, [String: Any])? in
            (row["id"] as? String).map { ($0, row) }
        }, uniquingKeysWith: { first, _ in first })
        var dateMemo: [String: Date?] = [:]
        var seen = Set<String>()
        var locals: [CalendarPublishEntry] = []
        var publicationTargets = publishedAccounts
        var schedules: [(PublicationTarget, CalendarPublishEntry)] = []
        for (offset, release) in releases.enumerated() where !matchedReleases.contains(offset) {
            guard let itemID = release["episodeId"] as? String, let platform = release["platform"] as? String, !platform.isEmpty else { continue }
            let publishedAt = ReleaseEvidence.date(release["publishedAt"] as? String, memo: &dateMemo)
            let published = publishedAt != nil || (release["status"] as? String)?.lowercased() == "published"
                || (release["publishedUrl"] as? String)?.contains(where: { !$0.isWhitespace }) == true
            let rawDate = release[published ? "publishedAt" : "scheduledAt"] as? String
            let date = published ? publishedAt : ReleaseEvidence.date(rawDate, memo: &dateMemo)
            guard let date else { continue }
            let item = itemsByID[itemID]
            let explicitAccountID = (release["accountId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let brand = explicitAccountID.flatMap { accountsByID[$0]?.brand } ?? release["brand"] as? String
                ?? item.map { Self.legacyBrand(for: $0, row: rowsByID[itemID, default: [:]]) } ?? ""
            let candidates = accountsByBrand[BrandPlatform(brand: brand, platform: platform), default: []]
            let accountID = explicitAccountID ?? (candidates.count == 1 ? candidates.first?.id : nil)
            let title = (release["variantTitle"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? item?.title ?? itemID
            let key = PublicationTarget(itemID: itemID, platform: platform)
            let entry = CalendarPublishEntry(day: days.day(date), time: rawDate?.count == 10 ? nil : date, accountID: accountID,
                brand: brand, platform: platform, title: title,
                state: published ? .published : .scheduled, workID: nil, itemID: published ? nil : itemID)
            if published {
                let releaseID = release["id"] as? String
                if let releaseID, !seen.insert(releaseID).inserted { continue }
                publicationTargets[key, default: []].insert(accountID ?? "")
                locals.append(entry)
            } else {
                schedules.append((key, entry))
            }
        }
        locals += schedules.compactMap { key, entry in
            let published = publicationTargets[key, default: []]
            if !published.isEmpty && (entry.accountID == nil || published.contains(entry.accountID ?? "") || published.contains("")) { return nil }
            return entry
        }
        return locals
    }
}
