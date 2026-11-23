import AppKit

/// 每天自动刷新: once a day, at a time set in 设置 › 通用, the follower count of every bound account and their
/// works, while 积微 runs (window open or only in the menu bar). A day it was closed or asleep at that time catches
/// up as soon as it runs again. Only the main workspace refreshes on its own; a `--root` one never does.
@MainActor
final class DailyRefreshScheduler {
    struct Settings: Equatable {
        var enabled = true
        /// Minutes after midnight, local time.
        var minuteOfDay = 9 * 60
        var includeWorks = true
        /// 对标账号 too, once a day (two requests each).
        var includeBenchmarks = true
    }

    /// What happened on a day: written after each try, read to decide the next one and shown in 设置.
    struct DayRecord: Equatable {
        var day: String
        var attempts: Int
        var lastAttempt: Date
        var followersDone: Bool
        var worksDone: Bool
        var benchmarksDone = false
        /// The last try left something undone (offline, no key, TikHub error): the next one waits an hour.
        var failed: Bool
        var note: String
    }

    enum Decision: Equatable { case wait, refresh(followers: Bool, works: Bool) }

    /// Tries a day may take: a failure (offline, no key yet, TikHub down) retries an hour later, at most this many times.
    static let maxAttempts = 3
    static let retryInterval: TimeInterval = 3600

    private static let enabledKey = "CutLoom.dailyRefresh.enabled"
    private static let minuteKey = "CutLoom.dailyRefresh.minuteOfDay"
    private static let worksKey = "CutLoom.dailyRefresh.includeWorks"
    private static let benchmarksKey = "CutLoom.dailyRefresh.includeBenchmarks"
    private static let recordKey = "CutLoom.dailyRefresh.record"

    static func settings(in defaults: UserDefaults) -> Settings {
        var settings = Settings()
        if defaults.object(forKey: enabledKey) != nil { settings.enabled = defaults.bool(forKey: enabledKey) }
        if let minute = defaults.object(forKey: minuteKey) as? Int, (0..<1440).contains(minute) { settings.minuteOfDay = minute }
        if defaults.object(forKey: worksKey) != nil { settings.includeWorks = defaults.bool(forKey: worksKey) }
        if defaults.object(forKey: benchmarksKey) != nil { settings.includeBenchmarks = defaults.bool(forKey: benchmarksKey) }
        return settings
    }

    static func save(_ settings: Settings, in defaults: UserDefaults) {
        defaults.set(settings.enabled, forKey: enabledKey)
        defaults.set(min(max(settings.minuteOfDay, 0), 1439), forKey: minuteKey)
        defaults.set(settings.includeWorks, forKey: worksKey)
        defaults.set(settings.includeBenchmarks, forKey: benchmarksKey)
    }

    static func record(in defaults: UserDefaults) -> DayRecord? {
        guard let row = defaults.dictionary(forKey: recordKey), let day = row["day"] as? String,
              let lastAttempt = row["lastAttempt"] as? Date else { return nil }
        return DayRecord(day: day, attempts: row["attempts"] as? Int ?? 0, lastAttempt: lastAttempt,
                         followersDone: row["followersDone"] as? Bool ?? false, worksDone: row["worksDone"] as? Bool ?? false,
                         benchmarksDone: row["benchmarksDone"] as? Bool ?? false,
                         failed: row["failed"] as? Bool ?? false, note: row["note"] as? String ?? "")
    }

    private static func store(_ record: DayRecord, in defaults: UserDefaults) {
        defaults.set(["day": record.day, "attempts": record.attempts, "lastAttempt": record.lastAttempt,
                      "followersDone": record.followersDone, "worksDone": record.worksDone, "benchmarksDone": record.benchmarksDone,
                      "failed": record.failed, "note": record.note],
                     forKey: recordKey)
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// That wall-clock time on the given day (midnight plus minutes would be an hour off on a DST day).
    static func date(atMinute minuteOfDay: Int, on day: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: day) ?? day
    }

    static func timeText(_ minuteOfDay: Int) -> String {
        String(format: "%02d:%02d", minuteOfDay / 60, minuteOfDay % 60)
    }

