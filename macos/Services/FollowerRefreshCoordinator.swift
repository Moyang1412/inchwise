import Foundation

@MainActor
final class FollowerRefreshCoordinator {
    enum Outcome: Equatable {
        case updated(accounts: Int), nothingToRefresh, missingCredentials, failed(String), alreadyRunning
    }

    static let shared = FollowerRefreshCoordinator()
    static let didChange = Notification.Name("Inchwise.followerRefresh.didChange")
    // Shared with FollowerStatusItemController without instantiating the status item.
    private static let storeDidChange = Notification.Name("Inchwise.followerStatusItem.storeDidChange")

    private(set) var isRunning = false
    private let transport: IntegrationHTTP.Transport
    private let credentials: IntegrationCredentials?

    init(transport: @escaping IntegrationHTTP.Transport = IntegrationHTTP.production,
         credentials: IntegrationCredentials? = nil) {
        self.transport = transport
        self.credentials = credentials
    }

    static func binding(for account: AccountRecord, in store: WorkspaceStore) -> String? {
        binding(for: account, bindings: store.rawState["platformBindings"] as? [String: [String: String]] ?? [:])
    }

    /// The same, from bindings already read (for many accounts at once).
    static func binding(for account: AccountRecord, bindings: [String: [String: String]]) -> String? {
        if let bound = bindings[account.id], bound["platform"] == account.platform { return bound["id"] }
        return nil
    }

    /// A bound account with no saved avatar gets one extra profile request (at most once per 30 days), so photos
    /// show up without waiting for tomorrow's refresh. Accounts bound before avatars were saved need exactly this.
    nonisolated(unsafe) static var avatarBackfillDefaults: UserDefaults = .standard
    static let avatarBackfillInterval: TimeInterval = 30 * 86_400
    /// Bump when where-photos-come-from changes, so accounts that came up empty get one fresh try.
    static let avatarBackfillGeneration = 4

    private static func avatarBackfillKey(_ account: AccountRecord, store: WorkspaceStore) -> String {
        "CutLoom.avatarBackfill.v\(avatarBackfillGeneration).\(store.snapshot.stateID).\(account.id)"
    }

    static func needsAvatarBackfill(_ account: AccountRecord, store: WorkspaceStore, now: Date = Date()) -> Bool {
        guard store.avatarFileURL(accountID: account.id) == nil else { return false }
        let last = avatarBackfillDefaults.object(forKey: avatarBackfillKey(account, store: store)) as? Date
        return last.map { now.timeIntervalSince($0) >= avatarBackfillInterval } ?? true
    }

    private func accountsToRefresh(store: WorkspaceStore, manual: Bool, day: String) -> [AccountRecord] {
        let attempts = store.rawState["followerAttemptDays"] as? [String: String] ?? [:]
        return store.accounts.filter { account in
            guard account.enabled, Self.binding(for: account, in: store) != nil else { return false }
            // WeChat Channels public API returns placeholder 0 on most accounts; once real followers arrive from the
            // signed-in browser helper (or today's manual entry), avoid wasting TikHub quota or raising bogus errors.
            if account.platform == "视频号" {
                let active = store.accountSnapshotIndex.activeByAccount[account.id] ?? []
                if active.contains(where: { $0.followers > 0 && ($0.source.hasPrefix("browser:") || $0.date == day) }) {
                    return false
                }
            }
            return manual || attempts[account.id] != day
        }
    }

    /// How many requests a refresh would send — one per account, which is what 「刷新粉丝（N 次额度）」 says.
    func refreshCount(store: WorkspaceStore, manual: Bool) -> Int {
        accountsToRefresh(store: store, manual: manual, day: FollowerAPI.day()).count
    }

    func hasAccountsToRefresh(store: WorkspaceStore, manual: Bool) -> Bool {
        !accountsToRefresh(store: store, manual: manual, day: FollowerAPI.day()).isEmpty
    }

    func refresh(store: WorkspaceStore, manual: Bool) async -> Outcome {
        await refresh(store: store, manual: manual) { _ in }
    }

    func refresh(store: WorkspaceStore, manual: Bool,
                 onReport: (AccountRefreshReport<Int>) -> Void) async -> Outcome {
        let day = FollowerAPI.day()
        return await run(accounts: accountsToRefresh(store: store, manual: manual, day: day), store: store, day: day, onReport: onReport)
    }

    func accountsNeedingAvatar(store: WorkspaceStore, now: Date = Date()) -> [AccountRecord] {
        store.accounts.filter { $0.enabled && Self.binding(for: $0, in: store) != nil && Self.needsAvatarBackfill($0, store: store, now: now) }
    }

