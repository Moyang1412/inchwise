import CryptoKit
import Foundation
import UniformTypeIdentifiers

extension WorkspaceStore {
    // MARK: - Persistence, Atomic Commit Journal & Canonical Hash

    func indexNativeAssets() -> Bool {
        let assetsRoot = appRoot.appendingPathComponent("assets", isDirectory: true)
        guard fileManager.fileExists(atPath: assetsRoot.path), let enumerator = fileManager.enumerator(at: assetsRoot, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return false }
        var assets = rawState["assets"] as? [[String: Any]] ?? []
        var changed = false
        // A file already on record at the same path and size is skipped before hashing: hashing every multi-GB video
        // on each launch, on the main thread, held the window back for as long as that took.
        var known = Set<String>()
        for asset in assets {
            guard let path = asset["relativePath"] as? String, let bytes = (asset["bytes"] as? NSNumber)?.intValue else { continue }
            known.insert("\(bytes)\u{0}\(path)")
        }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { continue }
            let relative = url.path.replacingOccurrences(of: assetsRoot.path + "/", with: "")
            guard !relative.contains(".."), !known.contains("\(values.fileSize ?? 0)\u{0}\(relative)"),
                  let digest = try? fileDigest(at: url) else { continue }
            let assetID = "asset:file:\(digest)"
            if assets.contains(where: { ($0["id"] as? String) == assetID }) { continue }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            assets.append(["id": assetID, "episodeId": NSNull(), "role": "source", "relativePath": relative, "mediaType": type, "bytes": values.fileSize ?? 0, "sha256": digest, "status": "available", "createdAt": ISO8601DateFormatter().string(from: Date()), "sourceRef": "native:assets/\(relative)"])
            changed = true
        }
        if changed { rawState["assets"] = assets }
        return changed
    }

    @discardableResult
    func syncRelease(for item: ContentItem) -> IndexSet {
        var releases = rawState["releases"] as? [[String: Any]] ?? []
        var changed = IndexSet()
        let platform = item.platform ?? "unassigned"
        if item.scheduledAt == nil && item.platform == nil {
            for index in releases.indices where (releases[index]["episodeId"] as? String) == item.id && (releases[index]["status"] as? String) != "published" {
                releases[index]["status"] = "ready"
                releases[index]["scheduledAt"] = NSNull()
                changed.insert(index)
            }
            rawState["releases"] = releases
            return changed
        }
        let releaseID = "release:\(item.id):\(platform)"
        if let index = releases.firstIndex(where: { ($0["id"] as? String) == releaseID }) {
            changed.insert(index)
            if item.scheduledAt == nil, (releases[index]["status"] as? String) != "published" {
                releases[index]["status"] = "ready"
                releases[index]["scheduledAt"] = NSNull()
            } else {
                releases[index]["platform"] = platform
                releases[index]["scheduledAt"] = item.scheduledAt ?? NSNull()
                if (releases[index]["status"] as? String) != "published" { releases[index]["status"] = item.scheduledAt == nil ? "ready" : "planned" }
            }
        } else if item.scheduledAt != nil || item.platform != nil {
            releases.append([
                "id": releaseID, "episodeId": item.id, "accountId": NSNull(),
                "platform": platform, "status": item.scheduledAt == nil ? "ready" : "planned",
                "scheduledAt": item.scheduledAt ?? NSNull(), "timezone": TimeZone.current.identifier,
                "publishedAt": NSNull(), "visibility": NSNull(),
                "sourceRef": "native:episode:\(item.id)",
                "observedAt": ISO8601DateFormatter().string(from: Date()),
                "capturedAt": ISO8601DateFormatter().string(from: Date()),
            ])
        }
        rawState["releases"] = releases
        return changed
    }

    func existingReceipt(idempotencyKey: String) -> [String: Any]? {
        let url = appRoot.appendingPathComponent("handoff/receipts.ndjson")
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            if let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], object["idempotencyKey"] as? String == idempotencyKey { return object }
        }
        return nil
    }

    func hasEvent(id: String) -> Bool {
        let url = appRoot.appendingPathComponent("events.ndjson")
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return false }
        return text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).contains { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["id"] as? String == id
        }
    }

    func hasReceipt(id: String?, idempotencyKey: String?) -> Bool {
        let url = appRoot.appendingPathComponent("handoff/receipts.ndjson")
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return false }
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let id, obj["id"] as? String == id { return true }
            if let idempotencyKey, !idempotencyKey.isEmpty, obj["idempotencyKey"] as? String == idempotencyKey { return true }
        }
        return false
    }

    func appendReceipt(_ receipt: [String: Any]) throws {
        let directory = appRoot.appendingPathComponent("handoff", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("receipts.ndjson")
        let line = try JSONSerialization.data(withJSONObject: receipt) + Data([0x0A])
        if !fileManager.fileExists(atPath: url.path) { try line.write(to: url, options: .atomic) }
        else { let handle = try FileHandle(forWritingTo: url); try handle.seekToEnd(); try handle.write(contentsOf: line); try handle.close() }
        securePermissions(url, directory: false)
    }

    /// Counts every change notice, so the window can tell a notice it has already redrawn for (see reloadAll).
    func notify() {
        notifyCount &+= 1
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }

    @discardableResult
    func reloadFromDiskAfterFailure() -> Bool {
        let disk = try? readObject(from: stateURL)
        let validated = disk.flatMap(validatedStoredHash)
        guard let state = validated != nil ? disk : verifiedStateBytes.flatMap({ try? decodeStateObject($0.data) }) else { return false }
        let previousSelection = selectedID
        rawState = state
        _ = ensureCoreMeta(knownHash: validated ?? verifiedStateBytes?.hash)
        rebuildItems()
        selectedID = items.first(where: { $0.id == previousSelection })?.id ?? items.first?.id
        return validated != nil
    }

    func securePermissions(_ url: URL, directory: Bool) {
        let mode: NSNumber = directory ? 0o700 : 0o600
        try? fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    func latestBackup() -> URL? {
        let directory = appRoot.appendingPathComponent("backups", isDirectory: true)
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return nil }
        return files.filter { $0.pathExtension == "json" }.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l > r
        }.first
    }

    private func pendingRecords(stateHash: String) throws -> [[String: Any]] {
        var records: [[String: Any]] = []
        if fileManager.fileExists(atPath: pendingEventURL.path) {
            let event = try readObject(from: pendingEventURL)
            if event["afterHash"] as? String == stateHash { records.append(["event": event]) }
        }
        if fileManager.fileExists(atPath: pendingCommitURL.path) {
            var pending = try readObject(from: pendingCommitURL)
            records += pending.removeValue(forKey: "previousCommits") as? [[String: Any]] ?? []
            if pending["afterHash"] as? String == stateHash { records.append(pending) }
        }
        return records
    }

    func recoverPendingRecords(stateHash: String) throws {
        try appendPendingRecords(pendingRecords(stateHash: stateHash))
        try removePendingJournals()
    }

    private func appendPendingRecords(_ records: [[String: Any]]) throws {
        for record in records {
            if let event = record["event"] as? [String: Any], let eventID = event["id"] as? String, !hasEvent(id: eventID) {
                try appendEvent(event)
            }
            if let receipt = record["receipt"] as? [String: Any] {
                if !hasReceipt(id: receipt["id"] as? String, idempotencyKey: receipt["idempotencyKey"] as? String) {
                    try appendReceipt(receipt)
                }
            }
        }
    }

    private func removePendingJournals() throws {
        for journal in [pendingEventURL, pendingCommitURL] where fileManager.fileExists(atPath: journal.path) {
            try fileManager.removeItem(at: journal)
        }
    }

    func importLegacyState() throws {
        try fileManager.createDirectory(at: appRoot, withIntermediateDirectories: true)
        let migrationBackup = appRoot.appendingPathComponent("backups", isDirectory: true).appendingPathComponent("legacy-\(timestampedName())")
        try fileManager.createDirectory(at: migrationBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
        securePermissions(migrationBackup.deletingLastPathComponent(), directory: true)
        try fileManager.copyItem(at: legacyStateURL, to: migrationBackup)
        try fileManager.copyItem(at: legacyStateURL, to: stateURL)
        securePermissions(migrationBackup, directory: false)
        let legacyFiles = legacyStateURL.deletingLastPathComponent().appendingPathComponent("files", isDirectory: true)
        let nativeAssets = appRoot.appendingPathComponent("assets", isDirectory: true)
        if fileManager.fileExists(atPath: legacyFiles.path), !fileManager.fileExists(atPath: nativeAssets.path) {
            try fileManager.copyItem(at: legacyFiles, to: nativeAssets)
            securePermissions(nativeAssets, directory: true)
        }
    }

    @discardableResult
    func migrateToEnvelope() -> Bool {
        let version = rawState["schemaVersion"] as? Int ?? 1
        let hasEnvelope = version >= 2 && rawState["episodes"] != nil && rawState["releases"] != nil && rawState["metricSnapshots"] != nil
        if hasEnvelope { return false }
        let now = ISO8601DateFormatter().string(from: Date())
        let rows = rawState["items"] as? [[String: Any]] ?? []
        let oldMetrics = rawState["metrics"] as? [[String: Any]] ?? []
        let oldAccounts = rawState["accounts"] as? [[String: Any]] ?? []
        let episodes: [[String: Any]] = rows.map { item in
            let id = item["id"] as? String ?? UUID().uuidString.lowercased()
            let oldStatus = item["status"] as? String ?? "idea"
            let status = oldStatus == "published" ? "ready" : (["idea", "outline", "draft", "ready", "archived"].contains(oldStatus) ? oldStatus : "idea")
            return ["id": id, "title": item["title"] as? String ?? "", "body": item["body"] as? String ?? "", "kind": item["kind"] as? String ?? "note", "status": status, "tags": item["tags"] as? [String] ?? [], "createdAt": item["createdAt"] as? String ?? now, "updatedAt": now, "sourceRefs": ["legacy:item:\(id)"]]
        }
        var releases: [[String: Any]] = []
        for item in rows {
            guard let episodeID = item["id"] as? String else { continue }
            let platform = item["platform"] as? String
            let scheduledAt = item["scheduledAt"] as? String
            let publishedAt = item["publishedAt"] as? String
            guard platform != nil || scheduledAt != nil || publishedAt != nil else { continue }
            let releaseID = "release:\(episodeID):\(platform ?? "unassigned")"
            releases.append(["id": releaseID, "episodeId": episodeID, "accountId": NSNull(), "platform": platform ?? "unassigned", "status": publishedAt != nil ? "published" : (scheduledAt != nil ? "planned" : "ready"), "scheduledAt": scheduledAt ?? NSNull(), "timezone": TimeZone.current.identifier, "publishedAt": publishedAt ?? NSNull(), "visibility": NSNull(), "sourceRef": "legacy:item:\(episodeID)", "observedAt": now, "capturedAt": now])
        }
        let accounts: [[String: Any]] = oldAccounts.map { account in
            ["id": account["id"] as? String ?? UUID().uuidString.lowercased(), "platform": account["platform"] as? String ?? "unknown", "platformAccountId": account["platformAccountId"] ?? NSNull(), "handle": account["handle"] as? String ?? "", "url": account["url"] ?? NSNull(), "ownerScope": "self", "status": "active", "sourceKind": account["sample"] as? Bool == true ? "sample" : "legacy", "sourceRef": "legacy:account:\(account["id"] as? String ?? "unknown")", "observedAt": now, "capturedAt": now, "timezone": TimeZone.current.identifier]
        }
        let metricSnapshots: [[String: Any]] = oldMetrics.map { metric in
            let id = metric["id"] as? String ?? UUID().uuidString.lowercased()
            var values: [String: Any] = [:]
            for key in ["views", "likes", "comments", "shares", "saves"] { values[key] = metric[key] ?? NSNull() }
            return ["id": id, "episodeId": metric["itemId"] ?? NSNull(), "releaseId": NSNull(), "accountId": NSNull(), "platform": metric["platform"] ?? NSNull(), "values": values, "metricKind": "cumulative", "observedAt": metric["date"] ?? now, "capturedAt": now, "timezone": TimeZone.current.identifier, "sourceKind": "legacy", "sourceRef": "legacy:metric:\(id)", "rawHash": NSNull(), "confidence": NSNull()]
        }
        var draftVersions: [[String: Any]] = []
        for item in rows {
            guard let episodeID = item["id"] as? String, let drafts = item["drafts"] as? [String: Any] else { continue }
            for (format, value) in drafts {
                guard let draft = value as? [String: Any], let text = draft["text"] as? String else { continue }
                draftVersions.append(["id": "draft:\(episodeID):\(format):\(draft["at"] as? String ?? UUID().uuidString)", "episodeId": episodeID, "format": format == "script" ? "script" : "article", "text": text, "actor": draft["by"] as? String ?? "legacy", "generationRunId": NSNull(), "createdAt": draft["at"] as? String ?? now, "sourceRef": "legacy:draft:\(episodeID):\(format)"])
            }
        }
        var assets: [[String: Any]] = []
        for item in rows {
            guard let episodeID = item["id"] as? String, let media = item["media"] as? [String: Any], let source = media["src"] as? String else { continue }
            let path = source.hasPrefix("media-desk/files/") ? String(source.dropFirst("media-desk/files/".count)) : nil
            assets.append(["id": "asset:\(episodeID):source", "episodeId": episodeID, "role": "source", "relativePath": path ?? NSNull(), "mediaType": NSNull(), "bytes": NSNull(), "sha256": NSNull(), "status": "referenced", "createdAt": item["createdAt"] as? String ?? now, "sourceRef": source])
        }
        rawState["protocol"] = "media-workbench/core"
        rawState["schemaVersion"] = 2
        rawState["hashAlgorithm"] = "canonical-json-v1"
        rawState["episodes"] = episodes
        rawState["releases"] = releases
        rawState["accounts"] = accounts
        rawState["metricSnapshots"] = metricSnapshots
        rawState["assets"] = assets
        rawState["draftVersions"] = draftVersions
        rawState["generationRuns"] = [[String: Any]]()
        rawState["proposals"] = [[String: Any]]()
        rawState["decisions"] = [[String: Any]]()
        return true
    }

    @discardableResult
    func ensureCoreMeta(knownHash: String? = nil, calculateHash: Bool = true) -> Bool {
        var changed = false
        var meta = rawState["coreMeta"] as? [String: Any] ?? [:]
        if meta["protocol"] as? String != "media-workbench/core" { meta["protocol"] = "media-workbench/core"; changed = true }
        if meta["schemaVersion"] as? Int != 2 { meta["schemaVersion"] = 2; changed = true }
        if meta["hashAlgorithm"] as? String != "canonical-json-v1" { meta["hashAlgorithm"] = "canonical-json-v1"; changed = true }
        if meta["stateId"] as? String == nil { meta["stateId"] = UUID().uuidString.lowercased(); changed = true }
        if meta["revision"] as? Int == nil { meta["revision"] = 0; changed = true }
        let hash = knownHash ?? (calculateHash ? stateHash() : nil)
        if let hash, meta["stateHash"] as? String != hash { meta["stateHash"] = hash; changed = true }
        if meta["source"] == nil { meta["source"] = ["kind": "native-import", "ref": legacyStateURL.path]; changed = true }
        rawState["protocol"] = "media-workbench/core"
        rawState["schemaVersion"] = 2
        rawState["hashAlgorithm"] = "canonical-json-v1"
        rawState["stateId"] = meta["stateId"]
        rawState["revision"] = meta["revision"]
        rawState["coreMeta"] = meta
        if let hash {
            snapshot = CoreSnapshot(stateID: meta["stateId"] as? String ?? "", revision: meta["revision"] as? Int ?? 0, hash: hash)
        }
        return changed
    }

    private func processStart(_ pid: pid_t) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return "\(info.pbi_start_tvsec):\(info.pbi_start_tvusec)"
    }

    private func withLockDirectory<T>(_ operation: () throws -> T) throws -> T? {
        let fd = Darwin.open(appRoot.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try operation()
    }

    @discardableResult
    private func removeStaleLock() throws -> pid_t? {
        guard fileManager.fileExists(atPath: lockURL.path) else { return nil }
        let lines = (try? String(contentsOf: lockURL, encoding: .utf8))?.split(whereSeparator: \.isNewline) ?? []
        let owner = lines.first(where: { $0.hasPrefix("pid=") }).flatMap { Int32($0.dropFirst(4)) }
        if let owner, owner > 0 {
            let expected = lines.first(where: { $0.hasPrefix("start=") }).map { String($0.dropFirst(6)) }
            let dead = Darwin.kill(owner, 0) != 0 && errno == ESRCH
            let reused = expected.flatMap { start in processStart(owner).map { $0 != start } } ?? false
            guard dead || reused else { return owner }
        } else {
            let modified = (try? fileManager.attributesOfItem(atPath: lockURL.path))?[.modificationDate] as? Date
            guard let modified, Date().timeIntervalSince(modified) > 60 else { return nil }
        }
        try fileManager.removeItem(at: lockURL)
        return nil
    }

    func cleanStaleLock() throws {
        if fileManager.fileExists(atPath: lockURL.path) { _ = try withLockDirectory { try removeStaleLock() } }
    }

    func acquireLock() throws {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let start = processStart(myPID) else { throw POSIXError(.EIO) }
        let payload = Data("pid=\(myPID)\nstart=\(start)\n".utf8)
        let deadline = ContinuousClock.now + .milliseconds(1200)
        var owner: pid_t?
        while true {
            if try withLockDirectory({
                owner = try removeStaleLock()
                guard !fileManager.fileExists(atPath: lockURL.path) else { return false }
                try payload.write(to: lockURL, options: .atomic)
                securePermissions(lockURL, directory: false)
                return true
            }) == true { return }
            if ContinuousClock.now >= deadline {
                let ownerDesc = owner.map { "PID \($0)" } ?? "未知进程"
                throw NSError(domain: "MediaWorkbench", code: 409, userInfo: [NSLocalizedDescriptionKey: "工作台正在被另一个进程写入（\(ownerDesc)）"])
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
    }

    func releaseLock() {
        try? fileManager.removeItem(at: lockURL)
    }

    func appendEvent(_ event: [String: Any]) throws {
        let eventURL = appRoot.appendingPathComponent("events.ndjson")
        let line = try JSONSerialization.data(withJSONObject: event) + Data([0x0A])
        if !fileManager.fileExists(atPath: eventURL.path) {
            try line.write(to: eventURL, options: .atomic)
        } else {
            let handle = try FileHandle(forWritingTo: eventURL)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
        }
        securePermissions(eventURL, directory: false)
    }

    func persist(reason: String, receipt: [String: Any]? = nil, incrementalPayload: CanonicalJSON.StatePayload? = nil,
                 lockHeld: Bool = false, recoveryBaseHash: String? = nil) throws {
        if !lockHeld { try acquireLock() }
        defer { if !lockHeld { releaseLock() } }
        let beforeHash = snapshot.hash
        let beforeRevision = snapshot.revision
        if reason == "initialize" || reason == "migrate" {
            let disk = fileManager.fileExists(atPath: stateURL.path) ? try Data(contentsOf: stateURL) : nil
            guard disk == loadedDiskBytes else {
                throw NSError(domain: "MediaWorkbench", code: 409, userInfo: [NSLocalizedDescriptionKey: "状态已被另一个进程更新，请重新读取后再试", "staleState": true])
            }
        }
        if fileManager.fileExists(atPath: stateURL.path) && reason != "initialize" && reason != "migrate" && reason != "recover_backup" {
            let diskBytes = try Data(contentsOf: stateURL)
            let diskHash: String
            if let verifiedStateBytes, diskBytes == verifiedStateBytes.data {
                diskHash = verifiedStateBytes.hash
            } else {
                let diskState = try decodeStateObject(diskBytes)
                diskHash = validatedStoredHash(diskState) ?? ""
            }
            guard diskHash == beforeHash else {
                throw NSError(domain: "MediaWorkbench", code: 409, userInfo: [NSLocalizedDescriptionKey: "状态已被另一个进程更新，请重新读取后再试", "staleState": true])
            }
        }
        _ = ensureCoreMeta(calculateHash: false)
        var meta = rawState["coreMeta"] as? [String: Any] ?? [:]
        if reason != "migrate" && reason != "initialize" && reason != "recover_backup" {
            meta["revision"] = (meta["revision"] as? Int ?? 0) + 1
        }
        let at = ISO8601DateFormatter().string(from: Date())
        meta["updatedAt"] = at
        meta["updatedBy"] = ["kind": "human", "id": NSUserName()]
        rawState["coreMeta"] = meta
        rawState["stateId"] = meta["stateId"]
        rawState["revision"] = meta["revision"]
        rawState["updatedAt"] = meta["updatedAt"]
        var payload = incrementalPayload ?? CanonicalJSON.StatePayload(rawState)
        payload.updateHeader(from: rawState)
        let afterHash = payload.hash()
        meta["stateHash"] = afterHash
        rawState["coreMeta"] = meta

        let data = try JSONSerialization.data(withJSONObject: rawState, options: [.prettyPrinted, .sortedKeys])
        try fileManager.createDirectory(at: appRoot, withIntermediateDirectories: true)
        securePermissions(appRoot, directory: true)
        if recoveryBaseHash == nil, fileManager.fileExists(atPath: stateURL.path) { _ = try createBackup() }

        let event: [String: Any] = [
            "id": "native-event:" + UUID().uuidString.lowercased(),
            "type": "state.mutated",
            "reason": reason,
            "at": at,
            "beforeRevision": beforeRevision,
            "revision": meta["revision"] as? Int ?? 0,
            "beforeHash": beforeHash,
            "afterHash": afterHash,
            "actor": meta["updatedBy"] as? [String: Any] ?? [:],
            "source": ["kind": "native-ui", "ref": reason],
        ]
        var commitJournal: [String: Any] = [
            "afterHash": afterHash,
            "event": event,
        ]
        if var receipt {
            receipt["afterHash"] = afterHash
            commitJournal["receipt"] = receipt
        }
        let previousCommits = try pendingRecords(stateHash: recoveryBaseHash ?? beforeHash)
        if !previousCommits.isEmpty { commitJournal["previousCommits"] = previousCommits }
        let journalData = try JSONSerialization.data(withJSONObject: commitJournal, options: [.prettyPrinted, .sortedKeys])
        try journalData.write(to: pendingCommitURL, options: .atomic)
        securePermissions(pendingCommitURL, directory: false)

        try data.write(to: stateURL, options: .atomic)
        securePermissions(stateURL, directory: false)
        verifiedStateBytes = (data, afterHash, payload)
        loadedDiskBytes = data
        canonicalPayload = payload

        snapshot = CoreSnapshot(stateID: meta["stateId"] as? String ?? "", revision: meta["revision"] as? Int ?? 0, hash: afterHash)
        var checkpointWarning: String?
        do { try writeRecoveryCheckpoint(data: data) }
        catch { checkpointWarning = "已保存，但无法更新恢复副本。" }
        do {
            try appendPendingRecords(previousCommits)
            try appendEvent(event)
            if let committedReceipt = commitJournal["receipt"] as? [String: Any] { try appendReceipt(committedReceipt) }
            try removePendingJournals()
            lastPersistWarning = checkpointWarning
        } catch {
            lastPersistWarning = "已保存。操作记录暂时写不进去，下次启动会自动补写。"
        }
        pruneBackups()
    }

    func rebuildItems() {
        let rows = rawState["items"] as? [[String: Any]] ?? []
        items = rows.map(ContentItem.init(raw:))
        rebuildAccountsAndSnapshots()
    }

    func reconcileEpisodeProjection() -> Bool {
        let rows = rawState["items"] as? [[String: Any]] ?? []
        var episodes = rawState["episodes"] as? [[String: Any]] ?? []
        let existing = Set(episodes.compactMap { $0["id"] as? String })
        let now = ISO8601DateFormatter().string(from: Date())
        var changed = false
        for item in rows {
            guard let id = item["id"] as? String, !existing.contains(id) else { continue }
            episodes.append([
                "id": id, "title": item["title"] as? String ?? "", "body": item["body"] as? String ?? "",
                "kind": item["kind"] as? String ?? "note", "status": item["status"] as? String ?? "idea",
                "tags": item["tags"] as? [String] ?? [], "createdAt": item["createdAt"] as? String ?? now,
                "updatedAt": now, "sourceRefs": ["projection:item:\(id)"],
            ])
            changed = true
        }
        if changed { rawState["episodes"] = episodes }
        return changed
    }

    func emptyState() -> [String: Any] {
        ["version": 1, "sampleCleared": true, "items": [[String: Any]](), "metrics": [[String: Any]](), "accounts": [[String: Any]](), "accountSnapshots": [[String: Any]](), "accountCsvMappings": [[String: Any]](), "contentRecords": [[String: Any]](), "reviews": [[String: Any]](), "platformVariants": [[String: Any]](), "draftVersions": [[String: Any]]()]
    }

    func readObject(from url: URL) throws -> [String: Any] {
        try decodeStateObject(Data(contentsOf: url))
    }

    func decodeStateObject(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "MediaWorkbench", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 不是对象"])
        }
        return object
    }

    func hashText(_ value: String) -> String { CanonicalJSON.hashText(value) }
    func stateHash() -> String { CanonicalJSON.stateHash(for: rawState) }
    func stateHash(for state: [String: Any]) -> String { CanonicalJSON.stateHash(for: state) }

    func validatedStoredHash(_ state: [String: Any]) -> String? {
        guard let metadata = state["coreMeta"] as? [String: Any], let storedHash = metadata["stateHash"] as? String,
              storedHash == stateHash(for: state) || storedHash == CanonicalJSON.stateHash(for: state, legacy: true) else { return nil }
        return storedHash
    }

    nonisolated static func streamingFileDigest(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func fileDigest(at url: URL) throws -> String {
        try Self.streamingFileDigest(at: url)
    }

    func formatBytes(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var index = 0
        while value >= 1024, index < units.count - 1 { value /= 1024; index += 1 }
        return index == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[index])
    }

    func timestampedName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss.SSS"
        return formatter.string(from: Date()) + ".json"
    }

    func safeFilename(_ value: String) -> String {
        let allowed = value.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_" || character == "." ? character : "_"
        }
        let result = String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return result.isEmpty ? "item" : String(result.prefix(120))
    }

    func notionProjection(for item: ContentItem) -> [String: Any] {
        [
            "protocol": "media-workbench/handoff", "schemaVersion": "handoff.v1",
            "kind": "projection", "target": "notion",
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "base": ["stateId": snapshot.stateID, "revision": snapshot.revision, "hash": snapshot.hash],
            "records": ["items": [["core_id": item.id, "revision": snapshot.revision, "title": item.title, "body": item.body, "kind": item.kind, "status": item.status, "tags": item.tags, "platform": item.platform ?? NSNull(), "scheduled_at": item.scheduledAt ?? NSNull(), "source_ref": "core:episode:\(item.id)"]]],
            "syncState": "staged",
            "syncReceipt": ["result": "staged", "verify": "not_written", "destination": "notion"],
        ]
    }

    func obsidianMarkdown(for item: ContentItem) -> String {
        """
        # 自媒体工作台交接

        - core state: \(snapshot.stateID)
        - revision: \(snapshot.revision)
        - hash: \(snapshot.hash)
        - sync_state: staged
        - source_ref: core:episode:\(item.id)

        ## \(item.title)

        - status: \(item.status)
        - kind: \(item.kind)
        - platform: \(item.platform ?? "未设置")

        \(item.body)

        ## 同步收据

        - result: staged
        - verify: not_written
        - destination: obsidian
        """
    }
}
