import Foundation

// MARK: - Standardized Published Video Ingest Models & Adapter Protocol

struct VideoMatchHint {
    var episodeId: String?
    var externalId: String?
    var platformPostId: String?
    var url: String?
    var issueCode: String?
    var title: String?
    var platform: String?
}

struct RetentionPoint {
    let second: Double
    let ratio: Double

    func toDict() -> [String: Any] {
        ["second": second, "ratio": ratio]
    }
}

struct IngestMetricPayload {
    var observedAt: String?
    var metricKind: String = "cumulative"
    var timezone: String?
    var intValues: [String: Int?] = [:]
    var doubleValues: [String: Double] = [:]
    var retentionNotes: String?
    var retentionCurve: [RetentionPoint] = []
    var trafficSources: [String: Double] = [:]
    var sourceRef: String?
    var rawHash: String?
}

struct IngestReleaseBinding {
    var platform: String?
    var platformPostId: String?
    var url: String?
    var publishedAt: String?
    var accountId: String?
}

struct IngestCommentItem {
    let text: String
    let category: String?
    let author: String?
    let likes: Int?
}

struct IngestHypothesisOutcome {
    let hypothesisId: String?
    let variable: String?
    let outcome: String
    let verdict: String
}

struct IngestVideoRecord {
    var match: VideoMatchHint
    var binding: IngestReleaseBinding?
    var metrics: [IngestMetricPayload] = []
    var comments: [IngestCommentItem] = []
    var hypothesisOutcomes: [IngestHypothesisOutcome] = []
    var coverUrl: String? = nil
    var coverPath: String? = nil
    var sourceKind: String = "import"
}

struct VideoDataIngestReport {
    var matchedCount: Int = 0
    var unmatchedCount: Int = 0
    var releasesBound: Int = 0
    var snapshotsAdded: Int = 0
    var snapshotsDeduplicated: Int = 0
    var commentsAdded: Int = 0
    var commentsDeduplicated: Int = 0
    var hypothesesUpdated: Int = 0
    var errors: [String] = []
    var details: [String] = []

    var summaryText: String {
        var head = "匹配 \(matchedCount) 条视频，写入指标 \(snapshotsAdded) 条"
        if snapshotsDeduplicated > 0 { head += "（去重跳过 \(snapshotsDeduplicated) 条）" }
        if releasesBound > 0 { head += "，绑定发布链接/ID \(releasesBound) 条" }
        if commentsAdded > 0 { head += "，导入评论洞察 \(commentsAdded) 条" }
        if hypothesesUpdated > 0 { head += "，更新实验结论 \(hypothesesUpdated) 条" }
        if unmatchedCount > 0 { head += "；未匹配 \(unmatchedCount) 条" }
        return head
    }

    func toJSONText() -> String {
        let obj: [String: Any] = [
            "ok": errors.isEmpty,
            "summary": summaryText,
            "matchedCount": matchedCount,
            "unmatchedCount": unmatchedCount,
            "releasesBound": releasesBound,
            "snapshotsAdded": snapshotsAdded,
            "snapshotsDeduplicated": snapshotsDeduplicated,
            "commentsAdded": commentsAdded,
            "commentsDeduplicated": commentsDeduplicated,
            "hypothesesUpdated": hypothesesUpdated,
            "errors": errors,
            "details": details,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":true,\"summary\":\"\(summaryText)\"}"
        }
        return text
    }
}

/// Extensible adapter protocol so future scrapers/MCP exporters/CSV formats plug cleanly into WorkspaceStore.
protocol VideoDataImportAdapter {
    static var adapterID: String { get }
    func canParse(url: URL, content: String) -> Bool
    func parse(url: URL, content: String, defaultPlatform: String?) throws -> [IngestVideoRecord]
}

// MARK: - Built-in Adapters

enum VideoDataIngestEngine {
    static let adapters: [VideoDataImportAdapter] = [
        VideoDataBundleJSONAdapter(),
        PlatformAnalyticsCSVAdapter(),
    ]

