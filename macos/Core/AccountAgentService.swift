import Foundation

struct AccountInboxRejectedFile: Equatable {
    let fileName: String
    let reason: String
    let rejectedPath: String
    let modifiedAt: Date
}

struct AccountInboxScanReport: Equatable {
    var scannedFiles: Int
    var acceptedFiles: Int
    var pendingCreated: Int
    var rejectedFiles: [AccountInboxRejectedFile]
}

extension WorkspaceStore {
    // MARK: - Inbox & Rejected Paths (ACC-6)

    var accountsInboxDirectory: URL {
        appRoot.appendingPathComponent("inbox/accounts", isDirectory: true)
    }

    var accountsRejectedDirectory: URL {
        appRoot.appendingPathComponent("inbox/rejected", isDirectory: true)
    }

    var accountsProcessedDirectory: URL {
        appRoot.appendingPathComponent("inbox/processed", isDirectory: true)
    }

    // MARK: - Pending Review Helpers

    var pendingAccountSnapshots: [AccountSnapshotRecord] {
        accountSnapshots
            .filter { $0.status == AccountSnapshotStatus.pending.rawValue }
            .sorted { lhs, rhs in
                let lt = lhs.submittedAt.isEmpty ? lhs.capturedAt : lhs.submittedAt
                let rt = rhs.submittedAt.isEmpty ? rhs.capturedAt : rhs.submittedAt
                if lt != rt { return lt > rt }
                return lhs.date > rhs.date
            }
    }

    func existingActiveSnapshot(accountId: String, date: String) -> AccountSnapshotRecord? {
        accountSnapshots.first {
            $0.accountId == accountId
                && $0.date == date
                && $0.status == AccountSnapshotStatus.active.rawValue
        }
    }

