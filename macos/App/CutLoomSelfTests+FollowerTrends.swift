import Foundation

extension AppDelegate {
    @MainActor
    static func checkFollowerTrends(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        let first = AccountRecord(id: "trend-first", brand: "墨点实验室", platform: "B站", displayName: "墨点实验室")
        let second = AccountRecord(id: "trend-second", brand: "莫扬", platform: "B站", displayName: "莫扬")
        let third = AccountRecord(id: "trend-third", brand: "墨点实验室", platform: "抖音", displayName: "墨点实验室")
        let disabled = AccountRecord(id: "trend-disabled", brand: "莫扬", platform: "B站", displayName: "停用账号", enabled: false)
        let end = "2026-11-19"
        let records: [AccountSnapshotRecord] = [
            followerTrendRecord(first.id, "2026-08-21", 30), followerTrendRecord(second.id, "2026-08-21", 10),
            followerTrendRecord(first.id, "2026-10-20", 60), followerTrendRecord(second.id, "2026-10-20", 15),
            followerTrendRecord(first.id, "2026-11-12", 80), followerTrendRecord(second.id, "2026-11-12", 20),
            followerTrendRecord(first.id, "2026-11-13", 90), followerTrendRecord(second.id, "2026-11-13", 22),
            followerTrendRecord(first.id, "2026-11-14", 100), followerTrendRecord(second.id, "2026-11-14", 25),
            followerTrendRecord(second.id, "2026-11-14", 900, status: .rejected),
            followerTrendRecord(first.id, "2026-11-15", 104), followerTrendRecord(second.id, "2026-11-15", 900, status: .pending),
            followerTrendRecord(first.id, "2026-11-16", 110), followerTrendRecord(second.id, "2026-11-16", 28),
            followerTrendRecord(first.id, "2026-11-17", 108), followerTrendRecord(second.id, "2026-11-17", 27),
            followerTrendRecord(first.id, "2026-11-18", 115), followerTrendRecord(second.id, "2026-11-18", 29),
            followerTrendRecord(first.id, end, 117), followerTrendRecord(second.id, end, 29),
            followerTrendRecord(third.id, "2026-11-18", 0), followerTrendRecord(third.id, end, 3),
            followerTrendRecord(disabled.id, end, 9_000), followerTrendRecord(first.id, "2026-11-20", 1_000),
        ]
        do {
            store.rawState["accounts"] = [first, second, third, disabled].map { $0.toDict() }
            store.rawState["accountSnapshots"] = records.map { $0.toDict() }
            try store.persist(reason: "follower_trends_fixture")
            store.rebuildAccountsAndSnapshots()
            let revision = store.snapshot.revision
            let hash = store.snapshot.hash
            let stateBytes = try Data(contentsOf: store.stateURL)

            let week = store.followerTrend(platform: "B站", days: 7, endingOn: end)
            guard week.points.map(\.date) == (13...19).map({ "2026-11-\($0)" }),
                  week.points.map(\.followers) == [112, 125, nil, 138, 135, 144, 146],
                  week.points[2].missingAccountNames == ["莫扬"],
                  week.dailyDeltas == [12, 13, nil, nil, -3, 9, 2],
                  week.latestFollowers == 146, week.latestDate == end,
                  week.todayDelta == 2, week.periodDelta == 46 else {
                return "follower-trends: platform aggregation, gap or daily deltas"
            }
            guard Set(week.perAccount.map(\.account.id)) == [first.id, second.id],
                  let firstTrend = week.perAccount.first(where: { $0.account.id == first.id }),
                  let secondTrend = week.perAccount.first(where: { $0.account.id == second.id }),
                  firstTrend.points[2].followers == 104, secondTrend.points[2].followers == nil,
                  firstTrend.todayDelta == 2, secondTrend.todayDelta == 0,
                  firstTrend.periodDelta == 37, secondTrend.periodDelta == 9 else {
                return "follower-trends: per-account series or inactive records"
            }
            let single = store.followerTrend(accountID: second.id, days: 7, endingOn: end)
            let all = store.followerTrend(days: 7, endingOn: end)
            let incomplete = store.followerTrend(platform: "B站", days: 7, endingOn: "2026-11-15")
            guard single.points.map(\.followers) == secondTrend.points.map(\.followers),
                  single.dailyDeltas == secondTrend.dailyDeltas,
                  all.latestFollowers == 149, all.todayDelta == 5,
                  store.followerTrend(platform: "抖音", days: 7, endingOn: "2026-11-18").latestFollowers == 0,
                  !store.followerTrend(platform: "YouTube", days: 7, endingOn: end).hasData,
                  incomplete.latestDate == "2026-11-14", incomplete.latestFollowers == 125,
                  incomplete.todayDelta == nil, incomplete.periodDelta == nil else {
                return "follower-trends: single account, all platforms or stale totals"
            }

            let month = store.followerTrend(platform: "B站", days: 30, endingOn: end)
            let quarter = store.followerTrend(platform: "B站", days: 90, endingOn: end)
            guard month.points.count == 30, month.points.first?.date == "2026-10-21", month.periodDelta == 71,
                  quarter.points.count == 90, quarter.points.first?.date == "2026-08-22", quarter.periodDelta == 106,
                  month.points.suffix(7).map(\.followers) == week.points.map(\.followers),
                  quarter.dailyDeltas.suffix(7).elementsEqual(week.dailyDeltas),
                  store.snapshot.revision == revision, store.snapshot.hash == hash,
                  try Data(contentsOf: store.stateURL) == stateBytes else {
                return "follower-trends: interval switching or read-only query"
            }
            guard case .success = store.recordAccountSnapshot(accountId: second.id, date: end, followers: 32, source: "manual"),
                  store.snapshot.revision == revision + 1 else {
                return "follower-trends: failed to update revision fixture"
            }
            let refreshed = store.followerTrend(platform: "B站", days: 7, endingOn: end)
            guard refreshed.latestFollowers == 149, refreshed.todayDelta == 5 else {
                return "follower-trends: cache did not refresh after a saved revision"
            }
        } catch {
            return "follower-trends: \(error.localizedDescription)"
        }
        print("follower-trends: PASS (gaps, totals, intervals, deltas, read-only and cache refresh)")
        return checkFollowerTrendsPerformance(root: root.appendingPathComponent("performance"))
    }

