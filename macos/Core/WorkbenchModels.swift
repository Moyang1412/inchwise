import CryptoKit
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
        case .inbox: return "待审批的 Agent 提案、阻塞项与今天要拍板的事"
        case .studio: return "口播脚本节奏、包装安全区预览、分镜表与版本 Diff"
        case .review: return "原位音视频审片、时间码批注、素材与机器 QA"
        case .schedule: return "月历排期、多平台变体适配与本地 staging"
        case .insights: return "视频过程指标、假设对照、评论挖选题与风格规则"
        case .accounts: return "分账号粉丝与关键指标快照、趋势折线、CSV 导入与 Agent 投递审核"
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
        self.timecodeSeconds = max(0, timecodeSeconds)
        self.category = category
        self.note = note
        self.resolved = resolved
        self.createdAt = createdAt
        self.assetPath = assetPath
    }

    init(raw: [String: Any]) {
        id = raw["id"] as? String ?? "rnote:\(UUID().uuidString.lowercased())"
        timecodeSeconds = (raw["timecodeSeconds"] as? NSNumber)?.doubleValue ?? 0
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

    var formattedTimecode: String {
        let total = Int(timecodeSeconds.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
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

enum CanonicalJSON {
    static func hashText(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func stateHash(for state: [String: Any]) -> String {
        var payload = state
        payload.removeValue(forKey: "coreMeta")
        let canonical = encode(payload)
        let digest = SHA256.hash(data: canonical)
        return "sha256:" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ value: Any) -> Data {
        var output = ""
        append(value, to: &output)
        return Data(output.utf8)
    }

    private static func append(_ value: Any, to output: inout String) {
        if value is NSNull {
            output += "null"
        } else if let value = value as? String {
            output += escaped(value)
        } else if let value = value as? NSNumber {
            let type = String(cString: value.objCType)
            if type == "c" {
                output += value.boolValue ? "true" : "false"
            } else if let data = try? JSONSerialization.data(withJSONObject: [value]), let text = String(data: data, encoding: .utf8) {
                output += String(text.dropFirst().dropLast())
            }
        } else if let value = value as? Bool {
            output += value ? "true" : "false"
        } else if let value = value as? [Any] {
            output += "["
            for (index, element) in value.enumerated() {
                if index > 0 { output += "," }
                append(element, to: &output)
            }
            output += "]"
        } else if let value = value as? [String: Any] {
            output += "{"
            let keys = value.keys.sorted { utf16Less($0, $1) }
            for (index, key) in keys.enumerated() {
                if index > 0 { output += "," }
                output += escaped(key)
                output += ":"
                append(value[key] ?? NSNull(), to: &output)
            }
            output += "}"
        } else {
            output += "null"
        }
    }

    private static func utf16Less(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf16)
        let b = Array(rhs.utf16)
        for (left, right) in zip(a, b) where left != right { return left < right }
        return a.count < b.count
    }

    private static func escaped(_ value: String) -> String {
        var output = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x08: output += "\\b"
            case 0x09: output += "\\t"
            case 0x0A: output += "\\n"
            case 0x0C: output += "\\f"
            case 0x0D: output += "\\r"
            case 0x22: output += "\\\""
            case 0x5C: output += "\\\\"
            case 0...0x1F: output += String(format: "\\u%04x", scalar.value)
            default: output.unicodeScalars.append(scalar)
            }
        }
        output += "\""
        return output
    }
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

    private static func revertKeyedList(before: [[String: Any]], after: [[String: Any]], current: [[String: Any]]) -> [[String: Any]] {
        let was = Dictionary(uniqueKeysWithValues: before.compactMap { row in (row["id"] as? String).map { ($0, row) } })
        let now = Dictionary(uniqueKeysWithValues: after.compactMap { row in (row["id"] as? String).map { ($0, row) } })
        var result: [[String: Any]] = current.compactMap { row in
            guard let id = row["id"] as? String else { return row }
            if now[id] != nil && was[id] == nil { return nil }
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