    /// The whole rule, without a clock or a network: refresh once the day's time has come, whatever is still undone
    /// today, until it's done or the day's tries are used up. `followersPending`: an account not yet tried today
    /// (added or bound after the day's run). Something newly asked for (works turned on, a new account) goes right
    /// away; only a failure waits an hour.
    static func decide(settings: Settings, now: Date, today: String, record: DayRecord?, followersPending: Bool,
                       benchmarksPending: Bool = false) -> Decision {
        guard settings.enabled, minuteOfDay(now) >= settings.minuteOfDay else { return .wait }
        guard let record, record.day == today else { return .refresh(followers: true, works: settings.includeWorks) }
        let followers = !record.followersDone || followersPending
        let works = settings.includeWorks && !record.worksDone
        let benchmarks = settings.includeBenchmarks && benchmarksPending
        guard followers || works || benchmarks, record.attempts < maxAttempts,
              !record.failed || now.timeIntervalSince(record.lastAttempt) >= retryInterval else { return .wait }
        return .refresh(followers: followers, works: works)
    }

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let refreshFollowers: () async -> FollowerRefreshCoordinator.Outcome
    private let refreshWorks: ([String]) async -> AccountWorksRefresher.Outcome
    private let followersPending: () -> Bool
    /// 对标账号: nil when there are none.
    private let refreshBenchmarks: () async -> String?
    private let isEligible: () -> Bool
    private var activity: NSBackgroundActivityScheduler?
    private var observers: [NSObjectProtocol] = []
    private(set) var isRunning = false
    static let didRun = Notification.Name("Inchwise.dailyRefresh.didRun")

    init(store: WorkspaceStore, defaults: UserDefaults = .standard,
         refreshFollowers: (() async -> FollowerRefreshCoordinator.Outcome)? = nil,
         refreshWorks: (([String]) async -> AccountWorksRefresher.Outcome)? = nil,
         followersPending: (() -> Bool)? = nil, refreshBenchmarks: (() async -> String?)? = nil,
         isEligible: (() -> Bool)? = nil) {
        self.store = store
        self.defaults = defaults
        // Only the main workspace (its key lives in the Keychain) refreshes on its own; a `--root` copy never spends quota.
        self.isEligible = isEligible ?? { store.integrationCredentials.usesKeychain }
        self.refreshFollowers = refreshFollowers ?? { await FollowerRefreshCoordinator.shared.refresh(store: store, manual: false) }
        self.refreshWorks = refreshWorks ?? { await AccountWorksRefresher.run(store: store, accountIDs: $0) }
        self.followersPending = followersPending ?? { FollowerRefreshCoordinator.shared.hasAccountsToRefresh(store: store, manual: false) }
        self.refreshBenchmarks = refreshBenchmarks ?? {
            store.benchmarkAccounts().isEmpty ? nil : await BenchmarkRefresher.refresh(store: store).summary
        }
    }

