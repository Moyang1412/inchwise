import Foundation

enum WorkspaceMode: Int, CaseIterable {
    case inbox = 0
    case studio = 1
    case review = 2
    case schedule = 3
    case insights = 4
    case accounts = 5

    var symbolName: String {
        switch self {
        case .inbox: return "tray.and.arrow.down"
        case .studio: return "square.and.pencil"
        case .review: return "play.rectangle.on.rectangle"
        case .schedule: return "calendar"
        case .insights: return "chart.line.uptrend.xyaxis"
        case .accounts: return "person.crop.rectangle.stack"
        }
    }

    var title: String {
        switch self {
        case .inbox: return "今天"
        case .studio: return "创作台"
        case .review: return "审片"
        case .schedule: return "排期"
        case .insights: return "复盘"
        case .accounts: return "账号"
        }
    }

    var subtitle: String {
        switch self {
        case .inbox: return "快速开始、今日待办、分账号数据与封面墙"
        case .studio: return "口播脚本节奏、包装安全区、分镜表与版本对比"
        case .review: return "原位音视频审片、时间码批注与发布前体检"
        case .schedule: return "月历排期、多平台文案适配与发布包归档"
        case .insights: return "视频表现对比、假设校验、评论挖选题与写作规则"
        case .accounts: return "分账号粉丝与数据快照、趋势折线与表格导入"
        }
    }
}

enum ImportDecision: String, CaseIterable {
    case accepted
    case quarantined
    case skipped

    var title: String {
        switch self {
        case .accepted: return "接受"
        case .quarantined: return "隔离"
        case .skipped: return "跳过"
        }
    }
}

struct CoreSnapshot {
    var stateID: String
    var revision: Int
    var hash: String
}

struct PackagingOption {
    var id: String
    var label: String
    var title: String
    var coverText: String
    var hookText: String
    var platformRatio: String
    var isSelected: Bool

    init(id: String = "pkg:\(UUID().uuidString.lowercased())", label: String = "方案 A", title: String = "", coverText: String = "", hookText: String = "", platformRatio: String = "3:4", isSelected: Bool = false) {
        self.id = id
        self.label = label
        self.title = title
        self.coverText = coverText
        self.hookText = hookText
        self.platformRatio = platformRatio
        self.isSelected = isSelected
    }

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? "pkg:\(UUID().uuidString.lowercased())"
        label = raw["label"] as? String ?? "方案"
        title = raw["title"] as? String ?? ""
        coverText = raw["coverText"] as? String ?? ""
        hookText = raw["hookText"] as? String ?? ""
        platformRatio = raw["platformRatio"] as? String ?? "3:4"
        isSelected = raw["isSelected"] as? Bool ?? false
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "label": label,
            "title": title,
            "coverText": coverText,
            "hookText": hookText,
            "platformRatio": platformRatio,
            "isSelected": isSelected,
        ]
    }
}

struct StoryboardShot {
    var id: String
    var index: Int
    var shotType: String
    var visual: String
    var voice: String
    var seconds: Int
    var assetHint: String

    init(id: String = "shot:\(UUID().uuidString.lowercased())", index: Int, shotType: String = "中景", visual: String = "", voice: String = "", seconds: Int = 5, assetHint: String = "") {
        self.id = id
        self.index = index
        self.shotType = shotType
        self.visual = visual
        self.voice = voice
        self.seconds = max(1, seconds)
        self.assetHint = assetHint
    }

    init(raw: [String: Any], fallbackIndex: Int) {
        id = raw["id"] as? String ?? "shot:\(UUID().uuidString.lowercased())"
        index = (raw["index"] as? NSNumber)?.intValue ?? fallbackIndex
        shotType = raw["shotType"] as? String ?? "中景"
        visual = raw["visual"] as? String ?? ""
        voice = raw["voice"] as? String ?? ""
        seconds = max(1, (raw["seconds"] as? NSNumber)?.intValue ?? 5)
        assetHint = raw["assetHint"] as? String ?? ""
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "index": index,
            "shotType": shotType,
            "visual": visual,
            "voice": voice,
            "seconds": seconds,
            "assetHint": assetHint,
        ]
    }
}

struct TimecodedReviewNote {
    var id: String
    var timecodeSeconds: Double
    var category: String
    var note: String
    var resolved: Bool
    var createdAt: String
    var assetPath: String?

