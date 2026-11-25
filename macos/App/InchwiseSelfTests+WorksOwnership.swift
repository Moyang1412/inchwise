import Foundation

/// Cached works and their list history follow the account's identity: deleting it takes both (and undo brings both
/// back), and a platform or binding edit hides works from before until a fetch replaces them. Works without a date
/// are named on 今天 and in the calendar instead of reading as "nothing new".
extension AppDelegate {
    @MainActor
    static func verifyWorksOwnership(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        let observed = Date(timeIntervalSince1970: 1_760_000_000)
        func work(_ id: String, _ date: Date?) -> FollowerWork {
            FollowerWork(id: id, title: "作品 \(id)", url: nil, publishedAt: date, views: 10, likes: 1, comments: 0)
        }
        func lists(_ binding: String) -> [String: FollowerAPI.WorksListState] {
            ["": FollowerAPI.WorksListState(binding: binding, seen: ["v1"], complete: true),
             "#shorts": FollowerAPI.WorksListState(binding: binding, seen: ["s1"], complete: true)]
        }
        guard case .success(let account) = store.createAccount(brand: "归属", platform: "YouTube", displayName: "频道",
                                                                followerBindingID: "UC-own") else { return "works-ownership: account not created" }
        do {
            try store.recordFollowerWorks(accountID: account.id, platform: "YouTube",
                                          works: [work("v1", observed), work("s1", nil)], observedAt: observed, lists: lists("UC-own"))
        } catch { return "works-ownership: record failed: \(error.localizedDescription)" }

        // Delete takes the works, their owner and both lists' history; undo puts every one back.
        guard let tombstone = store.deleteAccountForUndo(id: account.id) else { return "works-ownership: delete failed" }
        let lists = store.rawState["followerWorksLists"] as? [String: Any] ?? [:]
        guard lists[account.id] == nil, lists[account.id + "#shorts"] == nil,
              (store.rawState["followerWorksOwners"] as? [String: String])?[account.id] == nil else {
            return "works-ownership: delete left list history behind"
        }
        guard store.restoreDeletedAccount(tombstone),
              store.followerWorksList(accountID: account.id, binding: "UC-own").complete,
              store.followerWorksList(accountID: account.id, list: "#shorts", binding: "UC-own").seen == ["s1"],
              store.publishedWorks(accountID: account.id).count == 2 else { return "works-ownership: undo did not restore history" }

        // 今天 and the calendar name the undated Short instead of claiming nothing new.
        let week = RecentWorksSection.weekSummary(store.publishedWorks(accountID: account.id), since: observed.addingTimeInterval(86_400))
        guard week == "近 7 天没有带日期的新视频 · 1 条日期未知" else { return "works-ownership: week summary \(week)" }
        let dated = RecentWorksSection.weekSummary(store.publishedWorks(accountID: account.id), since: observed.addingTimeInterval(-60))
        guard dated == "近 7 天发了 1 条 · 10 播放 · 1 条日期未知" else { return "works-ownership: dated summary \(dated)" }

        // A platform edit hides the YouTube works; changing it back shows them again.
        var edited = account
        edited.platform = "B站"
        guard case .success = store.updateAccount(edited), store.publishedWorks(accountID: account.id).isEmpty,
              store.followerWorks(accountID: account.id).isEmpty else { return "works-ownership: old platform's works still shown" }
        guard case .success = store.updateAccount(account), store.publishedWorks(accountID: account.id).count == 2 else {
            return "works-ownership: works not shown after changing the platform back"
        }
        // Works fetched for another platform replace the old ones instead of merging with them.
        guard case .success = store.updateAccount(edited) else { return "works-ownership: second edit failed" }
        do {
            try store.recordFollowerWorks(accountID: account.id, platform: "B站", works: [work("BV1", observed)], observedAt: observed)
        } catch { return "works-ownership: B站 record failed: \(error.localizedDescription)" }
        let kept = (store.rawState["followerWorks"] as? [String: Any])?[account.id] as? [Any] ?? []
        guard kept.count == 1, store.publishedWorks(accountID: account.id).map(\.workID) == ["BV1"] else {
            return "works-ownership: B站 fetch kept \(kept.count) works"
        }
        // Unbound preset account records under "B站:"; once explicitly bound, works switch to "B站:<id>".
        if let preset = store.account(byID: "acct_modian_bilibili") {
            guard FollowerRefreshCoordinator.binding(for: preset, in: store) == nil else {
                return "works-ownership: unbound preset must not use hardcoded binding"
            }
            do {
                try store.recordFollowerWorks(accountID: preset.id, platform: "B站", works: [work("BV9", observed)], observedAt: observed)
            } catch { return "works-ownership: preset record failed: \(error.localizedDescription)" }
            let unboundOwners = store.rawState["followerWorksOwners"] as? [String: String] ?? [:]
            guard unboundOwners[preset.id] == "B站:", store.followerWorks(accountID: preset.id).count == 1 else {
                return "works-ownership: unbound preset owner \(unboundOwners[preset.id] ?? "none")"
            }
            guard case .success = store.bindAccount(id: preset.id, platform: "B站", remoteID: "602666692") else {
                return "works-ownership: preset bindAccount failed"
            }
            do {
                try store.recordFollowerWorks(accountID: preset.id, platform: "B站", works: [work("BV10", observed)], observedAt: observed)
            } catch { return "works-ownership: bound preset record failed: \(error.localizedDescription)" }
            let boundOwners = store.rawState["followerWorksOwners"] as? [String: String] ?? [:]
            guard boundOwners[preset.id] == "B站:602666692", store.followerWorks(accountID: preset.id).count == 1 else {
                return "works-ownership: bound preset owner \(boundOwners[preset.id] ?? "none")"
            }
        }
        print("works-ownership: PASS (delete and undo carry list history, platform edit hides then replaces works, undated works named, old owners kept)")
        return nil
    }
}
