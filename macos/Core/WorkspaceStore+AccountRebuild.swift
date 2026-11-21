import Foundation

extension WorkspaceStore {
    /// Every save rebuilds from the stored rows. Rows unchanged since the last build (and arrays nobody edited in
    /// memory since) are kept as they are: no decoding and sorting again, and the caches keyed on them stay warm.
    func rebuildAccountsAndSnapshots() {
        let accountRows = rawState["accounts"] as? [[String: Any]] ?? []
        if !builtFrom(accountRows, accounts, built.accounts) {
            accounts = accountRows.map(AccountRecord.init(dict:))
            built.accounts = (accountRows as NSArray, accounts)
        }

        let snapshotRows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        if !builtFrom(snapshotRows, accountSnapshots, built.snapshots) {
            accountSnapshots = snapshotRows.compactMap(AccountSnapshotRecord.init(dict:)).sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date < rhs.date }
                if lhs.capturedAt != rhs.capturedAt { return lhs.capturedAt < rhs.capturedAt }
                return lhs.id < rhs.id
            }
            built.snapshots = (snapshotRows as NSArray, accountSnapshots)
        }

        if let current = selectedAccountID, accounts.contains(where: { $0.id == current }) {
            // keep current selection
        } else {
            selectedAccountID = accounts.first(where: { $0.enabled })?.id ?? accounts.first?.id
        }
    }

    private func builtFrom<Record>(_ rows: [[String: Any]], _ current: [Record], _ last: (rows: NSArray, records: [Record])?) -> Bool {
        guard let last else { return false }
        let sameArray = current.withUnsafeBufferPointer { now in
            last.records.withUnsafeBufferPointer { then in now.count == then.count && now.baseAddress == then.baseAddress }
        }
        return sameArray && last.rows.isEqual(to: rows)
    }
}
