import Foundation

enum PublishScheduleStatus: String, CaseIterable, Equatable, Sendable {
    case drafting = "待写稿"
    case producing = "制作中"
    case scheduled = "已排期"
}

struct PublishScheduleRecord: Equatable, Sendable {
    let id: String
    var title: String
    var brand: String
    var platforms: [String]
    var scheduledDay: String
    var status: String
    var notes: String
    var benchmarkVideoID: String?
    var linkedWorkID: String?
    let createdAt: String
    var updatedAt: String

    var statusEnum: PublishScheduleStatus {
        PublishScheduleStatus(rawValue: status) ?? .drafting
    }

    init(
        id: String,
        title: String,
        brand: String,
        platforms: [String],
        scheduledDay: String,
        status: String = PublishScheduleStatus.scheduled.rawValue,
        notes: String = "",
        benchmarkVideoID: String? = nil,
        linkedWorkID: String? = nil,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.title = title
        self.brand = brand
        self.platforms = platforms
        self.scheduledDay = scheduledDay
        self.status = status
        self.notes = notes
        self.benchmarkVideoID = benchmarkVideoID
        self.linkedWorkID = linkedWorkID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init?(row: Any) {
        guard let dict = row as? [String: Any],
              let id = (dict["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
              let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              let brand = (dict["brand"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty,
              let rawDay = (dict["scheduledDay"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              ReleaseEvidence.civilDay(rawDay) != nil else {
            return nil
        }
        let rawPlatforms = (dict["platforms"] as? [Any] ?? [])
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let platforms = rawPlatforms.filter { seen.insert($0).inserted }
        guard !platforms.isEmpty else { return nil }

        let rawStatus = (dict["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let status = PublishScheduleStatus(rawValue: rawStatus)?.rawValue ?? PublishScheduleStatus.scheduled.rawValue
        let notes = dict["notes"] as? String ?? ""
        let benchmarkVideoID = (dict["benchmarkVideoID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let linkedWorkID = (dict["linkedWorkID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let createdAt = (dict["createdAt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let updatedAt = (dict["updatedAt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? createdAt

        self.id = id
        self.title = title
        self.brand = brand
        self.platforms = platforms
        self.scheduledDay = rawDay
        self.status = status
        self.notes = notes
        self.benchmarkVideoID = (benchmarkVideoID?.isEmpty == false) ? benchmarkVideoID : nil
        self.linkedWorkID = (linkedWorkID?.isEmpty == false) ? linkedWorkID : nil
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var row: [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "title": title,
            "brand": brand,
            "platforms": platforms,
            "scheduledDay": scheduledDay,
            "status": status,
            "notes": notes,
            "createdAt": createdAt,
            "updatedAt": updatedAt,
        ]
        if let benchmarkVideoID, !benchmarkVideoID.isEmpty {
            dict["benchmarkVideoID"] = benchmarkVideoID
        }
        if let linkedWorkID, !linkedWorkID.isEmpty {
            dict["linkedWorkID"] = linkedWorkID
        }
        return dict
    }
}

extension WorkspaceStore {
    private static let scheduleISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func publishSchedules(brand: String? = nil) -> [PublishScheduleRecord] {
        let rows = rawState["publishSchedules"] as? [Any] ?? []
        let all = rows.compactMap(PublishScheduleRecord.init(row:))
        let filtered = brand.flatMap { b -> [PublishScheduleRecord]? in
            let clean = b.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : all.filter { $0.brand == clean }
        } ?? all
        return filtered.sorted {
            ($0.scheduledDay, $0.updatedAt, $0.id) < ($1.scheduledDay, $1.updatedAt, $1.id)
        }
    }

    func publishSchedule(id: String) -> PublishScheduleRecord? {
        publishSchedules().first { $0.id == id }
    }

    @discardableResult
    func createPublishSchedule(
        title: String,
        brand: String,
        platforms: [String],
        scheduledDay: String,
        status: String = PublishScheduleStatus.scheduled.rawValue,
        notes: String = "",
        benchmarkVideoID: String? = nil,
        linkedWorkID: String? = nil,
        now: Date = Date()
    ) throws -> PublishScheduleRecord {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw AccountInputError.message("请填写选题标题。") }
        let cleanBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBrand.isEmpty else { throw AccountInputError.message("请选择或填写品牌名称。") }
        var seen = Set<String>()
        let cleanPlatforms = platforms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !cleanPlatforms.isEmpty else { throw AccountInputError.message("请至少选择一个发布平台。") }
        let cleanDay = scheduledDay.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ReleaseEvidence.civilDay(cleanDay) != nil else {
            throw AccountInputError.message("预计发布日期无效，请使用 YYYY-MM-DD 格式。")
        }
        let cleanStatus = PublishScheduleStatus(rawValue: status.trimmingCharacters(in: .whitespacesAndNewlines))?.rawValue
            ?? PublishScheduleStatus.scheduled.rawValue
        let stamp = Self.scheduleISOFormatter.string(from: now)
        let record = PublishScheduleRecord(
            id: "sched_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased(),
            title: cleanTitle,
            brand: cleanBrand,
            platforms: cleanPlatforms,
            scheduledDay: cleanDay,
            status: cleanStatus,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            benchmarkVideoID: benchmarkVideoID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            linkedWorkID: linkedWorkID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            createdAt: stamp,
            updatedAt: stamp
        )
        var records = publishSchedules()
        records.append(record)
        try persistPublishSchedules(records, reason: "create_publish_schedule")
        return record
    }

    @discardableResult
    func updatePublishSchedule(
        id: String,
        now: Date = Date(),
        _ mutate: (inout PublishScheduleRecord) -> Void
    ) throws -> PublishScheduleRecord {
        var records = publishSchedules()
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw AccountInputError.message("找不到这条排期记录。")
        }
        var updated = records[index]
        mutate(&updated)
        updated.title = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.brand = updated.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        updated.platforms = updated.platforms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        updated.scheduledDay = updated.scheduledDay.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = updated.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.benchmarkVideoID = updated.benchmarkVideoID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        updated.linkedWorkID = updated.linkedWorkID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        guard !updated.title.isEmpty else { throw AccountInputError.message("请填写选题标题。") }
        guard !updated.brand.isEmpty else { throw AccountInputError.message("请选择或填写品牌名称。") }
        guard !updated.platforms.isEmpty else { throw AccountInputError.message("请至少选择一个发布平台。") }
        guard ReleaseEvidence.civilDay(updated.scheduledDay) != nil else {
            throw AccountInputError.message("预计发布日期无效，请使用 YYYY-MM-DD 格式。")
        }
        updated.status = PublishScheduleStatus(rawValue: updated.status)?.rawValue ?? PublishScheduleStatus.scheduled.rawValue
        updated.updatedAt = Self.scheduleISOFormatter.string(from: now)
        records[index] = updated
        try persistPublishSchedules(records, reason: "update_publish_schedule")
        return updated
    }

    func deletePublishSchedule(id: String) throws {
        var records = publishSchedules()
        let beforeCount = records.count
        records.removeAll { $0.id == id }
        guard records.count < beforeCount else {
            throw AccountInputError.message("找不到这条排期记录。")
        }
        try persistPublishSchedules(records, reason: "delete_publish_schedule")
    }

    private func persistPublishSchedules(_ records: [PublishScheduleRecord], reason: String) throws {
        let before = rawState
        rawState["publishSchedules"] = records.map(\.row)
        do {
            try persist(reason: reason)
        } catch {
            rawState = before
            reloadFromDiskAfterFailure()
            errorMessage = error.localizedDescription
            throw error
        }
        errorMessage = nil
        notify()
    }

    /// Reconciles writable schedules against published works (`work.brand == schedule.brand && work.platform == platform`
    /// within a ±1 civil-day window, or explicit `linkedWorkID`). Each matching `PublishedWork` is consumed at most once,
    /// preferring explicit links, exact-day matches, and matching titles.
    func reconciledScheduleWorks(among works: [PublishedWork]? = nil) -> [String: [String: PublishedWork]] {
        let schedules = publishSchedules()
        guard !schedules.isEmpty else { return [:] }
        let candidates = (works ?? allPublishedWorks()).filter { $0.publishedAt != nil }
        guard !candidates.isEmpty else { return [:] }

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .autoupdatingCurrent

        struct Pair {
            let scheduleID: String
            let platform: String
            let work: PublishedWork
            let score: Int
            let dayDistance: Int
            let scheduleDay: String
        }

        let workDays: [String: Date] = Dictionary(uniqueKeysWithValues: candidates.compactMap { work in
            guard let publishedAt = work.publishedAt,
                  let civil = ReleaseEvidence.civilDay(ReleaseEvidence.day(publishedAt)) else { return nil }
            return (work.id, civil)
        })

        var pairs: [Pair] = []
        for schedule in schedules {
            guard let schedCivil = ReleaseEvidence.civilDay(schedule.scheduledDay) else { continue }
            let cleanTitle = schedule.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            for platform in schedule.platforms {
                for work in candidates where work.brand == schedule.brand && work.platform == platform {
                    let isExplicitLink = schedule.linkedWorkID.map { $0 == work.id || $0 == work.workID } ?? false
                    let dayDistance: Int
                    if let workCivil = workDays[work.id],
                       let delta = gregorian.dateComponents([.day], from: schedCivil, to: workCivil).day {
                        dayDistance = abs(delta)
                    } else {
                        dayDistance = .max
                    }
                    guard isExplicitLink || dayDistance <= 1 else { continue }

                    let workTitle = work.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let titleScore: Int
                    if workTitle == cleanTitle {
                        titleScore = 3
                    } else if !cleanTitle.isEmpty && (workTitle.contains(cleanTitle) || cleanTitle.contains(workTitle)) {
                        titleScore = 2
                    } else {
                        titleScore = 0
                    }
                    let explicitScore = isExplicitLink ? 10 : 0
                    let dayScore = dayDistance == 0 ? 1 : 0
                    pairs.append(Pair(
                        scheduleID: schedule.id,
                        platform: platform,
                        work: work,
                        score: explicitScore + titleScore + dayScore,
                        dayDistance: dayDistance,
                        scheduleDay: schedule.scheduledDay
                    ))
                }
            }
        }

        pairs.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.dayDistance != rhs.dayDistance { return lhs.dayDistance < rhs.dayDistance }
            if lhs.scheduleDay != rhs.scheduleDay { return lhs.scheduleDay < rhs.scheduleDay }
            if lhs.scheduleID != rhs.scheduleID { return lhs.scheduleID < rhs.scheduleID }
            return lhs.work.id < rhs.work.id
        }

        var consumedWorkIDs = Set<String>()
        var result: [String: [String: PublishedWork]] = [:]
        for pair in pairs {
            guard !consumedWorkIDs.contains(pair.work.id) else { continue }
            guard result[pair.scheduleID]?[pair.platform] == nil else { continue }
            consumedWorkIDs.insert(pair.work.id)
            result[pair.scheduleID, default: [:]][pair.platform] = pair.work
        }
        return result
    }

    func reconciledWorks(for schedule: PublishScheduleRecord) -> [String: PublishedWork] {
        reconciledScheduleWorks()[schedule.id] ?? [:]
    }

    func calendarScheduleEntries(publishedWorks: [PublishedWork]) -> [CalendarPublishEntry] {
        let schedules = publishSchedules()
        guard !schedules.isEmpty else { return [] }
        let matched = reconciledScheduleWorks(among: publishedWorks)
        let accountsByBrandPlatform = Dictionary(grouping: accounts.filter(\.enabled)) {
            $0.brand + "\u{1}" + $0.platform
        }
        var entries: [CalendarPublishEntry] = []
        for schedule in schedules {
            let reconciled = matched[schedule.id] ?? [:]
            for platform in schedule.platforms where reconciled[platform] == nil {
                let candidates = accountsByBrandPlatform[schedule.brand + "\u{1}" + platform, default: []]
                let accountID = candidates.count == 1 ? candidates.first?.id : nil
                entries.append(CalendarPublishEntry(
                    day: schedule.scheduledDay,
                    time: nil,
                    accountID: accountID,
                    brand: schedule.brand,
                    platform: platform,
                    title: schedule.title,
                    state: .scheduled,
                    workID: nil,
                    itemID: nil,
                    scheduleID: schedule.id
                ))
            }
        }
        return entries
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
