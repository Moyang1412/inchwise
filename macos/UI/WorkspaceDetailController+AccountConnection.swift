import AppKit

/// 账号 › 连接… / 添加平台…: the account search-and-claim flow (TikHub lookup, candidate list, bind) runs in a sheet
/// over 账号, so you never leave the page you started from. Closing the sheet refreshes 账号.
extension WorkspaceDetailController {
    func presentAccountConnection(_ account: AccountRecord?) {
        guard let window = view.window else { followers.searchPrompt(account); return }
        if window.attachedSheet == nil {
            let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: [.titled, .resizable],
                                 backing: .buffered, defer: false)
            sheet.title = account.map { "连接 \(PanelUI.displayPlatformName($0.platform)) · \($0.brand)" } ?? "添加平台账号"
            sheet.minSize = NSSize(width: 620, height: 460)
            let content = NSView()
            followers.removeFromSuperview()
            followers.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(followers)
            let done = PanelUI.makeActionButton("完成", target: self, action: #selector(accountConnectionDoneTapped), prominent: true)
            done.keyEquivalent = "\u{1b}"
            done.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(done)
            NSLayoutConstraint.activate([
                followers.topAnchor.constraint(equalTo: content.topAnchor),
                followers.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                followers.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                followers.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -12),
                done.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                done.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            ])
            sheet.contentView = content
            followers.isHidden = false
            followers.reload()
            window.beginSheet(sheet) { [weak self] _ in
                self?.followers.removeFromSuperview()
                self?.accountsView.reload()
                self?.onMutated?()
            }
        }
        followers.searchPrompt(account)
    }

    func dismissAccountConnection() {
        guard let sheet = view.window?.attachedSheet, sheet.contentView?.subviews.contains(followers) == true else { return }
        view.window?.endSheet(sheet)
    }

    @objc func accountConnectionDoneTapped() { dismissAccountConnection() }
}