    static func parseFile(at url: URL, defaultPlatform: String? = nil) throws -> [IngestVideoRecord] {
        var raw = try String(contentsOf: url, encoding: .utf8)
        if raw.hasPrefix("\u{FEFF}") { raw.removeFirst() }
        for adapter in adapters where adapter.canParse(url: url, content: raw) {
            return try adapter.parse(url: url, content: raw, defaultPlatform: defaultPlatform)
        }
        throw NSError(domain: "MediaWorkbench.Ingest", code: 415, userInfo: [
            NSLocalizedDescriptionKey: "不支持的数据文件格式：\(url.lastPathComponent)（请使用 video-data-bundle.v1 JSON 或平台导出 CSV）",
        ])
    }
}

final class VideoDataBundleJSONAdapter: VideoDataImportAdapter {
    static let adapterID = "video-data-bundle.v1"

    func canParse(url: URL, content: String) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "json" { return true }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
    }

    func parse(url: URL, content: String, defaultPlatform: String?) throws -> [IngestVideoRecord] {
        let data = Data(content.utf8)
        let parsed = try JSONSerialization.jsonObject(with: data)
        var rawRecords: [[String: Any]] = []
        var bundleSource = "json:\(url.lastPathComponent)"

        if let dict = parsed as? [String: Any] {
            if let src = dict["source"] as? String, !src.isEmpty { bundleSource = src }
            if let list = dict["records"] as? [[String: Any]] {
                rawRecords = list
            } else {
                rawRecords = [dict]
            }
        } else if let list = parsed as? [[String: Any]] {
            rawRecords = list
        } else {
            throw NSError(domain: "MediaWorkbench.Ingest", code: 422, userInfo: [
                NSLocalizedDescriptionKey: "JSON 根节点必须是对象或记录数组",
            ])
        }

        return rawRecords.enumerated().map { idx, obj in
            Self.decodeRecord(obj, defaultPlatform: defaultPlatform, fallbackSourceRef: "\(bundleSource)#\(idx + 1)")
        }
    }

    static func decodeRecord(_ obj: [String: Any], defaultPlatform: String?, fallbackSourceRef: String) -> IngestVideoRecord {
        let m = obj["match"] as? [String: Any] ?? obj
        let bindingObj = obj["binding"] as? [String: Any]
        let platform = (m["platform"] as? String)
            ?? (bindingObj?["platform"] as? String)
            ?? (obj["platform"] as? String)
            ?? defaultPlatform

        let match = VideoMatchHint(
            episodeId: (m["episodeId"] as? String) ?? (m["itemId"] as? String),
            externalId: m["externalId"] as? String,
            platformPostId: (m["platformPostId"] as? String) ?? (m["postId"] as? String) ?? (bindingObj?["platformPostId"] as? String),
            url: (m["url"] as? String) ?? (bindingObj?["url"] as? String),
            issueCode: m["issueCode"] as? String,
            title: m["title"] as? String,
            platform: platform
        )

        var binding: IngestReleaseBinding?
        if let bindingObj {
            binding = IngestReleaseBinding(
                platform: (bindingObj["platform"] as? String) ?? platform,
                platformPostId: (bindingObj["platformPostId"] as? String) ?? match.platformPostId,
                url: (bindingObj["url"] as? String) ?? match.url,
                publishedAt: bindingObj["publishedAt"] as? String,
                accountId: bindingObj["accountId"] as? String
            )
        } else if match.platformPostId != nil || match.url != nil {
            binding = IngestReleaseBinding(
                platform: platform,
                platformPostId: match.platformPostId,
                url: match.url,
                publishedAt: obj["publishedAt"] as? String,
                accountId: obj["accountId"] as? String
            )
        }

        var metricsList: [IngestMetricPayload] = []
        if let metricsArr = (obj["metrics"] as? [[String: Any]]) ?? (obj["snapshots"] as? [[String: Any]]) {
            metricsList = metricsArr.enumerated().map { sIdx, snap in
                decodeMetric(snap, fallbackRef: "\(fallbackSourceRef):metric:\(sIdx + 1)")
            }
        } else if let singleMetric = obj["metrics"] as? [String: Any] {
            metricsList = [decodeMetric(singleMetric, fallbackRef: "\(fallbackSourceRef):metric")]
        } else if let values = obj["values"] as? [String: Any] {
            var copy = obj
            copy["values"] = values
            metricsList = [decodeMetric(copy, fallbackRef: "\(fallbackSourceRef):metric")]
        }

        var comments: [IngestCommentItem] = []
        if let rawComments = obj["comments"] as? [Any] {
            for item in rawComments {
                if let text = item as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    comments.append(IngestCommentItem(text: text, category: nil, author: nil, likes: nil))
                } else if let dict = item as? [String: Any], let text = dict["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    comments.append(IngestCommentItem(
                        text: text,
                        category: dict["category"] as? String,
                        author: dict["author"] as? String,
                        likes: (dict["likes"] as? NSNumber)?.intValue
                    ))
                }
            }
        }

        var hypOutcomes: [IngestHypothesisOutcome] = []
        if let rawHyps = obj["hypothesisOutcomes"] as? [[String: Any]] {
            for h in rawHyps {
                let verdict = h["verdict"] as? String ?? "inconclusive"
                hypOutcomes.append(IngestHypothesisOutcome(
                    hypothesisId: h["hypothesisId"] as? String,
                    variable: h["variable"] as? String,
                    outcome: h["outcome"] as? String ?? "",
                    verdict: verdict
                ))
            }
        }

        return IngestVideoRecord(
            match: match,
            binding: binding,
            metrics: metricsList,
            comments: comments,
            hypothesisOutcomes: hypOutcomes,
            coverUrl: (obj["coverUrl"] as? String) ?? (obj["coverURL"] as? String) ?? (bindingObj?["coverUrl"] as? String),
            coverPath: (obj["coverPath"] as? String) ?? (obj["coverImagePath"] as? String),
            sourceKind: (obj["sourceKind"] as? String) ?? "json-bundle"
        )
    }

    static func decodeMetric(_ raw: [String: Any], fallbackRef: String) -> IngestMetricPayload {
        let container = (raw["values"] as? [String: Any]) ?? raw
        var ints: [String: Int?] = [:]
        for key in ["impressions", "views", "likes", "comments", "shares", "saves", "follows", "danmaku", "coins", "profileVisits", "dropOffTimeSec"] {
            if let num = container[key] as? NSNumber {
                ints[key] = num.intValue
            } else if container[key] is NSNull {
                ints[key] = nil
            }
        }

        var doubles: [String: Double] = [:]
        for key in ["ctr", "twoSecExitRate", "fiveSecCompletion", "retention30s", "completionRate", "avgWatchSec"] {
            if let num = container[key] as? NSNumber {
                doubles[key] = num.doubleValue
            } else if let str = container[key] as? String, let parsed = VideoDataIngestEngine.parsePercentOrNumber(str) {
                doubles[key] = parsed
            }
        }

        var curve: [RetentionPoint] = []
        if let rawCurve = (raw["retentionCurve"] ?? container["retentionCurve"]) as? [Any] {
            for (i, pt) in rawCurve.enumerated() {
                if let d = pt as? [String: Any],
                   let sec = (d["second"] as? NSNumber)?.doubleValue,
                   let ratio = (d["ratio"] as? NSNumber)?.doubleValue {
                    curve.append(RetentionPoint(second: sec, ratio: ratio))
                } else if let num = pt as? NSNumber {
                    curve.append(RetentionPoint(second: Double(i * 5), ratio: num.doubleValue))
                }
            }
        }

        var traffic: [String: Double] = [:]
        if let rawTraffic = (raw["trafficSources"] ?? container["trafficSources"]) as? [String: Any] {
            for (k, v) in rawTraffic {
                if let num = v as? NSNumber { traffic[k] = num.doubleValue }
            }
        }

        return IngestMetricPayload(
            observedAt: raw["observedAt"] as? String,
            metricKind: (raw["metricKind"] as? String) ?? "cumulative",
            timezone: raw["timezone"] as? String,
            intValues: ints,
            doubleValues: doubles,
            retentionNotes: raw["retentionNotes"] as? String,
            retentionCurve: curve,
            trafficSources: traffic,
            sourceRef: (raw["sourceRef"] as? String) ?? fallbackRef,
            rawHash: raw["rawHash"] as? String
        )
    }
}

