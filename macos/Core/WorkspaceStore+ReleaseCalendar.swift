import CoreFoundation
import Foundation

struct PublishMarker: Equatable {
    let day: String
    let itemID: String
    let title: String
    let platforms: [String]
}

enum ReleaseCalendarState: String {
    case published, scheduled, awaitingUser, planned, failed
}

struct ReleaseCalendarInfo: Equatable {
    let state: ReleaseCalendarState
    let views: Int?
}

struct ReleaseMetricSample {
    let release: [String: Any]
    let values: [String: Any]
    fileprivate let rank: (priority: Int, observed: Date, captured: String, id: String)
}

enum ReleaseEvidence {
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    private static let civilDayStyle = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .autoupdatingCurrent)
        .year().month().day()

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func civilDay(_ raw: String) -> Date? {
        guard raw.utf8.count == 10, !raw.hasPrefix("0000"),
              let date = try? civilDayStyle.parse(raw), civilDayStyle.format(date) == raw else { return nil }
        return date
    }

    static func date(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // A date without a time already denotes a calendar day in the workspace.
        return trimmed.utf8.count == 10 ? civilDay(trimmed) : ContentPipeline.date(trimmed)
    }

    static func date(_ raw: String?, memo: inout [String: Date?]) -> Date? {
        guard let raw else { return nil }
        if let cached = memo[raw] { return cached }
        let parsed = date(raw)
        memo[raw] = .some(parsed)
        return parsed
    }

    static func publicationDate(_ release: [String: Any]) -> Date? {
        (release["publishedAt"] as? String).flatMap(date)
    }

    static func cutoff(after date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.dateInterval(of: .day, for: date)?.end
    }

    static func isPublished(_ release: [String: Any]) -> Bool {
        (release["status"] as? String)?.lowercased() == "published"
            || (release["publishedUrl"] as? String)?.contains(where: { !$0.isWhitespace }) == true
            || publicationDate(release) != nil
    }

    static func count(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let count = value as? Int, count >= 0 else { return nil }
        return count
    }

    static func sumCounts(_ counts: [Int]) -> Int? {
        guard !counts.isEmpty else { return nil }
        var total = 0
        for count in counts {
            let sum = total.addingReportingOverflow(count)
            guard !sum.overflow else { return nil }
            total = sum.partialValue
        }
        return total
    }
}

