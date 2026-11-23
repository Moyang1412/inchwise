import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyAccountFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyACC_1(store: store, tmp: tmp) { return err }
        if let err = verifyACC_2(store: store, tmp: tmp) { return err }
        if let err = verifyACC_3(tmp: tmp) { return err }
        if let err = verifyACC_4(tmp: tmp) { return err }
        if let err = verifyACC_5(tmp: tmp) { return err }
        if let err = verifyACC_6(tmp: tmp) { return err }
        if let error = verifyImportControls(store: store, tmp: tmp) { return error }
        return nil
    }

    @MainActor
    private static func verifyImportControls(store: WorkspaceStore, tmp: URL) -> String? {
        let controller = AccountCSVImportPanelController(store: store)
        guard let root = controller.panel.contentView else { return "CSV: missing panel" }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let controls = descendants(root)
        guard let commit = controls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "确认写入" }),
              let options = controls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "调整列对应与模板" }),
              !commit.isEnabled, options.state == .off else { return "CSV: incorrect initial state" }
        let file = tmp.appendingPathComponent("simplified-account.csv")
        let before = store.snapshot.hash
        do {
            try "备注,粉丝数,日期\r\n测试,42,2026-01-01".write(to: file, atomically: true, encoding: .utf8)
            controller.loadCSV(at: file)
            guard waitUntil({ commit.isEnabled }), options.state == .off else { return "CSV: reordered headers did not auto-preview" }
            try "A,B\n2026-01-02,100".write(to: file, atomically: true, encoding: .utf8)
            controller.loadCSV(at: file)
            guard waitUntil({ options.state == .on }), !commit.isEnabled else { return "CSV: unknown columns must require a selection" }
            let columns = controls.compactMap { $0 as? NSPopUpButton }.filter { $0.item(at: 0)?.title == "请选择列" }
            guard columns.count == 2 else { return "CSV: no manual selection" }
            for (popup, name) in zip(columns, ["A", "B"]) {
                popup.selectItem(withTitle: name)
                _ = popup.sendAction(popup.action, to: popup.target)
            }
            guard waitUntil({ commit.isEnabled }) else { return "CSV: manual selection did not refresh preview" }
            controller.loadCSV(at: tmp.appendingPathComponent("does-not-exist.csv"))
            guard !commit.isEnabled, store.snapshot.hash == before else { return "CSV: stale preview or unconfirmed write" }
        } catch { return error.localizedDescription }
        return nil
    }

    @MainActor
    static func verifyACC_1(store: WorkspaceStore, tmp: URL) -> String? {
        store.load()
        // 1. 8 preset creator accounts (4 for 墨点实验室 + 4 for 莫扬)
        guard store.accounts.count == 8 else {
            return "ACC-1 expected 8 preset accounts, got \(store.accounts.count)"
        }
        let modianPlatforms = Set(store.accounts.filter { $0.brand == "墨点实验室" }.map(\.platform))
        let moyangAccounts = store.accounts.filter { $0.brand == "莫扬" }
        let expectedPlatforms = Set(["B站", "YouTube", "抖音", "小红书"])
        guard modianPlatforms == expectedPlatforms,
              Set(moyangAccounts.map(\.platform)) == expectedPlatforms,
              moyangAccounts.allSatisfy({ $0.notes.contains("我的世界频道") && $0.enabled }) else {
            return "ACC-1 preset account brands/platforms/notes mismatch"
        }

        // 2. Same-account same-day overwrite preserves previousValuesNote and updates in place
        let targetID = "acct_modian_bilibili"
        switch store.recordAccountSnapshot(
            accountId: targetID,
            date: "2026-11-01",
            followers: 12000,
            views: 50000,
            likes: 3200,
            works: 18,
            source: "manual",
            capturedAt: "2026-11-01T10:00:00Z"
        ) {
        case .failure(let err):
            return "ACC-1 initial snapshot record failed: \(err.localizedDescription)"
        case .success:
            break
        }

        switch store.recordAccountSnapshot(
            accountId: targetID,
            date: "2026-11-01",
            followers: 12500,
            views: 52000,
            likes: 3400,
            works: 19,
            source: "manual",
            capturedAt: "2026-11-01T21:30:00Z"
        ) {
        case .failure(let err):
            return "ACC-1 overwrite snapshot failed: \(err.localizedDescription)"
        case .success(let updated):
            guard updated.followers == 12500,
                  updated.previousValuesNote.contains("粉丝=12000"),
                  updated.previousValuesNote.contains("播放=50000"),
                  updated.previousValuesNote.contains("来源=manual") else {
                return "ACC-1 overwrite did not preserve previous values note: \(updated.previousValuesNote)"
            }
        }

        let sameDayCount = store.accountSnapshots.filter { $0.accountId == targetID && $0.date == "2026-11-01" && $0.status == "active" }.count
        guard sameDayCount == 1 else {
            return "ACC-1 expected 1 active snapshot on same day after overwrite, got \(sameDayCount)"
        }

        // 3. Reload persistence check
        let storeRevBeforeReload = store.snapshot.revision
        let storeHashBeforeReload = store.snapshot.hash
        let reloaded = WorkspaceStore(rootOverride: tmp)
        guard reloaded.snapshot.revision == storeRevBeforeReload, reloaded.snapshot.hash == storeHashBeforeReload else {
            return "ACC-1 reload mutated state! before=(r\(storeRevBeforeReload), \(storeHashBeforeReload)), after=(r\(reloaded.snapshot.revision), \(reloaded.snapshot.hash)), reloadedErr=\(reloaded.errorMessage ?? "nil"), reloadedAssets=\((reloaded.rawState["assets"] as? [[String: Any]])?.count ?? -1), storeAssets=\((store.rawState["assets"] as? [[String: Any]])?.count ?? -1)"
        }
        guard reloaded.accountSnapshots.contains(where: { $0.accountId == targetID && $0.date == "2026-11-01" && $0.followers == 12500 && $0.previousValuesNote.contains("粉丝=12000") }) else {
            return "ACC-1 snapshot & previousValuesNote did not persist across reload (count=\(reloaded.accountSnapshots.count), snaps=\(reloaded.accountSnapshots), err=\(reloaded.errorMessage ?? "nil"), status=\(reloaded.statusMessage))"
        }

        // 4. Account CRUD + deleted preset must not resurrect on reload
        let customResult = store.createAccount(brand: "测试子号", platform: "B站", displayName: "测试小号", url: "https://example.com", enabled: true, notes: "临时测试")
        guard case .success(var custom) = customResult else {
            return "ACC-1 createAccount failed: \(customResult) count=\(store.accounts.count)"
        }
        guard store.accounts.count == 9 else {
            return "ACC-1 expected 9 accounts after createAccount, got \(store.accounts.count)"
        }
        custom.notes = "已编辑备注"
        guard case .success(let updatedAcc) = store.updateAccount(custom),
              updatedAcc.notes == "已编辑备注" else {
            return "ACC-1 updateAccount failed"
        }
        guard store.setAccountEnabled(id: custom.id, enabled: false),
              store.account(byID: custom.id)?.enabled == false else {
            return "ACC-1 setAccountEnabled failed"
        }
        guard store.deleteAccount(id: custom.id),
              store.accounts.count == 8 else {
            return "ACC-1 deleteAccount failed"
        }

        // Clean up the synthetic snapshot so subsequent P0/account tests start from clean baseline if needed,
        // or keep test isolated via a separate legacy tmp folder below.
        if let snapID = store.accountSnapshots.first(where: { $0.accountId == targetID && $0.date == "2026-11-01" })?.id {
            _ = store.deleteAccountSnapshot(id: snapID)
        }

        // 5. Legacy state.json compatibility (missing accountSnapshots / accountPresetsSeeded)
        let legacyTmp = tmp.appendingPathComponent("acc1-legacy")
        try? FileManager.default.createDirectory(at: legacyTmp, withIntermediateDirectories: true)
        let legacyState: [String: Any] = [
            "version": 1,
            "items": [
                ["id": "legacy_item_1", "kind": "video", "title": "旧版本保留条目", "body": "正文内容", "status": "idea", "tags": []]
            ],
            "accounts": [[String: Any]](),
            "metrics": [[String: Any]](),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: legacyState, options: .prettyPrinted) {
            try? data.write(to: legacyTmp.appendingPathComponent("state.json"))
        }
        let legacyStore = WorkspaceStore(rootOverride: legacyTmp)
        guard legacyStore.errorMessage == nil,
              legacyStore.items.contains(where: { $0.id == "legacy_item_1" && $0.title == "旧版本保留条目" }),
              legacyStore.accounts.count == 8 else {
            return "ACC-1 legacy state.json compatibility failed: error=\(legacyStore.errorMessage ?? "nil") items=\(legacyStore.items.count) accounts=\(legacyStore.accounts.count)"
        }

        // Delete one preset in legacyStore and verify it does NOT resurrect on reload
        let victimID = "acct_moyang_xiaohongshu"
        guard legacyStore.deleteAccount(id: victimID) else {
            return "ACC-1 failed deleting preset in legacy store"
        }
        let legacyReloaded = WorkspaceStore(rootOverride: legacyTmp)
        guard !legacyReloaded.accounts.contains(where: { $0.id == victimID }),
              legacyReloaded.accounts.count == 7 else {
            return "ACC-1 deleted preset resurrected after reload"
        }

        return nil
    }

    @MainActor
    static func verifyACC_2(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Number parser positive cases
        let positiveCases: [(String, Int)] = [
            ("1.2万", 12_000),
            ("12,345", 12_345),
            ("1.2w", 12_000),
            ("1.2W", 12_000),
            ("1.25万", 12_500),
            ("  12,345 ", 12_345),
            ("8500", 8_500),
        ]
        for (raw, expected) in positiveCases {
            switch ChineseNumberParser.parseInt(raw, fieldName: "粉丝数") {
            case .success(let actual) where actual == expected:
                break
            default:
                return "ACC-2 number parse failed for '\(raw)' expected \(expected)"
            }
        }

        // 2. Number parser & date validation rejection cases (never silently store 0)
        for bad in ["abc", "", "   ", "-50", "1.2.3万", "12.5", "99万万"] {
            if case .success(let val) = ChineseNumberParser.parseInt(bad, fieldName: "粉丝数") {
                return "ACC-2 parser silently accepted invalid input '\(bad)' as \(val)"
            }
        }
        for badDate in ["2026-02-30", "not-a-date", ""] {
            if case .success(let parsed) = ChineseNumberParser.normalizeDate(badDate) {
                return "ACC-2 date parser accepted invalid date '\(badDate)' as '\(parsed)'"
            }
        }

        // 3. AccountsWorkspaceView manual entry form validation & persistence
        let view = AccountsWorkspaceView(store: store)
        store.selectedAccountID = "acct_modian_douyin"
        view.reload()
        let countBefore = store.accountSnapshots.count

        view.dateField.stringValue = "2026-11-05"
        view.followersField.stringValue = "abc"
        guard !view.submitManualSnapshotForm(),
              !view.formErrorLabel.isHidden,
              !view.formErrorLabel.stringValue.isEmpty,
              store.accountSnapshots.count == countBefore else {
            return "ACC-2 UI accepted invalid followers 'abc' or did not surface error"
        }

        view.followersField.stringValue = ""
        guard !view.submitManualSnapshotForm(),
              store.accountSnapshots.count == countBefore else {
            return "ACC-2 UI accepted empty followers as 0"
        }

        view.followersField.stringValue = "1000"
        view.viewsField.stringValue = "bad_num"
        guard !view.submitManualSnapshotForm(),
              store.accountSnapshots.count == countBefore else {
            return "ACC-2 UI accepted invalid optional views 'bad_num'"
        }

        view.dateField.stringValue = "2026-11-05"
        view.followersField.stringValue = "1.2万"
        view.viewsField.stringValue = "12,345"
        view.likesField.stringValue = "1.2w"
        view.worksField.stringValue = "25"
        guard view.submitManualSnapshotForm(),
              view.formErrorLabel.isHidden,
              let saved = store.accountSnapshots.last(where: { $0.accountId == "acct_modian_douyin" && $0.date == "2026-11-05" }),
              saved.followers == 12_000,
              saved.views == 12_345,
              saved.likes == 12_000,
              saved.works == 25,
              saved.source == "manual",
              saved.status == "active" else {
            return "ACC-2 UI valid snapshot submission failed"
        }

        // Clean up synthetic ACC-2 snapshot after checking reload
        let checkReload = WorkspaceStore(rootOverride: tmp)
        guard checkReload.accountSnapshots.contains(where: { $0.id == saved.id && $0.followers == 12_000 }) else {
            return "ACC-2 snapshot did not persist"
        }
        _ = store.deleteAccountSnapshot(id: saved.id)
        return nil
    }

    @MainActor
    static func verifyACC_3(tmp: URL) -> String? {
        let root = tmp.appendingPathComponent("acc3-overview")
        let s = WorkspaceStore(rootOverride: root)
        let bID = "acct_modian_bilibili"
        let section = InboxAccountOverviewSection()
        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants(of: $0) }
        }
        func labels() -> [String] { descendants(of: section).compactMap { ($0 as? NSTextField)?.stringValue } }

        // Single day -> insufficient for 7d and 30d
        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-11-12", followers: 10_000, source: "manual")
        let m1 = s.accountOverviewMetrics(for: s.account(byID: bID)!, referenceDate: "2026-11-14")
        guard m1.latestFollowers == 10_000,
              m1.delta7dText == "数据不足",
              m1.delta30dText == "数据不足",
              !m1.isStaleOver7Days else {
            return "ACC-3 single-day overview mismatch: \(m1)"
        }

        // Only 3 days prior -> still insufficient for 7d
        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-11-09", followers: 9_500, source: "manual")
        let m2 = s.accountOverviewMetrics(for: s.account(byID: bID)!, referenceDate: "2026-11-14")
        guard m2.delta7dText == "数据不足", m2.delta30dText == "数据不足" else {
            return "ACC-3 3-day history must return 数据不足 for 7d, got \(m2.delta7dText)"
        }

        // 8 days prior & 33 days prior -> exact 7d and 30d deltas
        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-11-04", followers: 9_200, source: "manual")
        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-10-10", followers: 8_000, source: "manual")
        let m3 = s.accountOverviewMetrics(for: s.account(byID: bID)!, referenceDate: "2026-11-14")
        guard m3.delta7dText == "数据不足", m3.delta30dText == "+2,000", !m3.isStaleOver7Days else {
            return "ACC-3 7d/30d delta mismatch: 7d=\(m3.delta7dText) 30d=\(m3.delta30dText)"
        }

        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-11-05", followers: 9_215, source: "api:TikHub")
        guard s.accountOverviewMetrics(for: s.account(byID: bID)!).delta7dText == "+785" else { return "Exact weekly baseline not used" }
        let mStale = s.accountOverviewMetrics(for: s.account(byID: bID)!, referenceDate: "2026-11-25")
        guard mStale.isStaleOver7Days, mStale.daysSinceUpdate == 13 else {
            return "ACC-3 expected stale over 7 days at 13d gap"
        }

        // Pending Agent snapshot must NOT affect active followers/date, only pendingAgentCount
        _ = s.recordAccountSnapshot(accountId: bID, date: "2026-11-14", followers: 99_999, source: "agent:collector")
        let mPending = s.accountOverviewMetrics(for: s.account(byID: bID)!, referenceDate: "2026-11-14")
        guard mPending.latestFollowers == 10_000,
              mPending.lastUpdatedDate == "2026-11-12",
              mPending.pendingAgentCount == 1 else {
            return "ACC-3 pending agent snapshot leaked into active followers or missed pending count: \(mPending)"
        }

        // UI section grouped by brand & excludes disabled accounts
        section.reload(store: s, referenceDate: "2026-11-14")
        guard section.renderedCardAccountIDs == [bID],
              labels().filter({ $0 == "另有 3 个账号还没有数据" }).count == 1,
              section.renderedMetricsByAccountID[bID]?.pendingAgentCount == 1 else {
            return "ACC-3 section must render one populated card and summarize missing data"
        }
        _ = s.setAccountEnabled(id: bID, enabled: false)
        section.reload(store: s, referenceDate: "2026-11-14")
        guard section.renderedCardAccountIDs.isEmpty else {
            return "ACC-3 disabled account still appeared on Today overview cards"
        }
        return nil
    }

    @MainActor
    static func verifyACC_4(tmp: URL) -> String? {
        let root = tmp.appendingPathComponent("acc4-detail-brand")
        let s = WorkspaceStore(rootOverride: root)

        // Mismatched dates across 4 platforms of 墨点实验室
        _ = s.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-14", followers: 10_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_modian_youtube", date: "2026-11-10", followers: 5_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_modian_douyin", date: "2026-11-14", followers: 20_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_modian_xiaohongshu", date: "2026-11-12", followers: 3_500, source: "manual")

        // Synchronized dates across 4 platforms of 莫扬
        _ = s.recordAccountSnapshot(accountId: "acct_moyang_bilibili", date: "2026-11-14", followers: 1_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_moyang_youtube", date: "2026-11-14", followers: 2_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_moyang_douyin", date: "2026-11-14", followers: 3_000, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_moyang_xiaohongshu", date: "2026-11-14", followers: 4_000, source: "manual")

        // Add multi-day trend points for bilibili
        _ = s.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-01", followers: 8_200, source: "manual")
        _ = s.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-08", followers: 9_100, source: "manual")
        // Pending snapshot must NOT change brand sum
        _ = s.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-15", followers: 99_999, source: "agent:bot")

        let summaries = s.brandSummaries()
        guard let modian = summaries.first(where: { $0.brand == "墨点实验室" }),
              modian.totalFollowers == 38_500,
              modian.hasDateMismatch,
              modian.dateMismatchNotice.contains("各平台数据日期不一致"),
              modian.dateMismatchNotice.contains("2026-11-10"),
              let moyang = summaries.first(where: { $0.brand == "莫扬" }),
              moyang.totalFollowers == 10_000,
              !moyang.hasDateMismatch,
              moyang.dateMismatchNotice.contains("日期一致") else {
            return "ACC-4 brand summaries mismatch: \(summaries)"
        }

        // Custom AppKit trend chart rendering across 0, 1, 3 points
        let view = AccountsWorkspaceView(store: s)
        s.selectedAccountID = "acct_modian_bilibili"
        view.reload()
        guard view.trendChartView.points.count == 3 else {
            return "ACC-4 expected 3 active trend chart points (pending excluded), got \(view.trendChartView.points.count)"
        }
        for count in [0, 1, 3] {
            let chart = AccountTrendChartView()
            chart.frame = NSRect(x: 0, y: 0, width: 520, height: 196)
            chart.points = Array(view.trendChartView.points.prefix(count))
            guard let rep = chart.bitmapImageRepForCachingDisplay(in: chart.bounds) else {
                return "ACC-4 AccountTrendChartView bitmap creation failed for count=\(count)"
            }
            chart.cacheDisplay(in: chart.bounds, to: rep)
            guard rep.pixelsWide > 0 && rep.pixelsHigh > 0 else {
                return "ACC-4 AccountTrendChartView empty bitmap for count=\(count)"
            }
        }

        // Edit snapshot via beginEditingSnapshot + submitManualSnapshotForm, then delete
        guard let targetSnap = s.accountSnapshots.first(where: { $0.accountId == "acct_modian_bilibili" && $0.date == "2026-11-08" && $0.status == "active" }) else {
            return "ACC-4 missing target snapshot for edit test"
        }
        view.beginEditingSnapshot(targetSnap)
        view.followersField.stringValue = "9,450"
        guard view.submitManualSnapshotForm(),
              let editedSnap = s.accountSnapshots.first(where: { $0.id == targetSnap.id }),
              editedSnap.followers == 9_450,
              editedSnap.previousValuesNote.contains("粉丝=9100") else {
            return "ACC-4 editing snapshot via detail form failed"
        }
        guard s.deleteAccountSnapshot(id: targetSnap.id),
              !s.accountSnapshots.contains(where: { $0.id == targetSnap.id }) else {
            return "ACC-4 deleteAccountSnapshot failed"
        }
        return nil
    }

    @MainActor
    static func verifyACC_5(tmp: URL) -> String? {
        let root = tmp.appendingPathComponent("acc5-csv")
        let s = WorkspaceStore(rootOverride: root)
        let targetID = "acct_modian_xiaohongshu"

        // Pre-seed one day to test overwrite preview + audit trail
        _ = s.recordAccountSnapshot(accountId: targetID, date: "2026-11-10", followers: 9_000, source: "manual")

        let mapping = AccountCSVColumnMapping(
            name: "小红书后台自定义",
            platform: "小红书",
            dateColumn: "时间窗口",
            followersColumn: "总粉丝数",
            viewsColumn: "累计阅读量",
            likesColumn: "累计赞藏",
            worksColumn: "笔记数"
        )
        guard case .success = s.saveAccountCSVMapping(mapping) else {
            return "ACC-5 saveAccountCSVMapping failed"
        }
        let reloadedForMapping = WorkspaceStore(rootOverride: root)
        guard reloadedForMapping.accountCSVMappings(forPlatform: "小红书").contains(mapping) else {
            return "ACC-5 saved CSV mapping did not persist by platform"
        }

        let csvFixture = """
        时间窗口,总粉丝数,累计阅读量,累计赞藏,笔记数
        2026-11-08,"12,345",8.5万,4200,19
        2026/11/10,1.5万,"90,100",5100,20
        2026-02-30,16000,100,10,1
        2026-11-12,abc,100,10,1
        2026-11-13,1.6w,,,
        """
        let snapCountBeforePreview = s.accountSnapshots.count
        let previewRes = s.previewAccountCSVImport(
            csvText: csvFixture,
            accountId: targetID,
            mapping: mapping,
            fileName: "xhs-export.csv"
        )
        guard case .success(let preview) = previewRes else {
            return "ACC-5 previewAccountCSVImport failed: \(previewRes)"
        }
        guard s.accountSnapshots.count == snapCountBeforePreview else {
            return "ACC-5 preview mutated snapshots before confirmation"
        }
        guard preview.willInsert.count == 2,
              preview.willOverwrite.count == 1,
              preview.willOverwrite[0].date == "2026-11-10",
              preview.willOverwrite[0].existingFollowers == 9_000,
              preview.willOverwrite[0].followers == 15_000,
              preview.invalidRows.count == 2,
              preview.invalidRows[0].lineNumber == 4,
              preview.invalidRows[1].lineNumber == 5,
              preview.invalidRows[1].reason.contains("粉丝数") else {
            return "ACC-5 preview breakdown mismatch: \(preview)"
        }

        let commitRes = s.commitAccountCSVImport(preview)
        guard case .success(let importedCount) = commitRes, importedCount == 3 else {
            return "ACC-5 commitAccountCSVImport failed: \(commitRes)"
        }

        let snaps = s.accountSnapshots.filter { $0.accountId == targetID && $0.status == "active" }
        guard snaps.count == 3,
              let nov8 = snaps.first(where: { $0.date == "2026-11-08" }),
              nov8.followers == 12_345,
              nov8.views == 85_000,
              nov8.source == "csv:小红书:xhs-export.csv",
              let nov10 = snaps.first(where: { $0.date == "2026-11-10" }),
              nov10.followers == 15_000,
              nov10.previousValuesNote.contains("粉丝=9000"),
              let nov13 = snaps.first(where: { $0.date == "2026-11-13" }),
              nov13.followers == 16_000,
              nov13.views == nil else {
            return "ACC-5 committed CSV snapshots mismatch: \(snaps)"
        }
        return nil
    }

    @MainActor
    static func verifyACC_6(tmp: URL) -> String? {
        let root = tmp.appendingPathComponent("acc6", isDirectory: true)
        let s = WorkspaceStore(rootOverride: root)
        s.load()
        let targetID = "acct_modian_bilibili"
        guard let targetAcc = s.account(byID: targetID) else { return "ACC-6 missing \(targetID)" }

        guard case .success = s.recordAccountSnapshot(
            accountId: targetID,
            date: "2026-11-10",
            followers: 10_000,
            source: "manual",
            // Typed in before the agent's capture below (2026-11-14): approving that newer capture replaces it.
            capturedAt: "2026-11-10T09:00:00Z"
        ) else {
            return "ACC-6 failed seeding baseline snapshot"
        }

        let inboxDir = s.accountsInboxDirectory
        try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        let badPayload = #"{"source":"agent:bad","snapshots":[{"accountId":"acct_modian_bilibili","date":"2026-11-11","followers":"not-num"}]}"#
        let corruptPayload = "{broken json"
        let validPayload = """
        {
          "source": "agent:nightly-bot",
          "submittedAt": "2026-11-14T08:00:00Z",
          "snapshots": [
            {"accountId": "acct_modian_bilibili", "date": "2026-11-10", "followers": "1.2万"},
            {"accountId": "acct_modian_bilibili", "date": "2026-11-11", "followers": 11500, "views": "9.5万"}
          ]
        }
        """
        try? badPayload.write(to: inboxDir.appendingPathComponent("bad.json"), atomically: true, encoding: .utf8)
        try? corruptPayload.write(to: inboxDir.appendingPathComponent("corrupt.json"), atomically: true, encoding: .utf8)
        try? validPayload.write(to: inboxDir.appendingPathComponent("valid.json"), atomically: true, encoding: .utf8)

        let report = s.scanAgentAccountInbox()
        guard report.scannedFiles == 3,
              report.acceptedFiles == 1,
              report.pendingCreated == 2,
              report.rejectedFiles.count == 2 else {
            return "ACC-6 inbox scan report mismatch: \(report)"
        }
        let rejectedList = s.listRejectedAccountInboxFiles()
        guard rejectedList.count == 2,
              FileManager.default.fileExists(atPath: s.accountsRejectedDirectory.appendingPathComponent("bad.json.reason.txt").path),
              FileManager.default.fileExists(atPath: s.accountsRejectedDirectory.appendingPathComponent("corrupt.json.reason.txt").path),
              !FileManager.default.fileExists(atPath: inboxDir.appendingPathComponent("valid.json").path) else {
            return "ACC-6 rejected/processed file routing failed: \(rejectedList)"
        }

        // Pending snapshots must NOT leak into overview cards, brand sums, or active trend chart
        let cardBefore = s.accountOverviewMetrics(for: targetAcc, referenceDate: "2026-11-14")
        let brandBefore = s.brandSummaries().first(where: { $0.brand == "墨点实验室" })
        let activeBefore = s.accountSnapshots.filter { $0.accountId == targetID && $0.status == "active" }
        guard s.pendingAccountSnapshots.count == 2,
              cardBefore.latestFollowers == 10_000,
              cardBefore.pendingAgentCount == 2,
              brandBefore?.totalFollowers == 10_000,
              activeBefore.count == 1 else {
            return "ACC-6 pending isolation failed: card=\(cardBefore), brand=\(String(describing: brandBefore))"
        }

        // CLI --dry-run must NOT touch state.json
        let stateDataBefore = try? Data(contentsOf: root.appendingPathComponent("state.json"))
        let dryCode = AccountAgentCLI.run(
            args: [
                "Inchwise", "--root", root.path,
                "account", "snapshot", "add",
                "--account", targetID, "--date", "2026-11-12",
                "--followers", "1.3万", "--source", "agent:cli-bot", "--dry-run",
            ],
            rootOverride: root
        )
        let stateDataAfter = try? Data(contentsOf: root.appendingPathComponent("state.json"))
        guard dryCode == 0, stateDataBefore == stateDataAfter else {
            return "ACC-6 CLI --dry-run mutated state.json or returned non-zero (\(String(describing: dryCode)))"
        }

        guard let rejectTarget = s.pendingAccountSnapshots.first(where: { $0.date == "2026-11-11" }),
              let approveTarget = s.pendingAccountSnapshots.first(where: { $0.date == "2026-11-10" }) else {
            return "ACC-6 missing pending targets for approve/reject"
        }
        guard case .success(1) = s.rejectPendingAccountSnapshots(ids: [rejectTarget.id], reason: "test reject"),
              case .success(1) = s.approvePendingAccountSnapshots(ids: [approveTarget.id]) else {
            return "ACC-6 approve/reject call failed"
        }

        let cardAfter = s.accountOverviewMetrics(for: targetAcc, referenceDate: "2026-11-14")
        let nov10 = s.accountSnapshots.first(where: { $0.accountId == targetID && $0.status == "active" && $0.date == "2026-11-10" })
        let rejectedRec = s.accountSnapshots.first(where: { $0.id == rejectTarget.id })
        guard s.pendingAccountSnapshots.isEmpty,
              cardAfter.latestFollowers == 12_000,
              cardAfter.pendingAgentCount == 0,
              nov10?.followers == 12_000,
              nov10?.previousValuesNote.contains("粉丝=10000") == true,
              nov10?.decidedAt.isEmpty == false,
              rejectedRec?.status == "rejected",
              rejectedRec?.decidedAt.isEmpty == false else {
            return "ACC-6 post-decision state mismatch"
        }
        return nil
    }
}