    /// Starts the checks: one shortly after launch, one after each wake from sleep, and one every quarter hour (the
    /// system may group them with other work, so the refresh lands within minutes of the set time).
    func start() {
        guard isEligible(), activity == nil else { return }
        let scheduler = NSBackgroundActivityScheduler(identifier: "local.cutloom.native.daily-refresh")
        scheduler.repeats = true
        scheduler.interval = 15 * 60
        scheduler.tolerance = 5 * 60
        scheduler.qualityOfService = .utility
        scheduler.schedule { [weak self] completion in
            Task { @MainActor in
                await self?.tick()
                completion(.finished)
            }
        }
        activity = scheduler
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // The network comes back a little after the lid opens.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                await self?.tick()
            }
        })
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            await self?.tick()
        }
    }

    func stop() {
        activity?.invalidate()
        activity = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
    }

    /// One check: refreshes if it's time, and records what came of it. Returns what it decided.
    @discardableResult
    func tick(now: Date = Date()) async -> Decision {
        guard isEligible(), !isRunning else { return .wait }
        let today = FollowerAPI.day(now)
        let previous = Self.record(in: defaults).flatMap { $0.day == today ? $0 : nil }
        let settings = Self.settings(in: defaults)
        let benchmarksPending = previous.map { settings.includeBenchmarks && !$0.benchmarksDone && !store.benchmarkAccounts().isEmpty } ?? false
        let decision = Self.decide(settings: settings, now: now, today: today, record: previous,
                                   followersPending: previous != nil && followersPending(), benchmarksPending: benchmarksPending)
        guard case .refresh(let followers, let works) = decision else { return decision }
        isRunning = true
        defer { isRunning = false }
        var record = previous ?? DayRecord(day: today, attempts: 0, lastAttempt: now, followersDone: false, worksDone: false,
                                           failed: false, note: "")
        record.attempts += 1
        record.lastAttempt = now
        record.failed = false
        Self.store(record, in: defaults)

        var notes: [String] = []
        var followersFailed = false
        if followers {
            switch await refreshFollowers() {
            case .updated(let accounts):
                record.followersDone = true
                notes.append("粉丝：已更新 \(accounts) 个账号")
            case .nothingToRefresh:
                record.followersDone = true
                notes.append("粉丝：今天已取过")
            case .alreadyRunning:
                record.failed = true
                notes.append("粉丝：正在别处刷新，稍后再试")
            case .missingCredentials:
                // Retried like any failure, so a key added later today still gets today's refresh.
                followersFailed = true
                notes.append("粉丝：缺少 TikHub 密钥")
            case .failed(let message):
                followersFailed = true
                notes.append("粉丝：\(message)")
            }
            // Some accounts skipped (offline, out of time) are still untried today: try them again later.
            if followersFailed || (record.followersDone && followersPending()) { record.failed = true }
        }
        // Offline or no key: the works pages would fail the same way, so they wait for the next try.
        if works, !followersFailed {
            let ids = store.accounts.filter { $0.enabled && FollowerRefreshCoordinator.binding(for: $0, in: store) != nil }.map(\.id)
            if ids.isEmpty {
                record.worksDone = true
            } else {
                let outcome = await refreshWorks(ids)
                notes.append("作品：" + outcome.summary)
                // Done once any account's works came in: retrying a partial result would spend quota on the ones
                // that did. Nothing in (offline, busy, every account failed) tries again later.
                record.worksDone = outcome.settled
                if !outcome.settled { record.failed = true }
            }
        }
        // 对标账号 ride along with the day's first good refresh: one try a day, never retried (each costs quota).
        if settings.includeBenchmarks, !record.benchmarksDone, !followersFailed, !store.benchmarkAccounts().isEmpty {
            record.benchmarksDone = true
            if let summary = await refreshBenchmarks() { notes.append("对标：" + summary) }
        }
        // A try for 对标账号 alone keeps what the day's earlier run said about followers and works.
        if !followers, !works, let earlier = previous?.note, !earlier.isEmpty { notes.insert(earlier, at: 0) }
        record.note = notes.joined(separator: "；")
        Self.store(record, in: defaults)
        NotificationCenter.default.post(name: Self.didRun, object: self)
        return decision
    }

    /// For the 刷新粉丝 tooltip: when it happens on its own.
    static func scheduleHint(defaults: UserDefaults = .standard) -> String {
        let settings = settings(in: defaults)
        return settings.enabled ? "平时每天 \(timeText(settings.minuteOfDay)) 会自动取一次（可在 设置 › 通用 改）。" : "每天自动刷新已关闭（设置 › 通用）。"
    }

    /// For 设置: when the next refresh is due, or what today's did.
    static func statusText(settings: Settings, record: DayRecord?, now: Date = Date()) -> String {
        guard settings.enabled else { return "已关闭，只在你点「刷新」时更新。" }
        let time = timeText(settings.minuteOfDay)
        let today = FollowerAPI.day(now)
        if let record, record.day == today, !record.note.isEmpty {
            return "今天 \(timeText(minuteOfDay(record.lastAttempt))) 自动刷新：\(record.note)"
        }
        return minuteOfDay(now) >= settings.minuteOfDay ? "今天 \(time) 的刷新还没做，积微运行时会马上补上。" : "下次：今天 \(time)。"
    }
}
