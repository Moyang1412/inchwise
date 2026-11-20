import CryptoKit
import Foundation

struct VibeKnowledgeParsedVariant: Equatable {
    var title: String
    var body: String
    var tags: [String]
}

struct VibeKnowledgeParsedEpisode {
    let directoryURL: URL
    let issueCode: String
    let title: String
    let summaryBody: String
    let primaryVideoURL: URL?
    let noBGMVideoURL: URL?
    let subtitleURL: URL?
    let covers: [String: URL] // "3x4", "4x3", "16x9", "9x16"
    let variants: [String: VibeKnowledgeParsedVariant]
    let suggestedTags: [String]
}

struct VibeKnowledgeImportResult {
    let ok: Bool
    let itemID: String
    let isUpdate: Bool
    let issueCode: String
    let title: String
    let platformsImported: [String]
    let coversFound: [String]
    let summary: String
}

enum VibeKnowledgeImporter {
    static func looksLikeEpisodeDirectory(_ url: URL) -> Bool {
        let fm = FileManager.default
        let clean = url.standardizedFileURL
        let readme = clean.appendingPathComponent("说明.md")
        guard fm.fileExists(atPath: readme.path) else { return false }
        let outDir = clean.appendingPathComponent("out", isDirectory: true)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: outDir.path, isDirectory: &isDir), isDir.boolValue {
            return true
        }
        return extractLeadingDigits(from: clean.lastPathComponent) != nil
    }

    static func parseEpisodeDirectory(at url: URL) throws -> VibeKnowledgeParsedEpisode {
        let fm = FileManager.default
        let dir = url.standardizedFileURL
        let readmeURL = dir.appendingPathComponent("说明.md")
        guard fm.fileExists(atPath: readmeURL.path) else {
            throw NSError(domain: "VibeKnowledgeImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "目录中缺少 说明.md：\(dir.path)"])
        }
        let markdown = try String(contentsOf: readmeURL, encoding: .utf8)
        let lines = markdown.components(separatedBy: .newlines)

        let dirName = dir.lastPathComponent
        let headingTitle = parseHeadingTitle(from: lines)
        let issueCode = extractLeadingDigits(from: dirName)
            ?? extractLeadingDigits(from: headingTitle ?? "")
            ?? dirName

        let whatSection = extractSection(namedPrefix: "## 这一期在干什么", in: lines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let copyLines = extractSection(namedPrefix: "## 发布文案", in: lines)
        let variants = parseCopyVariants(from: copyLines)

        let (primaryVideo, noBGMVideo, subtitle, covers) = resolveEpisodeMedia(dir: dir, lines: lines)

        let cleanTitle = variants["B站"]?.title
            ?? headingTitle.map { cleanEpisodeHeading($0, issueCode: issueCode) }
            ?? dirName
        let bodyFallback: String = {
            if !whatSection.isEmpty { return whatSection }
            if let b = variants["B站"]?.body, !b.isEmpty { return b }
            return "自 VibeKnowledge 导入（\(dirName)）"
        }()

        var allTags: [String] = []
        var seenTags = Set<String>()
        for p in ["B站", "抖音", "小红书", "视频号", "YouTube", "X", "Instagram"] {
            for t in variants[p]?.tags ?? [] {
                if seenTags.insert(t).inserted { allTags.append(t) }
            }
        }
        if extractSection(namedPrefix: "## 发布文案", in: lines).joined(separator: "\n").contains("不出现任何平台名"),
           seenTags.insert("无平台名").inserted {
            allTags.append("无平台名")
        }

        return VibeKnowledgeParsedEpisode(
            directoryURL: dir,
            issueCode: issueCode,
            title: cleanTitle,
            summaryBody: bodyFallback,
            primaryVideoURL: primaryVideo,
            noBGMVideoURL: noBGMVideo,
            subtitleURL: subtitle,
            covers: covers,
            variants: variants,
            suggestedTags: allTags
        )
    }

    private static func extractLeadingDigits(from text: String) -> String? {
        let digits = text.prefix { $0.isNumber }
        return digits.isEmpty ? nil : String(digits)
    }

    private static func parseHeadingTitle(from lines: [String]) -> String? {
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# ") {
                return String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func cleanEpisodeHeading(_ heading: String, issueCode: String) -> String {
        if let open = heading.firstIndex(of: "《"), let close = heading[open...].firstIndex(of: "》"), close > open {
            return String(heading[heading.index(after: open)..<close])
        }
        var res = heading
        if !issueCode.isEmpty, res.hasPrefix(issueCode) {
            res = String(res.dropFirst(issueCode.count)).trimmingCharacters(in: .whitespaces)
        }
        return res.isEmpty ? heading : res
    }

    private static func extractSection(namedPrefix prefix: String, in lines: [String]) -> [String] {
        var collecting = false
        var result: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                if collecting { break }
                if trimmed.hasPrefix(prefix) {
                    collecting = true
                    continue
                }
            } else if collecting {
                result.append(line)
            }
        }
        return result
    }

    private static func parseCopyVariants(from lines: [String]) -> [String: VibeKnowledgeParsedVariant] {
        var result: [String: VibeKnowledgeParsedVariant] = [:]
        var activePlatforms: [String] = []
        var collectingBody = false
        var bodyBuffer: [String] = []

        func flushBody() {
            guard collectingBody, !bodyBuffer.isEmpty, !activePlatforms.isEmpty else {
                collectingBody = false
                bodyBuffer.removeAll()
                return
            }
            let joined = bodyBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            for p in activePlatforms where !joined.isEmpty {
                var cur = result[p] ?? VibeKnowledgeParsedVariant(title: "", body: "", tags: [])
                cur.body = joined
                result[p] = cur
            }
            collectingBody = false
            bodyBuffer.removeAll()
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if collectingBody, !bodyBuffer.isEmpty { bodyBuffer.append("") }
                continue
            }
            if trimmed.hasPrefix("**文案红线**") || trimmed.hasPrefix("**评论区提问**") {
                flushBody()
                activePlatforms = []
                continue
            }

            if trimmed.hasPrefix("**标题**") {
                flushBody()
                let headerPlatforms = extractPlatformsFromHeader(trimmed)
                activePlatforms = headerPlatforms.isEmpty ? ["抖音", "小红书"] : headerPlatforms
                let val = extractValueAfterColon(trimmed)
                if !val.isEmpty {
                    for p in activePlatforms {
                        var cur = result[p] ?? VibeKnowledgeParsedVariant(title: "", body: "", tags: [])
                        if cur.title.isEmpty { cur.title = val }
                        result[p] = cur
                    }
                }
                continue
            }

            if trimmed.hasPrefix("**") && trimmed.hasSuffix("**") && !trimmed.contains("：") && !trimmed.contains(":") {
                flushBody()
                if trimmed.contains("正文") {
                    collectingBody = true
                } else {
                    let parsedPlatforms = extractPlatformsFromHeader(trimmed)
                    if !parsedPlatforms.isEmpty {
                        activePlatforms = parsedPlatforms
                    }
                }
                continue
            }

            if collectingBody && trimmed.hasPrefix(">") {
                bodyBuffer.append(cleanQuoteOrBacktick(String(trimmed.dropFirst())))
                continue
            }
            if collectingBody && trimmed.hasPrefix("- ") {
                flushBody()
            } else if collectingBody && !trimmed.hasPrefix("**") && activePlatforms.count > 0 {
                bodyBuffer.append(cleanQuoteOrBacktick(trimmed))
                continue
            }

            guard !activePlatforms.isEmpty else { continue }

            if trimmed.hasPrefix("- 标题") {
                flushBody()
                let val = extractValueAfterColon(trimmed)
                for p in activePlatforms where !val.isEmpty {
                    var cur = result[p] ?? VibeKnowledgeParsedVariant(title: "", body: "", tags: [])
                    cur.title = val
                    result[p] = cur
                }
            } else if trimmed.hasPrefix("- 简介") || trimmed.hasPrefix("- 正文") {
                flushBody()
                let inlineVal = extractValueAfterColon(trimmed)
                if !inlineVal.isEmpty {
                    for p in activePlatforms {
                        var cur = result[p] ?? VibeKnowledgeParsedVariant(title: "", body: "", tags: [])
                        cur.body = inlineVal
                        result[p] = cur
                    }
                } else {
                    collectingBody = true
                }
            } else if trimmed.hasPrefix("- 话题标签") || trimmed.hasPrefix("- 标签") {
                flushBody()
                let val = extractValueAfterColon(trimmed)
                let tags = parseHashtags(val)
                for p in activePlatforms where !tags.isEmpty {
                    var cur = result[p] ?? VibeKnowledgeParsedVariant(title: "", body: "", tags: [])
                    cur.tags = tags
                    result[p] = cur
                }
            } else if trimmed.hasPrefix(">") {
                collectingBody = true
                bodyBuffer.append(cleanQuoteOrBacktick(String(trimmed.dropFirst())))
            }
        }
        flushBody()
        return result
    }

    private static func extractPlatformsFromHeader(_ header: String) -> [String] {
        let mapping: [(needle: String, canonical: String)] = [
            ("B站", "B站"), ("b站", "B站"),
            ("抖音", "抖音"),
            ("视频号", "视频号"),
            ("小红书", "小红书"),
            ("YouTube", "YouTube"), ("youtube", "YouTube"),
            ("Instagram", "Instagram"), ("instagram", "Instagram"), ("IG", "Instagram"),
        ]
        var found: [String] = []
        for entry in mapping {
            if header.contains(entry.needle), !found.contains(entry.canonical) {
                found.append(entry.canonical)
            }
        }
        let stripped = header.replacingOccurrences(of: "**", with: "")
        let tokens = stripped.components(separatedBy: CharacterSet(charactersIn: " /／、，,:：()（）"))
        if tokens.contains(where: { $0.uppercased() == "X" || $0 == "Twitter" }), !found.contains("X") {
            found.append("X")
        }
        return found
    }

    private static func extractValueAfterColon(_ line: String) -> String {
        let seps: [Character] = ["：", ":"]
        guard let idx = line.firstIndex(where: { seps.contains($0) }) else { return "" }
        let raw = String(line[line.index(after: idx)...])
        return cleanQuoteOrBacktick(raw)
    }

    private static func cleanQuoteOrBacktick(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix(">") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        if s.hasPrefix("`") && s.hasSuffix("`") && s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseHashtags(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#`")) }
            .filter { !$0.isEmpty }
    }

    private static func resolveEpisodeMedia(dir: URL, lines: [String]) -> (primary: URL?, noBGM: URL?, subtitle: URL?, covers: [String: URL]) {
        let fm = FileManager.default
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        let files = (try? fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []

        let backtickPaths = extractBacktickRelativePaths(from: extractSection(namedPrefix: "## 成片与封面", in: lines))
        var primary: URL?
        var noBGM: URL?
        var subtitle: URL?

        for rel in backtickPaths {
            let candidate = dir.appendingPathComponent(rel)
            guard fm.fileExists(atPath: candidate.path) else { continue }
            let lower = candidate.lastPathComponent.lowercased()
            if lower.hasSuffix(".srt"), subtitle == nil {
                subtitle = candidate
            } else if lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") {
                if candidate.lastPathComponent.contains("试听") || candidate.path.contains("/试听/") { continue }
                if candidate.lastPathComponent.contains("无BGM") {
                    if noBGM == nil { noBGM = candidate }
                } else if primary == nil {
                    primary = candidate
                }
            }
        }

        if primary == nil {
            primary = files.filter {
                let n = $0.lastPathComponent
                let ext = $0.pathExtension.lowercased()
                return (ext == "mp4" || ext == "mov")
                    && !n.contains("试听")
                    && !n.contains("样片")
                    && !n.contains("无BGM")
                    && n != "video_silent.mp4"
                    && !n.hasSuffix("-ig.mp4")
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
        }
        if noBGM == nil {
            noBGM = files.first { $0.lastPathComponent.contains("无BGM") && ($0.pathExtension.lowercased() == "mp4") }
        }
        if subtitle == nil {
            subtitle = files.first { $0.pathExtension.lowercased() == "srt" }
        }

        let coverCandidates: [(key: String, names: [String])] = [
            ("3x4", ["封面_主_3x4.png", "封面_3x4.png", "cover-3x4.png"]),
            ("9x16", ["封面_竖版_9x16.png", "封面_9x16.png", "cover-9x16.png"]),
            ("16x9", ["封面_横版_16x9.png", "封面_16x9.png", "cover-16x9.png"]),
            ("4x3", ["封面_横版_4x3.png", "封面_4x3.png", "cover-4x3.png"]),
        ]
        var covers: [String: URL] = [:]
        for entry in coverCandidates {
            for name in entry.names {
                let url = outDir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) {
                    covers[entry.key] = url
                    break
                }
            }
        }
        return (primary, noBGM, subtitle, covers)
    }

    private static func extractBacktickRelativePaths(from lines: [String]) -> [String] {
        var paths: [String] = []
        guard let regex = try? NSRegularExpression(pattern: #"`([^`\n]+)`"#) else { return paths }
        for line in lines {
            let ns = line as NSString
            for m in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                let val = ns.substring(with: m.range(at: 1))
                if val.contains("/") || val.hasSuffix(".mp4") || val.hasSuffix(".srt") || val.hasSuffix(".png") {
                    paths.append(val)
                }
            }
        }
        return paths
    }
}