    /// Launch-time: one profile request per bound account that has no photo yet (≤ once per 30 days each). The
    /// follower count from that same response is recorded too, so the request isn't wasted.
    func backfillAvatars(store: WorkspaceStore) async -> Outcome {
        await run(accounts: accountsNeedingAvatar(store: store), store: store, day: FollowerAPI.day()) { _ in }
    }

    private func run(accounts: [AccountRecord], store: WorkspaceStore, day: String,
                     onReport: (AccountRefreshReport<Int>) -> Void) async -> Outcome {
        guard !isRunning else { return .alreadyRunning }
        guard !accounts.isEmpty else { return .nothingToRefresh }

        isRunning = true
        let notifications = NotificationCenter.default
        notifications.post(name: Self.didChange, object: self)
        defer {
            isRunning = false
            notifications.post(name: Self.didChange, object: self)
        }

        do {
            try Task.checkCancellation()
            let key = try (credentials ?? store.integrationCredentials).credential(for: .tikHub)
            // Only once a request can actually go out does this count as the account's avatar attempt.
            for account in accounts where store.avatarFileURL(accountID: account.id) == nil {
                Self.avatarBackfillDefaults.set(Date(), forKey: Self.avatarBackfillKey(account, store: store))
            }
            let stateID = store.snapshot.stateID
            let byID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var avatars: [String: (boundID: String, url: URL)] = [:]
            let report = try await IntegrationLimits.$deadline.withValue(.now + .seconds(IntegrationLimits.followerBatch)) {
                try await AccountRefreshReport<Int>.collect(accounts.map(\.id)) { accountID in
                    guard let account = byID[accountID], let id = Self.binding(for: account, in: store) else {
                        throw IntegrationError.message("账号绑定已变化")
                    }
                    let profile = try await FollowerAPI.request(.profile, platform: account.platform, value: id,
                                                                key: key, transport: transport)
                    try Task.checkCancellation()
                    guard store.snapshot.stateID == stateID,
                          let current = store.account(byID: accountID), current.platform == account.platform,
                          Self.binding(for: current, in: store) == id else {
                        throw IntegrationError.message("账号绑定已变化")
                    }
                    if let avatar = Self.profileAvatar(profile, platform: account.platform, id: id) {
                        avatars[accountID] = (id, avatar)
                    } else if store.avatarFileURL(accountID: accountID) == nil {
                        // B站's counts route has no photo: one card request, only while this account has none.
                        if account.platform == "B站",
                           let card = try? await FollowerAPI.bilibiliAvatar(uid: id, key: key, transport: transport) {
                            avatars[accountID] = (id, card)
                        } else {
                            let keys = FollowerAPI.imageKeyPaths(profile).prefix(12).joined(separator: ",")
                            store.logAvatarIssue(accountID: accountID, platform: account.platform, reason: "no_avatar_field",
                                                 detail: keys.isEmpty ? "(no image-like keys)" : keys)
                        }
                    }
                    return try FollowerAPI.followers(profile, platform: account.platform)
                }
            }
            guard store.snapshot.stateID == stateID else { return .failed("工作区已更换，未写入本次结果。") }
            try store.commitFollowerRefresh(report, day: day)
            for (accountID, avatar) in avatars {
                guard let current = store.account(byID: accountID), current.platform == byID[accountID]?.platform,
                      Self.binding(for: current, in: store) == avatar.boundID else { continue }
                store.recordAvatar(accountID: accountID, remoteURL: avatar.url)
            }
            onReport(report)
            guard !report.succeeded.isEmpty else { return .failed(Self.summary(for: report)) }
            notifications.post(name: Self.storeDidChange, object: nil)
            return .updated(accounts: report.succeeded.count)
        } catch IntegrationError.missingKey(.tikHub) {
            return .missingCredentials
        } catch is CancellationError {
            return .failed("已取消，未写入本次结果。")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func profileAvatar(_ profile: FollowerAPI.Row, platform: String, id: String) -> URL? {
        if let candidate = FollowerAPI.accountCandidates(profile, platform: platform).first(where: { $0.id == id }),
           let avatar = candidate.avatarURL { return avatar }
        return FollowerAPI.avatar(profile) ?? FollowerAPI.rows(profile).lazy.compactMap(FollowerAPI.avatar).first
    }

    static func summary(for report: AccountRefreshReport<Int>) -> String {
        var summary = ["已更新 \(report.succeeded.count) 个账号"]
        if !report.failed.isEmpty { summary.append("\(report.failed.count) 个失败") }
        if !report.skippedByDeadline.isEmpty { summary.append("\(report.skippedByDeadline.count) 个超时未完成，可稍后重试") }
        if !report.skippedOffline.isEmpty { summary.append("网络不可用，跳过 \(report.skippedOffline.count) 个") }
        if let message = report.stoppedMessage { summary.append(message) }
        return summary.joined(separator: "，")
    }
}