    init(id: String = "rnote:\(UUID().uuidString.lowercased())", timecodeSeconds: Double, category: String, note: String, resolved: Bool = false, createdAt: String = ISO8601DateFormatter().string(from: Date()), assetPath: String? = nil) {
        self.id = id
        self.timecodeSeconds = Self.sanitized(timecodeSeconds)
        self.category = category
        self.note = note
        self.resolved = resolved
        self.createdAt = createdAt
        self.assetPath = assetPath
    }

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? "rnote:\(UUID().uuidString.lowercased())"
        timecodeSeconds = Self.sanitized((raw["timecodeSeconds"] as? NSNumber)?.doubleValue ?? 0)
        category = raw["category"] as? String ?? "画面"
        note = raw["note"] as? String ?? ""
        resolved = raw["resolved"] as? Bool ?? false
        createdAt = raw["createdAt"] as? String ?? ""
        assetPath = raw["assetPath"] as? String
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "timecodeSeconds": timecodeSeconds,
            "category": category,
            "note": note,
            "resolved": resolved,
            "createdAt": createdAt,
            "assetPath": assetPath ?? NSNull(),
        ]
    }

    var formattedTimecode: String { Self.clock(timecodeSeconds) }

    /// 99:59:59. A timecode past it — 「1e20」 typed into the field, or a broken file — once reached `Int(…)` and
    /// trapped every time the note's work was opened.
    static let maximumSeconds: Double = 99 * 3600 + 59 * 60 + 59

    /// Finite, 0…`maximumSeconds`; anything else (NaN, ±inf, negative) becomes 0 or the cap.
    static func sanitized(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return seconds == .infinity ? maximumSeconds : 0 }
        return min(max(0, seconds), maximumSeconds)
    }

    /// 「05:30」 — minutes may pass 59 for long videos, as before. Safe for any Double.
    static func clock(_ seconds: Double) -> String {
        let total = Int(sanitized(seconds).rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// What the timecode field means: 「90」, 「1:30」, 「1:02:03」, empty → 0. nil for anything else or beyond the cap,
    /// so a typo is reported instead of saved.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        func number(_ part: Substring) -> Double? {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let value = Double(part),
                  value.isFinite else { return nil }
            return value
        }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false).map(number)
        guard !parts.contains(where: { $0 == nil }) else { return nil }
        let values = parts.compactMap { $0 }
        let seconds: Double
        switch values.count {
        case 1: seconds = values[0]
        case 2: seconds = values[0] * 60 + values[1]
        case 3: seconds = values[0] * 3600 + values[1] * 60 + values[2]
        default: return nil
        }
        return seconds <= maximumSeconds ? seconds : nil
    }
}

struct HypothesisEntry {
    var id: String
    var variable: String
    var prediction: String
    var outcome: String
    var verdict: String // pending / confirmed / refuted / inconclusive
    var createdAt: String

    init(id: String = "hyp:\(UUID().uuidString.lowercased())", variable: String, prediction: String, outcome: String = "", verdict: String = "pending", createdAt: String = ISO8601DateFormatter().string(from: Date())) {
        self.id = id
        self.variable = variable
        self.prediction = prediction
        self.outcome = outcome
        self.verdict = verdict
        self.createdAt = createdAt
    }

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? "hyp:\(UUID().uuidString.lowercased())"
        variable = raw["variable"] as? String ?? ""
        prediction = raw["prediction"] as? String ?? ""
        outcome = raw["outcome"] as? String ?? ""
        verdict = raw["verdict"] as? String ?? "pending"
        createdAt = raw["createdAt"] as? String ?? ""
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "variable": variable,
            "prediction": prediction,
            "outcome": outcome,
            "verdict": verdict,
            "createdAt": createdAt,
        ]
    }
}

struct CommentInsight {
    var id: String
    var category: String // question / myth / praise / critique
    var text: String
    var convertedItemID: String?

    init(id: String = "cins:\(UUID().uuidString.lowercased())", category: String, text: String, convertedItemID: String? = nil) {
        self.id = id
        self.category = category
        self.text = text
        self.convertedItemID = convertedItemID
    }

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? "cins:\(UUID().uuidString.lowercased())"
        category = raw["category"] as? String ?? "question"
        text = raw["text"] as? String ?? ""
        convertedItemID = raw["convertedItemID"] as? String
    }

    func toDict() -> [String: Any] {
        [
            "id": id,
            "category": category,
            "text": text,
            "convertedItemID": convertedItemID ?? NSNull(),
        ]
    }
}

