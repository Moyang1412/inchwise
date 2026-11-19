import Foundation

struct DeletedItemTombstone {
    let id: String
    fileprivate let stateID: String
    fileprivate let rows: [String: [(index: Int, row: [String: Any])]]
}

extension WorkspaceStore {
    func deleteItemForUndo(id: String) -> DeletedItemTombstone? {
        var captured: [String: [(Int, [String: Any])]] = [:]
        for key in ["items", "episodes", "releases"] {
            captured[key] = (rawState[key] as? [[String: Any]] ?? []).enumerated().compactMap { index, row in
                let matches = key == "releases"
                    ? row["episodeId"] as? String == id || row["contentId"] as? String == id
                    : row["id"] as? String == id
                return matches ? (index, row) : nil
            }
        }
        let stateID = snapshot.stateID
        guard deleteItem(id: id) else { return nil }
        return DeletedItemTombstone(id: id, stateID: stateID, rows: captured)
    }

    func restoreDeletedItem(_ tombstone: DeletedItemTombstone) -> Bool {
        do {
            try acquireLock()
            defer { releaseLock() }
            guard reloadFromDiskAfterFailure() else {
                throw CocoaError(.fileReadCorruptFile)
            }
            guard snapshot.stateID == tombstone.stateID else {
                throw NSError(domain: "MediaWorkbench", code: 409, userInfo: [NSLocalizedDescriptionKey: "工作区已更换"])
            }
            var restored = rawState
            for (key, records) in tombstone.rows where !records.isEmpty {
                var rows = restored[key] as? [[String: Any]] ?? []
                let ids = Set(rows.compactMap { $0["id"] as? String })
                guard records.compactMap({ $0.row["id"] as? String }).allSatisfy({ !ids.contains($0) }) else {
                    throw NSError(domain: "MediaWorkbench", code: 409, userInfo: [NSLocalizedDescriptionKey: "原记录 ID 已被占用"])
                }
                for record in records { rows.insert(record.row, at: min(record.index, rows.count)) }
                restored[key] = rows
            }
            rawState = restored
            try persist(reason: "restore_deleted_item", lockHeld: true)
            rebuildItems()
            selectedID = tombstone.id
            statusMessage = "已撤销删除"
            errorMessage = nil
            notify()
            return true
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "未能撤销删除：\(error.localizedDescription)"
            notify()
            return false
        }
    }
}
