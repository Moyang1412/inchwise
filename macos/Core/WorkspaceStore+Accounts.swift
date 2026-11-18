import Foundation

struct AccountOverviewCardMetrics: Equatable {
    let account: AccountRecord
    let latestFollowers: Int?
    let delta7dText: String
    let delta30dText: String
    let lastUpdatedDate: String?
    let lastSource: String?
    let daysSinceUpdate: Int?
    let isStaleOver7Days: Bool
    let pendingAgentCount: Int
}

struct BrandAccountBreakdown: Equatable {
    let accountId: String
    let platform: String
    let followers: Int?
    let date: String?
}

struct BrandAccountSummary: Equatable {
    let brand: String
    let totalFollowers: Int
    let enabledAccountCount: Int
    let accountsWithDataCount: Int
    let platformBreakdowns: [BrandAccountBreakdown]
    let hasDateMismatch: Bool
    let dateMismatchNotice: String
}

extension WorkspaceStore {
    // MARK: - Accounts & Account Snapshots (ACC-1..ACC-6)

    func ensurePresetAccountsIfNeeded() -> Bool {
        if rawState["accountPresetsSeeded"] as? Bool == true {
            return false
        }
        var existingRows = rawState["accounts"] as? [[String: Any]] ?? []
        let existingIDs = Set(existingRows.compactMap { $0["id"] as? String })
        let hasSeededBrandAccount = existingRows.contains {
            (($0["brand"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        }
        if !hasSeededBrandAccount {
            for preset in AccountRecord.presetAccounts where !existingIDs.contains(preset.id) {
                existingRows.append(preset.toDict())
            }
            rawState["accounts"] = existingRows
        }
        rawState["accountPresetsSeeded"] = true
        return true
    }

    func rebuildAccountsAndSnapshots() {
        let accountRows = rawState["accounts"] as? [[String: Any]] ?? []
        accounts = accountRows.map(AccountRecord.init(dict:))

        let snapshotRows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        accountSnapshots = snapshotRows.compactMap(AccountSnapshotRecord.init(dict:)).sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            if lhs.capturedAt != rhs.capturedAt { return lhs.capturedAt < rhs.capturedAt }
            return lhs.id < rhs.id
        }

        if let current = selectedAccountID, accounts.contains(where: { $0.id == current }) {
            // keep current selection
        } else {
            selectedAccountID = accounts.first(where: { $0.enabled })?.id ?? accounts.first?.id
        }
    }

    func account(byID id: String) -> AccountRecord? {
        accounts.first { $0.id == id }
    }

    @discardableResult
    func createAccount(
        brand: String,
        platform: String,
        displayName: String,
        url: String = "",
        enabled: Bool = true,
        notes: String = ""
    ) -> Result<AccountRecord, AccountInputError> {
        let cleanBrand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPlatform = platform.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDisplay = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBrand.isEmpty else { return .failure(.message("品牌不能为空")) }
        guard !cleanPlatform.isEmpty else { return .failure(.message("平台不能为空")) }
        guard !cleanDisplay.isEmpty else { return .failure(.message("显示名不能为空")) }

        let record = AccountRecord(
            id: "acct_" + UUID().uuidString.lowercased(),
            brand: cleanBrand,
            platform: cleanPlatform,
            displayName: cleanDisplay,
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        var rows = rawState["accounts"] as? [[String: Any]] ?? []
        rows.append(record.toDict())
        rawState["accounts"] = rows

        do {
            try persist(reason: "create_account")
            rebuildItems()
            selectedAccountID = record.id
            statusMessage = "已添加账号「\(cleanBrand) · \(cleanPlatform)」"
            errorMessage = nil
            notify()
            return .success(record)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "创建账号失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    @discardableResult
    func updateAccount(_ updated: AccountRecord) -> Result<AccountRecord, AccountInputError> {
        let cleanBrand = updated.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPlatform = updated.platform.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDisplay = updated.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBrand.isEmpty else { return .failure(.message("品牌不能为空")) }
        guard !cleanPlatform.isEmpty else { return .failure(.message("平台不能为空")) }
        guard !cleanDisplay.isEmpty else { return .failure(.message("显示名不能为空")) }

        var rows = rawState["accounts"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == updated.id }) else {
            return .failure(.message("找不到账号：\(updated.id)"))
        }
        var cleanRecord = updated
        cleanRecord.brand = cleanBrand
        cleanRecord.platform = cleanPlatform
        cleanRecord.displayName = cleanDisplay
        cleanRecord.url = updated.url.trimmingCharacters(in: .whitespacesAndNewlines)
        cleanRecord.notes = updated.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        rows[idx] = cleanRecord.toDict(preserving: rows[idx])
        rawState["accounts"] = rows

        do {
            try persist(reason: "update_account")
            rebuildItems()
            statusMessage = "已更新账号「\(cleanBrand) · \(cleanPlatform)」"
            errorMessage = nil
            notify()
            return .success(cleanRecord)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "更新账号失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    @discardableResult
    func setAccountEnabled(id: String, enabled: Bool) -> Bool {
        guard var target = account(byID: id) else { return false }
        target.enabled = enabled
        switch updateAccount(target) {
        case .success: return true
        case .failure: return false
        }
    }

    @discardableResult
    func deleteAccount(id: String) -> Bool {
        var rows = rawState["accounts"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return false }
        let removedName = AccountRecord(dict: rows[idx]).displayName
        rows.remove(at: idx)
        rawState["accounts"] = rows

        var snaps = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        snaps.removeAll { ($0["accountId"] as? String) == id }
        rawState["accountSnapshots"] = snaps

        do {
            try persist(reason: "delete_account")
            if selectedAccountID == id { selectedAccountID = nil }
            rebuildItems()
            statusMessage = "已删除账号「\(removedName)」"
            errorMessage = nil
            notify()
            return true
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "删除账号失败：\(error.localizedDescription)"
            notify()
            return false
        }
    }

    @discardableResult
    func recordAccountSnapshot(
        accountId: String,
        date: String,
        followers: Int,
        views: Int? = nil,
        likes: Int? = nil,
        works: Int? = nil,
        source: String,
        statusOverride: String? = nil,
        capturedAt: String? = nil,
        persistReason: String = "record_account_snapshot"
    ) -> Result<AccountSnapshotRecord, AccountInputError> {
        guard account(byID: accountId) != nil else {
            return .failure(.message("账号不存在：\(accountId)"))
        }
        let normalizedDate: String
        switch ChineseNumberParser.normalizeDate(date) {
        case .success(let value): normalizedDate = value
        case .failure(let err): return .failure(err)
        }
        guard followers >= 0 else {
            return .failure(.message("粉丝数不能为负数"))
        }
        if let views, views < 0 { return .failure(.message("累计播放/阅读不能为负数")) }
        if let likes, likes < 0 { return .failure(.message("累计获赞不能为负数")) }
        if let works, works < 0 { return .failure(.message("作品数不能为负数")) }

        let nowISO = capturedAt ?? ISO8601DateFormatter().string(from: Date())
        let targetStatus: AccountSnapshotStatus
        if let statusOverride, let parsed = AccountSnapshotStatus(rawValue: statusOverride) {
            targetStatus = parsed
        } else if source.hasPrefix("agent:") {
            targetStatus = .pending
        } else {
            targetStatus = .active
        }

        let candidate = AccountSnapshotRecord(
            id: "acctsnap_" + UUID().uuidString.lowercased(),
            accountId: accountId,
            date: normalizedDate,
            followers: followers,
            views: views,
            likes: likes,
            works: works,
            source: source,
            capturedAt: nowISO,
            status: targetStatus.rawValue,
            submittedBy: source.hasPrefix("agent:") ? source : "",
            submittedAt: source.hasPrefix("agent:") ? nowISO : "",
            decidedAt: targetStatus == .active && !source.hasPrefix("agent:") ? nowISO : "",
            previousValuesNote: ""
        )

        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        let stored: AccountSnapshotRecord
        if targetStatus == .active {
            stored = upsertActiveSnapshot(candidate, into: &rows)
        } else {
            rows.append(candidate.toDict())
            stored = candidate
        }
        rawState["accountSnapshots"] = rows

        do {
            try persist(reason: persistReason)
            rebuildItems()
            statusMessage = targetStatus == .pending
                ? "已接收待确认数据：\(normalizedDate)（\(source)）"
                : "已记录 \(normalizedDate) 快照（粉丝 \(ChineseNumberParser.format(followers))）"
            errorMessage = nil
            notify()
            return .success(stored)
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "保存账号快照失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    func upsertActiveSnapshot(_ incoming: AccountSnapshotRecord, into rows: inout [[String: Any]]) -> AccountSnapshotRecord {
        if let idx = rows.firstIndex(where: {
            ($0["accountId"] as? String) == incoming.accountId
                && ($0["date"] as? String) == incoming.date
                && (($0["status"] as? String) ?? AccountSnapshotStatus.active.rawValue) == AccountSnapshotStatus.active.rawValue
        }), let existing = AccountSnapshotRecord(dict: rows[idx]) {
            let noteEntry = existing.auditNoteEntry()
            let combinedNote = existing.previousValuesNote.isEmpty
                ? noteEntry
                : "\(existing.previousValuesNote); \(noteEntry)"
            let merged = AccountSnapshotRecord(
                id: existing.id,
                accountId: incoming.accountId,
                date: incoming.date,
                followers: incoming.followers,
                views: incoming.views ?? (incoming.source == "api:TikHub" ? existing.views : nil),
                likes: incoming.likes ?? (incoming.source == "api:TikHub" ? existing.likes : nil),
                works: incoming.works ?? (incoming.source == "api:TikHub" ? existing.works : nil),
                source: incoming.source,
                capturedAt: incoming.capturedAt,
                status: AccountSnapshotStatus.active.rawValue,
                submittedBy: incoming.submittedBy.isEmpty ? existing.submittedBy : incoming.submittedBy,
                submittedAt: incoming.submittedAt.isEmpty ? existing.submittedAt : incoming.submittedAt,
                decidedAt: incoming.decidedAt,
                previousValuesNote: combinedNote
            )
            rows[idx] = merged.toDict()
            return merged
        }
        var activeCopy = incoming
        activeCopy.status = AccountSnapshotStatus.active.rawValue
        rows.append(activeCopy.toDict())
        return activeCopy
    }

    @discardableResult
    func deleteAccountSnapshot(id: String) -> Bool {
        var rows = rawState["accountSnapshots"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == id }) else { return false }
        rows.remove(at: idx)
        rawState["accountSnapshots"] = rows
        do {
            try persist(reason: "delete_account_snapshot")
            rebuildItems()
            statusMessage = "已删除账号快照"
            errorMessage = nil
            notify()
            return true
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "删除快照失败：\(error.localizedDescription)"
            notify()
            return false
        }
    }

    @discardableResult
    func seedExtendedPresetAccounts() -> Int {
        var rows = rawState["accounts"] as? [[String: Any]] ?? []
        let existingIDs = Set(rows.compactMap { $0["id"] as? String })
        let existingPairs = Set(rows.compactMap { row -> String? in
            guard let b = row["brand"] as? String, let p = row["platform"] as? String else { return nil }
            return "\(b)|\(p)"
        })

        var added = 0
        for preset in AccountRecord.extendedPresetAccounts {
            let pair = "\(preset.brand)|\(preset.platform)"
            if existingIDs.contains(preset.id) || existingPairs.contains(pair) { continue }
            var dict = preset.toDict()
            dict["sourceKind"] = "preset"
            rows.append(dict)
            added += 1
        }
        guard added > 0 else {
            statusMessage = "视频号 / X / Instagram 预设账号已齐全，无需重复添加"
            notify()
            return 0
        }
        rawState["accounts"] = rows
        do {
            try persist(reason: "seed_extended_accounts")
            rebuildItems()
            statusMessage = "已补齐 \(added) 个视频号 / X / Instagram 频道账号"
            errorMessage = nil
            notify()
            return added
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "补齐扩展账号失败：\(error.localizedDescription)"
            notify()
            return 0
        }
    }

    // MARK: - Overview Metrics (ACC-3)

    func accountOverviewMetrics(for account: AccountRecord, referenceDate: String? = nil) -> AccountOverviewCardMetrics {
        let refDay = referenceDate ?? Self.currentDayString()
        let accountSnaps = accountSnapshots.filter { $0.accountId == account.id }
        let pendingCount = accountSnaps.filter { $0.status == AccountSnapshotStatus.pending.rawValue }.count
        let activeSnaps = accountSnaps
            .filter { $0.status == AccountSnapshotStatus.active.rawValue }
            .sorted { $0.date < $1.date }

        guard let latest = activeSnaps.last else {
            return AccountOverviewCardMetrics(
                account: account,
                latestFollowers: nil,
                delta7dText: "数据不足",
                delta30dText: "数据不足",
                lastUpdatedDate: nil,
                lastSource: nil,
                daysSinceUpdate: nil,
                isStaleOver7Days: true,
                pendingAgentCount: pendingCount
            )
        }

        let delta7 = computeWindowDelta(activeSnaps: activeSnaps, latest: latest, windowDays: 7)
        let delta30 = computeWindowDelta(activeSnaps: activeSnaps, latest: latest, windowDays: 30)
        let daysSince = Self.daysBetween(from: latest.date, to: refDay)
        let stale = (daysSince ?? Int.max) > 7

        return AccountOverviewCardMetrics(
            account: account,
            latestFollowers: latest.followers,
            delta7dText: delta7,
            delta30dText: delta30,
            lastUpdatedDate: latest.date,
            lastSource: latest.source,
            daysSinceUpdate: daysSince,
            isStaleOver7Days: stale,
            pendingAgentCount: pendingCount
        )
    }

    func brandGroupedOverviewMetrics(referenceDate: String? = nil) -> [(brand: String, cards: [AccountOverviewCardMetrics])] {
        let enabledAccounts = accounts.filter(\.enabled)
        var brandOrder: [String] = []
        for acc in enabledAccounts where !brandOrder.contains(acc.brand) {
            brandOrder.append(acc.brand)
        }
        return brandOrder.map { brand in
            let cards = enabledAccounts
                .filter { $0.brand == brand }
                .map { accountOverviewMetrics(for: $0, referenceDate: referenceDate) }
            return (brand: brand, cards: cards)
        }
    }

    func brandSummaries() -> [BrandAccountSummary] {
        let groups = brandGroupedOverviewMetrics()
        return groups.map { group in
            var total = 0
            var withData = 0
            var breakdowns: [BrandAccountBreakdown] = []
            var distinctDates = Set<String>()

            for card in group.cards {
                if let latest = card.latestFollowers {
                    total += latest
                    withData += 1
                }
                if let date = card.lastUpdatedDate {
                    distinctDates.insert(date)
                }
                breakdowns.append(BrandAccountBreakdown(
                    accountId: card.account.id,
                    platform: card.account.platform,
                    followers: card.latestFollowers,
                    date: card.lastUpdatedDate
                ))
            }

            let detailText = breakdowns.map { "\($0.platform) \($0.date ?? "暂无")" }.joined(separator: "、")
            let hasMissing = withData < group.cards.count
            let hasMismatch: Bool
            let notice: String
            if distinctDates.isEmpty {
                hasMismatch = false
                notice = "各平台暂无生效快照"
            } else if distinctDates.count > 1 {
                hasMismatch = true
                notice = "各平台数据日期不一致：\(detailText)"
            } else if hasMissing {
                hasMismatch = true
                notice = "部分平台暂无数据（已录入日期 \(distinctDates.first ?? "")）：\(detailText)"
            } else {
                hasMismatch = false
                notice = "各平台日期一致（\(distinctDates.first ?? "")）"
            }

            return BrandAccountSummary(
                brand: group.brand,
                totalFollowers: total,
                enabledAccountCount: group.cards.count,
                accountsWithDataCount: withData,
                platformBreakdowns: breakdowns,
                hasDateMismatch: hasMismatch,
                dateMismatchNotice: notice
            )
        }
    }

    private func computeWindowDelta(activeSnaps: [AccountSnapshotRecord], latest: AccountSnapshotRecord, windowDays: Int) -> String {
        guard let cutoffDate = Self.shiftDateString(latest.date, byDays: -windowDays),
              let baseline = activeSnaps.last(where: { (windowDays == 7 ? $0.date == cutoffDate : $0.date <= cutoffDate) && $0.id != latest.id }) else {
            return "数据不足"
        }
        let diff = latest.followers - baseline.followers
        if diff > 0 { return "+\(ChineseNumberParser.format(diff))" }
        if diff == 0 { return "0" }
        return ChineseNumberParser.format(diff)
    }

    static func currentDayString() -> String {
        let formatter = Self.dayDateFormatter()
        return formatter.string(from: Date())
    }

    static func shiftDateString(_ dateString: String, byDays days: Int) -> String? {
        let formatter = dayDateFormatter()
        guard let date = formatter.date(from: dateString),
              let shifted = formatter.calendar.date(byAdding: .day, value: days, to: date) else {
            return nil
        }
        return formatter.string(from: shifted)
    }

    static func daysBetween(from startDateString: String, to endDateString: String) -> Int? {
        let formatter = dayDateFormatter()
        guard let start = formatter.date(from: startDateString),
              let end = formatter.date(from: endDateString) else {
            return nil
        }
        return formatter.calendar.dateComponents([.day], from: start, to: end).day
    }

    private static func dayDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
}
