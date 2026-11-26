import Foundation

extension WorkspaceStore {
    @discardableResult
    func bindAccount(
        id: String,
        platform: String,
        remoteID: String,
        displayName: String? = nil,
        url: String? = nil
    ) -> Result<AccountRecord, AccountInputError> {
        guard var target = account(byID: id) else { return .failure(.message("找不到账号：\(id)")) }
        let cleanRemote = remoteID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRemote.isEmpty else { return .failure(.message("远程账号 ID 不能为空")) }
        if let cleanName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanName.isEmpty {
            target.displayName = cleanName
        }
        if let cleanURL = url?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanURL.isEmpty {
            target.url = cleanURL
        }
        var rows = rawState["accounts"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == id }) else {
            return .failure(.message("找不到账号：\(id)"))
        }
        let previousState = rawState
        rows[idx] = target.toDict(preserving: rows[idx])
        rawState["accounts"] = rows
        var bindings = rawState["platformBindings"] as? [String: [String: String]] ?? [:]
        bindings[id] = ["id": cleanRemote, "platform": platform]
        rawState["platformBindings"] = bindings
        do {
            try persist(reason: "bind_account")
            rebuildItems()
            selectedAccountID = target.id
            statusMessage = "已绑定「\(target.brand) · \(platform)」"
            errorMessage = nil
            notify()
            return .success(target)
        } catch {
            rawState = previousState
            reloadFromDiskAfterFailure()
            let msg = "绑定账号失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return .failure(.message(msg))
        }
    }

    /// Removes historical `api:TikHub` placeholder `followers == 0` snapshots written for WeChat Channels accounts
    /// before public-profile zero counts were rejected, without touching manual or browser-captured counts.
    func pruneWeChatPlaceholderZeroSnapshots() -> Bool {
        guard let accounts = rawState["accounts"] as? [[String: Any]],
              var snapshots = rawState["accountSnapshots"] as? [[String: Any]] else { return false }
        let wechatIDs = Set(accounts.compactMap { row -> String? in
            guard let id = row["id"] as? String,
                  let platform = row["platform"] as? String,
                  PanelUI.displayPlatformName(platform) == "视频号" else { return nil }
            return id
        })
        guard !wechatIDs.isEmpty else { return false }
        let before = snapshots.count
        snapshots.removeAll { row in
            guard let accountId = row["accountId"] as? String, wechatIDs.contains(accountId) else { return false }
            let source = row["source"] as? String ?? ""
            let followers = MetricCeiling.clamp(row["followers"] as? NSNumber) ?? (row["followers"] as? Int ?? -1)
            return source == "api:TikHub" && followers == 0
        }
        guard snapshots.count != before else { return false }
        rawState["accountSnapshots"] = snapshots
        return true
    }
}
