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
}
