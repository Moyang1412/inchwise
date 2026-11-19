import Foundation

// Match the first stage with evidence, newest first:
// 复盘 = published with an active metric snapshot or a saved conclusion.
// 已发 = a published release/date/URL, or the legacy published status.
// 排期 = a valid planned time on an unpublished release or the legacy item.
// 审片 = linked playable media, a review note/state, or legacy review/ready.
// 成片 = hook and at least five spoken seconds of script at the item's speech rate.
// 写稿 = any script/hook text or the legacy outline/draft status.
// 灵感 = everything still missing the first writing step.
// Age uses recorded activity, never the planned release time or a guessed edit date.

enum PipelineStage: Int, CaseIterable {
    case idea, script, media, review, scheduled, published, retro

    var title: String {
        switch self {
        case .idea: return "灵感"
        case .script: return "写稿"
        case .media: return "成片"
        case .review: return "审片"
        case .scheduled: return "排期"
        case .published: return "已发"
        case .retro: return "复盘"
        }
    }

    var workspaceMode: WorkspaceMode {
        switch self {
        case .idea, .script: return .studio
        case .media, .review: return .review
        case .scheduled: return .schedule
        case .published, .retro: return .insights
        }
    }
}

struct PipelineAction {
    enum Kind: String {
        case writeHook, writeScript, linkMedia, resolveNotes, reviewMedia, schedule, publish, recordMetrics, writeConclusion, viewRetro
    }

    let title: String
    let detail: String?
    let workspaceMode: WorkspaceMode
    let kind: Kind

    var mode: String {
        switch workspaceMode {
        case .inbox: return "inbox"
        case .studio: return "studio"
        case .review: return "review"
        case .schedule: return "schedule"
        case .insights: return "insights"
        case .accounts: return "accounts"
        }
    }

    init(_ title: String, detail: String? = nil, mode: WorkspaceMode, kind: Kind) {
        self.title = title
        self.detail = detail
        workspaceMode = mode
        self.kind = kind
    }
}

struct PipelineSchedule: Hashable {
    let itemID: String
    let platform: String?
    let date: Date
}

struct ContentPipeline {
    private struct Evidence {
        var hasMedia = false
        var reviewState: String?
        var qaState: String?
        var hasSchedule = false
        var hasPublication = false
        var hasMetrics = false
        var hasConclusion = false
        var publishedAt: Date?
        var modifiedAt: Date?

        mutating func recordActivity(_ date: Date?) {
            guard let date, modifiedAt.map({ $0 < date }) ?? true else { return }
            modifiedAt = date
        }

        mutating func recordPublication(_ date: Date?) {
            hasPublication = true
            guard let date, publishedAt.map({ $0 > date }) ?? true else { return }
            publishedAt = date
        }
    }

    private struct Progress {
        let stage: PipelineStage
        let openNotes: Int
        let reviewPassed: Bool
        let hasHook: Bool
        var evidence: Evidence

        init(item: ContentItem, evidence: Evidence) {
            self.evidence = evidence
            hasHook = item.coreHook.contains { !$0.isWhitespace }
            openNotes = item.reviewNotes.reduce(0) { $0 + ($1.resolved ? 0 : 1) }
            let legacyPass = item.status == "ready" || item.status == "scheduled" || item.status == "published"
            reviewPassed = (evidence.reviewState.map { $0 == "passed" } ?? legacyPass) && openNotes == 0
            if evidence.hasPublication || item.status == "published" {
                stage = evidence.hasMetrics || evidence.hasConclusion ? .retro : .published
            } else if evidence.hasSchedule {
                stage = .scheduled
            } else if evidence.hasMedia || !item.reviewNotes.isEmpty || reviewPassed || item.status == "review"
                        || evidence.reviewState == "changes_requested" {
                stage = .review
            } else if hasHook && Self.hasFiveSecondsOfScript(item) {
                stage = .media
            } else if hasHook || item.body.contains(where: { !$0.isWhitespace }) || item.status == "draft" || item.status == "outline" {
                stage = .script
            } else {
                stage = .idea
            }
        }

