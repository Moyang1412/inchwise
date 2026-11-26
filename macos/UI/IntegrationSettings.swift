import AppKit

@MainActor
private final class KeyEntryBinder: NSObject, NSTextFieldDelegate {
    let field: NSSecureTextField
    let remove: NSButton?

    init(field: NSSecureTextField, remove: NSButton?) {
        self.field = field
        self.remove = remove
        super.init()
        field.delegate = self
        remove?.target = self
        remove?.action = #selector(removeToggled)
    }

    @objc private func removeToggled() {
        let removing = remove?.state == .on
        if removing { field.stringValue = "" }
        field.isEnabled = !removing
    }

    func controlTextDidChange(_ obj: Notification) {
        if !field.stringValue.isEmpty, remove?.state == .on {
            remove?.state = .off
            field.isEnabled = true
        }
    }
}

@MainActor
enum IntegrationSettings {
    static func present(over parent: NSWindow, credentials: IntegrationCredentials, onChange: @escaping () -> Void = {}) {
        guard parent.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "服务设置"
        alert.informativeText = "DeepSeek 和 TikHub 使用各自的 API 密钥。保存不会发起请求，也不会验证余额或权限。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 100))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        accessory.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: accessory.topAnchor, constant: 6),
            stack.leadingAnchor.constraint(equalTo: accessory.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: accessory.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: accessory.bottomAnchor, constant: -4),
        ])

        var entries: [(provider: IntegrationProvider, field: NSSecureTextField, remove: NSButton?, binder: KeyEntryBinder)] = []
        for provider in IntegrationProvider.allCases {
            let sourceKind = credentials.configurationSource(for: provider)
            let heading = PanelUI.makeSectionTitle("\(provider.rawValue) · \(credentials.source(for: provider))")
            stack.addArrangedSubview(heading)
            guard credentials.usesKeychain else { continue }
            let field = NSSecureTextField(string: "")
            field.font = ThemeTokens.Typography.body
            let isSaved = sourceKind == .localFile || sourceKind == .keychain
            field.placeholderString = isSaved ? "粘贴新密钥以替换，留空则不修改" : "粘贴完整 API 密钥（不含 Bearer 前缀）"
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            let hasSavedKey = sourceKind == .localFile || sourceKind == .keychain || sourceKind == .keychainUnreadable
            var removeBtn: NSButton?
            if hasSavedKey {
                let remove = NSButton(checkboxWithTitle: "移除这个服务的已保存密钥", target: nil, action: nil)
                stack.addArrangedSubview(remove)
                removeBtn = remove
            }
            let binder = KeyEntryBinder(field: field, remove: removeBtn)
            entries.append((provider, field, removeBtn, binder))
        }
        var preferLocalFileBox: NSButton?
        if credentials.usesKeychain {
            let box = NSButton(checkboxWithTitle: "免钥匙串弹窗：保存到本机私有文件（仅当前用户 0600 可读，推荐）", target: nil, action: nil)
            box.state = .on
            stack.addArrangedSubview(box)
            preferLocalFileBox = box
        }
        let localOnly = NSTextField(wrappingLabelWithString: credentials.usesKeychain
            ? "默认写入本机私有文件（权限 0600），软件更新后不再反复弹出 macOS 钥匙串密码；取消勾选则保存到登录钥匙串。环境变量始终优先。"
            : "独立工作区不访问本机凭据。可通过启动进程的环境变量配置服务。")
        localOnly.font = ThemeTokens.Typography.secondary
        localOnly.textColor = .secondaryLabelColor
        stack.addArrangedSubview(localOnly)
        localOnly.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        accessory.layoutSubtreeIfNeeded()
        accessory.frame = NSRect(x: 0, y: 0, width: 430, height: max(88, ceil(stack.fittingSize.height) + 12))
        alert.accessoryView = accessory
        alert.buttons.first?.isEnabled = credentials.usesKeychain
        if !credentials.usesKeychain {
            alert.buttons.first?.toolTip = "此工作区使用环境变量配置密钥。"
        }
        alert.beginSheetModal(for: parent) { response in
            defer {
                for entry in entries { entry.field.stringValue = "" }
                _ = entries.count // keep binders alive for the lifetime of the sheet
                onChange()
            }
            guard response == .alertFirstButtonReturn else { return }
            do {
                let changes = try entries.compactMap { entry -> (IntegrationProvider, String?)? in
                    let typed = entry.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if entry.remove?.state == .on {
                        guard typed.isEmpty else { throw IntegrationError.message("不能同时替换和移除 \(entry.provider.rawValue) 密钥。") }
                        return (entry.provider, nil)
                    }
                    guard !typed.isEmpty else { return nil }
                    guard let valid = IntegrationCredentials.normalizedKey(typed) else {
                        throw IntegrationError.message("\(entry.provider.rawValue) 密钥格式不正确，请粘贴完整密钥，不带 Bearer 前缀。")
                    }
                    return (entry.provider, valid)
                }
                let preferLocal = preferLocalFileBox?.state != .off
                var saved: [String] = []
                do {
                    for (provider, value) in changes {
                        if let value { try credentials.save(value, for: provider, preferLocalFile: preferLocal) }
                        else { try credentials.remove(for: provider) }
                        saved.append(provider.rawValue)
                    }
                } catch {
                    let prefix = saved.isEmpty ? "" : "已更新：\(saved.joined(separator: "、"))。"
                    throw IntegrationError.message(prefix + error.localizedDescription)
                }
            } catch {
                Task { @MainActor in
                    let failure = NSAlert(error: error)
                    failure.beginSheetModal(for: parent)
                }
            }
        }
    }
}
