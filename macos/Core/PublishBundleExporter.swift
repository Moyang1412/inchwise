import CryptoKit
import Foundation

struct PublishBundleExportResult {
    let ok: Bool
    let bundleDir: URL
    let publishJSONURL: URL
    let findings: [PlatformGateFinding]
    let blockers: [PlatformGateFinding]
    let warnings: [PlatformGateFinding]
    let skippedPlatforms: [String]
    let exportedPlatforms: [String]
    let summary: String
}

extension WorkspaceStore {
    /// Strict gate evaluation used by UI preview and `exportPublishBundle` without disrupting draft `stageRelease`.
    func evaluatePublishBundleGates(
        for itemID: String,
        brandOverride: String? = nil,
        strict: Bool = true
    ) -> (findings: [PlatformGateFinding], skipped: [String: String], activePlatforms: [String], resolvedBrand: String, videoURL: URL?, subtitleURL: URL?, covers: [String: URL], faststart: MP4FaststartReport?) {
        guard let item = items.first(where: { $0.id == itemID }) else {
            return ([PlatformGateFinding(platform: "全局", severity: .blocker, code: "missing_item", message: "找不到条目：\(itemID)", field: "item")], [:], [], "墨点实验室", nil, nil, [:], nil)
        }
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let row = rows.first { ($0["id"] as? String) == itemID } ?? [:]
        let resolvedBrand = resolveBrand(for: item, row: row, override: brandOverride)

        let videoURL = VideoContainerChecks.primaryVideoAssetURL(for: itemID, store: self)
        let igVideoURL = VideoContainerChecks.igVariantVideoAssetURL(for: itemID, primaryVideo: videoURL, store: self)
        let subtitleURL = resolveSubtitleAssetURL(for: itemID)
        let covers = resolveCoverURLs(for: item, row: row)
        let faststart = videoURL.map { VideoContainerChecks.inspectMP4Faststart(at: $0) }
        let hasCover = !covers.isEmpty

        let releaseIDPrefix = "release:\(itemID):"
        var rels: [[String: Any]] = []
        var scheduledPlatforms = Set<String>()
        for release in allReleases() {
            if release["episodeId"] as? String == itemID { rels.append(release) }
            if let id = release["id"] as? String, id.hasPrefix(releaseIDPrefix) {
                scheduledPlatforms.insert(String(id.dropFirst(releaseIDPrefix.count)))
            }
        }
        let switches = PublishGateRules.resolveRuleSwitches(for: item, store: self)

        var findings: [PlatformGateFinding] = []
        var skipped: [String: String] = [:]
        var activePlatforms: [String] = []

        for platform in PublishGateRules.allTargetPlatforms {
            let publishedRel = rels.first { ($0["platform"] as? String) == platform && (($0["status"] as? String) == "published" || !(($0["publishedUrl"] as? String ?? "").isEmpty)) }
            if let publishedRel {
                let pubURL = (publishedRel["publishedUrl"] as? String) ?? "已绑定记录"
                skipped[platform] = "积微已记录发布链接（\(pubURL)）"
                continue
            }

            let variant = platformVariantData(for: itemID, platform: platform)
            let hasExplicitVariant = (rawState["platformVariants"] as? [[String: Any]] ?? []).contains {
                ($0["contentId"] as? String) == itemID && ($0["platform"] as? String) == platform
            }
            let hasContent = hasExplicitVariant && (!variant.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !variant.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if !hasContent && !scheduledPlatforms.contains(platform) && item.platform != platform {
                skipped[platform] = "积微未配置该平台文案或排期"
                continue
            }

            activePlatforms.append(platform)
            let effectiveTitle = variant.title.isEmpty ? item.title : variant.title
            let effectiveBody = variant.body.isEmpty ? item.body : variant.body
            let targetVideo = (platform == "Instagram" ? (igVideoURL ?? videoURL) : videoURL)
            let sizeBytes: UInt64? = targetVideo.flatMap { u in
                ((try? fileManager.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.uint64Value
            }
            let platformFaststart = (platform == "Instagram" && igVideoURL != nil)
                ? igVideoURL.map { VideoContainerChecks.inspectMP4Faststart(at: $0) }
                : faststart

            let pf = PublishGateRules.evaluatePlatformGate(
                item: item,
                platform: platform,
                title: effectiveTitle,
                body: effectiveBody,
                tags: variant.tags.isEmpty ? item.tags : variant.tags,
                durationSec: item.estimatedDurationSeconds > 0 ? item.estimatedDurationSeconds : nil,
                videoSizeBytes: sizeBytes,
                faststart: platformFaststart,
                hasCover: hasCover,
                hasVideo: targetVideo != nil,
                strictForPublishBundle: strict,
                enableModelWarning: switches.modelWarning,
                enableCrossPlatformWarning: switches.crossPlatformWarning
            )
            findings.append(contentsOf: pf)
        }

        if activePlatforms.isEmpty && skipped.count < PublishGateRules.allTargetPlatforms.count {
            findings.append(PlatformGateFinding(platform: "全局", severity: .warning, code: "no_active_platforms", message: "没有可导出的未发布平台（全部跳过）", field: "platforms"))
        }

        return (findings, skipped, activePlatforms, resolvedBrand, videoURL, subtitleURL, covers, faststart)
    }

    @discardableResult
    func exportPublishBundle(
        itemID: String,
        brandOverride: String? = nil,
        outputDirectoryOverride: URL? = nil,
        preDerived16x9CoverURL: URL? = nil
    ) -> PublishBundleExportResult {
        let baseExportRoot = outputDirectoryOverride ?? appRoot.appendingPathComponent("exports/publish/\(safeFilename(itemID))", isDirectory: true)
        let publishJSONURL = baseExportRoot.appendingPathComponent("publish.json")

        let eval = evaluatePublishBundleGates(for: itemID, brandOverride: brandOverride, strict: true)
        var covers = eval.covers
        if covers["16x9"] == nil, let preDerived16x9CoverURL, fileManager.fileExists(atPath: preDerived16x9CoverURL.path) {
            covers["16x9"] = preDerived16x9CoverURL
        }
        let filteredFindings = eval.findings.filter { !(covers["16x9"] != nil && $0.code == "missing_cover") }
        let blockers = filteredFindings.filter { $0.severity == .blocker }
        let warnings = filteredFindings.filter { $0.severity == .warning }

        if !blockers.isEmpty {
            let reason = blockers.map { "[\($0.platform)] \($0.message)" }.joined(separator: "；")
            errorMessage = "发布包门禁阻塞：\(reason)"
            notify()
            return PublishBundleExportResult(
                ok: false,
                bundleDir: baseExportRoot,
                publishJSONURL: publishJSONURL,
                findings: filteredFindings,
                blockers: blockers,
                warnings: warnings,
                skippedPlatforms: eval.skipped.keys.sorted(),
                exportedPlatforms: [],
                summary: errorMessage ?? "门禁未通过"
            )
        }

        guard let item = items.first(where: { $0.id == itemID }) else {
            return PublishBundleExportResult(ok: false, bundleDir: baseExportRoot, publishJSONURL: publishJSONURL, findings: filteredFindings, blockers: blockers, warnings: warnings, skippedPlatforms: [], exportedPlatforms: [], summary: "找不到条目")
        }
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let row = rows.first { ($0["id"] as? String) == itemID } ?? [:]
        let issueCode = (row["issueCode"] as? String) ?? extractIssueCode(from: row) ?? itemID

        do {
            try fileManager.createDirectory(at: baseExportRoot, withIntermediateDirectories: true)
            let coverExportDir = baseExportRoot.appendingPathComponent("封面", isDirectory: true)
            try fileManager.createDirectory(at: coverExportDir, withIntermediateDirectories: true)

            // publish.json only names files that are really in the bundle: a video or subtitle that couldn't be
            // linked or copied fails the export instead of shipping a manifest that points at nothing.
            func required(_ src: URL, as dest: URL, _ what: String) throws -> String {
                guard linkOrCopyFile(from: src, to: dest), fileManager.isReadableFile(atPath: dest.path) else {
                    throw NSError(domain: "MediaWorkbench.Export", code: 500,
                                  userInfo: [NSLocalizedDescriptionKey: "\(what)没能放进发布包（\(src.path)）"])
                }
                return dest.lastPathComponent
            }
            var videoRef: Any = NSNull()
            if let vURL = eval.videoURL {
                let destVideo = baseExportRoot.appendingPathComponent("成片.\(vURL.pathExtension.isEmpty ? "mp4" : vURL.pathExtension)")
                videoRef = try required(vURL, as: destVideo, "成片")
            }
            if let igURL = VideoContainerChecks.igVariantVideoAssetURL(for: itemID, primaryVideo: eval.videoURL, store: self) {
                let destIG = baseExportRoot.appendingPathComponent("成片-ig.mp4")
                _ = linkOrCopyFile(from: igURL, to: destIG)
            }

            var subtitleRef: Any = NSNull()
            if let sURL = eval.subtitleURL {
                subtitleRef = try required(sURL, as: baseExportRoot.appendingPathComponent("字幕.srt"), "字幕")
            }

            var exportedCovers: [String: String] = [:]
            for (ratioKey, srcURL) in covers {
                let name = "cover-\(ratioKey.replacingOccurrences(of: ":", with: "x")).\(srcURL.pathExtension.isEmpty ? "png" : srcURL.pathExtension)"
                let dest = coverExportDir.appendingPathComponent(name)
                if linkOrCopyFile(from: srcURL, to: dest) {
                    exportedCovers[ratioKey] = "封面/\(name)"
                }
            }

            var accountMapByDisplay: [String: String] = [:]
            var accountMapBySlug: [String: String] = [:]
            for acc in accounts where acc.enabled && acc.brand == eval.resolvedBrand {
                accountMapByDisplay[acc.platform] = acc.id
                accountMapBySlug[Self.platformSlug(for: acc.platform)] = acc.id
            }

            var platformSchedules: [String: String] = [:]
            var earliestSchedule: String?
            var platformsPayload: [String: Any] = [:]

            func pickCovers(_ keys: [String]) -> [String] {
                keys.filter { exportedCovers[$0] != nil }
            }

            for platform in PublishGateRules.allTargetPlatforms {
                let slug = Self.platformSlug(for: platform)
                if let skipReason = eval.skipped[platform] {
                    platformsPayload[slug] = ["skip": skipReason]
                    continue
                }
                let variant = platformVariantData(for: itemID, platform: platform)
                let rawTitle = variant.title.isEmpty ? item.title : variant.title
                let rawBody = variant.body.isEmpty ? item.body : variant.body
                let normalizedBody = PublishGateRules.normalizeUTMCampaignURLs(in: rawBody, issueCode: issueCode, platform: platform)
                let tags = variant.tags.isEmpty ? item.tags : variant.tags
                let schedAt = (scheduledRelease(for: itemID, platform: platform)?["scheduledAt"] as? String) ?? item.scheduledAt
                if let schedAt, !schedAt.isEmpty {
                    platformSchedules[slug] = schedAt
                    if earliestSchedule == nil || schedAt < earliestSchedule! { earliestSchedule = schedAt }
                }

                var entry: [String: Any]
                switch slug {
                case "bilibili":
                    entry = [
                        "covers": pickCovers(["4x3", "16x9"]),
                        "title": rawTitle,
                        "desc": normalizedBody,
                        "tags": Array(tags.prefix(10)),
                    ]
                case "xhs":
                    let c = pickCovers(["3x4"])
                    entry = [
                        "covers": c.isEmpty ? pickCovers(["4x3"]) : c,
                        "title": rawTitle,
                        "body": normalizedBody,
                        "topics": tags,
                    ]
                case "douyin":
                    entry = [
                        "covers": pickCovers(["4x3", "3x4"]),
                        "title": rawTitle,
                        "body": normalizedBody,
                        "topics": Array(tags.prefix(5)),
                    ]
                case "channels":
                    entry = [
                        "covers": pickCovers(["4x3", "3x4"]),
                        "shortTitle": rawTitle,
                        "body": normalizedBody,
                        "topics": tags,
                    ]
                case "youtube":
                    let c = pickCovers(["16x9"])
                    entry = [
                        "covers": c.isEmpty ? pickCovers(["4x3"]) : c,
                        "title": rawTitle,
                        "desc": normalizedBody,
                        "tags": tags,
                    ]
                case "x":
                    let tweetText = rawTitle.isEmpty ? normalizedBody : (normalizedBody.isEmpty ? rawTitle : "\(rawTitle)\n\n\(normalizedBody)")
                    entry = [
                        "covers": [String](),
                        "text": tweetText,
                    ]
                case "instagram":
                    let igCovers = Array(pickCovers(["16x9", "4x3", "3x4"]).prefix(1))
                    let caption = normalizedBody.isEmpty ? rawTitle : normalizedBody
                    entry = [
                        "covers": igCovers,
                        "caption": caption,
                    ]
                    if fileManager.fileExists(atPath: baseExportRoot.appendingPathComponent("成片-ig.mp4").path) {
                        entry["video"] = "成片-ig.mp4"
                    }
                default:
                    entry = ["title": rawTitle, "body": normalizedBody, "tags": tags]
                }

                if let aid = accountMapByDisplay[platform] {
                    entry["accountId"] = aid
                }
                if let schedAt, !schedAt.isEmpty {
                    entry["scheduleAt"] = schedAt
                }
                platformsPayload[slug] = entry
            }

            let scheduleStr: String? = earliestSchedule ?? item.scheduledAt
            let scheduleVal: Any = scheduleStr as Any? ?? NSNull()
            let episodeVal: Any = Int(issueCode) ?? issueCode
            let bundle: [String: Any] = [
                "version": 1,
                "id": item.id,
                "episode": episodeVal,
                "name": item.title,
                "brand": eval.resolvedBrand,
                "video": videoRef,
                "durationSec": item.estimatedDurationSeconds,
                "subtitle": subtitleRef,
                "requiredTags": [String](),
                "schedule": scheduleVal,
                "covers": exportedCovers,
                "platforms": platformsPayload,
                "x_cutloom": [
                    "schemaVersion": "cutloom-publish.v1",
                    "episodeId": item.id,
                    "issueCode": issueCode,
                    "brand": eval.resolvedBrand,
                    "accountIds": accountMapByDisplay,
                    "accountIdsBySlug": accountMapBySlug,
                    "platformSchedules": platformSchedules,
                    "stateId": snapshot.stateID,
                    "revision": snapshot.revision,
                    "objectRevision": item.objectRevision,
                    "exportedAt": ISO8601DateFormatter().string(from: Date()),
                ] as [String: Any],
            ]

            let data = try JSONSerialization.data(withJSONObject: bundle, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: publishJSONURL, options: .atomic)
            securePermissions(baseExportRoot, directory: true)
            securePermissions(publishJSONURL, directory: false)

            let okSummary = "已导出 Sidecar 发布包（\(eval.activePlatforms.count) 平台待填 / \(eval.skipped.count) 跳过）：\(publishJSONURL.path)"
            statusMessage = okSummary
            errorMessage = nil
            notify()
            return PublishBundleExportResult(
                ok: true,
                bundleDir: baseExportRoot,
                publishJSONURL: publishJSONURL,
                findings: filteredFindings,
                blockers: blockers,
                warnings: warnings,
                skippedPlatforms: eval.skipped.keys.sorted(),
                exportedPlatforms: eval.activePlatforms,
                summary: okSummary
            )
        } catch {
            errorMessage = "导出 Sidecar 发布包失败：\(error.localizedDescription)"
            notify()
            return PublishBundleExportResult(
                ok: false,
                bundleDir: baseExportRoot,
                publishJSONURL: publishJSONURL,
                findings: filteredFindings,
                blockers: blockers,
                warnings: warnings,
                skippedPlatforms: eval.skipped.keys.sorted(),
                exportedPlatforms: [],
                summary: errorMessage ?? "导出失败"
            )
        }
    }

    static func platformSlug(for platform: String) -> String {
        switch platform {
        case "B站": return "bilibili"
        case "小红书": return "xhs"
        case "抖音": return "douyin"
        case "视频号": return "channels"
        case "YouTube": return "youtube"
        case "X": return "x"
        case "Instagram": return "instagram"
        default: return platform.lowercased()
        }
    }

    static func countRecords(in ops: [[String: Any]]) -> Int {
        var total = 0
        for op in ops {
            if let recs = op["records"] as? [[String: Any]] { total += recs.count }
        }
        return total
    }

    static func describeIngestVideoDataProposal(ops: [[String: Any]]) -> String {
        var lines: [String] = []
        for op in ops {
            let recs = op["records"] as? [[String: Any]] ?? []
            lines.append("多平台数据批次提案（\(recs.count) 条平台记录）")
            for rec in recs {
                let b = rec["binding"] as? [String: Any] ?? [:]
                let plat = (b["platform"] as? String) ?? ((rec["match"] as? [String: Any])?["platform"] as? String) ?? "未知平台"
                let url = (b["url"] as? String) ?? ""
                let metrics = rec["metrics"] as? [[String: Any]] ?? []
                let views = metrics.compactMap { ($0["values"] as? [String: Any])?["views"] as? Int }.last
                var detail = "• [\(plat)]"
                if let views { detail += " 播放 \(views)" }
                if !url.isEmpty { detail += " · 链接 \(url)" }
                lines.append(detail)
            }
        }
        return lines.joined(separator: "\n")
    }

    func resolveBrand(for item: ContentItem, row: [String: Any], override: String?) -> String {
        if let override, !override.trimmingCharacters(in: .whitespaces).isEmpty {
            return override.trimmingCharacters(in: .whitespaces)
        }
        if let b = row["brand"] as? String, !b.isEmpty { return b }
        if item.title.contains("莫扬") || item.tags.contains("我的世界") { return "莫扬" }
        return "墨点实验室"
    }

    private func resolveSubtitleAssetURL(for itemID: String) -> URL? {
        let assets = rawState["assets"] as? [[String: Any]] ?? []
        for asset in assets {
            let ep = (asset["episodeId"] as? String) ?? (asset["contentId"] as? String)
            guard ep == itemID else { continue }
            let src = (asset["sourcePath"] as? String) ?? ""
            let rel = (asset["relativePath"] as? String) ?? ""
            let lower = (!src.isEmpty ? src : rel).lowercased()
            guard lower.hasSuffix(".srt") else { continue }
            if !src.isEmpty && fileManager.fileExists(atPath: src) { return URL(fileURLWithPath: src) }
            let inRoot = appRoot.appendingPathComponent("assets").appendingPathComponent(rel)
            if fileManager.fileExists(atPath: inRoot.path) { return inRoot }
        }
        return nil
    }

    private func resolveCoverURLs(for item: ContentItem, row: [String: Any]) -> [String: URL] {
        var covers: [String: URL] = [:]
        if let rawCovers = row["covers"] as? [String: String] {
            for (k, path) in rawCovers where fileManager.fileExists(atPath: path) {
                covers[k] = URL(fileURLWithPath: path)
            }
        }
        if let rel = item.coverImagePath, !rel.isEmpty {
            let full = appRoot.appendingPathComponent(rel)
            if fileManager.fileExists(atPath: full.path) {
                if covers["16x9"] == nil && covers["4x3"] == nil && covers["3x4"] == nil {
                    covers["16x9"] = full
                }
            }
        }
        return covers
    }

    private func linkOrCopyFile(from src: URL, to dest: URL) -> Bool {
        guard fileManager.fileExists(atPath: src.path) else { return false }
        if src.standardizedFileURL == dest.standardizedFileURL { return true }
        // attributesOfItem doesn't follow links, so this also finds a link whose target is gone — fileExists said
        // "nothing here", the stale link stayed, and both the new link and the copy failed on it.
        if (try? fileManager.attributesOfItem(atPath: dest.path)) != nil { try? fileManager.removeItem(at: dest) }
        do {
            try fileManager.createSymbolicLink(at: dest, withDestinationURL: src)
            return true
        } catch {
            do {
                try fileManager.copyItem(at: src, to: dest)
                return true
            } catch {
                return false
            }
        }
    }
}