        private static func hasFiveSecondsOfScript(_ item: ContentItem) -> Bool {
            var remaining = (item.wordsPerMinute + 11) / 12
            for character in item.body where !character.isWhitespace {
                remaining -= 1
                if remaining == 0 { return true }
            }
            return false
        }
    }

    private static let day: TimeInterval = 86_400
    private let byID: [String: Progress]
    private let studioCount: Int
    private let reviewCount: Int
    private let scheduleCount: Int
    private let missingMetricDates: [Date]
    let schedules: [PipelineSchedule]

    static func date(_ raw: String) -> Date? {
        if raw.utf8.count >= 20, raw.utf8.contains(84),
           let iso = try? Date.ISO8601FormatStyle(includingFractionalSeconds: raw.utf8.contains(46)).parse(raw) {
            return iso
        }
        return CohortReviewEngine.parseFlexibleDate(raw)
    }

    init(items: [ContentItem] = [], state: [String: Any] = [:]) {
        self.init(items: items, state: state, targetItemID: nil)
    }

    static func stage(of item: ContentItem, in state: [String: Any]) -> PipelineStage {
        ContentPipeline(items: [item], state: state, targetItemID: item.id).stage(of: item)
    }

    private init(items: [ContentItem], state: [String: Any], targetItemID: String?) {
        var parsedDates: [String: Date?] = [:]
        func parse(_ raw: Any?) -> Date? {
            guard let string = raw as? String, !string.isEmpty else { return nil }
            if let cached = parsedDates[string] { return cached }
            let date = Self.date(string)
            parsedDates[string] = .some(date)
            return date
        }

        let activeIDs = Set(items.filter { $0.status != "archived" }.map(\.id))
        var evidence: [String: Evidence] = [:]
        evidence.reserveCapacity(items.count)
        var recordedScheduleKeys: Set<PipelineSchedule> = []
        var schedules: [PipelineSchedule] = []

        for row in state["episodes"] as? [[String: Any]] ?? [] {
            guard let id = row["id"] as? String, targetItemID == nil || id == targetItemID else { continue }
            evidence[id, default: Evidence()].recordActivity(parse(row["updatedAt"]))
        }
        for row in state["items"] as? [[String: Any]] ?? [] {
            guard let id = row["id"] as? String, targetItemID == nil || id == targetItemID else { continue }
            evidence[id, default: Evidence()].reviewState = row["reviewState"] as? String
            evidence[id, default: Evidence()].qaState = row["qaState"] as? String
            let notes = row["postReviewConclusion"] as? [String: String] ?? [:]
            if notes.values.contains(where: { $0.contains { !$0.isWhitespace } }) {
                evidence[id, default: Evidence()].hasConclusion = true
            }
            evidence[id, default: Evidence()].recordActivity(parse(row["updatedAt"]))
            if let publishedAt = parse(row["publishedAt"]) {
                evidence[id, default: Evidence()].recordPublication(publishedAt)
            }
        }
        for row in state["contentRecords"] as? [[String: Any]] ?? [] {
            guard let id = row["id"] as? String, targetItemID == nil || id == targetItemID else { continue }
            let checkpoints = row["checkpoints"] as? [String: Any]
            evidence[id, default: Evidence()].reviewState = checkpoints?["review"] as? String ?? "needs_review"
            evidence[id, default: Evidence()].qaState = checkpoints?["qa"] as? String
            evidence[id, default: Evidence()].recordActivity(parse(row["updatedAt"]))
        }
        for row in state["assets"] as? [[String: Any]] ?? [] {
            let role = row["role"] as? String ?? ""
            let mediaType = row["mediaType"] as? String ?? ""
            guard role == "video" || role == "audio" || mediaType.hasPrefix("video/") || mediaType.hasPrefix("audio/"),
                  (row["status"] as? String) != "missing" else { continue }
            let episodeID = row["episodeId"] as? String
            let contentID = row["contentId"] as? String
            for id in [episodeID, contentID == episodeID ? nil : contentID].compactMap({ $0 })
                where targetItemID == nil || id == targetItemID {
                evidence[id, default: Evidence()].hasMedia = true
                evidence[id, default: Evidence()].recordActivity(parse(row["createdAt"]))
            }
        }
        for row in state["reviews"] as? [[String: Any]] ?? [] {
            guard let id = row["contentId"] as? String, targetItemID == nil || id == targetItemID else { continue }
            evidence[id, default: Evidence()].recordActivity(parse(row["createdAt"]))
        }
        for row in state["releases"] as? [[String: Any]] ?? [] {
            guard let id = row["episodeId"] as? String, targetItemID == nil || id == targetItemID else { continue }
            let publishedAt = parse(row["publishedAt"])
            let isPublished = row["status"] as? String == "published" || publishedAt != nil
                || (row["publishedUrl"] as? String)?.isEmpty == false
            if isPublished { evidence[id, default: Evidence()].recordPublication(publishedAt) }
            if let date = parse(row["scheduledAt"]) {
                let schedule = PipelineSchedule(itemID: id, platform: row["platform"] as? String, date: date)
                if !isPublished, activeIDs.contains(id), !recordedScheduleKeys.contains(schedule) {
                    schedules.append(schedule)
                }
                recordedScheduleKeys.insert(schedule)
                if !isPublished { evidence[id, default: Evidence()].hasSchedule = true }
            }
        }
        for row in state["metricSnapshots"] as? [[String: Any]] ?? [] {
            guard let id = row["episodeId"] as? String, targetItemID == nil || id == targetItemID,
                  CohortReviewEngine.isActiveMetricRow(row) else { continue }
            evidence[id, default: Evidence()].hasMetrics = true
        }

        var byID: [String: Progress] = [:]
        byID.reserveCapacity(items.count)
        var studioCount = 0
        var reviewCount = 0
        var scheduleCount = 0
        var missingMetricDates: [Date] = []
        for item in items {
            var facts = evidence[item.id] ?? Evidence()
            if let date = parse(item.scheduledAt) {
                let schedule = PipelineSchedule(itemID: item.id, platform: item.platform, date: date)
                if !recordedScheduleKeys.contains(schedule), !facts.hasPublication, item.status != "published" {
                    facts.hasSchedule = true
                    if activeIDs.contains(item.id) { schedules.append(schedule) }
                }
            }
            for note in item.reviewNotes { facts.recordActivity(parse(note.createdAt)) }
            facts.recordActivity(facts.publishedAt)
            var progress = Progress(item: item, evidence: facts)
            if progress.stage == .idea && item.objectRevision == 0 {
                progress.evidence.recordActivity(parse(item.createdAt))
            }
            byID[item.id] = progress

            guard activeIDs.contains(item.id) else { continue }
            if progress.stage == .idea || progress.stage == .script { studioCount += 1 }
            if progress.openNotes > 0 || (progress.stage == .review && !progress.reviewPassed)
                || (progress.stage == .scheduled && facts.hasMedia && !progress.reviewPassed) { reviewCount += 1 }
            if progress.stage == .review && progress.reviewPassed { scheduleCount += 1 }
            if progress.stage >= .published, !facts.hasMetrics, let date = facts.publishedAt { missingMetricDates.append(date) }
        }
        self.byID = byID
        self.schedules = schedules
        self.studioCount = studioCount
        self.reviewCount = reviewCount
        self.scheduleCount = scheduleCount
        self.missingMetricDates = missingMetricDates.sorted()
    }

