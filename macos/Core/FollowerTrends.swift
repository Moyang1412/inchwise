import Foundation

struct FollowerTrendPoint: Equatable {
    let date: String
    let followers: Int?
    let missingAccountNames: [String]
}

struct FollowerAccountTrend: Equatable {
    let account: AccountRecord
    let trend: FollowerTrend

    var points: [FollowerTrendPoint] { trend.points }
    var dailyDeltas: [Int?] { trend.dailyDeltas }
    var latestFollowers: Int? { trend.latestFollowers }
    var latestDate: String? { trend.latestDate }
    var todayDelta: Int? { trend.todayDelta }
    var periodDelta: Int? { trend.periodDelta }
    var hasData: Bool { trend.hasData }
}

struct FollowerTrend: Equatable {
    let points: [FollowerTrendPoint]
    let dailyDeltas: [Int?]
    let perAccount: [FollowerAccountTrend]
    let latestFollowers: Int?
    let latestDate: String?
    let periodDelta: Int?

    var todayDelta: Int? { dailyDeltas.last ?? nil }
    var hasData: Bool { latestFollowers != nil || perAccount.contains(where: \.hasData) }
}

extension FollowerTrend {
    /// Where followers stand now: each account's newest count added up — the same total 账号 shows. `latestFollowers`
    /// is the last day every account has a count (what deltas and the chart need), which lags whenever one account
    /// hasn't been fetched today; this doesn't. Falls back to `latestFollowers` for a trend without accounts.
    var currentFollowers: Int? {
        let known = perAccount.compactMap(\.latestFollowers)
        guard !known.isEmpty else { return latestFollowers }
        var total = 0
        for value in known {
            let sum = total.addingReportingOverflow(value)
            if sum.overflow { return nil }
            total = sum.partialValue
        }
        return total
    }

    /// Accounts whose newest count is from an earlier day than the newest among them — 「1 个账号还是 11月19日 的数」.
    var laggingAccounts: [FollowerAccountTrend] {
        guard let newest = perAccount.compactMap(\.latestDate).max() else { return [] }
        return perAccount.filter { ($0.latestDate ?? newest) < newest }
    }
}

@MainActor
extension WorkspaceStore {
    /// `brand` narrows it to one brand's accounts (今天's 「全部账号 ▾」); nil is every enabled account.
    func followerTrend(platform: String, days: Int, endingOn: String = FollowerAPI.day(), brand: String? = nil) -> FollowerTrend {
        followerTrend(scope: .platform(platform), days: days, endingOn: endingOn, brand: brand)
    }

    func followerTrend(accountID: String, days: Int, endingOn: String = FollowerAPI.day()) -> FollowerTrend {
        followerTrend(scope: .account(accountID), days: days, endingOn: endingOn)
    }

    func followerTrend(days: Int, endingOn: String = FollowerAPI.day(), brand: String? = nil) -> FollowerTrend {
        followerTrend(scope: .all, days: days, endingOn: endingOn, brand: brand)
    }

    private static let followerTrendCaches = NSMapTable<WorkspaceStore, FollowerTrendCache>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )

    private func followerTrend(scope: FollowerTrendCache.Scope, days: Int, endingOn: String, brand: String? = nil) -> FollowerTrend {
        let cache: FollowerTrendCache
        if let existing = Self.followerTrendCaches.object(forKey: self), existing.matches(self) {
            cache = existing
        } else {
            cache = FollowerTrendCache(store: self)
            Self.followerTrendCaches.setObject(cache, forKey: self)
        }
        return cache.trend(scope: scope, days: days, endingOn: endingOn, brand: brand)
    }
}

@MainActor
private final class FollowerTrendCache {
    enum Scope: Hashable {
        case all, platform(String), account(String)
    }

    private struct Query: Hashable {
        let scope: Scope
        let days: Int
        let endingOn: String
        let brand: String?
    }

    private let revision: Int
    private let hash: String
    private let accounts: [AccountRecord]
    private let snapshots: [AccountSnapshotRecord]
    private let enabledAccounts: [AccountRecord]
    private let snapshotsByAccount: [String: [String: AccountSnapshotRecord]]
    private var results: [Query: FollowerTrend] = [:]

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    init(store: WorkspaceStore) {
        revision = store.snapshot.revision
        hash = store.snapshot.hash
        accounts = store.accounts
        snapshots = store.accountSnapshots
        enabledAccounts = accounts.filter(\.enabled)
        let enabledIDs = Set(enabledAccounts.map(\.id))
        var index: [String: [String: AccountSnapshotRecord]] = [:]
        for snapshot in snapshots where snapshot.status == AccountSnapshotStatus.active.rawValue && enabledIDs.contains(snapshot.accountId) {
            if let previous = index[snapshot.accountId]?[snapshot.date],
               (previous.capturedAt, previous.id) >= (snapshot.capturedAt, snapshot.id) { continue }
            index[snapshot.accountId, default: [:]][snapshot.date] = snapshot
        }
        snapshotsByAccount = index
    }

