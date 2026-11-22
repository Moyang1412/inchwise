import Foundation

fileprivate typealias DeletedAccountRow = (index: Int, row: [String: Any])

struct DeletedAccountTombstone {
    let id: String
    let displayName: String
    fileprivate let stateID: String
    fileprivate let rows: [String: [DeletedAccountRow]]
    /// Per-account entries of keyed caches: cache key → (entry key → entry).
    fileprivate let cacheEntries: [String: [String: Any]]
    fileprivate let avatar: CachedRemoteImage?
}

private enum AccountUndoConflict: LocalizedError {
    case workspaceReplaced
    case occupiedID

    var errorDescription: String? {
        switch self {
        case .workspaceReplaced: return "工作区已更换"
        case .occupiedID: return "原记录 ID 已被占用"
        }
    }
}

extension WorkspaceStore {
    func deleteAccountForUndo(id: String) -> DeletedAccountTombstone? {
        let stateID = snapshot.stateID
        do {
            try acquireLock()
            defer { releaseLock() }
            try reloadAccountUndoState(expectedStateID: stateID)
            guard let account = account(byID: id) else { return nil }

            let releases = rawState["releases"] as? [[String: Any]] ?? []
            let removedReleaseIDs = Set(releases.compactMap { row -> String? in
                guard row["accountId"] as? String == id else { return nil }
                return row["id"] as? String
            })

            var updated = rawState
            var captured: [String: [DeletedAccountRow]] = [:]
            for (key, value) in rawState {
                guard let rows = value as? [[String: Any]] else { continue }
                var removed: [DeletedAccountRow] = []
                var remaining: [[String: Any]] = []
                for (index, row) in rows.enumerated() {
                    let isAccountRow = key == "accounts" && row["id"] as? String == id
                    let hasAccountReference = key != "accounts" && row["accountId"] as? String == id
                    // Older metric snapshots may use only releaseId to link to an account.
                    let isReleaseMetric = key == "metricSnapshots" && (row["releaseId"] as? String).map(removedReleaseIDs.contains) == true
                    if isAccountRow || hasAccountReference || isReleaseMetric {
                        removed.append((index, row))
                    } else {
                        remaining.append(row)
                    }
                }
                if !removed.isEmpty {
                    captured[key] = removed
                    updated[key] = remaining
                }
            }

            // Keyed by the account ID; a works list's history also under "ID#list" (YouTube's Shorts).
            var cacheEntries: [String: [String: Any]] = [:]
            for key in ["followerWorks", "followerWorksOwners", "followerWorksLists", "followerAttemptDays", "platformBindings",
                        WorkGrowthHistory.stateKey] {
                guard var cache = updated[key] as? [String: Any] else { continue }
                var taken: [String: Any] = [:]
                for entryKey in cache.keys where entryKey == id || (key == "followerWorksLists" && entryKey.hasPrefix(id + "#")) {
                    taken[entryKey] = cache[entryKey]
                }
                guard !taken.isEmpty else { continue }
                for entryKey in taken.keys { cache[entryKey] = nil }
                cacheEntries[key] = taken
                updated[key] = cache
            }

            let avatar = try takeAccountAvatar(accountID: id)
            do {
                rawState = updated
                try persist(reason: "delete_account", lockHeld: true)
            } catch {
                if let avatar { try? restoreAccountAvatar(avatar, accountID: id) }
                throw error
            }
            rebuildItems()
            statusMessage = "已删除账号「\(account.displayName)」"
            errorMessage = nil
            notify()
            if avatar != nil { notifyAccountImagesChanged() }
            return DeletedAccountTombstone(id: id, displayName: account.displayName, stateID: stateID,
                                           rows: captured, cacheEntries: cacheEntries, avatar: avatar)
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "删除账号失败：\(error.localizedDescription)"
            notify()
            return nil
        }
    }

    func restoreDeletedAccount(_ tombstone: DeletedAccountTombstone) -> Bool {
        do {
            try acquireLock()
            defer { releaseLock() }
            try reloadAccountUndoState(expectedStateID: tombstone.stateID)

            var restored = rawState
            for (key, records) in tombstone.rows {
                var rows = restored[key] as? [[String: Any]] ?? []
                let ids = Set(rows.compactMap { $0["id"] as? String })
                guard records.compactMap({ $0.row["id"] as? String }).allSatisfy({ !ids.contains($0) }) else {
                    throw AccountUndoConflict.occupiedID
                }
                for record in records {
                    rows.insert(record.row, at: min(record.index, rows.count))
                }
                restored[key] = rows
            }
            for (key, entries) in tombstone.cacheEntries {
                var cache = restored[key] as? [String: Any] ?? [:]
                for (entryKey, entry) in entries {
                    guard cache[entryKey] == nil else { throw AccountUndoConflict.occupiedID }
                    cache[entryKey] = entry
                }
                restored[key] = cache
            }

            if let avatar = tombstone.avatar { try restoreAccountAvatar(avatar, accountID: tombstone.id) }
            do {
                rawState = restored
                try persist(reason: "restore_deleted_account", lockHeld: true)
            } catch {
                if tombstone.avatar != nil { _ = try? takeAccountAvatar(accountID: tombstone.id) }
                throw error
            }
            rebuildItems()
            selectedAccountID = tombstone.id
            statusMessage = "已撤销删除"
            errorMessage = nil
            notify()
            if tombstone.avatar != nil { notifyAccountImagesChanged() }
            return true
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "未能撤销删除：\(error.localizedDescription)"
            notify()
            return false
        }
    }

    private func reloadAccountUndoState(expectedStateID: String) throws {
        guard reloadFromDiskAfterFailure() else { throw CocoaError(.fileReadCorruptFile) }
        guard snapshot.stateID == expectedStateID else { throw AccountUndoConflict.workspaceReplaced }
    }
}
