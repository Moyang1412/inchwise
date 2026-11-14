import CryptoKit
import Foundation

extension WorkspaceStore {
    // MARK: - Metrics (Basic + Video Funnel)

    func metricsRows(for itemID: String?) -> [[String: Any]] {
        (rawState["metricSnapshots"] as? [[String: Any]] ?? [])
            .filter { itemID == nil || ($0["episodeId"] as? String) == itemID }
            .sorted { ($0["observedAt"] as? String ?? "") < ($1["observedAt"] as? String ?? "") }
    }

    func metricsSummary(for itemID: String?) -> String {
        let rows = metricsRows(for: itemID)
        func intVal(_ row: [String: Any], _ key: String) -> Int? { ((row["values"] as? [String: Any])?[key] as? NSNumber)?.intValue }
        func dblVal(_ row: [String: Any], _ key: String) -> Double? { ((row["values"] as? [String: Any])?[key] as? NSNumber)?.doubleValue }
        func sum(_ key: String) -> Int { rows.compactMap { intVal($0, key) }.reduce(0, +) }
        func avgPct(_ key: String) -> String {
            let vals = rows.compactMap { dblVal($0, key) }
            guard !vals.isEmpty else { return "—" }
            let avg = vals.reduce(0, +) / Double(vals.count)
            let pct = (avg > 0 && avg <= 1.0 && vals.allSatisfy { $0 <= 1.0 } && key != "ctr") ? avg * 100.0 : avg
            return String(format: "%.1f%%", pct)
        }
        guard !rows.isEmpty else { return "还没有指标样本\n\n使用“记录指标”或“记录视频过程指标”添加第一条观察。" }
        let latest = rows[rows.count - 1]
        let latestDate = latest["observedAt"] as? String ?? "未知时间"
        let avgWatch = rows.compactMap { dblVal($0, "avgWatchSec") }
        let avgWatchText = avgWatch.isEmpty ? "—" : String(format: "%.1fs", avgWatch.reduce(0, +) / Double(avgWatch.count))
        let dropOffs = rows.compactMap { intVal($0, "dropOffTimeSec") }.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
        return """
        样本数：\(rows.count)

        累计互动：阅读/播放 \(sum("views"))  ·  点赞 \(sum("likes"))  ·  评论 \(sum("comments"))  ·  分享 \(sum("shares"))  ·  收藏 \(sum("saves"))
        视频过程均值：点击率 CTR \(avgPct("ctr"))  ·  5秒完播 \(avgPct("fiveSecCompletion"))  ·  完播率 \(avgPct("completionRate"))  ·  人均时长 \(avgWatchText)
        主要留存掉点：\(dropOffs.isEmpty ? "尚未记录" : dropOffs.joined(separator: "、"))
        最近一次：\(latestDate)
        """
    }

    func recordMetric(itemID: String?, platform: String, values: [String: Int?]) -> String {
        recordVideoMetric(itemID: itemID, platform: platform, intValues: values, doubleValues: [:], variantID: nil, retentionNotes: nil)
    }

