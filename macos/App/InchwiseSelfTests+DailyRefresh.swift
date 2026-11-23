import AppKit
import Foundation

extension AppDelegate {
    private struct DailyRefreshFailure: LocalizedError {
        let message: String
        var errorDescription: String? { "daily-refresh: \(message)" }
    }

    /// 每天自动刷新, offline: a private defaults suite, mock refreshes, a made-up clock. Never the real defaults domain,
    /// the Keychain or the network.
    @MainActor
    static func checkDailyRefresh(root: URL) throws {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do { try await runDailyRefreshChecks(root: root); result = .success(()) } catch { result = .failure(error) }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            throw DailyRefreshFailure(message: "offline fixtures did not finish")
        }
        try result.get()
    }

    @MainActor
    private static func runDailyRefreshChecks(root: URL) async throws {
        func expect(_ condition: Bool, _ message: String) throws {
            if !condition { throw DailyRefreshFailure(message: message) }
        }
        let suites = (0..<7).map { _ in "mw-selftest-daily-refresh-\(UUID().uuidString)" }
        defer { for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) } }
        func defaults(_ index: Int) throws -> UserDefaults {
            guard let suite = UserDefaults(suiteName: suites[index]) else { throw DailyRefreshFailure(message: "no defaults suite") }
            return suite
        }

        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let account = try store.createAccount(brand: "daily", platform: "抖音", displayName: "daily fixture").get()
        store.rawState["platformBindings"] = [account.id: ["id": "fixture-uid", "platform": "抖音"]]

        let calendar = Calendar.current
        func at(day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute)) ?? Date()
        }

        // Defaults: on, 09:00, works too; a saved time survives a round trip, a bad one falls back.
        let fresh = try defaults(0)
        try expect(DailyRefreshScheduler.settings(in: fresh) == .init(enabled: true, minuteOfDay: 540, includeWorks: true), "defaults")
        DailyRefreshScheduler.save(.init(enabled: true, minuteOfDay: 21 * 60 + 30, includeWorks: false), in: fresh)
        try expect(DailyRefreshScheduler.settings(in: fresh).minuteOfDay == 1290 && !DailyRefreshScheduler.settings(in: fresh).includeWorks,
                   "settings round trip")
        fresh.set(5000, forKey: "CutLoom.dailyRefresh.minuteOfDay")
        try expect(DailyRefreshScheduler.settings(in: fresh).minuteOfDay == 540, "out-of-range minute falls back to 09:00")
        try expect(AppLifetime.keepsRunning(in: fresh), "closing the window keeps 积微 running unless turned off")
        AppLifetime.setKeepsRunning(false, in: fresh)
        try expect(!AppLifetime.keepsRunning(in: fresh), "keep-running off")

        // An isolated --root workspace never refreshes on its own, whatever the clock says.
        var isolatedCalls = 0
        let isolated = DailyRefreshScheduler(store: store, defaults: try defaults(1),
                                             refreshFollowers: { isolatedCalls += 1; return .updated(accounts: 1) },
                                             refreshWorks: { _ in isolatedCalls += 1; return .init(summary: "", settled: true) })
        try expect(await isolated.tick(now: at(day: 10, 12, 0)) == .wait && isolatedCalls == 0, "isolated workspace stays offline")

        // Once a day, after the set time; a day missed catches up when 积微 next runs.
        var followerCalls = 0
        var workIDs: [[String]] = []
        var pending = false
        let daily = DailyRefreshScheduler(store: store, defaults: try defaults(2),
                                          refreshFollowers: { followerCalls += 1; pending = false; return .updated(accounts: 1) },
                                          refreshWorks: { ids in workIDs.append(ids); return .init(summary: "已刷新 1 个账号", settled: true) },
                                          followersPending: { pending }, isEligible: { true })
        try expect(await daily.tick(now: at(day: 10, 8, 59)) == .wait && followerCalls == 0, "nothing before the set time")
        try expect(await daily.tick(now: at(day: 10, 9, 0)) == .refresh(followers: true, works: true), "refresh at the set time")
        let expected = store.accounts.filter { $0.enabled && FollowerRefreshCoordinator.binding(for: $0, in: store) != nil }.map(\.id)
        try expect(followerCalls == 1 && workIDs == [expected] && expected.contains(account.id),
                   "followers then every bound account's works (got \(workIDs))")
        try expect(await daily.tick(now: at(day: 10, 9, 15)) == .wait && followerCalls == 1, "only once a day")
        let record = DailyRefreshScheduler.record(in: try defaults(2))
        try expect(record?.followersDone == true && record?.worksDone == true && record?.failed == false
                   && record?.note.contains("粉丝：已更新 1 个账号") == true, "the day's record says what happened")
        let shown = DailyRefreshScheduler.statusText(settings: .init(), record: record, now: at(day: 10, 15, 0))
        try expect(shown.hasPrefix("今天 09:00 自动刷新"), "设置 shows today's result (got \(shown))")
        // An account bound after the day's run is refreshed at the next check, not tomorrow; works aren't fetched again.
        pending = true
        try expect(await daily.tick(now: at(day: 10, 9, 20)) == .refresh(followers: true, works: false) && followerCalls == 2
                   && workIDs.count == 1, "an account added after the run")
        try expect(await daily.tick(now: at(day: 10, 15, 0)) == .wait && followerCalls == 2, "then quiet again")
        try expect(await daily.tick(now: at(day: 12, 18, 0)) == .refresh(followers: true, works: true) && followerCalls == 3,
                   "a missed day catches up")

        // Offline: works wait for followers; retries an hour apart, three tries a day at most.
        var failingCalls = 0
        var failingWorks = 0
        let failing = DailyRefreshScheduler(store: store, defaults: try defaults(3),
                                            refreshFollowers: { failingCalls += 1; return .failed("网络不可用") },
                                            refreshWorks: { _ in failingWorks += 1; return .init(summary: "", settled: true) },
                                            followersPending: { false }, isEligible: { true })
        for (hour, minute) in [(9, 5), (9, 40), (10, 5), (10, 30), (11, 6), (12, 30), (20, 0)] {
            await failing.tick(now: at(day: 10, hour, minute))
        }
        try expect(failingCalls == 3 && failingWorks == 0, "retries hourly, at most three a day, no works while offline (\(failingCalls))")
        try expect(await failing.tick(now: at(day: 11, 9, 1)) == .refresh(followers: true, works: true), "a new day starts over")

        // No key yet: retried like any failure, so a key added at lunch still gets today's refresh.
        var keyless = 0
        var hasKey = false
        let prefs = try defaults(4)
        DailyRefreshScheduler.save(.init(enabled: true, minuteOfDay: 9 * 60, includeWorks: false), in: prefs)
        let noKey = DailyRefreshScheduler(store: store, defaults: prefs,
                                          refreshFollowers: { keyless += 1; return hasKey ? .updated(accounts: 1) : .missingCredentials },
                                          refreshWorks: { _ in keyless += 100; return .init(summary: "", settled: true) },
                                          followersPending: { false }, isEligible: { true })
        try expect(await noKey.tick(now: at(day: 10, 9, 30)) == .refresh(followers: true, works: false), "works off")
        try expect(await noKey.tick(now: at(day: 10, 10, 0)) == .wait && keyless == 1, "no key: waits an hour")
        hasKey = true
        try expect(await noKey.tick(now: at(day: 10, 12, 0)) == .refresh(followers: true, works: false) && keyless == 2,
                   "a key added later the same day")
        // Works turned on after the followers ran: fetched at the next check, not an hour later.
        DailyRefreshScheduler.save(.init(enabled: true, minuteOfDay: 9 * 60, includeWorks: true), in: prefs)
        try expect(await noKey.tick(now: at(day: 10, 12, 5)) == .refresh(followers: false, works: true) && keyless == 102,
                   "works turned on later")
        DailyRefreshScheduler.save(.init(enabled: false, minuteOfDay: 9 * 60, includeWorks: true), in: prefs)
        try expect(await noKey.tick(now: at(day: 11, 10, 0)) == .wait && keyless == 102, "turned off")
        try expect(DailyRefreshScheduler.scheduleHint(defaults: prefs).contains("已关闭"), "tooltip says it's off")

        // Works that didn't come in (offline, busy, every account failed) are tried again; ones that did aren't.
        var worksTries = 0
        let works = DailyRefreshScheduler(store: store, defaults: try defaults(5),
                                          refreshFollowers: { .updated(accounts: 1) },
                                          refreshWorks: { _ in worksTries += 1; return .init(summary: "账号作品正在刷新。", settled: worksTries > 1) },
                                          followersPending: { false }, isEligible: { true })
        await works.tick(now: at(day: 10, 9, 0))
        try expect(await works.tick(now: at(day: 10, 9, 30)) == .wait, "a failed works try waits an hour")
        try expect(await works.tick(now: at(day: 10, 10, 1)) == .refresh(followers: false, works: true) && worksTries == 2,
                   "then only works are tried again")
        try expect(await works.tick(now: at(day: 10, 12, 0)) == .wait && worksTries == 2, "settled works aren't fetched again")

        // 对标账号: one try a day, also when they're added after the day's run; never without any.
        var benchmarkTries = 0
        let benchmarkPrefs = try defaults(6)
        let withBenchmarks = DailyRefreshScheduler(store: store, defaults: benchmarkPrefs,
                                                   refreshFollowers: { .updated(accounts: 1) },
                                                   refreshWorks: { _ in .init(summary: "已更新", settled: true) },
                                                   followersPending: { false },
                                                   refreshBenchmarks: { benchmarkTries += 1; return "已更新 1 个" }, isEligible: { true })
        await withBenchmarks.tick(now: at(day: 12, 9, 0))
        try expect(benchmarkTries == 0, "no benchmarks: nothing spent on them")
        let bench = try store.addBenchmark(platform: "抖音", binding: "MS4wLjABAAAA_fixture", name: "对标", url: nil)
        defer { try? store.removeBenchmark(id: bench.id) }
        try expect(await withBenchmarks.tick(now: at(day: 12, 9, 20)) == .refresh(followers: false, works: false) && benchmarkTries == 1,
                   "a benchmark added after the day's run is tried that day")
        try expect(DailyRefreshScheduler.record(in: benchmarkPrefs)?.note.contains("粉丝：") == true, "the earlier note stays")
        try expect(await withBenchmarks.tick(now: at(day: 12, 12, 0)) == .wait && benchmarkTries == 1, "and only once")

        // The picker's time is the wall-clock time even on a DST day (New York springs forward 2026-03-08).
        var newYork = Calendar(identifier: .gregorian)
        if let zone = TimeZone(identifier: "America/New_York") { newYork.timeZone = zone }
        if let springDay = newYork.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)) {
            let nine = DailyRefreshScheduler.date(atMinute: 540, on: springDay, calendar: newYork)
            try expect(DailyRefreshScheduler.minuteOfDay(nine, calendar: newYork) == 540, "DST day shows 09:00 as 09:00")
        }
    }
}
