import AppKit

/// Platform-row management (one `AccountRecord` = one 平台 of a 账号): right-click or 「⋯」 on a row, Delete on the
/// selected row, the detail header buttons, and 文件 › 删除选中平台 (⌘⌫). Deleting is undoable with ⌘Z.
extension AccountsWorkspaceView {
    /// Sender is the detail-header button (identifier) or a context-menu item (representedObject).
    static func accountID(from sender: Any?) -> String? {
        if let item = sender as? NSMenuItem { return item.representedObject as? String }
        return (sender as? NSView)?.identifier?.rawValue
    }

    func makeAccountMenu(for acc: AccountRecord) -> NSMenu {
        let menu = NSMenu(title: acc.displayName)
        func add(_ title: String, _ action: Selector, symbol: String) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = acc.id
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add("查看数据", #selector(showAccountFromMenu(_:)), symbol: "chart.line.uptrend.xyaxis")
        add("编辑…", #selector(editAccountTapped(_:)), symbol: "pencil")
        add(acc.enabled ? "停用" : "启用", #selector(toggleAccountEnabledTapped(_:)), symbol: acc.enabled ? "pause.circle" : "play.circle")
        menu.addItem(.separator())
        add("删除这个平台…", #selector(deleteAccountTapped(_:)), symbol: "trash")
        return menu
    }

    @objc func showAccountFromMenu(_ sender: Any?) {
        guard let id = Self.accountID(from: sender) else { return }
        store.selectedAccountID = id
        reload()
    }

    @objc func toggleAccountEnabledTapped(_ sender: Any?) {
        guard let id = Self.accountID(from: sender), let acc = store.account(byID: id) else { return }
        _ = store.setAccountEnabled(id: id, enabled: !acc.enabled)
        reload()
        onMutated?()
    }

    @objc func editAccountTapped(_ sender: Any?) {
        guard let id = Self.accountID(from: sender), let acc = store.account(byID: id) else { return }
        presentAccountModal(existing: acc)
    }

    @objc func deleteAccountTapped(_ sender: Any?) {
        guard let id = Self.accountID(from: sender) else { return }
        confirmDeleteAccount(id: id)
    }

    /// Delete the account that is selected on this page (Delete key / ⌘⌫).
    @discardableResult
    func deleteSelectedAccount() -> Bool {
        guard let id = store.selectedAccountID, store.account(byID: id) != nil else { return false }
        confirmDeleteAccount(id: id)
        return true
    }

    func confirmDeleteAccount(id: String) {
        guard let acc = store.account(byID: id) else { return }
        let snapshots = store.accountSnapshotIndex.activeByAccount[id]?.count ?? 0
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "从「\(acc.brand)」删除 \(PanelUI.displayPlatformName(acc.platform))？"
        alert.informativeText = snapshots > 0
            ? "它的 \(snapshots) 条粉丝快照会一起删除。删错了可以用 ⌘Z 撤销。"
            : "删错了可以用 ⌘Z 撤销。"
        alert.addButton(withTitle: "取消")
        let delete = alert.addButton(withTitle: "删除")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            if let onDeleteAccount = self.onDeleteAccount {
                onDeleteAccount(id)
            } else {
                _ = self.store.deleteAccount(id: id)
                self.reload()
                self.onMutated?()
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    /// Delete / forward-delete on the page (not while typing) deletes the selected account.
    override func keyDown(with event: NSEvent) {
        let typing = window?.firstResponder is NSText
        if !typing, [51, 117].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           deleteSelectedAccount() {
            return
        }
        super.keyDown(with: event)
    }
}
