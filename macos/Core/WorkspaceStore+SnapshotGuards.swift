import Foundation

/// Rules for the two ways a day's follower count arrives — TikHub (straight in) and the 浏览器助手 (into review) — so
/// they can't quietly undo each other or pile up.
extension WorkspaceStore {
    /// An automatic source reporting 0 followers for an account that had some by that day: far more often a logged-out
    /// page or a changed API than a real wipe-out. It waits in review instead of replacing the real number. (A 0 before
    /// the first real count — an account's early history — goes in as it is.)
    func statusGuardingZero(_ status: AccountSnapshotStatus, followers: Int, accountId: String, source: String,
                            date: String? = nil, rows: [[String: Any]]) -> AccountSnapshotStatus {
        guard status == .active, followers == 0, source != "manual" else { return status }
        let hadFollowers = rows.contains { row in
            row["accountId"] as? String == accountId && (row["status"] as? String ?? "active") == "active"
                && (row["followers"] as? Int ?? 0) > 0 && (date.map { (row["date"] as? String ?? "") <= $0 } ?? true)
        }
        return hadFollowers ? .pending : status
    }

    /// The 浏览器助手 (`browser:` sources) reads the platform's own creator back-end in the brand's signed-in browser, so
    /// its counts take effect at once, like TikHub's — with three limits. A day you typed in keeps your number (a
    /// different capture waits in 待审 instead). A day before today that already has a count keeps it: the platform's
    /// 30-day history fills gaps in the curve, it doesn't rewrite it. And a count observed later than this one stays.
    /// Returns the row left as it was when the capture changes nothing; may turn `status` into pending.
    func browserCaptureKeeps(source: String, accountId: String, date: String, followers: Int, capturedAt: String,
                             rows: [[String: Any]], status: inout AccountSnapshotStatus) -> AccountSnapshotRecord? {
        guard source.hasPrefix("browser:"), status == .active, let row = rows.first(where: {
            $0["accountId"] as? String == accountId && $0["date"] as? String == date
                && ($0["status"] as? String ?? "active") == AccountSnapshotStatus.active.rawValue
        }), let live = AccountSnapshotRecord(dict: row) else { return nil }
        if live.source == "manual" {
            if live.followers == followers { return live }
            status = .pending
            return nil
        }
        // A past day stays as it is, except TikHub's YouTube count: it reads the public one, which YouTube rounds
        // (2,848 shows as 2,840), while Studio's are exact. Other platforms' public counts are exact, and a past day
        // rebuilt from daily changes is less sure than TikHub's reading of it.
        let roundedPublicCount = live.source == "api:TikHub"
            && accounts.first(where: { $0.id == accountId }).map { PanelUI.displayPlatformName($0.platform) == "YouTube" } == true
        if date < FollowerAPI.day(), !roundedPublicCount { return live }
        if let liveAt = Self.snapshotTime(live.capturedAt), let at = Self.snapshotTime(capturedAt), liveAt > at { return live }
        return nil
    }

    /// The browser now reads what was typed in: an earlier browser count for that day still waiting in 待审 is stale
    /// (approving it would overwrite the typed-in count with a number the platform no longer shows).
    func dropSettledBrowserPending(_ kept: AccountSnapshotRecord, persistReason: String) {
        guard kept.source == "manual", var rows = rawState["accountSnapshots"] as? [[String: Any]] else { return }
        let before = rows.count
        rows.removeAll { row in
            row["status"] as? String == AccountSnapshotStatus.pending.rawValue && row["accountId"] as? String == kept.accountId
                && row["date"] as? String == kept.date && (row["source"] as? String ?? "").hasPrefix("browser:")
        }
        guard rows.count != before else { return }
        rawState["accountSnapshots"] = rows
        do {
            try persist(reason: persistReason)
            rebuildItems()
            notify()
        } catch {
            reloadFromDiskAfterFailure()
        }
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
    /// newer number (or, with the same count, wind its time and plays back) without anyone noticing. nil when safe.
    func newerActive(than pending: AccountSnapshotRecord, in rows: [[String: Any]]) -> AccountSnapshotRecord? {
        guard let row = rows.first(where: {
            $0["accountId"] as? String == pending.accountId && $0["date"] as? String == pending.date
                && ($0["status"] as? String ?? "active") == AccountSnapshotStatus.active.rawValue
        }), let live = AccountSnapshotRecord(dict: row) else { return nil }
        guard let liveAt = Self.snapshotTime(live.capturedAt), let pendingAt = Self.snapshotTime(pending.capturedAt),
              liveAt > pendingAt else { return nil }
        return live
    }

    /// ISO 8601 with or without fractional seconds (both appear in stored rows). Formatters are reused: this runs
    /// over every metric row.
    nonisolated static func snapshotTime(_ iso: String) -> Date? {
        guard !iso.isEmpty else { return nil }
        return plainISO.date(from: iso) ?? fractionalISO.date(from: iso)
    }

    // ISO8601DateFormatter is safe to share across threads.
    nonisolated(unsafe) private static let plainISO = ISO8601DateFormatter()
    nonisolated(unsafe) private static let fractionalISO: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter
    }()
}
