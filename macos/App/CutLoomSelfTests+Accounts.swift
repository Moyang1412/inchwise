import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyAccountFeatures(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyACC_1(store: store, tmp: tmp) { return err }
        if let err = verifyACC_2(store: store, tmp: tmp) { return err }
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
}
