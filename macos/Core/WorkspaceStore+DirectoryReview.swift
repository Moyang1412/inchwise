import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// One scanned file's role and whether it's taken in (the CLI's --import-content-dir decides for every file).
struct ContentImportDecision: Sendable {
    let file: ScannedSourceFile
    let role: String
    let decision: String
}

extension WorkspaceStore {
    // MARK: - Assets, Directory Scan, Automated QA & Human Review

    func linkedAssets(for episodeID: String?) -> [[String: Any]] {
        let all = rawState["assets"] as? [[String: Any]] ?? []
        guard let episodeID else { return all }
        return all.filter { ($0["episodeId"] as? String) == episodeID || ($0["contentId"] as? String) == episodeID }
    }

    func resolvedAssets(for episodeID: String?) -> [ResolvedAssetItem] {
        resolvedAssets(from: linkedAssets(for: episodeID))
    }

    func resolvedAssets(from rows: [[String: Any]]) -> [ResolvedAssetItem] {
        guard !rows.isEmpty else { return [] }
        let assetsDir = appRoot.appendingPathComponent("assets", isDirectory: true)
        return rows.enumerated().map { idx, asset in
            let id = (asset["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "asset-\(idx)"
            var candidates: [String] = []
            for key in ["path", "sourcePath"] {
                if let p = asset[key] as? String, !p.isEmpty { candidates.append(p) }
            }
            if let rel = asset["relativePath"] as? String, !rel.isEmpty {
                candidates.append(assetsDir.appendingPathComponent(rel).path)
            }
            if let ref = asset["sourceRef"] as? String, ref.hasPrefix("/") {
                candidates.append(ref)
            }
            let resolvedPath = candidates.first(where: { fileManager.fileExists(atPath: $0) }) ?? candidates.first ?? ""
            let displayName: String = {
                if let fn = asset["filename"] as? String, !fn.isEmpty { return fn }
                if let sp = asset["sourcePath"] as? String, !sp.isEmpty { return URL(fileURLWithPath: sp).lastPathComponent }
                if let ref = asset["sourceRef"] as? String, !ref.isEmpty {
                    let tail = URL(fileURLWithPath: ref).lastPathComponent
                    if !tail.isEmpty { return tail }
                }
                if let rel = asset["relativePath"] as? String, !rel.isEmpty { return rel }
                if !resolvedPath.isEmpty { return URL(fileURLWithPath: resolvedPath).lastPathComponent }
                return "未命名素材"
            }()
            return ResolvedAssetItem(
                id: id,
                displayName: displayName,
                resolvedPath: resolvedPath,
                role: (asset["role"] as? String) ?? "asset",
                status: (asset["status"] as? String) ?? "available",
                bytes: (asset["bytes"] as? NSNumber)?.int64Value ?? 0,
                sha256: asset["sha256"] as? String
            )
        }
    }

    nonisolated private static func stageAssetCopyAndHash(sourceURL: URL, assetsRoot: URL) throws -> (digest: String, byteCount: Int, ext: String, destination: URL) {
        let fm = FileManager.default
        try fm.createDirectory(at: assetsRoot, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: assetsRoot.path)
        let ext = sourceURL.pathExtension.isEmpty ? "bin" : (sourceURL.pathExtension.replacingOccurrences(of: "/", with: "_"))
        // Copy first, then measure and hash the copy: hashing the source and copying it afterwards let a renderer
        // still writing it leave a file whose bytes don't match the recorded hash, and a failed final move was
        // ignored, so a missing file was registered as 可用.
        let tmpDest = assetsRoot.appendingPathComponent(".tmp-\(UUID().uuidString).\(ext)")
        defer { try? fm.removeItem(at: tmpDest) }
        try fm.copyItem(at: sourceURL, to: tmpDest)
        let attrs = try fm.attributesOfItem(atPath: tmpDest.path)
        let byteCount = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let digest = try WorkspaceStore.streamingFileDigest(at: tmpDest)
        let destination = assetsRoot.appendingPathComponent("asset-\(digest).\(ext)")
        if !fm.fileExists(atPath: destination.path) {
            do {
                try fm.moveItem(at: tmpDest, to: destination)
            } catch where fm.fileExists(atPath: destination.path) {
                // Another import of the same bytes got there first: same name, same content.
            }
        }
        guard fm.isReadableFile(atPath: destination.path) else {
            throw NSError(domain: "MediaWorkbench.Asset", code: 500, userInfo: [NSLocalizedDescriptionKey: "素材没有复制成功：\(destination.lastPathComponent)"])
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        return (digest, byteCount, ext, destination)
    }

    private func registerStagedAsset(sourceURL: URL, staged: (digest: String, byteCount: Int, ext: String, destination: URL), targetItemID: String?) throws -> String {
        let digest = staged.digest
        let ext = safeFilename(staged.ext)
        let filename = "asset-\(digest).\(ext)"
        let destination = staged.destination
        securePermissions(destination, directory: false)
        var assets = rawState["assets"] as? [[String: Any]] ?? []
        let alreadyForTarget = assets.contains { row in
            (row["sha256"] as? String) == digest && (row["episodeId"] as? String) == targetItemID
        }
        if !alreadyForTarget {
            if let orphanIdx = assets.firstIndex(where: { ($0["sha256"] as? String) == digest && ($0["episodeId"] == nil || $0["episodeId"] is NSNull) }),
               let sid = targetItemID {
                assets[orphanIdx]["episodeId"] = sid
                assets[orphanIdx]["filename"] = sourceURL.lastPathComponent
                assets[orphanIdx]["sourcePath"] = destination.path
            } else {
                let assetID = assets.contains(where: { ($0["id"] as? String) == "asset:file:\(digest)" })
                    ? "asset:file:\(digest):\(targetItemID ?? UUID().uuidString.lowercased())"
                    : "asset:file:\(digest)"
                assets.append([
                    "id": assetID,
                    "episodeId": targetItemID ?? NSNull(),
                    "role": SourceDirectoryScanner.role(for: ext.lowercased(), relativePath: sourceURL.lastPathComponent),
                    "filename": sourceURL.lastPathComponent,
                    "relativePath": filename,
                    "sourcePath": destination.path,
                    "mediaType": UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream",
                    "bytes": staged.byteCount,
                    "sha256": digest,
                    "status": "available",
                    "createdAt": ISO8601DateFormatter().string(from: Date()),
                    "sourceRef": sourceURL.path,
                ])
            }
            rawState["assets"] = assets
            try persist(reason: "add_asset")
        }
        if let sid = targetItemID {
            let rows = rawState["items"] as? [[String: Any]] ?? []
            if let sIdx = rows.firstIndex(where: { ($0["id"] as? String) == sid }),
               (rows[sIdx]["coverImagePath"] as? String ?? "").isEmpty {
                let lowerExt = ext.lowercased()
                let imageCoverExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]
                let videoCoverExts: Set<String> = ["mp4", "mov", "m4v"]
                if imageCoverExts.contains(lowerExt) {
                    _ = setCoverImage(itemID: sid, from: destination)
                } else if videoCoverExts.contains(lowerExt) {
                    extractVideoFrameAsCoverAsync(itemID: sid, assetURL: destination, at: 1.0, requireSameSelection: true)
                }
            }
        }
        statusMessage = "已索引素材：\(sourceURL.lastPathComponent)"
        notify()
        return statusMessage
    }

    func importAsset(at url: URL) -> String {
        do {
            let assetsRoot = appRoot.appendingPathComponent("assets", isDirectory: true)
            let staged = try Self.stageAssetCopyAndHash(sourceURL: url, assetsRoot: assetsRoot)
            return try registerStagedAsset(sourceURL: url, staged: staged, targetItemID: selectedID)
        } catch {
            return "导入素材失败：\(error.localizedDescription)"
        }
    }

    func importAssetAsync(at url: URL, forItemID expectedItemID: String?, completion: @escaping (String) -> Void) {
        let assetsRoot = appRoot.appendingPathComponent("assets", isDirectory: true)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<(digest: String, byteCount: Int, ext: String, destination: URL), Error>
            do {
                result = .success(try Self.stageAssetCopyAndHash(sourceURL: url, assetsRoot: assetsRoot))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let expectedItemID {
                    guard self.selectedID == expectedItemID,
                          self.items.contains(where: { $0.id == expectedItemID }) else {
                        completion("已切换条目，放弃写入异步导入素材：\(url.lastPathComponent)")
                        return
                    }
                }
                switch result {
                case .success(let staged):
                    do {
                        let msg = try self.registerStagedAsset(sourceURL: url, staged: staged, targetItemID: expectedItemID ?? self.selectedID)
                        completion(msg)
                    } catch {
                        completion("导入素材失败：\(error.localizedDescription)")
                    }
                case .failure(let err):
                    completion("导入素材失败：\(err.localizedDescription)")
                }
            }
        }
    }


    func scanContentDirectory(at url: URL) async -> ContentDirectoryScan? {
        let path = url.standardizedFileURL.path
        do {
            let scan = try await Task.detached(priority: .userInitiated) {
                try SourceDirectoryScanner.scan(path: path)
            }.value
            pendingContentScan = scan
            statusMessage = "扫描完成：\(scan.files.count) 个文件，等待人工确认关系"
            notify()
            return scan
        } catch {
            statusMessage = "扫描内容目录失败：\(error.localizedDescription)"
            errorMessage = statusMessage
            notify()
            return nil
        }
    }

    func importContentDirectoryForCLI(at url: URL, quarantineOther: Bool = false) -> String {
        do {
            let scan = try SourceDirectoryScanner.scan(path: url.standardizedFileURL.path)
            pendingContentScan = scan
            let decisions = scan.files.map { file in
                ContentImportDecision(file: file, role: file.role, decision: quarantineOther && file.role == "other" ? ImportDecision.quarantined.rawValue : ImportDecision.accepted.rawValue)
            }
            return confirmContentImport(decisions: decisions)
        } catch {
            return "索引内容目录失败：\(error.localizedDescription)"
        }
    }

    func confirmContentImport(decisions: [ContentImportDecision]) -> String {
        guard let scan = pendingContentScan else { return "没有待确认的目录扫描" }
        guard Set(decisions.map { $0.file.relativePath }) == Set(scan.files.map { $0.relativePath }) else { return "文件关系确认不完整，未写入 accepted state" }
        do {
            let now = ISO8601DateFormatter().string(from: Date())
            let contentID = "content:import:\(hashText(scan.directoryPath))"
            var assets = rawState["assets"] as? [[String: Any]] ?? []
            var records = rawState["contentRecords"] as? [[String: Any]] ?? []
            var episodes = rawState["episodes"] as? [[String: Any]] ?? []
            var rows = rawState["items"] as? [[String: Any]] ?? []
            var assetIDs: [String] = []
            var manifest: [[String: Any]] = []
            var mappings: [[String: Any]] = []
            var mappedCounts: [String: Int] = [:]
            let decisionByPath = Dictionary(uniqueKeysWithValues: decisions.map { ($0.file.relativePath, $0) })

            for file in scan.files {
                guard let decision = decisionByPath[file.relativePath] else { return "文件关系确认不完整，未写入 accepted state" }
                let assetID = "asset:external:\(file.sha256)"
                let status = decision.decision == ImportDecision.accepted.rawValue ? "indexed" : decision.decision
                if decision.decision == ImportDecision.accepted.rawValue { assetIDs.append(assetID) }
                mappedCounts[decision.role, default: 0] += 1
                if let assetIndex = assets.firstIndex(where: { ($0["id"] as? String) == assetID && ($0["relativePath"] as? String) == file.relativePath }) {
                    assets[assetIndex]["episodeId"] = contentID
                    assets[assetIndex]["contentId"] = contentID
                    assets[assetIndex]["role"] = decision.role
                    assets[assetIndex]["sourcePath"] = file.sourcePath
                    assets[assetIndex]["sourceRoot"] = scan.directoryPath
                    assets[assetIndex]["status"] = status
                    assets[assetIndex]["modifiedAt"] = file.modifiedAt ?? NSNull()
                } else {
                    assets.append([
                        "id": assetID, "episodeId": contentID, "contentId": contentID, "role": decision.role,
                        "relativePath": file.relativePath, "sourcePath": file.sourcePath, "sourceRoot": scan.directoryPath,
                        "mediaType": file.mediaType, "bytes": file.bytes, "sha256": file.sha256,
                        "status": status, "storageMode": "linked", "createdAt": now,
                        "modifiedAt": file.modifiedAt ?? NSNull(),
                        "sourceRef": "external:\(scan.directoryPath)/\(file.relativePath)",
                    ])
                }
                mappings.append(["relativePath": file.relativePath, "assetId": assetID, "role": decision.role, "decision": decision.decision, "sha256": file.sha256, "bytes": file.bytes])
                manifest.append(["assetId": assetID, "relativePath": file.relativePath, "sourcePath": file.sourcePath, "role": decision.role, "decision": decision.decision, "mediaType": file.mediaType, "bytes": file.bytes, "sha256": file.sha256, "modifiedAt": file.modifiedAt ?? NSNull()])
            }
            let unresolvedCount = decisions.filter { $0.decision != ImportDecision.accepted.rawValue }.count + scan.errors.count
            let draftID = "draft:source:\(contentID):\(scan.sourceHash.prefix(12))"
            var draftVersions = rawState["draftVersions"] as? [[String: Any]] ?? []
            if !draftVersions.contains(where: { ($0["id"] as? String) == draftID }) {
                draftVersions.append(["id": draftID, "contentId": contentID, "format": "source-directory", "state": "imported", "sourceHash": scan.sourceHash, "assetIds": Array(Set(assetIDs)).sorted(), "inputRefs": mappings.map { $0["relativePath"] as? String ?? "" }, "createdAt": now, "sourceRef": "external-directory:\(scan.directoryPath)"])
            }
            let existingRecord = records.firstIndex(where: { ($0["id"] as? String) == contentID })
            let record: [String: Any] = [
                "id": contentID, "title": scan.title, "sourceDirectory": scan.directoryPath, "sourceHash": scan.sourceHash,
                "draftVersionId": draftID, "assetIds": Array(Set(assetIDs)).sorted(), "assetCount": scan.files.count,
                "linkedAssetCount": assetIDs.count, "unresolvedCount": unresolvedCount, "totalBytes": scan.totalBytes,
                "counts": mappedCounts, "mappings": mappings, "scanErrors": scan.errors, "workflowState": "imported",
                "checkpoints": ["research": "needs_review", "script": "needs_review", "storyboard": "needs_review", "visual": "needs_review", "render": "needs_review", "qa": "needs_review", "review": "needs_review", "staging": "blocked"],
                "createdAt": existingRecord.flatMap { records[$0]["createdAt"] } ?? now,
                "updatedAt": now, "sourceRef": "external-directory:\(scan.directoryPath)",
            ]
            if let existingRecord { records[existingRecord] = record } else { records.append(record) }
            if !episodes.contains(where: { ($0["id"] as? String) == contentID }) {
                episodes.append(["id": contentID, "title": scan.title, "body": "", "kind": "content-work", "status": "outline", "tags": ["原始目录", "待确认"], "createdAt": now, "updatedAt": now, "sourceRefs": ["external-directory:\(scan.directoryPath)"]])
            }
            let body = "原始目录已索引\n\(scan.files.count) 个文件 · \(formatBytes(scan.totalBytes))\n\n关系决策：已接受 \(assetIDs.count) · 待处理 \(unresolvedCount)\n\n当前状态：待人工确认研究、脚本、画面、出片和 QA 检查点。\n来源：\(scan.directoryPath)"
            if let rowIndex = rows.firstIndex(where: { ($0["id"] as? String) == contentID }) {
                rows[rowIndex]["title"] = scan.title
                rows[rowIndex]["body"] = body
                rows[rowIndex]["assetCount"] = scan.files.count
                rows[rowIndex]["linkedAssetCount"] = assetIDs.count
                rows[rowIndex]["unresolvedCount"] = unresolvedCount
                rows[rowIndex]["totalBytes"] = scan.totalBytes
                rows[rowIndex]["sourceDirectory"] = scan.directoryPath
                rows[rowIndex]["workflowState"] = "imported"
                rows[rowIndex]["objectRevision"] = ((rows[rowIndex]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            } else {
                rows.insert(["id": contentID, "kind": "content-work", "title": scan.title, "body": body, "status": "outline", "tags": ["原始目录", "待确认"], "platform": NSNull(), "scheduledAt": NSNull(), "createdAt": now, "sourceDirectory": scan.directoryPath, "workflowState": "imported", "assetCount": scan.files.count, "linkedAssetCount": assetIDs.count, "unresolvedCount": unresolvedCount, "totalBytes": scan.totalBytes, "objectRevision": 0], at: 0)
            }

            rawState["assets"] = assets
            rawState["draftVersions"] = draftVersions
            rawState["contentRecords"] = records
            rawState["episodes"] = episodes
            rawState["items"] = rows

            let importsDirectory = appRoot.appendingPathComponent("exports/content-imports", isDirectory: true)
            try fileManager.createDirectory(at: importsDirectory, withIntermediateDirectories: true)
            let manifestURL = importsDirectory.appendingPathComponent("\(safeFilename(scan.title))-\(scan.sourceHash.prefix(12)).json")
            let manifestPayload: [String: Any] = ["protocol": "media-workbench/content-import", "schemaVersion": 1, "contentId": contentID, "title": scan.title, "sourceDirectory": scan.directoryPath, "sourceHash": scan.sourceHash, "capturedAt": now, "storageMode": "linked", "errors": scan.errors, "files": manifest]
            let manifestData = try JSONSerialization.data(withJSONObject: manifestPayload, options: [.prettyPrinted, .sortedKeys])
            try manifestData.write(to: manifestURL, options: .atomic)
            securePermissions(importsDirectory, directory: true)
            securePermissions(manifestURL, directory: false)

            let receipt: [String: Any] = ["id": "receipt:\(UUID().uuidString.lowercased())", "kind": "content-import", "status": "confirmed", "contentId": contentID, "sourceDirectory": scan.directoryPath, "sourceHash": scan.sourceHash, "assetCount": scan.files.count, "linkedAssetCount": assetIDs.count, "unresolvedCount": unresolvedCount, "storageMode": "linked", "remoteWrite": false, "revision": snapshot.revision + 1, "capturedAt": now]
            try persist(reason: "confirm_content_import", receipt: receipt)
            pendingContentScan = nil
            rebuildItems()
            selectedID = contentID
            statusMessage = "已确认内容目录：\(scan.files.count) 个文件，关系已写入本地索引"
            errorMessage = nil
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "确认内容目录失败：\(error.localizedDescription)"
            notify()
            return errorMessage ?? "确认内容目录失败"
        }
    }

    /// The linked originals QA checks against their recorded SHA-256, for hashing off the main thread.
    func qaLinkedFiles(contentID: String) -> [(path: String, expected: String?)] {
        guard let record = (rawState["contentRecords"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == contentID }) else { return [] }
        let assetIDs = Set(record["assetIds"] as? [String] ?? [])
        return (rawState["assets"] as? [[String: Any]] ?? []).filter { assetIDs.contains($0["id"] as? String ?? "") }
            .map { ($0["sourcePath"] as? String ?? "", $0["sha256"] as? String) }
    }

    /// How many of `files` are missing or no longer match their hash. Reads every byte: call it off the main thread.
    nonisolated static func qaHashMismatches(_ files: [(path: String, expected: String?)]) -> Int {
        files.filter { file in
            guard !file.path.isEmpty, FileManager.default.fileExists(atPath: file.path), let expected = file.expected,
                  let actual = try? streamingFileDigest(at: URL(fileURLWithPath: file.path)) else { return true }
            return actual != expected
        }.count
    }

    /// `hashMismatches`: counted beforehand off the main thread (multi-GB originals); nil counts them here.
    func runAutomatedQA(contentID: String, hashMismatches: Int? = nil) -> (passed: Bool, lines: [String]) {
        var checks: [String] = []
        var passed = true

        if let item = items.first(where: { $0.id == contentID }) {
            let unresolvedNotes = item.reviewNotes.filter { !$0.resolved }.count
            if unresolvedNotes > 0 {
                checks.append("✗ 仍有 \(unresolvedNotes) 条未解决的时间码审片批注")
                passed = false
            } else {
                checks.append("✓ 无未解决的审片时间码批注")
            }
            if let platform = item.platform, !platform.isEmpty {
                let spec = validatePlatformSpec(itemID: contentID, platform: platform)
                if !spec.isValid {
                    for blocker in spec.blockers { checks.append("✗ \(platform) 规格阻塞：\(blocker)") }
                    passed = false
                } else {
                    checks.append("✓ \(platform) 平台基础规格检查通过")
                }
                for warn in spec.warnings { checks.append("⚠ \(warn)") }
            }
        }

        if var records = rawState["contentRecords"] as? [[String: Any]],
           let idx = records.firstIndex(where: { ($0["id"] as? String) == contentID }) {
            let unresolved = (records[idx]["unresolvedCount"] as? NSNumber)?.intValue ?? 0
            let scanErrors = records[idx]["scanErrors"] as? [String] ?? []
            if unresolved + scanErrors.count > 0 {
                checks.append("✗ 存在 \(unresolved + scanErrors.count) 个目录文件缺口/隔离项")
                passed = false
            } else {
                checks.append("✓ 目录文件映射完整，无隔离缺口")
            }
            let assetIDs = records[idx]["assetIds"] as? [String] ?? []
            let assets = (rawState["assets"] as? [[String: Any]] ?? []).filter { assetIDs.contains($0["id"] as? String ?? "") }
            let hashErrors = hashMismatches ?? Self.qaHashMismatches(assets.map { ($0["sourcePath"] as? String ?? "", $0["sha256"] as? String) })
            if hashErrors > 0 {
                checks.append("✗ \(hashErrors) 个已链接原始文件的 SHA-256 已过期或缺失")
                passed = false
            } else {
                checks.append("✓ \(assets.count) 个已链接原始文件 SHA-256 校验一致")
            }

            var checkpoints = records[idx]["checkpoints"] as? [String: Any] ?? [:]
            checkpoints["qa"] = passed ? "passed" : "failed"
            records[idx]["checkpoints"] = checkpoints
            records[idx]["updatedAt"] = ISO8601DateFormatter().string(from: Date())
            rawState["contentRecords"] = records
            try? persist(reason: "run_automated_qa")
            notify()
        } else if var rows = rawState["items"] as? [[String: Any]],
                  let rowIdx = rows.firstIndex(where: { ($0["id"] as? String) == contentID }) {
            rows[rowIdx]["qaState"] = passed ? "passed" : "failed"
            rawState["items"] = rows
            try? persist(reason: "run_automated_qa")
            notify()
        }
        return (passed, checks)
    }

    func contentWorkflow(for contentID: String) -> (isImported: Bool, unresolved: Int, qa: String, review: String) {
        if let record = (rawState["contentRecords"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == contentID }) {
            let checkpoints = record["checkpoints"] as? [String: Any] ?? [:]
            return (true, (record["unresolvedCount"] as? NSNumber)?.intValue ?? 0, checkpoints["qa"] as? String ?? "needs_review", checkpoints["review"] as? String ?? "needs_review")
        }
        if let row = (rawState["items"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == contentID }) {
            let itemStatus = row["status"] as? String ?? "idea"
            let qa = (row["qaState"] as? String) ?? "needs_review"
            let defaultReview = ["ready", "scheduled", "published"].contains(itemStatus) ? "passed" : "needs_review"
            let review = (row["reviewState"] as? String) ?? defaultReview
            return (false, (row["unresolvedCount"] as? NSNumber)?.intValue ?? 0, qa, review)
        }
        return (false, 0, "needs_review", "needs_review")
    }

    func contentRecordSummary(for contentID: String) -> String? {
        guard let record = (rawState["contentRecords"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == contentID }) else { return nil }
        let counts = (record["counts"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) \(($0.value as? NSNumber)?.intValue ?? 0)" }.joined(separator: "  ·  ")
        let checkpoints = record["checkpoints"] as? [String: Any] ?? [:]
        let ready = checkpoints.filter { ($0.value as? String) == "passed" }.count
        let blocked = checkpoints.filter { ($0.value as? String) == "blocked" || ($0.value as? String) == "failed" }.count
        let source = record["sourceDirectory"] as? String ?? "未知目录"
        let hash = record["sourceHash"] as? String ?? "未生成"
        let shortHash = hash.count > 20 ? String(hash.prefix(20)) + "…" : hash
        let errors = record["scanErrors"] as? [String] ?? []
        let unresolved = (record["unresolvedCount"] as? NSNumber)?.intValue ?? 0
        let gapText = unresolved + errors.count == 0 ? "扫描缺口：无" : "扫描缺口：\(unresolved + errors.count) 个文件"
        return "原始目录\n\(source)\n\n素材索引\n\(record["assetCount"] as? Int ?? (record["assetCount"] as? NSNumber)?.intValue ?? 0) 个文件  ·  \(formatBytes((record["totalBytes"] as? NSNumber)?.int64Value ?? 0))\n\(counts.isEmpty ? "尚未分类" : counts)\n\(gapText)\n\n检查点\n已通过 \(ready)  ·  阻塞 \(blocked)  ·  其余待确认\n\nsource hash\n\(shortHash)"
    }

    func recordContentReview(contentID: String, state: String, evidence: String) -> String {
        guard ["passed", "changes_requested"].contains(state) else { return "审阅状态不受支持" }
        if state == "passed", let item = items.first(where: { $0.id == contentID }) {
            let openNotes = item.reviewNotes.filter { !$0.resolved }.count
            if openNotes > 0 {
                errorMessage = "还有 \(openNotes) 条未解决的时间码审片批注，不能通过审阅"
                notify()
                return errorMessage!
            }
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let reviewID = "review:\(UUID().uuidString.lowercased())"
        var reviews = rawState["reviews"] as? [[String: Any]] ?? []

        if var records = rawState["contentRecords"] as? [[String: Any]],
           let recordIndex = records.firstIndex(where: { ($0["id"] as? String) == contentID }) {
            let unresolved = (records[recordIndex]["unresolvedCount"] as? NSNumber)?.intValue ?? 0
            let scanErrors = records[recordIndex]["scanErrors"] as? [String] ?? []
            if state == "passed", unresolved + scanErrors.count > 0 {
                return "还有 \(unresolved + scanErrors.count) 个原始文件关系缺口，不能通过审阅"
            }
            var checkpoints = records[recordIndex]["checkpoints"] as? [String: Any] ?? [:]
            checkpoints["qa"] = state == "passed" ? "passed" : "changes_requested"
            checkpoints["review"] = state
            checkpoints["staging"] = "blocked"
            records[recordIndex]["checkpoints"] = checkpoints
            records[recordIndex]["workflowState"] = state == "passed" ? "reviewed" : "changes_requested"
            records[recordIndex]["updatedAt"] = now
            reviews.append([
                "id": reviewID, "contentId": contentID, "scope": "content-directory",
                "reviewer": ["kind": "human", "id": "local-user"], "state": state,
                "evidence": ["note": evidence, "confirmedAt": now],
                "inputHash": records[recordIndex]["sourceHash"] ?? NSNull(),
                "createdAt": now, "sourceRef": "native:manual-review:\(contentID)",
            ])
            rawState["contentRecords"] = records
        } else if var rows = rawState["items"] as? [[String: Any]],
                  let rowIndex = rows.firstIndex(where: { ($0["id"] as? String) == contentID }) {
            rows[rowIndex]["qaState"] = state == "passed" ? "passed" : "changes_requested"
            rows[rowIndex]["reviewState"] = state
            if state == "passed", let curStatus = rows[rowIndex]["status"] as? String, ["idea", "draft", "review"].contains(curStatus) {
                rows[rowIndex]["status"] = "ready"
            } else if state == "changes_requested" {
                rows[rowIndex]["status"] = "review"
            }
            rows[rowIndex]["objectRevision"] = ((rows[rowIndex]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            rawState["items"] = rows
            reviews.append([
                "id": reviewID, "contentId": contentID, "scope": "creator-item",
                "reviewer": ["kind": "human", "id": "local-user"], "state": state,
                "evidence": ["note": evidence, "confirmedAt": now],
                "createdAt": now, "sourceRef": "native:manual-review:\(contentID)",
            ])
        } else {
            return "未找到目标内容条目"
        }

        rawState["reviews"] = reviews
        let receipt: [String: Any] = ["id": "receipt:\(UUID().uuidString.lowercased())", "kind": "review-receipt", "status": state, "reviewId": reviewID, "contentId": contentID, "remoteWrite": false, "revision": snapshot.revision + 1, "capturedAt": now]
        do {
            try persist(reason: state == "passed" ? "complete_content_review" : "request_content_changes", receipt: receipt)
            rebuildItems()
            statusMessage = state == "passed" ? "人工审阅已通过，QA 已记录；请生成 staging" : "审阅已退回修改，staging 继续阻塞"
            errorMessage = nil
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "写入人工审阅失败：\(error.localizedDescription)"
            notify()
            return errorMessage ?? "写入人工审阅失败"
        }
    }

    func completeContentReview(contentID: String, evidence: String) -> String {
        recordContentReview(contentID: contentID, state: "passed", evidence: evidence)
    }

    // MARK: - Summaries & Exports

    func draftVersions(for episodeID: String) -> [(id: String, label: String, text: String)] {
        let rows = (rawState["draftVersions"] as? [[String: Any]] ?? []).filter { ($0["episodeId"] as? String) == episodeID }
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return rows.map { row in
            let id = row["id"] as? String ?? UUID().uuidString
            let format = row["format"] as? String ?? "draft"
            let dateText: String
            if let dateString = row["createdAt"] as? String, let date = ISO8601DateFormatter().date(from: dateString) { dateText = formatter.string(from: date) } else { dateText = "" }
            let formatLabel = format == "script" ? "脚本" : (format == "article" ? "文章" : "方案")
            return (id, dateText.isEmpty ? formatLabel : "\(formatLabel) · \(dateText)", row["text"] as? String ?? "")
        }.reversed()
    }

    func recentReceipts(limit: Int = 10) -> [[String: Any]] {
        let url = appRoot.appendingPathComponent("handoff/receipts.ndjson")
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .suffix(limit)
            .reversed()
    }

    func allReleases() -> [[String: Any]] {
        rawState["releases"] as? [[String: Any]] ?? []
    }

    func backupNow() {
        do {
            let url = try createBackup()
            pruneBackups()
            statusMessage = "已创建备份：\(url.lastPathComponent)"
            errorMessage = nil
        } catch {
            errorMessage = "创建备份失败：\(error.localizedDescription)"
        }
        notify()
    }

    func restoreBackup(at backup: URL) -> String {
        let previousState = rawState, previousSnapshot = snapshot
        do {
            let restored = try readObject(from: backup)
            // A backup that carries a hash must still match it: a damaged file can be valid JSON and would otherwise
            // be re-hashed below and pass as good. Backups from before hashing (no stateHash) are taken as they are.
            if (restored["coreMeta"] as? [String: Any])?["stateHash"] != nil, validatedStoredHash(restored) == nil {
                return "恢复备份失败：「\(backup.lastPathComponent)」的内容和它记录的校验值对不上，可能已损坏。当前工作区没有改动。"
            }
            // An empty library still lists its (empty) works; an object with neither the current nor the old list
            // isn't a workspace backup, and restoring it would replace everything with nothing.
            guard restored["episodes"] is [Any] || restored["items"] is [Any] else {
                return "恢复备份失败：「\(backup.lastPathComponent)」里没有工作区数据，可能不是积微的备份或已损坏。当前工作区没有改动。"
            }
            let beforeRevision = snapshot.revision
            rawState = restored
            _ = migrateToEnvelope()
            _ = ensureCoreMeta()
            var meta = rawState["coreMeta"] as? [String: Any] ?? [:]
            meta["revision"] = max(beforeRevision + 1, (meta["revision"] as? Int ?? 0) + 1)
            rawState["coreMeta"] = meta
            try persist(reason: "recover_backup")
            rebuildItems()
            selectedID = items.first?.id
            statusMessage = "已从备份恢复：\(backup.lastPathComponent)"
            notify()
            return statusMessage
        } catch {
            // Nothing was written: put the workspace in memory back the way it was, not half-replaced.
            rawState = previousState
            snapshot = previousSnapshot
            return "恢复备份失败：\(error.localizedDescription)"
        }
    }

}