    private func progress(for item: ContentItem) -> Progress {
        if let cached = byID[item.id] { return cached }
        var facts = Evidence(hasSchedule: item.scheduledAt.flatMap(Self.date) != nil)
        if item.objectRevision == 0, let createdAt = item.createdAt { facts.modifiedAt = Self.date(createdAt) }
        return Progress(item: item, evidence: facts)
    }

    func stage(of item: ContentItem) -> PipelineStage { progress(for: item).stage }

    func hasHook(for item: ContentItem) -> Bool { progress(for: item).hasHook }
    func modifiedAt(for item: ContentItem) -> Date? { progress(for: item).evidence.modifiedAt }

    func stalledDays(_ item: ContentItem, now: Date = Date()) -> Int? {
        let progress = progress(for: item)
        guard item.status != "archived", progress.stage != .scheduled, progress.stage != .retro,
              let activity = progress.evidence.modifiedAt, activity <= now else { return nil }
        return Int(now.timeIntervalSince(activity) / Self.day)
    }

    func reviewDetail(for item: ContentItem) -> String {
        let progress = progress(for: item)
        let qa: String
        switch progress.evidence.qaState {
        case "passed": qa = "自检通过"
        case "failed", "blocked": qa = "自检有待处理项"
        case "changes_requested": qa = "自检待修改"
        default: qa = "待自检"
        }
        let review = progress.reviewPassed ? "审片通过" : progress.evidence.reviewState == "changes_requested" ? "已退回修改" : "待审片"
        return "\(qa) · \(review) · \(progress.openNotes) 条待修改批注"
    }