    func recordVideoMetric(
        itemID: String?,
        platform: String,
        intValues: [String: Int?],
        doubleValues: [String: Double?],
        variantID: String? = nil,
        retentionNotes: String? = nil
    ) -> String {
        guard !platform.isEmpty else { return "平台不能为空" }
        let now = ISO8601DateFormatter().string(from: Date())
        let id = "metric:\(UUID().uuidString.lowercased())"
        var encoded: [String: Any] = [:]
        for key in ["views", "likes", "comments", "shares", "saves", "impressions", "dropOffTimeSec"] {
            if let v = intValues[key], let unwrapped = v {
                encoded[key] = unwrapped
            } else if key == "dropOffTimeSec", let d = doubleValues["dropOffTimeSec"] ?? nil {
                encoded[key] = Int(d.rounded())
            } else if ["views", "likes", "comments", "shares", "saves"].contains(key) {
                encoded[key] = NSNull()
            }
        }
        for key in ["ctr", "twoSecExitRate", "fiveSecCompletion", "retention30s", "completionRate", "avgWatchSec"] {
            if let v = doubleValues[key], let unwrapped = v {
                encoded[key] = unwrapped
            }
        }
        let cleanNotes = (retentionNotes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAnyMetric = encoded.values.contains { !($0 is NSNull) } || !cleanNotes.isEmpty
        guard hasAnyMetric else {
            errorMessage = "请至少填写一项复盘指标或留存备注后再记录"
            notify()
            return errorMessage!
        }
        var snapshots = rawState["metricSnapshots"] as? [[String: Any]] ?? []
        var entry: [String: Any] = [
            "id": id,
            "episodeId": itemID ?? NSNull(),
            "releaseId": NSNull(),
            "variantId": variantID ?? NSNull(),
            "accountId": NSNull(),
            "platform": platform,
            "values": encoded,
            "metricKind": "cumulative",
            "observedAt": now,
            "capturedAt": now,
            "timezone": TimeZone.current.identifier,
            "sourceKind": "manual",
            "sourceRef": "native:manual:\(id)",
            "rawHash": hashText("manual:\(id):\(platform):\(now)"),
            "confidence": NSNull(),
        ]
        if let retentionNotes, !retentionNotes.isEmpty { entry["retentionNotes"] = retentionNotes }
        snapshots.append(entry)
        rawState["metricSnapshots"] = snapshots
        do {
            try persist(reason: "record_metric_snapshot")
            statusMessage = "已记录指标快照"
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "记录指标失败：\(error.localizedDescription)"
        }
    }

    func importMetricsCSV(at url: URL) -> String {
        let report = importVideoDataFile(at: url)
        if !report.errors.isEmpty && report.snapshotsAdded == 0 && report.releasesBound == 0 {
            return "导入指标失败：\(report.errors.joined(separator: "；"))"
        }
        if report.matchedCount == 0 && report.snapshotsAdded == 0 && report.snapshotsDeduplicated > 0 {
            return "已导入指标：0 条，跳过：\(report.snapshotsDeduplicated) 条"
        }
        return report.summaryText
    }

    func importVideoDataFile(at url: URL, defaultItemID: String? = nil, defaultPlatform: String? = nil) -> VideoDataIngestReport {
        do {
            let records = try VideoDataIngestEngine.parseFile(at: url, defaultPlatform: defaultPlatform)
            let report = applyVideoDataRecords(records, sourceName: url.lastPathComponent, defaultItemID: defaultItemID, persistImmediately: true)
            statusMessage = report.summaryText
            notify()
            return report
        } catch {
            var report = VideoDataIngestReport()
            report.errors.append(error.localizedDescription)
            statusMessage = "导入发布数据失败：\(error.localizedDescription)"
            notify()
            return report
        }
    }

    func bindPublishedRelease(itemID: String, platform: String, platformPostId: String?, url: String?, publishedAt: String? = nil) -> String {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) else {
            return "找不到目标内容：\(itemID)"
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let trimmedID = platformPostId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let binding = IngestReleaseBinding(
            platform: platform.isEmpty ? (rows[idx]["platform"] as? String ?? "通用") : platform,
            platformPostId: (trimmedID?.isEmpty == false) ? trimmedID : nil,
            url: (trimmedURL?.isEmpty == false) ? trimmedURL : nil,
            publishedAt: (publishedAt?.isEmpty == false) ? publishedAt : now,
            accountId: nil
        )
        let changed = upsertReleaseBinding(episodeID: itemID, binding: binding, now: now)
        if let u = binding.url, !u.isEmpty, (rows[idx]["url"] as? String ?? "").isEmpty {
            rows[idx]["url"] = u
            rows[idx]["updatedAt"] = now
            rows[idx]["objectRevision"] = ((rows[idx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            rawState["items"] = rows
        }
        do {
            if changed { try persist(reason: "bind_published_release") }
            statusMessage = "已绑定 \(binding.platform ?? platform) 发布记录：\(binding.platformPostId ?? binding.url ?? itemID)"
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "绑定发布记录失败：\(error.localizedDescription)"
        }
    }

    func releaseRecords(for episodeID: String) -> [[String: Any]] {
        allReleases().filter { ($0["episodeId"] as? String) == episodeID }
    }

    func exportIngestTemplateJSON(itemID: String? = nil) -> String {
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let wantedID = itemID ?? selectedID
        let row = wantedID.flatMap { id in rows.first(where: { ($0["id"] as? String) == id }) } ?? rows.first
        let epID = (row?["id"] as? String) ?? "it_example"
        let title = (row?["title"] as? String) ?? "示例视频标题"
        let plat = (row?["platform"] as? String) ?? "TikTok"
        let issue = row.flatMap(extractIssueCode(from:)) ?? "skia01"
        let release: [String: Any]? = releaseRecords(for: epID).first
        let urlStr: String = (release?["publishedUrl"] as? String) ?? (row?["url"] as? String) ?? ""
        let postID: String = (release?["platformPostId"] as? String) ?? ""
        let extID: String = (row?["externalId"] as? String) ?? ""

        let matchObj: [String: Any] = [
            "episodeId": epID,
            "externalId": extID,
            "platformPostId": postID,
            "url": urlStr,
            "issueCode": issue,
            "title": title,
            "platform": plat,
        ]
        let template: [String: Any] = [
            "schemaVersion": "video-data-bundle.v1",
            "source": "external-scraper-or-analytics",
            "records": [
                [
                    "match": matchObj,
                    "binding": [
                        "platform": plat,
                        "platformPostId": postID.isEmpty ? "PLATFORM_POST_ID" : postID,
                        "url": urlStr.isEmpty ? "https://example.com/video/PLATFORM_POST_ID" : urlStr,
                        "publishedAt": ISO8601DateFormatter().string(from: Date()),
                    ],
                    "metrics": [
                        [
                            "observedAt": ISO8601DateFormatter().string(from: Date()),
                            "metricKind": "cumulative",
                            "values": [
                                "impressions": 18000,
                                "views": 3200,
                                "ctr": 6.4,
                                "twoSecExitRate": 19.5,
                                "fiveSecCompletion": 64.0,
                                "retention30s": 41.2,
                                "completionRate": 28.5,
                                "avgWatchSec": 34.8,
                                "likes": 195,
                                "comments": 24,
                                "shares": 18,
                                "saves": 86,
                                "dropOffTimeSec": 27,
                            ],
                            "retentionCurve": [
                                ["second": 0, "ratio": 100],
                                ["second": 2, "ratio": 80.5],
                                ["second": 5, "ratio": 64.0],
                                ["second": 30, "ratio": 41.2],
                                ["second": 60, "ratio": 28.5],
                            ],
                            "trafficSources": [
                                "recommended": 0.68,
                                "search": 0.19,
                                "profile": 0.08,
                                "other": 0.05,
                            ],
                            "retentionNotes": "前5秒钩子有效，27秒转折处可进一步压缩铺垫",
                        ]
                    ],
                    "comments": [
                        ["text": "第27秒的案例很清楚，能不能再讲讲对比数据？", "category": "question", "author": "@reader", "likes": 12]
                    ],
                    "hypothesisOutcomes": [
                        ["variable": "前5秒反常识开场", "outcome": "5秒完播率达到64%", "verdict": "confirmed"]
                    ],
                ]
            ],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: template, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    func normalizeURLForMatch(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        while s.hasSuffix("/") { s.removeLast() }
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        return s.lowercased()
    }

    func extractIssueCode(from item: [String: Any]) -> String? {
        if let code = item["issueCode"] as? String, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return code.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ext = item["externalId"] as? String, !ext.isEmpty {
            let parts = ext.split(separator: ":").map(String.init)
            if parts.count >= 3, parts[0] == "notion", parts[1] == "release", !parts[2].isEmpty {
                return parts[2]
            }
        }
        if let body = item["body"] as? String {
            for line in body.components(separatedBy: .newlines).prefix(8) {
                let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                for prefix in ["期号：", "期号:", "issue:", "Issue:"] {
                    if t.hasPrefix(prefix) {
                        let val = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !val.isEmpty { return val }
                    }
                }
            }
        }
        return nil
    }

    func resolveEpisodeIndex(match: VideoMatchHint, in rows: [[String: Any]], defaultItemID: String?) -> Int? {
        if let eid = match.episodeId, let idx = rows.firstIndex(where: { ($0["id"] as? String) == eid }) {
            return idx
        }
        if let ext = match.externalId, let idx = rows.firstIndex(where: { ($0["externalId"] as? String) == ext }) {
            return idx
        }
        let releases = rawState["releases"] as? [[String: Any]] ?? []
        let wantedPlat = match.platform?.lowercased()

        if let pid = match.platformPostId, !pid.isEmpty {
            let releaseMatches = releases.filter { ($0["platformPostId"] as? String) == pid }
            if let preferred = releaseMatches.first(where: { wantedPlat == nil || (($0["platform"] as? String)?.lowercased() == wantedPlat) }),
               let ep = preferred["episodeId"] as? String,
               let idx = rows.firstIndex(where: { ($0["id"] as? String) == ep }) {
                return idx
            }
            if let idx = rows.firstIndex(where: {
                (($0["externalId"] as? String)?.contains(pid) ?? false) || (($0["url"] as? String)?.contains(pid) ?? false)
            }) {
                return idx
            }
        }

        if let normURL = normalizeURLForMatch(match.url) {
            if let rel = releases.first(where: {
                normalizeURLForMatch($0["publishedUrl"] as? String) == normURL || normalizeURLForMatch($0["url"] as? String) == normURL
            }),
               let ep = rel["episodeId"] as? String,
               let idx = rows.firstIndex(where: { ($0["id"] as? String) == ep }) {
                return idx
            }
            if let idx = rows.firstIndex(where: { normalizeURLForMatch($0["url"] as? String) == normURL }) {
                return idx
            }
        }

        if let code = match.issueCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !code.isEmpty {
            let codeMatches = rows.indices.filter { extractIssueCode(from: rows[$0])?.lowercased() == code }
            if let wantedPlat,
               let platIdx = codeMatches.first(where: { ((rows[$0]["platform"] as? String)?.lowercased() == wantedPlat) || ((rows[$0]["externalId"] as? String)?.lowercased().contains(":\(wantedPlat):") ?? false) }) {
                return platIdx
            }
            if let first = codeMatches.first { return first }
        }

        if let title = match.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !title.isEmpty {
            let titleMatches = rows.indices.filter {
                (($0 < rows.count ? rows[$0]["title"] as? String : nil)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title)
            }
            if let wantedPlat,
               let platIdx = titleMatches.first(where: { (rows[$0]["platform"] as? String)?.lowercased() == wantedPlat }) {
                return platIdx
            }
            if let first = titleMatches.first { return first }
        }

        if let def = defaultItemID, let idx = rows.firstIndex(where: { ($0["id"] as? String) == def }) {
            return idx
        }
        return nil
    }

    @discardableResult
    func upsertReleaseBinding(episodeID: String, binding: IngestReleaseBinding, now: String) -> Bool {
        var releases = rawState["releases"] as? [[String: Any]] ?? []
        let rawPlat = binding.platform?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let platform = rawPlat.isEmpty ? "通用" : rawPlat
        let normIncomingURL = normalizeURLForMatch(binding.url)

        if let idx = releases.firstIndex(where: { r in
            if let pid = binding.platformPostId, !pid.isEmpty, (r["platformPostId"] as? String) == pid { return true }
            if let normIncomingURL, normalizeURLForMatch(r["publishedUrl"] as? String) == normIncomingURL { return true }
            return (r["episodeId"] as? String) == episodeID && (r["platform"] as? String) == platform
        }) {
            var changed = false
            if (releases[idx]["status"] as? String) != "published" {
                releases[idx]["status"] = "published"; changed = true
            }
            if let pid = binding.platformPostId, !pid.isEmpty, (releases[idx]["platformPostId"] as? String) != pid {
                releases[idx]["platformPostId"] = pid; changed = true
            }
            if let u = binding.url, !u.isEmpty, (releases[idx]["publishedUrl"] as? String) != u {
                releases[idx]["publishedUrl"] = u; changed = true
            }
            if let pub = binding.publishedAt, !pub.isEmpty, (releases[idx]["publishedAt"] as? String) != pub {
                releases[idx]["publishedAt"] = pub; changed = true
            }
            if let acc = binding.accountId, !acc.isEmpty, (releases[idx]["accountId"] as? String) != acc {
                releases[idx]["accountId"] = acc; changed = true
            }
            if changed { rawState["releases"] = releases }
            return changed
        }

        releases.append([
            "id": "rel:\(UUID().uuidString.lowercased())",
            "episodeId": episodeID,
            "platform": platform,
            "status": "published",
            "platformPostId": binding.platformPostId ?? NSNull(),
            "publishedUrl": binding.url ?? NSNull(),
            "publishedAt": binding.publishedAt ?? now,
            "accountId": binding.accountId ?? NSNull(),
            "createdAt": now,
        ])
        rawState["releases"] = releases
        return true
    }

    func applyVideoDataRecords(
        _ records: [IngestVideoRecord],
        sourceName: String,
        defaultItemID: String? = nil,
        persistImmediately: Bool = true
    ) -> VideoDataIngestReport {
        var report = VideoDataIngestReport()
        var rows = rawState["items"] as? [[String: Any]] ?? []
        var snapshots = rawState["metricSnapshots"] as? [[String: Any]] ?? []
        var commentRows = rawState["commentInsights"] as? [[String: Any]] ?? []
        let now = ISO8601DateFormatter().string(from: Date())
        var mutated = false

        for (recIdx, rec) in records.enumerated() {
            let hasExplicitMatchHint = [rec.match.episodeId, rec.match.externalId, rec.match.platformPostId, rec.match.url, rec.match.issueCode, rec.match.title]
                .contains { ($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }
            let matchedIdx = resolveEpisodeIndex(match: rec.match, in: rows, defaultItemID: defaultItemID)

            if matchedIdx == nil && (hasExplicitMatchHint || rec.binding != nil || !rec.comments.isEmpty || !rec.hypothesisOutcomes.isEmpty) {
                report.unmatchedCount += 1
                let label = rec.match.issueCode ?? rec.match.platformPostId ?? rec.match.url ?? rec.match.title ?? rec.match.episodeId ?? "#\(recIdx + 1)"
                report.details.append("未匹配视频：\(label)")
                continue
            }

            let episodeID = matchedIdx.flatMap { rows[$0]["id"] as? String }
            if episodeID != nil { report.matchedCount += 1 }

            let effectivePlatform = rec.binding?.platform ?? rec.match.platform ?? (matchedIdx.flatMap { rows[$0]["platform"] as? String }) ?? "通用"

            if let epID = episodeID, let binding = rec.binding {
                var fullBinding = binding
                if fullBinding.platform == nil { fullBinding.platform = effectivePlatform }
                if upsertReleaseBinding(episodeID: epID, binding: fullBinding, now: now) {
                    report.releasesBound += 1
                    mutated = true
                }
                if let mIdx = matchedIdx, let u = binding.url, !u.isEmpty, (rows[mIdx]["url"] as? String ?? "").isEmpty {
                    rows[mIdx]["url"] = u
                    rows[mIdx]["updatedAt"] = now
                    rows[mIdx]["objectRevision"] = ((rows[mIdx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                    mutated = true
                }
            }

            if let mIdx = matchedIdx, let epID = episodeID {
                if let cp = rec.coverPath?.trimmingCharacters(in: .whitespacesAndNewlines), !cp.isEmpty {
                    let srcURL = cp.hasPrefix("/") ? URL(fileURLWithPath: cp) : appRoot.appendingPathComponent(cp)
                    if fileManager.fileExists(atPath: srcURL.path),
                       let saved = try? CoverService.shared.saveCoverImageFile(itemID: epID, sourceURL: srcURL, appRoot: appRoot) {
                        rows[mIdx]["coverImagePath"] = saved
                        mutated = true
                    } else {
                        rows[mIdx]["coverImagePath"] = cp
                        mutated = true
                    }
                }
                if let cu = rec.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !cu.isEmpty {
                    rows[mIdx]["coverImageUrl"] = cu
                    mutated = true
                }
            }

            let linkedReleaseID: Any = {
                guard let epID = episodeID else { return NSNull() }
                let rels = rawState["releases"] as? [[String: Any]] ?? []
                if let matchRel = rels.first(where: { ($0["episodeId"] as? String) == epID && ($0["platform"] as? String) == effectivePlatform }),
                   let rid = matchRel["id"] as? String {
                    return rid
                }
                return NSNull()
            }()

            for (mIdx, m) in rec.metrics.enumerated() {
                var metricValues: [String: Any] = [:]
                for (k, v) in m.intValues {
                    metricValues[k] = v ?? NSNull()
                }
                for (k, v) in m.doubleValues {
                    metricValues[k] = v
                }
                let ref = (m.sourceRef?.isEmpty == false) ? m.sourceRef! : "ingest:\(sourceName):\(episodeID ?? "unlinked"):\(recIdx + 1):\(mIdx + 1)"
                let canonicalValues = canonicalMetricHashInput(platform: effectivePlatform, observedAt: m.observedAt ?? now, metricValues: metricValues, curve: m.retentionCurve)
                let rHash = (m.rawHash?.isEmpty == false) ? m.rawHash! : hashText(canonicalValues)
                if snapshots.contains(where: { ($0["sourceRef"] as? String) == ref && ($0["rawHash"] as? String) == rHash }) {
                    report.snapshotsDeduplicated += 1
                    continue
                }
                var snapEntry: [String: Any] = [
                    "id": "metric:\(UUID().uuidString.lowercased())",
                    "episodeId": episodeID ?? NSNull(),
                    "releaseId": linkedReleaseID,
                    "accountId": rec.binding?.accountId ?? NSNull(),
                    "platform": effectivePlatform,
                    "values": metricValues,
                    "metricKind": m.metricKind,
                    "observedAt": m.observedAt ?? now,
                    "capturedAt": now,
                    "timezone": m.timezone ?? TimeZone.current.identifier,
                    "sourceKind": rec.sourceKind,
                    "sourceRef": ref,
                    "rawHash": rHash,
                    "confidence": NSNull(),
                ]
                if let note = m.retentionNotes, !note.isEmpty { snapEntry["retentionNotes"] = note }
                if !m.retentionCurve.isEmpty { snapEntry["retentionCurve"] = m.retentionCurve.map { $0.toDict() } }
                if !m.trafficSources.isEmpty { snapEntry["trafficSources"] = m.trafficSources }
                snapshots.append(snapEntry)
                report.snapshotsAdded += 1
                mutated = true
            }

            if let epID = episodeID {
                for c in rec.comments {
                    let cleanText = String(c.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
                    guard !cleanText.isEmpty else { continue }
                    let dup = commentRows.contains(where: {
                        ($0["sourceEpisodeId"] as? String) == epID && (($0["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == cleanText)
                    })
                    if dup {
                        report.commentsDeduplicated += 1
                        continue
                    }
                    let cat = c.category ?? classifyCommentCategory(cleanText)
                    var dict = CommentInsight(category: cat, text: cleanText).toDict()
                    dict["sourceEpisodeId"] = epID
                    dict["capturedAt"] = now
                    dict["sourceKind"] = rec.sourceKind
                    if let author = c.author { dict["author"] = author }
                    if let likes = c.likes { dict["likes"] = likes }
                    commentRows.append(dict)
                    report.commentsAdded += 1
                    mutated = true
                }

                if let mIdx = matchedIdx, !rec.hypothesisOutcomes.isEmpty {
                    var itemHyps = (rows[mIdx]["hypotheses"] as? [[String: Any]] ?? []).map(HypothesisEntry.init(raw:))
                    var itemMutated = false
                    for h in rec.hypothesisOutcomes {
                        if let hIdx = itemHyps.firstIndex(where: {
                            (h.hypothesisId != nil && $0.id == h.hypothesisId) ||
                            (h.variable != nil && !h.variable!.isEmpty && $0.variable.lowercased().contains(h.variable!.lowercased()))
                        }) {
                            itemHyps[hIdx].outcome = h.outcome
                            itemHyps[hIdx].verdict = h.verdict
                            report.hypothesesUpdated += 1
                            itemMutated = true
                        }
                    }
                    if itemMutated {
                        rows[mIdx]["hypotheses"] = itemHyps.map { $0.toDict() }
                        rows[mIdx]["updatedAt"] = now
                        rows[mIdx]["objectRevision"] = ((rows[mIdx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                        mutated = true
                    }
                }
            }
        }

        rawState["items"] = rows
        rawState["metricSnapshots"] = snapshots
        rawState["commentInsights"] = Array(commentRows.suffix(500))

        if persistImmediately && mutated {
            do {
                try persist(reason: "import_video_data")
            } catch {
                reloadFromDiskAfterFailure()
                report.errors.append(error.localizedDescription)
            }
        }
        return report
    }

    func classifyCommentCategory(_ line: String) -> String {
        let lower = line.lowercased()
        if line.contains("？") || line.contains("?") || line.contains("我以为") || line.contains("是不是") || line.contains("为什么") || line.contains("没听懂") {
            return "myth"
        } else if line.contains("不对") || line.contains("太长") || line.contains("太水") || line.contains("听不清") || lower.contains("bug") {
            return "critique"
        } else if line.contains("讲透") || line.contains("干货") || line.contains("收藏") || line.contains("学到") {
            return "praise"
        }
        return "question"
    }

    func canonicalMetricHashInput(platform: String, observedAt: String, metricValues: [String: Any], curve: [RetentionPoint]) -> String {
        let keys = metricValues.keys.sorted()
        let valsDesc = keys.map { k -> String in
            let v = metricValues[k]
            if v is NSNull { return "\(k)=null" }
            return "\(k)=\(String(describing: v ?? ""))"
        }.joined(separator: "&")
        let curveDesc = curve.map { "\($0.second):\($0.ratio)" }.joined(separator: ",")
        return "\(platform)|\(observedAt)|\(valsDesc)|\(curveDesc)"
    }

}