struct ContentItem {
    let id: String
    var kind: String
    var title: String
    var body: String
    var status: String
    var tags: [String]
    var platform: String?
    var scheduledAt: String?
    var createdAt: String?
    var sourceDirectory: String?
    var workflowState: String?
    var assetCount: Int
    var linkedAssetCount: Int
    var unresolvedCount: Int
    var totalBytes: Int64
    var objectRevision: Int
    var audienceMyth: String
    var coreHook: String
    var sourceURL: String?
    var coverImagePath: String?
    var coverImageURL: String?
    var wordsPerMinute: Int
    var packagingOptions: [PackagingOption]
    var storyboardShots: [StoryboardShot]
    var reviewNotes: [TimecodedReviewNote]
    var hypotheses: [HypothesisEntry]

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? UUID().uuidString
        kind = raw["kind"] as? String ?? "note"
        title = raw["title"] as? String ?? ""
        let drafts = raw["drafts"] as? [String: Any]
        let script = (drafts?["script"] as? [String: Any])?["text"] as? String
        let article = (drafts?["article"] as? [String: Any])?["text"] as? String
        body = raw["body"] as? String ?? script ?? article ?? ""
        status = raw["status"] as? String ?? "idea"
        tags = raw["tags"] as? [String] ?? []
        platform = raw["platform"] as? String
        scheduledAt = raw["scheduledAt"] as? String
        createdAt = raw["createdAt"] as? String
        sourceDirectory = raw["sourceDirectory"] as? String
        workflowState = raw["workflowState"] as? String
        assetCount = (raw["assetCount"] as? NSNumber)?.intValue ?? 0
        linkedAssetCount = (raw["linkedAssetCount"] as? NSNumber)?.intValue ?? 0
        unresolvedCount = (raw["unresolvedCount"] as? NSNumber)?.intValue ?? 0
        totalBytes = (raw["totalBytes"] as? NSNumber)?.int64Value ?? 0
        objectRevision = (raw["objectRevision"] as? NSNumber)?.intValue ?? 0
        audienceMyth = raw["audienceMyth"] as? String ?? ""
        coreHook = raw["coreHook"] as? String ?? ""
        sourceURL = raw["url"] as? String
        coverImagePath = raw["coverImagePath"] as? String
        coverImageURL = (raw["coverImageUrl"] as? String) ?? (raw["coverUrl"] as? String) ?? (raw["coverURL"] as? String)
        wordsPerMinute = max(120, min(420, (raw["wordsPerMinute"] as? NSNumber)?.intValue ?? 240))
        let rawPackaging = raw["packagingOptions"] as? [[String: Any]] ?? []
        packagingOptions = rawPackaging.map(PackagingOption.init(raw:))
        let rawShots = raw["storyboardShots"] as? [[String: Any]] ?? []
        storyboardShots = rawShots.enumerated().map { StoryboardShot(raw: $1, fallbackIndex: $0 + 1) }
        let rawNotes = raw["reviewNotes"] as? [[String: Any]] ?? []
        reviewNotes = rawNotes.map(TimecodedReviewNote.init(raw:))
        let rawHypotheses = raw["hypotheses"] as? [[String: Any]] ?? []
        hypotheses = rawHypotheses.map(HypothesisEntry.init(raw:))
    }

    var estimatedDurationSeconds: Int {
        let count = body.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
        guard count > 0 else { return 0 }
        return max(1, Int(ceil(Double(count) / (Double(wordsPerMinute) / 60.0))))
    }
}

struct PendingInboxProposal {
    let url: URL
    let filename: String
    let id: String
    let schemaVersion: String
    let action: String
    let actorID: String
    let actorKind: String
    let objectID: String
    let baseRevision: Int
    let baseObjectRevision: Int?
    let idempotencyKey: String
    let createdAt: String
    let summary: String
    let proposedText: String?
    let currentText: String?
    let status: String // ready / conflict / stale / invalid
    let statusMessage: String
    let raw: [String: Any]
}

struct PlatformSpecCheck {
    let platform: String
    let isValid: Bool
    let blockers: [String]
    let warnings: [String]
    let maxTitleChars: Int
    let maxBodyChars: Int
    let maxTags: Int
    let recommendedRatio: String
}

