import Foundation

/// Rules for the two ways a day's follower count arrives — TikHub (straight in) and the 浏览器助手 (into review) — so
/// they can't quietly undo each other or pile up.
extension WorkspaceStore {
    /// An automatic source reporting 0 followers for an account that had some: far more often a logged-out page or a
    /// changed API than a real wipe-out. It waits in review instead of replacing the real number.
    func statusGuardingZero(_ status: AccountSnapshotStatus, followers: Int, accountId: String, source: String,
                            rows: [[String: Any]]) -> AccountSnapshotStatus {
        guard status == .active, followers == 0, source != "manual" else { return status }
        let hadFollowers = rows.contains { row in
            row["accountId"] as? String == accountId && (row["status"] as? String ?? "active") == "active"
                && (row["followers"] as? Int ?? 0) > 0
        }
        return hadFollowers ? .pending : status
    }

    /// Collecting twice on one day used to queue the same day twice. A new capture from the same source replaces the
    /// one still waiting for that account and day.
    func dropPendingDuplicate(of candidate: AccountSnapshotRecord, from rows: inout [[String: Any]]) {
        rows.removeAll { row in
            row["status"] as? String == AccountSnapshotStatus.pending.rawValue && row["accountId"] as? String == candidate.accountId
                && row["date"] as? String == candidate.date && row["source"] as? String == candidate.source
        }
    }

    /// The day's live count when it was observed after `pending` was — approving the older capture would replace a
    /// newer number without anyone noticing. nil when approving is safe.
    func newerActive(than pending: AccountSnapshotRecord, in rows: [[String: Any]]) -> AccountSnapshotRecord? {
        guard let row = rows.first(where: {
            $0["accountId"] as? String == pending.accountId && $0["date"] as? String == pending.date
                && ($0["status"] as? String ?? "active") == AccountSnapshotStatus.active.rawValue
        }), let live = AccountSnapshotRecord(dict: row) else { return nil }
        guard live.followers != pending.followers,
              let liveAt = Self.snapshotTime(live.capturedAt), let pendingAt = Self.snapshotTime(pending.capturedAt),
              liveAt > pendingAt else { return nil }
        return live
    }

    static func snapshotTime(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: iso) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: iso)
    }
}
