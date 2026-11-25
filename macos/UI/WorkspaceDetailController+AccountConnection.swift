import AppKit

/// 账号 › 新增账号 / 添加平台 / 连接 / 编辑: handled by the unified Minimalist Monochrome Sketchbook sheet
/// (`AccountConnectSheet`), keeping every flow in one place without leaving 账号.
extension WorkspaceDetailController {
    func presentAccountConnectSheet(brand: String? = nil, account: AccountRecord? = nil, editing: AccountRecord? = nil) {
        let mode: AccountConnectSheet.Mode
        if let editing {
            mode = .edit(editing)
        } else if let account {
            mode = .connect(account)
        } else {
            mode = .create(preselectedBrand: brand)
        }
        let sheet = AccountConnectSheet(store: store, mode: mode)
        sheet.onConnected = { [weak self] saved in
            guard let self else { return }
            self.store.selectedAccountID = saved.id
            self.accountsView.reload()
            self.onMutated?()
        }
        sheet.onOpenSidecarLogin = { [weak self] saved in
            self?.accountsView.openSidecarLogin(for: saved)
        }
        accountConnectSheet = sheet
        sheet.present(in: view.window) { [weak self] in
            self?.accountConnectSheet = nil
            self?.accountsView.reload()
            self?.onMutated?()
        }
    }

    func dismissAccountConnectSheet() {
        accountConnectSheet?.dismiss()
        accountConnectSheet = nil
    }
}
