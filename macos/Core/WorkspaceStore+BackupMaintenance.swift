import Foundation

extension WorkspaceStore {
    static let backupMaintenanceQueue = DispatchQueue(label: "cutloom.backup.maintenance", qos: .utility)

    private var recoveryCheckpointURL: URL { appRoot.appendingPathComponent("recovery-checkpoint.json") }

    func writeRecoveryCheckpoint(data: Data) throws {
        let staging = appRoot.appendingPathComponent(".recovery-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: staging) }
        if clonefile(stateURL.path, staging.path, 0) != 0 {
            try data.write(to: staging, options: .atomic)
        }
        securePermissions(staging, directory: false)
        guard rename(staging.path, recoveryCheckpointURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func recoverCorruptState() throws -> String {
        try acquireLock()
        defer { releaseLock() }
        if let current = try? readObject(from: stateURL), validatedStoredHash(current) != nil {
            rawState = current
            _ = ensureCoreMeta()
            return "已重新加载其他进程修复的状态 r\(snapshot.revision)"
        }
        let directory = appRoot.appendingPathComponent("backups", isDirectory: true)
        let backups = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var best: (state: [String: Any], hash: String, revision: Int)?
        for url in [recoveryCheckpointURL] + backups.filter({ $0.pathExtension == "json" }).sorted(by: { $0.path < $1.path }) {
            guard let state = try? readObject(from: url), let meta = state["coreMeta"] as? [String: Any],
                  let revision = meta["revision"] as? Int, revision >= 0, state["revision"] as? Int == revision,
                  revision > (best?.revision ?? -1), let hash = validatedStoredHash(state) else { continue }
            best = (state, hash, revision)
        }
        guard let best else {
            throw NSError(domain: "MediaWorkbench", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有通过哈希校验的备份，原文件未改动"])
        }
        var evidencedRevision = best.revision
        var evidencedHash = best.hash
        let eventURL = appRoot.appendingPathComponent("events.ndjson")
        func follow(_ event: [String: Any]) {
            guard event["beforeHash"] as? String == evidencedHash,
                      let revision = event["revision"] as? Int, revision >= evidencedRevision,
                      let hash = event["afterHash"] as? String else { return }
            evidencedRevision = revision
            evidencedHash = hash
        }
        if let eventLog = try? String(contentsOf: eventURL, encoding: .utf8) {
            for line in eventLog.split(whereSeparator: \.isNewline) {
                if let event = try? decodeStateObject(Data(line.utf8)) { follow(event) }
            }
        }
        if let journal = try? readObject(from: pendingCommitURL) {
            for commit in journal["previousCommits"] as? [[String: Any]] ?? [] {
                if let event = commit["event"] as? [String: Any] { follow(event) }
            }
        }
        let broken = appRoot.appendingPathComponent("corrupt-\(timestampedName())-\(UUID().uuidString)")
        try fileManager.copyItem(at: stateURL, to: broken)
        securePermissions(broken, directory: false)
        rawState = best.state
        _ = migrateToEnvelope()
        _ = ensureCoreMeta()
        snapshot.hash = best.hash
        try persist(reason: "recover_backup", lockHeld: true, recoveryBaseHash: evidencedHash)
        let lost = evidencedRevision - best.revision
        return "检测到状态损坏，已从最近备份恢复（r\(best.revision)）；" +
            (lost > 0 ? "最近 \(lost) 次已记录的修改无法找回" : "未发现更新的已提交修订记录")
    }

    func createBackup() throws -> URL {
        let backupDirectory = appRoot.appendingPathComponent("backups", isDirectory: true)
        try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        securePermissions(backupDirectory, directory: true)
        let backupURL = backupDirectory.appendingPathComponent("state-\(UUID().uuidString.lowercased()).json")
        if fileManager.fileExists(atPath: stateURL.path) {
            let stagedAt = Int(Date().timeIntervalSince1970)
            let stagingURL = backupDirectory.appendingPathComponent(".\(stagedAt)-\(backupURL.lastPathComponent)")
            defer { try? fileManager.removeItem(at: stagingURL) }
            try fileManager.copyItem(at: stateURL, to: stagingURL)
            securePermissions(stagingURL, directory: false)
            try fileManager.moveItem(at: stagingURL, to: backupURL)
        }
        return backupURL
    }

    func pruneBackups() {
        let directory = appRoot.appendingPathComponent("backups", isDirectory: true)
        Self.backupMaintenanceQueue.async {
            let manager = FileManager.default
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
            guard let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
            let staleStagingCutoff = Int(Date().timeIntervalSince1970) - 86_400
            let backups = files.compactMap { url -> (url: URL, date: Date, size: Int)? in
                guard url.pathExtension == "json", let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, let size = values.fileSize else { return nil }
                if url.lastPathComponent.hasPrefix(".") {
                    let parts = url.lastPathComponent.dropFirst().split(separator: "-", maxSplits: 2)
                    if parts.count == 3, parts[1] == "state", let stagedAt = Int(parts[0]), stagedAt < staleStagingCutoff {
                        try? manager.removeItem(at: url)
                    }
                    return nil
                }
                return (url, values.contentModificationDate ?? .distantPast, size)
            }.sorted { lhs, rhs in
                lhs.date == rhs.date ? lhs.url.lastPathComponent > rhs.url.lastPathComponent : lhs.date > rhs.date
            }
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            let earliest = calendar.date(byAdding: .day, value: -13, to: today) ?? today
            var representedDays = Set<Date>()
            var remaining = 200_000_000
            for (index, backup) in backups.enumerated() {
                let day = calendar.startOfDay(for: backup.date)
                if backup.size <= remaining && (index < 20 || (day >= earliest && day <= today && !representedDays.contains(day))) {
                    representedDays.insert(day)
                    remaining -= backup.size
                } else {
                    try? manager.removeItem(at: backup.url)
                }
            }
        }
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