    private static func followerTrendRecord(_ accountID: String, _ date: String, _ followers: Int,
                                            status: AccountSnapshotStatus = .active) -> AccountSnapshotRecord {
        AccountSnapshotRecord(id: "\(accountID)-\(date)-\(status.rawValue)", accountId: accountID, date: date,
                              followers: followers, source: "fixture", capturedAt: "\(date)T12:00:00Z",
                              status: status.rawValue)
    }

    @MainActor
    private static func checkFollowerTrendsPerformance(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        let calendar = Calendar(identifier: .gregorian)
        let end = calendar.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 12))!
        let dates = (0..<100).map { FollowerAPI.day(calendar.date(byAdding: .day, value: $0 - 99, to: end)!) }
        let accounts = (0..<50).map {
            AccountRecord(id: "trend-bulk-\($0)", brand: "自测", platform: "B站", displayName: "自测 \($0)")
        }
        store.accounts = accounts
        store.accountSnapshots = accounts.enumerated().flatMap { accountIndex, account in
            dates.enumerated().map { dayIndex, date in
                followerTrendRecord(account.id, date, accountIndex + dayIndex)
            }
        }
        let endingOn = FollowerAPI.day(end)
        let start = DispatchTime.now().uptimeNanoseconds
        let cold = store.followerTrend(platform: "B站", days: 90, endingOn: endingOn)
        let cachedStart = DispatchTime.now().uptimeNanoseconds
        let cached = store.followerTrend(platform: "B站", days: 90, endingOn: endingOn)
        let stop = DispatchTime.now().uptimeNanoseconds
        let coldMS = Double(cachedStart - start) / 1_000_000
        let cachedMS = Double(stop - cachedStart) / 1_000_000
        guard store.accountSnapshots.count == 5_000, cold.perAccount.count == 50,
              cold.points.first?.followers == 1_725, cold.latestFollowers == 6_175,
              cold.periodDelta == 4_500, cold.todayDelta == 50,
              cached.latestFollowers == cold.latestFollowers, cached.periodDelta == cold.periodDelta else {
            return "follower-trends-5000: fixture aggregation or cached results"
        }
        guard coldMS < 10, cachedMS < 10 else {
            return String(format: "follower-trends-5000: %.2f ms cold, %.2f ms cached (budget <10 ms)", coldMS, cachedMS)
        }
        print(String(format: "follower-trends-5000: PASS (%.2f ms cold, %.2f ms cached)", coldMS, cachedMS))
        return nil
    }
}