final class PlatformAnalyticsCSVAdapter: VideoDataImportAdapter {
    static let adapterID = "platform-analytics-csv"

    func canParse(url: URL, content: String) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "csv" || ext == "tsv" || (!content.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") && content.contains(","))
    }

    func parse(url: URL, content: String, defaultPlatform: String?) throws -> [IngestVideoRecord] {
        let lines = splitCSVLines(content)
        guard let headerRaw = lines.first else {
            throw NSError(domain: "MediaWorkbench.Ingest", code: 400, userInfo: [NSLocalizedDescriptionKey: "CSV 文件为空"])
        }
        let delimiter: Character = url.pathExtension.lowercased() == "tsv" ? "\t" : ","
        let headers = parseCSVRow(headerRaw, delimiter: delimiter).map { normalizeHeader($0) }

        let colIndex: [String: Int] = Dictionary(headers.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        if colIndex["platform"] == nil && (defaultPlatform?.isEmpty ?? true) {
            throw NSError(domain: "MediaWorkbench.Ingest", code: 422, userInfo: [NSLocalizedDescriptionKey: "CSV 缺少 platform/平台 列"])
        }

        var records: [IngestVideoRecord] = []
        for (idx, line) in lines.dropFirst().enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let cols = parseCSVRow(line, delimiter: delimiter)
            func field(_ canonical: String) -> String {
                guard let i = colIndex[canonical], i < cols.count else { return "" }
                return cols[i].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let platform = field("platform").isEmpty ? defaultPlatform : field("platform")
            guard let platform, !platform.isEmpty else { continue }

            let match = VideoMatchHint(
                episodeId: nilIfEmpty(field("itemId")),
                externalId: nilIfEmpty(field("externalId")),
                platformPostId: nilIfEmpty(field("platformPostId")),
                url: nilIfEmpty(field("url")),
                issueCode: nilIfEmpty(field("issueCode")),
                title: nilIfEmpty(field("title")),
                platform: platform
            )

            var ints: [String: Int?] = [:]
            var invalid = false
            for key in ["views", "likes", "comments", "shares", "saves"] {
                let raw = field(key)
                if raw.isEmpty || raw.lowercased() == "null" {
                    ints[key] = nil
                } else if let val = VideoDataIngestEngine.parseCleanInt(raw), val >= 0 {
                    ints[key] = val
                } else {
                    invalid = true
                    break
                }
            }
            if invalid { continue }

            for key in ["impressions", "follows", "danmaku", "coins", "profileVisits", "dropOffTimeSec"] {
                let raw = field(key)
                if !raw.isEmpty, let val = VideoDataIngestEngine.parseCleanInt(raw), val >= 0 {
                    ints[key] = val
                }
            }

            var doubles: [String: Double] = [:]
            for key in ["ctr", "twoSecExitRate", "fiveSecCompletion", "retention30s", "completionRate", "avgWatchSec"] {
                let raw = field(key)
                if !raw.isEmpty, let val = VideoDataIngestEngine.parsePercentOrNumber(raw), val >= 0 {
                    doubles[key] = val
                }
            }

            let sourceRef = field("sourceRef").isEmpty ? "csv:\(url.lastPathComponent):\(idx + 2)" : field("sourceRef")
            let metric = IngestMetricPayload(
                observedAt: nilIfEmpty(field("observedAt")),
                metricKind: field("metricKind").isEmpty ? "cumulative" : field("metricKind"),
                timezone: nilIfEmpty(field("timezone")),
                intValues: ints,
                doubleValues: doubles,
                retentionNotes: nilIfEmpty(field("retentionNotes")),
                retentionCurve: [],
                trafficSources: [:],
                sourceRef: sourceRef,
                rawHash: CanonicalJSON.hashText(line)
            )

            let binding: IngestReleaseBinding? = (match.platformPostId != nil || match.url != nil)
                ? IngestReleaseBinding(platform: platform, platformPostId: match.platformPostId, url: match.url, publishedAt: nilIfEmpty(field("publishedAt")), accountId: nil)
                : nil

            records.append(IngestVideoRecord(
                match: match,
                binding: binding,
                metrics: [metric],
                comments: [],
                hypothesisOutcomes: [],
                coverUrl: nilIfEmpty(field("coverUrl")),
                coverPath: nilIfEmpty(field("coverPath")),
                sourceKind: "csv"
            ))
        }
        return records
    }

    private func normalizeHeader(_ raw: String) -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aliases: [String: String] = [
            "itemid": "itemId", "episodeid": "itemId", "contentid": "itemId", "条目id": "itemId",
            "externalid": "externalId", "外部id": "externalId",
            "platformpostid": "platformPostId", "postid": "platformPostId", "作品id": "platformPostId", "笔记id": "platformPostId", "稿件id": "platformPostId", "视频id": "platformPostId", "bvid": "platformPostId",
            "url": "url", "链接": "url", "视频链接": "url", "发布链接": "url",
            "issuecode": "issueCode", "期号": "issueCode",
            "title": "title", "标题": "title", "作品标题": "title",
            "platform": "platform", "平台": "platform", "发布平台": "platform",
            "impressions": "impressions", "曝光": "impressions", "曝光量": "impressions", "展现量": "impressions",
            "views": "views", "播放": "views", "播放量": "views", "阅读": "views", "阅读量": "views", "观看量": "views",
            "likes": "likes", "点赞": "likes", "点赞数": "likes",
            "comments": "comments", "评论": "comments", "评论数": "comments",
            "shares": "shares", "分享": "shares", "转发": "shares", "转发数": "shares",
            "saves": "saves", "收藏": "saves", "收藏数": "saves",
            "follows": "follows", "涨粉": "follows", "新增关注": "follows",
            "danmaku": "danmaku", "弹幕": "danmaku", "弹幕数": "danmaku",
            "coins": "coins", "投币": "coins", "硬币": "coins",
            "ctr": "ctr", "点击率": "ctr", "封面点击率": "ctr",
            "twosecexitrate": "twoSecExitRate", "2s跳出率": "twoSecExitRate", "2秒跳出率": "twoSecExitRate",
            "fiveseccompletion": "fiveSecCompletion", "5s完播率": "fiveSecCompletion", "5秒完播率": "fiveSecCompletion",
            "retention30s": "retention30s", "30s留存": "retention30s", "30秒留存率": "retention30s",
            "completionrate": "completionRate", "完播率": "completionRate",
            "avgwatchsec": "avgWatchSec", "均播时长": "avgWatchSec", "平均播放时长": "avgWatchSec",
            "dropofftimesec": "dropOffTimeSec", "掉线秒数": "dropOffTimeSec",
            "retentionnotes": "retentionNotes", "复盘备注": "retentionNotes", "备注": "retentionNotes",
            "observedat": "observedAt", "观测时间": "observedAt", "发布日期": "observedAt", "日期": "observedAt",
            "publishedat": "publishedAt", "发布时间": "publishedAt",
            "coverurl": "coverUrl", "封面链接": "coverUrl", "封面图链接": "coverUrl",
            "coverpath": "coverPath", "封面": "coverPath", "封面路径": "coverPath",
            "metrickind": "metricKind", "sourceref": "sourceRef", "timezone": "timezone",
        ]
        return aliases[key] ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func splitCSVLines(_ text: String) -> [String] {
        var rows: [String] = []
        var current = ""
        var inQuotes = false
        for ch in text {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if (ch == "\n" || ch == "\r") && !inQuotes {
                if !current.isEmpty { rows.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    private func parseCSVRow(_ line: String, delimiter: Character) -> [String] {
        var result: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes, i + 1 < chars.count, chars[i + 1] == "\"" {
                    field.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == delimiter && !inQuotes {
                result.append(field)
                field = ""
            } else {
                field.append(ch)
            }
            i += 1
        }
        result.append(field)
        return result
    }
}

extension VideoDataIngestEngine {
    static func parseCleanInt(_ raw: String) -> Int? {
        let cleaned = raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = Int(cleaned) { return i }
        if let d = Double(cleaned), d.isFinite { return Int(d.rounded()) }
        return nil
    }

    static func parsePercentOrNumber(_ raw: String) -> Double? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasSuffix("%") || cleaned.hasSuffix("％") {
            cleaned = String(cleaned.dropLast())
        } else if cleaned.lowercased().hasSuffix("s") || cleaned.hasSuffix("秒") {
            cleaned = String(cleaned.dropLast())
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned)
    }
}

private func nilIfEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }
