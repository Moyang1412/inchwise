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
        let suites = (0..<5).map { _ in "mw-selftest-daily-refresh-\(UUID().uuidString)" }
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
                                             refreshWorks: { _ in isolatedCalls += 1; return "" })
        try expect(await isolated.tick(now: at(day: 10, 12, 0)) == .wait && isolatedCalls == 0, "isolated workspace stays offline")

        // Once a day, after the set time; a day missed catches up when 积微 next runs.
        var followerCalls = 0
        var workIDs: [[String]] = []
        let daily = DailyRefreshScheduler(store: store, defaults: try defaults(2),
                                          refreshFollowers: { followerCalls += 1; return .updated(accounts: 1) },
                                          refreshWorks: { ids in workIDs.append(ids); return "已更新 1 个账号的作品。" },
                                          isEligible: { true })
        try expect(await daily.tick(now: at(day: 10, 8, 59)) == .wait && followerCalls == 0, "nothing before the set time")
        try expect(await daily.tick(now: at(day: 10, 9, 0)) == .refresh(followers: true, works: true), "refresh at the set time")
        let expected = store.accounts.filter { $0.enabled && FollowerRefreshCoordinator.binding(for: $0, in: store) != nil }.map(\.id)
        try expect(followerCalls == 1 && workIDs == [expected] && expected.contains(account.id),
                   "followers then every bound account's works (got \(workIDs))")
        try expect(await daily.tick(now: at(day: 10, 15, 0)) == .wait && followerCalls == 1, "only once a day")
        let record = DailyRefreshScheduler.record(in: try defaults(2))
        try expect(record?.followersDone == true && record?.worksDone == true && record?.note.contains("粉丝：已更新 1 个账号") == true,
                   "the day's record says what happened")
        let shown = DailyRefreshScheduler.statusText(settings: .init(), record: record, now: at(day: 10, 15, 0))
        try expect(shown.hasPrefix("今天 09:00 自动刷新"), "设置 shows today's result (got \(shown))")
        try expect(await daily.tick(now: at(day: 12, 18, 0)) == .refresh(followers: true, works: true) && followerCalls == 2,
                   "a missed day catches up")

        // Offline: works wait for followers; retries an hour apart, three tries a day at most.
        var failingCalls = 0
        var failingWorks = 0
        let failing = DailyRefreshScheduler(store: store, defaults: try defaults(3),
                                            refreshFollowers: { failingCalls += 1; return .failed("网络不可用") },
                                            refreshWorks: { _ in failingWorks += 1; return "" },
                                            isEligible: { true })
        for (hour, minute) in [(9, 5), (9, 40), (10, 5), (10, 30), (11, 6), (12, 30), (20, 0)] {
            await failing.tick(now: at(day: 10, hour, minute))
        }
        try expect(failingCalls == 3 && failingWorks == 0, "retries hourly, at most three a day, no works while offline (\(failingCalls))")
        try expect(await failing.tick(now: at(day: 11, 9, 1)) == .refresh(followers: true, works: true), "a new day starts over")

        // No key: one try, then quiet for the day. Works off: only followers. Turned off: nothing.
        var keyless = 0
        let prefs = try defaults(4)
        DailyRefreshScheduler.save(.init(enabled: true, minuteOfDay: 9 * 60, includeWorks: false), in: prefs)
        let noKey = DailyRefreshScheduler(store: store, defaults: prefs,
                                          refreshFollowers: { keyless += 1; return .missingCredentials },
                                          refreshWorks: { _ in keyless += 100; return "" }, isEligible: { true })
        try expect(await noKey.tick(now: at(day: 10, 9, 30)) == .refresh(followers: true, works: false), "works off")
        try expect(await noKey.tick(now: at(day: 10, 13, 0)) == .wait && keyless == 1, "a missing key is not retried")
        DailyRefreshScheduler.save(.init(enabled: false, minuteOfDay: 9 * 60, includeWorks: true), in: prefs)
        try expect(await noKey.tick(now: at(day: 11, 10, 0)) == .wait && keyless == 1, "turned off")
        try expect(DailyRefreshScheduler.scheduleHint(defaults: prefs).contains("已关闭"), "tooltip says it's off")
    }
}
