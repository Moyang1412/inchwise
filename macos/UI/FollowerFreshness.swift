import Foundation

/// When each follower count was last fetched, said the way a person would: 「9:32」 today, 「昨天 21:04」, 「11月18日」.
/// The counts come from one TikHub request per account (once a day on its own, or on 「刷新粉丝」), so the time tells
/// how fresh a number is rather than implying it is live.
@MainActor
enum FollowerFreshness {
    /// The latest active snapshot's capture time per account — one pass over the snapshots, cached per store revision
    /// so every card and row on 今天 reads it for free.
    private static var cache: (store: ObjectIdentifier, revision: Int, count: Int, latest: [String: Date])?

    static func lastCaptured(accountID: String, in store: WorkspaceStore) -> Date? {
        let key = ObjectIdentifier(store)
        if let cache, cache.store == key, cache.revision == store.snapshot.revision, cache.count == store.accountSnapshots.count {
            return cache.latest[accountID]
        }
        var newest: [String: String] = [:]
        for snapshot in store.accountSnapshots where snapshot.statusEnum == .active && !snapshot.capturedAt.isEmpty {
            if let current = newest[snapshot.accountId], current >= snapshot.capturedAt { continue }
            newest[snapshot.accountId] = snapshot.capturedAt
        }
        let iso = ISO8601DateFormatter()
        let latest = newest.compactMapValues { iso.date(from: $0) }
        cache = (key, store.snapshot.revision, store.accountSnapshots.count, latest)
        return latest[accountID]
    }

    /// The most recent capture among several accounts (a platform, or all of them).
    static func lastCaptured(accountIDs: [String], in store: WorkspaceStore) -> Date? {
        accountIDs.compactMap { lastCaptured(accountID: $0, in: store) }.max()
    }

    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = DateFormatter()
        time.locale = Locale(identifier: "zh_CN")
        time.dateFormat = "H:mm"
        if calendar.isDate(date, inSameDayAs: now) { return time.string(from: date) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 " + time.string(from: date)
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "zh_CN")
        day.dateFormat = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return day.string(from: date)
    }
}