    func matches(_ store: WorkspaceStore) -> Bool {
        revision == store.snapshot.revision && hash == store.snapshot.hash
            && sharesElements(accounts, store.accounts) && sharesElements(snapshots, store.accountSnapshots)
    }

    private func sharesElements<Element>(_ cached: [Element], _ current: [Element]) -> Bool {
        // Retaining the old arrays lets copy-on-write distinguish an in-memory update without a full scan.
        cached.withUnsafeBufferPointer { old in
            current.withUnsafeBufferPointer { new in old.count == new.count && old.baseAddress == new.baseAddress }
        }
    }

    func trend(scope: Scope, days: Int, endingOn: String, brand: String? = nil) -> FollowerTrend {
        let query = Query(scope: scope, days: days, endingOn: endingOn, brand: brand)
        if let existing = results[query] { return existing }
        let dates = Self.dates(days: days, endingOn: endingOn)
        guard !dates.isEmpty else { return makeTrend(points: [], latest: nil) }
        var accounts: [AccountRecord]
        switch scope {
        case .all: accounts = enabledAccounts
        case .platform(let platform): accounts = enabledAccounts.filter { $0.platform == platform }
        case .account(let id): accounts = enabledAccounts.filter { $0.id == id }
        }
        if let brand { accounts = accounts.filter { $0.brand == brand } }

        let accountTrends = accounts.map { account in
            let snapshots = snapshotsByAccount[account.id] ?? [:]
            let latest = snapshots.values.lazy.filter { $0.date <= endingOn }.max { $0.date < $1.date }
            let points = dates.map { date in
                let followers = snapshots[date]?.followers
                return FollowerTrendPoint(date: date, followers: followers,
                                          missingAccountNames: followers == nil ? [account.displayName] : [])
            }
            let trend = makeTrend(points: points, latest: latest.map { ($0.date, $0.followers) })
            return FollowerAccountTrend(account: account, trend: trend)
        }
        let points = dates.map { aggregatePoint(on: $0, accounts: accounts) }
        let latest = points.last(where: { $0.followers != nil })
            .flatMap { point in point.followers.map { (point.date, $0) } }
            ?? latestCompleteTotal(before: dates.first, accounts: accounts)
        let result = makeTrend(points: points, latest: latest, perAccount: accountTrends)
        if results.count >= 64 { results.removeAll(keepingCapacity: true) }
        results[query] = result
        return result
    }

    private static func dates(days: Int, endingOn: String) -> [String] {
        // The extra first day supplies a baseline without occupying a chart slot.
        let formatter = dayFormatter
        guard days > 0, let end = formatter.date(from: endingOn), formatter.string(from: end) == endingOn,
              let first = formatter.calendar.date(byAdding: .day, value: -days, to: end),
              formatter.calendar.component(.era, from: first) == 1 else { return [] }
        return (0...days).compactMap { offset in
            formatter.calendar.date(byAdding: .day, value: offset, to: first).map(formatter.string(from:))
        }
    }

    private func aggregatePoint(on date: String, accounts: [AccountRecord]) -> FollowerTrendPoint {
        var total: Int? = accounts.isEmpty ? nil : 0
        var missing: [String] = []
        for account in accounts {
            guard let count = snapshotsByAccount[account.id]?[date]?.followers else {
                missing.append(account.displayName)
                continue
            }
            if let subtotal = total {
                let sum = subtotal.addingReportingOverflow(count)
                total = sum.overflow ? nil : sum.partialValue
            }
        }
        return FollowerTrendPoint(date: date, followers: missing.isEmpty ? total : nil, missingAccountNames: missing)
    }

    private func latestCompleteTotal(before date: String?, accounts: [AccountRecord]) -> (String, Int)? {
        guard let date, !accounts.isEmpty else { return nil }
        let dateSets = accounts.map { snapshotsByAccount[$0.id] ?? [:] }
        guard let smallest = dateSets.min(by: { $0.count < $1.count }) else { return nil }
        for day in smallest.keys.filter({ $0 < date }).sorted(by: >) {
            if let total = aggregatePoint(on: day, accounts: accounts).followers { return (day, total) }
        }
        return nil
    }

    private func makeTrend(
        points: [FollowerTrendPoint], latest: (String, Int)?, perAccount: [FollowerAccountTrend] = []
    ) -> FollowerTrend {
        let displayedPoints = Array(points.dropFirst())
        let dailyDeltas = zip(points, displayedPoints).map { delta(from: $0.followers, to: $1.followers) }
        return FollowerTrend(points: displayedPoints, dailyDeltas: dailyDeltas, perAccount: perAccount,
                             latestFollowers: latest?.1, latestDate: latest?.0,
                             periodDelta: delta(from: points.first?.followers, to: points.last?.followers))
    }

    private func delta(from previous: Int?, to current: Int?) -> Int? {
        guard let previous, let current else { return nil }
        let difference = current.subtractingReportingOverflow(previous)
        return difference.overflow ? nil : difference.partialValue
    }
}