extension WorkspaceStore {
    func publishMarkers(from: String, to: String) -> [PublishMarker] {
        guard from <= to, from.utf8.count == 10, to.utf8.count == 10,
              ReleaseEvidence.date(from) != nil, ReleaseEvidence.date(to) != nil else { return [] }
        struct MarkerKey: Hashable {
            let day: String
            let itemID: String
        }
        var platformsByMarker: [MarkerKey: Set<String>] = [:]
        for release in allReleases() {
            guard let itemID = release["episodeId"] as? String, !itemID.isEmpty,
                  let platform = release["platform"] as? String, !platform.isEmpty,
                  let publishedAt = ReleaseEvidence.publicationDate(release) else { continue }
            let day = ReleaseEvidence.day(publishedAt)
            guard (from...to).contains(day) else { continue }
            platformsByMarker[MarkerKey(day: day, itemID: itemID), default: []].insert(platform)
        }
        guard !platformsByMarker.isEmpty else { return [] }
        let titles = Dictionary(items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return platformsByMarker.keys
            .sorted { ($0.day, $0.itemID) < ($1.day, $1.itemID) }
            .map { key in
                PublishMarker(day: key.day, itemID: key.itemID, title: titles[key.itemID] ?? key.itemID,
                              platforms: platformsByMarker[key, default: []].sorted())
            }
    }

    func releaseCalendarInfo(itemID: String, platform: String) -> ReleaseCalendarInfo {
        let releases = allReleases().filter {
            $0["episodeId"] as? String == itemID && $0["platform"] as? String == platform
        }
        let published = releases.filter(ReleaseEvidence.isPublished)
        if !published.isEmpty {
            return publishedCalendarInfo(itemID: itemID, platform: platform, releases: published)
        }
        let sidecarState = SidecarReleaseCalendarReader.taskState(
            itemID: itemID, platform: Self.platformSlug(for: platform),
            environment: integrationCredentials.environment,
            isolatedRoot: integrationCredentials.usesKeychain ? nil : appRoot
        )
        if sidecarState == "published" {
            let targets = releases.isEmpty ? [["platform": platform]] : releases
            return publishedCalendarInfo(itemID: itemID, platform: platform, releases: targets)
        }
        let nativeState = releases
            .sorted { releaseUpdateTimestamp($0) > releaseUpdateTimestamp($1) }
            .compactMap { calendarState($0["status"] as? String) }
            .first
        return ReleaseCalendarInfo(state: calendarState(sidecarState) ?? nativeState ?? .planned, views: nil)
    }

    private func releaseUpdateTimestamp(_ release: [String: Any]) -> String {
        release["updatedAt"] as? String ?? release["observedAt"] as? String
            ?? release["capturedAt"] as? String ?? release["createdAt"] as? String ?? ""
    }

    private func calendarState(_ status: String?) -> ReleaseCalendarState? {
        switch status?.lowercased() {
        case "scheduled": return .scheduled
        case "awaiting_user", "filled": return .awaitingUser
        case "failed", "not_logged_in", "stopped": return .failed
        case "planned", "pending", "running", "ready", "staged", "skipped": return .planned
        default: return nil
        }
    }

    private func publishedCalendarInfo(itemID: String, platform: String, releases: [[String: Any]]) -> ReleaseCalendarInfo {
        let values = latestReleaseMetrics(itemID: itemID, publishedReleases: releases, requiring: "views")[platform]
        return ReleaseCalendarInfo(state: .published, views: ReleaseEvidence.count(values?["views"]))
    }

    func latestReleaseMetrics(
        itemID: String, publishedReleases: [[String: Any]], through day: String? = nil,
        requiring key: String? = nil
    ) -> [String: [String: Any]] {
        let cutoff = day.flatMap(ReleaseEvidence.date).flatMap(ReleaseEvidence.cutoff(after:))
        if day != nil && cutoff == nil { return [:] }
        return latestReleaseMetricSamples(itemID: itemID, publishedReleases: publishedReleases,
                                          before: cutoff, requiring: key).mapValues(\.values)
    }

    func latestReleaseMetricSamples(
        itemID: String, publishedReleases: [[String: Any]], before cutoff: Date?,
        requiring key: String? = nil, preferring preferredKey: String? = nil
    ) -> [String: ReleaseMetricSample] {
        let candidates = Dictionary(grouping: publishedReleases, by: { $0["platform"] as? String ?? "" })
        return latestReleaseMetricSamples(itemID: itemID, candidates: candidates, before: cutoff,
                                          requiring: key, preferring: preferredKey)
    }

    func latestReleaseMetricSamples(
        itemID: String, candidates: [String: [[String: Any]]], before cutoff: Date?,
        requiring key: String? = nil, preferring preferredKey: String? = nil
    ) -> [String: ReleaseMetricSample] {
        guard !candidates.isEmpty else { return [:] }
        var observedDates: [String: Date?] = [:]
        var latest: [String: ReleaseMetricSample] = [:]
        for row in releaseMetricRows(for: itemID) {
            guard let platform = row["platform"] as? String, let releases = candidates[platform],
                  CohortReviewEngine.isActiveMetricRow(row),
                  (row["metricKind"] as? String ?? "cumulative").lowercased() == "cumulative",
                  let values = row["values"] as? [String: Any], !values.isEmpty,
                  key.map({ ReleaseEvidence.count(values[$0]) != nil }) ?? true else { continue }
            let releaseID = row["releaseId"] as? String
            let accountID = row["accountId"] as? String
            var matches = releases.lazy.filter { release in
                if let releaseID, releaseID != release["id"] as? String { return false }
                if let accountID, let releaseAccountID = release["accountId"] as? String, accountID != releaseAccountID { return false }
                return true
            }.makeIterator()
            // Without a release ID, accept legacy item/platform metrics only when this association is unique.
            guard let release = matches.next(), matches.next() == nil,
                  let observed = ReleaseEvidence.date(CohortReviewEngine.timestampKey(for: row), memo: &observedDates),
                  cutoff.map({ observed < $0 }) ?? true else { continue }
            let captured = row["capturedAt"] as? String ?? ""
            let id = row["id"] as? String ?? ""
            let priority = preferredKey.map { ReleaseEvidence.count(values[$0]) != nil ? 1 : 0 } ?? 0
            let rank = (priority, observed, captured, id)
            if let existing = latest[platform], existing.rank > rank { continue }
            latest[platform] = ReleaseMetricSample(release: release, values: values, rank: rank)
        }
        return latest
    }

    private func releaseMetricRows(for itemID: String) -> [[String: Any]] {
        if let cache = releaseMetricRowsCache, cache.revision == snapshot.revision {
            return cache.byItem[itemID, default: []]
        }
        var byItem: [String: [[String: Any]]] = [:]
        for row in rawState["metricSnapshots"] as? [[String: Any]] ?? [] {
            guard let id = row["episodeId"] as? String else { continue }
            byItem[id, default: []].append(row)
        }
        releaseMetricRowsCache = (snapshot.revision, byItem)
        return byItem[itemID, default: []]
    }
}