    func nextAction(for item: ContentItem, now: Date) -> PipelineAction {
        let progress = progress(for: item)
        switch progress.stage {
        case .idea, .script:
            if !progress.hasHook { return PipelineAction("写前 5 秒钩子", mode: .studio, kind: .writeHook) }
            return PipelineAction("继续写正文", mode: .studio, kind: .writeScript)
        case .media:
            return PipelineAction("关联成片", mode: .review, kind: .linkMedia)
        case .review, .scheduled:
            if progress.openNotes > 0 {
                return PipelineAction("处理 \(progress.openNotes) 条批注", mode: .review, kind: .resolveNotes)
            }
            if progress.stage == .scheduled {
                if progress.evidence.hasMedia && !progress.reviewPassed {
                    return PipelineAction("完成审片", mode: .review, kind: .reviewMedia)
                }
                return PipelineAction("按排期发布", mode: .schedule, kind: .publish)
            }
            if progress.reviewPassed { return PipelineAction("选一个发布时间", mode: .schedule, kind: .schedule) }
            return PipelineAction("完成审片", mode: .review, kind: .reviewMedia)
        case .published, .retro:
            if !progress.evidence.hasMetrics {
                if let publishedAt = progress.evidence.publishedAt, now.timeIntervalSince(publishedAt) < 3 * Self.day {
                    return PipelineAction("发布后第 3 天，录一次数据", mode: .insights, kind: .recordMetrics)
                }
                return PipelineAction("录一次数据", mode: .insights, kind: .recordMetrics)
            }
            if !progress.evidence.hasConclusion {
                return PipelineAction("写下复盘结论", mode: .insights, kind: .writeConclusion)
            }
            return PipelineAction("查看复盘", mode: .insights, kind: .viewRetro)
        }
    }

    func attentionCount(for mode: WorkspaceMode, now: Date = Date()) -> Int {
        switch mode {
        case .inbox, .accounts: return 0
        case .studio: return studioCount
        case .review: return reviewCount
        case .schedule: return scheduleCount
        case .insights:
            let cutoff = now.addingTimeInterval(-3 * Self.day)
            var lower = 0
            var upper = missingMetricDates.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if missingMetricDates[middle] < cutoff { lower = middle + 1 } else { upper = middle }
            }
            return lower
        }
    }
}

extension PipelineStage: Comparable {
    static func < (lhs: PipelineStage, rhs: PipelineStage) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension WorkspaceStore {
    private var cachedContentPipeline: ContentPipeline? {
        guard let cache = pipelineCache, cache.revision == snapshot.revision, cache.hash == snapshot.hash,
              cache.itemsGeneration == itemsGeneration else { return nil }
        return cache.value
    }

    var contentPipeline: ContentPipeline {
        if let cachedContentPipeline { return cachedContentPipeline }
        let pipeline = ContentPipeline(items: items, state: rawState)
        pipelineCache = (snapshot.revision, snapshot.hash, itemsGeneration, pipeline)
        return pipeline
    }

    func pipelineStage(for item: ContentItem) -> PipelineStage {
        cachedContentPipeline?.stage(of: item) ?? ContentPipeline.stage(of: item, in: rawState)
    }
}