/// Faithful Swift port of JS `revertChange` (three-way selective undo) from `src/store.js`
/// so reverting an Agent mutation preserves subsequent manual edits on untouched fields.
enum ThreeWayMerge {
    static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (nil, _), (_, nil): return false
        case let (a?, b?):
            return CanonicalJSON.encode(a) == CanonicalJSON.encode(b)
        }
    }

    static func revert(before: Any?, after: Any?, current: Any?) -> Any? {
        if equal(before, after) { return current }
        if equal(current, after) { return before }
        if let b = before as? [String: Any], let a = after as? [String: Any], let c = current as? [String: Any] {
            var result = c
            for key in Set(b.keys).union(a.keys) {
                let reverted = revert(before: b[key], after: a[key], current: c[key])
                if let reverted {
                    result[key] = reverted
                } else {
                    result.removeValue(forKey: key)
                }
            }
            return result
        }
        if let b = before as? [Any], let a = after as? [Any], let c = current as? [Any] {
            if let bRows = b as? [[String: Any]], let aRows = a as? [[String: Any]], let cRows = c as? [[String: Any]],
               bRows.allSatisfy({ $0["id"] is String }), aRows.allSatisfy({ $0["id"] is String }), cRows.allSatisfy({ $0["id"] is String }),
               (!bRows.isEmpty || !aRows.isEmpty) {
                // A list keyed by id only works when the ids are unique; two shots sharing one (an Agent proposal, an
                // old file) used to trap in `Dictionary(uniqueKeysWithValues:)`. Then nothing here can be undone
                // safely, so the current rows stay as they are.
                guard [bRows, aRows, cRows].allSatisfy(hasUniqueIDs) else { return current }
                return revertKeyedList(before: bRows, after: aRows, current: cRows)
            }
            if b.count == a.count, a.count == c.count {
                return zip(zip(b, a), c).map { pair, cur in
                    revert(before: pair.0, after: pair.1, current: cur) ?? NSNull()
                }
            }
        }
        return current
    }

    static func hasUniqueIDs(_ rows: [[String: Any]]) -> Bool {
        var seen = Set<String>()
        return rows.allSatisfy { row in (row["id"] as? String).map { seen.insert($0).inserted } ?? true }
    }

    private static func revertKeyedList(before: [[String: Any]], after: [[String: Any]], current: [[String: Any]]) -> [[String: Any]] {
        let was = Dictionary(uniqueKeysWithValues: before.compactMap { row in (row["id"] as? String).map { ($0, row) } })
        let now = Dictionary(uniqueKeysWithValues: after.compactMap { row in (row["id"] as? String).map { ($0, row) } })
        var result: [[String: Any]] = current.compactMap { row in
            guard let id = row["id"] as? String else { return row }
            // Added by this step: taken back only as it was added. A row edited by hand since stays (with the edit).
            if let added = now[id], was[id] == nil { return (row as NSDictionary).isEqual(to: added) ? nil : row }
            if let b = was[id], let a = now[id] {
                return (revert(before: b, after: a, current: row) as? [String: Any]) ?? row
            }
            return row
        }
        var present = Set(result.compactMap { $0["id"] as? String })
        for (index, row) in before.enumerated() {
            guard let id = row["id"] as? String, now[id] == nil, !present.contains(id) else { continue }
            result.insert(row, at: min(index, result.count))
            present.insert(id)
        }
        return result
    }
}

struct ResolvedAssetItem: Equatable {
    var id: String
    var displayName: String
    var resolvedPath: String
    var role: String
    var status: String
    var bytes: Int64
    var sha256: String?
}

enum LineDiff {
    struct Line {
        enum Kind { case context, added, removed }
        let kind: Kind
        let text: String
    }

    static func diff(old: String, new: String) -> [Line] {
        let a = old.components(separatedBy: .newlines)
        let b = new.components(separatedBy: .newlines)
        let m = a.count
        let n = b.count
        if m == 0 && n == 0 { return [] }
        if m * n > 200_000 {
            return a.map { Line(kind: .removed, text: $0) } + b.map { Line(kind: .added, text: $0) }
        }
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var result: [Line] = []
        var i = 0
        var j = 0
        while i < m || j < n {
            if i < m && j < n && a[i] == b[j] {
                result.append(Line(kind: .context, text: a[i]))
                i += 1
                j += 1
            } else if j < n && (i == m || dp[i][j + 1] >= dp[i + 1][j]) {
                result.append(Line(kind: .added, text: b[j]))
                j += 1
            } else if i < m {
                result.append(Line(kind: .removed, text: a[i]))
                i += 1
            }
        }
        return result
    }
}