    @discardableResult
    func approvePendingAccountSnapshots(ids: [String]) -> Result<Int, AccountInputError> {
        let idSet = Set(ids)
        guard !idSet.isEmpty else {
            return .failure(.message("未指定待确认的快照 ID"))
        }
        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        var candidates: [AccountSnapshotRecord] = []
        rows.removeAll { row in
            guard let id = row["id"] as? String, idSet.contains(id),
                  let parsed = AccountSnapshotRecord(dict: row),
                  parsed.status == AccountSnapshotStatus.pending.rawValue else {
                return false
            }
            candidates.append(parsed)
            return true
        }
        guard !candidates.isEmpty else {
            return .failure(.message("未找到匹配的待确认快照"))
        }

        let nowISO = ISO8601DateFormatter().string(from: Date())
        candidates.sort {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.submittedAt < $1.submittedAt
        }
        var superseded = 0
        for var pending in candidates {
            pending.decidedAt = nowISO
            // A newer count for that day (TikHub fetched after this capture) stays; this one is kept as declined, with why.
            if let live = newerActive(than: pending, in: rows) {
                pending.status = AccountSnapshotStatus.rejected.rawValue
                pending.previousValuesNote = live.followers == pending.followers
                    ? "没有采用：这一天已有同样的数，而且更新（\(live.source)）"
                    : "没有采用：这一天已有更新的数据（\(live.followers)，\(live.source)）"
                rows.append(pending.toDict())
                superseded += 1
                continue
            }
            pending.status = AccountSnapshotStatus.active.rawValue
            _ = upsertActiveSnapshot(pending, into: &rows)
        }
        rawState["accountSnapshots"] = rows

        do {
            try persist(reason: "approve_agent_account_snapshot")
            rebuildItems()
            let applied = candidates.count - superseded
            statusMessage = "已采纳 \(applied) 条 Agent 账号数据"
                + (superseded > 0 ? "；\(superseded) 条比现有数据旧，没有采用" : "")
            errorMessage = nil
            notify()
            return .success(applied)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "采纳 Agent 数据失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    @discardableResult
    func rejectPendingAccountSnapshots(ids: [String], reason: String = "") -> Result<Int, AccountInputError> {
        let idSet = Set(ids)
        guard !idSet.isEmpty else {
            return .failure(.message("未指定要拒绝的快照 ID"))
        }
        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = 0

        for idx in rows.indices {
            guard let id = rows[idx]["id"] as? String, idSet.contains(id),
                  let parsed = AccountSnapshotRecord(dict: rows[idx]),
                  parsed.status == AccountSnapshotStatus.pending.rawValue else {
                continue
            }
            rows[idx]["status"] = AccountSnapshotStatus.rejected.rawValue
            rows[idx]["decidedAt"] = nowISO
            if !trimmedReason.isEmpty {
                let note = parsed.previousValuesNote
                let prefix = note.isEmpty ? "" : "\(note); "
                rows[idx]["previousValuesNote"] = "\(prefix)rejected: \(trimmedReason)"
            }
            changed += 1
        }
        guard changed > 0 else {
            return .failure(.message("未找到匹配的待确认快照"))
        }
        rawState["accountSnapshots"] = rows

        do {
            try persist(reason: "reject_agent_account_snapshot")
            rebuildItems()
            statusMessage = "已拒绝 \(changed) 条 Agent 账号数据"
            errorMessage = nil
            notify()
            return .success(changed)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "拒绝 Agent 数据失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    @discardableResult
    func ingestAccountAgentItems(
        _ items: [AccountAgentPayloadItem],
        persistReason: String = "inbox_account_ingest",
        forceStatus: AccountSnapshotStatus? = nil
    ) -> Result<Int, AccountInputError> {
        guard !items.isEmpty else {
            return .failure(.message("没有可写入的账号数据"))
        }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []

        for item in items {
            var status: AccountSnapshotStatus = forceStatus ?? (item.source.hasPrefix("agent:") ? .pending : .active)
            status = statusGuardingZero(status, followers: item.followers, accountId: item.accountId, source: item.source,
                                        date: item.date, rows: rows)
            // The time the sender says it read the number, when it gives a sane one; otherwise when it arrived here.
            let observed = Self.snapshotTime(item.submittedAt).flatMap { $0 <= Date().addingTimeInterval(300) ? $0 : nil }
            let capturedAt = observed.map { ISO8601DateFormatter().string(from: $0) } ?? nowISO
            // A browser-helper count obeys the same rules here as through `snapshot add` (typed-in and past days stay).
            if browserCaptureKeeps(source: item.source, accountId: item.accountId, date: item.date, followers: item.followers,
                                   capturedAt: capturedAt, rows: rows, status: &status) != nil { continue }
            let record = AccountSnapshotRecord(
                id: "acctsnap_" + UUID().uuidString.lowercased(),
                accountId: item.accountId,
                date: item.date,
                followers: item.followers,
                views: item.views,
                likes: item.likes,
                works: item.works,
                source: item.source,
                capturedAt: capturedAt,
                status: status.rawValue,
                submittedBy: item.source.hasPrefix("agent:") ? item.source : "",
                submittedAt: item.source.hasPrefix("agent:") ? item.submittedAt : "",
                decidedAt: status == .active && !item.source.hasPrefix("agent:") ? nowISO : "",
                previousValuesNote: ""
            )
            if status == .active {
                _ = upsertActiveSnapshot(record, into: &rows)
            } else {
                dropPendingDuplicate(of: record, from: &rows)
                rows.append(record.toDict())
            }
        }
        rawState["accountSnapshots"] = rows

        do {
            try persist(reason: persistReason)
            rebuildItems()
            statusMessage = "已接收 \(items.count) 条 Agent 账号快照进入待确认队列"
            errorMessage = nil
            notify()
            return .success(items.count)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "写入 Agent 账号数据失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    // MARK: - <root>/inbox/accounts/ Scanner

    @discardableResult
    func scanAgentAccountInbox(notifyOnEmpty: Bool = false) -> AccountInboxScanReport {
        try? fileManager.createDirectory(at: accountsInboxDirectory, withIntermediateDirectories: true)
        securePermissions(accountsInboxDirectory, directory: true)

        guard let urls = try? fileManager.contentsOfDirectory(
            at: accountsInboxDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AccountInboxScanReport(scannedFiles: 0, acceptedFiles: 0, pendingCreated: 0, rejectedFiles: [])
        }

        let candidateURLs = urls
            .filter { url in
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                return !isDir && !url.lastPathComponent.hasSuffix(".reason.txt")
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var scanned = 0
        var accepted = 0
        var pendingCreated = 0
        var rejected: [AccountInboxRejectedFile] = []

        for url in candidateURLs {
            scanned += 1
            let name = url.lastPathComponent
            if url.pathExtension.lowercased() != "json" {
                if let entry = moveFileToAccountsRejected(url: url, reason: "仅支持 .json 文件投递（当前文件：\(name)）") {
                    rejected.append(entry)
                }
                continue
            }

            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                if let entry = moveFileToAccountsRejected(url: url, reason: "读取文件失败：\(error.localizedDescription)") {
                    rejected.append(entry)
                }
                continue
            }

            switch parseAccountAgentJSON(data: data, defaultAccountID: nil, defaultSource: nil, requireAgentPrefix: true) {
            case .failure(let err):
                if let entry = moveFileToAccountsRejected(url: url, reason: err.localizedDescription) {
                    rejected.append(entry)
                }
            case .success(let items):
                switch ingestAccountAgentItems(items, persistReason: "inbox_account_ingest", forceStatus: .pending) {
                case .failure(let err):
                    if let entry = moveFileToAccountsRejected(url: url, reason: err.localizedDescription) {
                        rejected.append(entry)
                    }
                case .success(let count):
                    accepted += 1
                    pendingCreated += count
                    archiveProcessedAccountInboxFile(url: url)
                }
            }
        }

        if accepted > 0 || !rejected.isEmpty || notifyOnEmpty {
            if !rejected.isEmpty && accepted == 0 {
                statusMessage = "Agent 投递校验失败 \(rejected.count) 个文件，已移入 inbox/rejected/"
            } else if accepted > 0 && !rejected.isEmpty {
                statusMessage = "已接收 \(pendingCreated) 条待确认数据，另有 \(rejected.count) 个文件移入 inbox/rejected/"
            } else if notifyOnEmpty && scanned == 0 {
                statusMessage = "inbox/accounts/ 暂无待扫描文件"
            }
            notify()
        }

        return AccountInboxScanReport(
            scannedFiles: scanned,
            acceptedFiles: accepted,
            pendingCreated: pendingCreated,
            rejectedFiles: rejected
        )
    }

    private func moveFileToAccountsRejected(url: URL, reason: String) -> AccountInboxRejectedFile? {
        try? fileManager.createDirectory(at: accountsRejectedDirectory, withIntermediateDirectories: true)
        securePermissions(accountsRejectedDirectory, directory: true)
        let target = accountsRejectedDirectory.appendingPathComponent(url.lastPathComponent)
        try? fileManager.removeItem(at: target)
        try? fileManager.moveItem(at: url, to: target)
        let reasonURL = accountsRejectedDirectory.appendingPathComponent(url.lastPathComponent + ".reason.txt")
        let body = "file: \(url.lastPathComponent)\nrejectedAt: \(ISO8601DateFormatter().string(from: Date()))\nreason: \(reason)\n"
        try? body.write(to: reasonURL, atomically: true, encoding: .utf8)
        securePermissions(reasonURL, directory: false)
        return AccountInboxRejectedFile(
            fileName: url.lastPathComponent,
            reason: reason,
            rejectedPath: target.path,
            modifiedAt: Date()
        )
    }

    private func archiveProcessedAccountInboxFile(url: URL) {
        try? fileManager.createDirectory(at: accountsProcessedDirectory, withIntermediateDirectories: true)
        securePermissions(accountsProcessedDirectory, directory: true)
        let target = accountsProcessedDirectory.appendingPathComponent("\(timestampedName())-\(url.lastPathComponent)")
        try? fileManager.removeItem(at: target)
        try? fileManager.moveItem(at: url, to: target)
    }

    func listRejectedAccountInboxFiles() -> [AccountInboxRejectedFile] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: accountsRejectedDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var entries: [AccountInboxRejectedFile] = []
        for url in urls {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir || url.lastPathComponent.hasSuffix(".reason.txt") { continue }
            let reasonURL = accountsRejectedDirectory.appendingPathComponent(url.lastPathComponent + ".reason.txt")
            let rawReason = (try? String(contentsOf: reasonURL, encoding: .utf8)) ?? ""
            let extracted = extractReasonLine(from: rawReason)
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            entries.append(AccountInboxRejectedFile(
                fileName: url.lastPathComponent,
                reason: extracted.isEmpty ? "校验失败（见 \(reasonURL.lastPathComponent)）" : extracted,
                rejectedPath: url.path,
                modifiedAt: mtime
            ))
        }
        return entries.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func extractReasonLine(from content: String) -> String {
        for line in content.split(whereSeparator: \.isNewline) {
            let text = String(line)
            if text.hasPrefix("reason: ") {
                return String(text.dropFirst("reason: ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func clearRejectedAccountInboxFiles() {
        guard let urls = try? fileManager.contentsOfDirectory(at: accountsRejectedDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return
        }
        for url in urls {
            try? fileManager.removeItem(at: url)
        }
        notify()
    }
}
