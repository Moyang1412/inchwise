import Foundation

struct AccountSnapshotIndex {
    let activeByAccount: [String: [AccountSnapshotRecord]]
    let pendingCounts: [String: Int]

    init(_ snapshots: [AccountSnapshotRecord]) {
        var activeByAccount: [String: [AccountSnapshotRecord]] = [:]
        var pendingCounts: [String: Int] = [:]
        for snapshot in snapshots {
            switch snapshot.status {
            case AccountSnapshotStatus.active.rawValue:
                activeByAccount[snapshot.accountId, default: []].append(snapshot)
            case AccountSnapshotStatus.pending.rawValue:
                pendingCounts[snapshot.accountId, default: 0] += 1
            default:
                break
            }
        }
        self.activeByAccount = activeByAccount.mapValues { $0.sorted { $0.date < $1.date } }
        self.pendingCounts = pendingCounts
    }
}

extension WorkspaceStore {
    var accountSnapshotIndex: AccountSnapshotIndex {
        if let accountSnapshotIndexCache { return accountSnapshotIndexCache }
        let index = AccountSnapshotIndex(accountSnapshots)
        accountSnapshotIndexCache = index
        return index
    }
}