extension WorkspaceStore {
    @discardableResult
    func importVibeKnowledgeEpisode(at directoryURL: URL, brand: String? = nil) -> VibeKnowledgeImportResult {
        do {
            let parsed = try VibeKnowledgeImporter.parseEpisodeDirectory(at: directoryURL)
            let now = ISO8601DateFormatter().string(from: Date())
            let extID = "vk:ep:\(parsed.issueCode)"
            var rows = rawState["items"] as? [[String: Any]] ?? []

            // The same folder is the same work. Otherwise an issue number is only unique within a brand: matching it
            // across brands made 乙's 第 62 期 overwrite 甲's (title, body, folder, brand) under 甲's id. Without a
            // brand given, the existing brand of a candidate is taken as is (the old single-brand behaviour).
            let wantedBrand = (brand?.isEmpty == false) ? brand : nil
            let sameIssue = parsed.issueCode.isEmpty ? [] : rows.indices.filter { index in
                let row = rows[index]
                guard (row["externalId"] as? String) == extID || (row["issueCode"] as? String) == parsed.issueCode else { return false }
                return wantedBrand == nil || (row["brand"] as? String ?? "") == wantedBrand
            }
            let matchedIndex = rows.firstIndex(where: { ($0["sourceDirectory"] as? String) == parsed.directoryURL.path })
                ?? (sameIssue.count == 1 ? sameIssue.first : nil)

            let itemID: String = {
                if let idx = matchedIndex, let existingID = rows[idx]["id"] as? String {
                    return existingID
                }
                return "vk_\(parsed.issueCode)_\(hashText(parsed.directoryURL.path).prefix(6))"
            }()

            var row: [String: Any] = matchedIndex.map { rows[$0] } ?? [
                "id": itemID,
                "kind": "content-work",
                "createdAt": now,
                "status": "draft",
                "objectRevision": 0,
            ]
            row["title"] = parsed.title
            if (row["body"] as? String ?? "").isEmpty || matchedIndex != nil {
                row["body"] = parsed.summaryBody
            }
            row["externalId"] = extID
            row["issueCode"] = parsed.issueCode
            row["sourceDirectory"] = parsed.directoryURL.path
            row["tags"] = parsed.suggestedTags
            if let brand, !brand.isEmpty {
                row["brand"] = brand
            } else if (row["brand"] as? String ?? "").isEmpty {
                row["brand"] = "墨点实验室"
            }

            var coversMap: [String: String] = [:]
            for (k, u) in parsed.covers { coversMap[k] = u.path }
            if !coversMap.isEmpty { row["covers"] = coversMap }

            if let previewCover = parsed.covers["16x9"] ?? parsed.covers["4x3"] ?? parsed.covers["3x4"] ?? parsed.covers["9x16"] {
                let coversDir = appRoot.appendingPathComponent("covers", isDirectory: true)
                try fileManager.createDirectory(at: coversDir, withIntermediateDirectories: true)
                let dest = coversDir.appendingPathComponent("vk-\(safeFilename(itemID)).\(previewCover.pathExtension)")
                if fileManager.fileExists(atPath: dest.path) { try? fileManager.removeItem(at: dest) }
                try fileManager.copyItem(at: previewCover, to: dest)
                row["coverImagePath"] = "covers/\(dest.lastPathComponent)"
            }

            row["updatedAt"] = now
            row["objectRevision"] = ((row["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            if let idx = matchedIndex {
                rows[idx] = row
            } else {
                rows.insert(row, at: 0)
            }
            rawState["items"] = rows

            var assetEntries: [(url: URL, role: String)] = []
            if let v = parsed.primaryVideoURL { assetEntries.append((v, "render")) }
            if let nb = parsed.noBGMVideoURL { assetEntries.append((nb, "render-nobgm")) }
            if let srt = parsed.subtitleURL { assetEntries.append((srt, "subtitle")) }
            for (_, coverURL) in parsed.covers.sorted(by: { $0.key < $1.key }) {
                assetEntries.append((coverURL, "cover"))
            }
            linkExternalAssetsForEpisode(itemID: itemID, baseDir: parsed.directoryURL, entries: assetEntries, now: now)

            try persist(reason: "import_vk_episode")
            rebuildItems()
            selectedID = itemID

            let orderedPlatforms = parsed.variants.keys.sorted()
            for p in orderedPlatforms {
                if let v = parsed.variants[p] {
                    _ = upsertPlatformVariant(itemID: itemID, platform: p, title: v.title, body: v.body, tags: v.tags)
                }
            }

            statusMessage = "\(matchedIndex == nil ? "已导入" : "已更新") VibeKnowledge 第 \(parsed.issueCode) 期（\(orderedPlatforms.count) 平台文案 / \(parsed.covers.count) 封面）"
            errorMessage = nil
            notify()
            return VibeKnowledgeImportResult(
                ok: true,
                itemID: itemID,
                isUpdate: matchedIndex != nil,
                issueCode: parsed.issueCode,
                title: parsed.title,
                platformsImported: orderedPlatforms,
                coversFound: parsed.covers.keys.sorted(),
                summary: statusMessage
            )
        } catch {
            errorMessage = "导入 VibeKnowledge 期目录失败：\(error.localizedDescription)"
            notify()
            return VibeKnowledgeImportResult(
                ok: false,
                itemID: "",
                isUpdate: false,
                issueCode: "",
                title: "",
                platformsImported: [],
                coversFound: [],
                summary: errorMessage ?? "导入失败"
            )
        }
    }

    private func linkExternalAssetsForEpisode(itemID: String, baseDir: URL, entries: [(url: URL, role: String)], now: String) {
        var assets = rawState["assets"] as? [[String: Any]] ?? []
        var linkedCount = 0
        var totalBytes: Int64 = 0
        for (url, role) in entries {
            guard let digest = try? fileDigest(at: url),
                  let attrs = try? fileManager.attributesOfItem(atPath: url.path) else { continue }
            let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            totalBytes += bytes
            linkedCount += 1
            let rel = url.path.replacingOccurrences(of: baseDir.path + "/", with: "")
            let assetID = "asset:vk:\(digest)"
            if let existing = assets.firstIndex(where: { ($0["id"] as? String) == assetID && ($0["episodeId"] as? String) == itemID }) {
                assets[existing]["sourcePath"] = url.path
                assets[existing]["role"] = role
                assets[existing]["status"] = "indexed"
                assets[existing]["bytes"] = bytes
            } else {
                assets.append([
                    "id": assetID,
                    "episodeId": itemID,
                    "contentId": itemID,
                    "role": role,
                    "relativePath": rel,
                    "sourcePath": url.path,
                    "sourceRoot": baseDir.path,
                    "mediaType": url.pathExtension.lowercased(),
                    "bytes": bytes,
                    "sha256": digest,
                    "status": "indexed",
                    "storageMode": "linked",
                    "createdAt": now,
                    "sourceRef": "vk:\(url.path)",
                ])
            }
        }
        rawState["assets"] = assets
        if var rows = rawState["items"] as? [[String: Any]],
           let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) {
            rows[idx]["assetCount"] = linkedCount
            rows[idx]["linkedAssetCount"] = linkedCount
            rows[idx]["totalBytes"] = totalBytes
            rawState["items"] = rows
        }
    }
}
