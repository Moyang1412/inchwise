import AppKit

@MainActor
enum IntegrationSettings {
    static func present(over parent: NSWindow, credentials: IntegrationCredentials, onChange: @escaping () -> Void = {}) {
        guard parent.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "服务设置"
        alert.informativeText = "DeepSeek 和 TikHub 使用各自的 API 密钥。保存不会发起请求，也不会验证余额或权限。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: credentials.usesKeychain ? 200 : 96))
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
        ])

        var entries: [(provider: IntegrationProvider, field: NSSecureTextField, remove: NSButton)] = []
        for provider in IntegrationProvider.allCases {
            let heading = PanelUI.makeSectionTitle("\(provider.rawValue) · \(credentials.source(for: provider))")
            stack.addArrangedSubview(heading)
            guard credentials.usesKeychain else { continue }
            let field = NSSecureTextField(string: "")
            field.font = ThemeTokens.Typography.body
            field.placeholderString = "粘贴新密钥，留空则不修改"
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            let remove = NSButton(checkboxWithTitle: "移除这个服务的钥匙串密钥", target: nil, action: nil)
            stack.addArrangedSubview(remove)
            entries.append((provider, field, remove))
        }
        let localOnly = NSTextField(wrappingLabelWithString: credentials.usesKeychain
            ? "密钥仅保存在登录钥匙串。若同时设置了环境变量，优先使用环境变量。"
            : "独立工作区不访问本机钥匙串。可通过启动进程的环境变量配置服务。")
        localOnly.font = ThemeTokens.Typography.secondary
        localOnly.textColor = .secondaryLabelColor
        stack.addArrangedSubview(localOnly)
        localOnly.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        alert.accessoryView = accessory
        alert.buttons.first?.isEnabled = credentials.usesKeychain
        if !credentials.usesKeychain {
            alert.buttons.first?.toolTip = "此工作区使用环境变量配置密钥。"
        }
        alert.beginSheetModal(for: parent) { response in
            defer {
                for entry in entries { entry.field.stringValue = "" }
                onChange()
            }
            guard response == .alertFirstButtonReturn else { return }
            do {
                let changes = try entries.compactMap { entry -> (IntegrationProvider, String?)? in
                    let typed = entry.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if entry.remove.state == .on {
                        guard typed.isEmpty else { throw IntegrationError.message("不能同时替换和移除 \(entry.provider.rawValue) 密钥。") }
                        return (entry.provider, nil)
                    }
                    guard !typed.isEmpty else { return nil }
                    guard let valid = IntegrationCredentials.normalizedKey(typed) else {
                        throw IntegrationError.message("\(entry.provider.rawValue) 密钥格式不正确，请粘贴完整密钥，不带 Bearer 前缀。")
                    }
                    return (entry.provider, valid)
                }
                var saved: [String] = []
                do {
                    for (provider, value) in changes {
                        if let value { try credentials.save(value, for: provider) }
                        else { try credentials.remove(for: provider) }
                        saved.append(provider.rawValue)
                    }
                } catch {
                    let prefix = saved.isEmpty ? "" : "已更新：\(saved.joined(separator: "、"))。"
                    throw IntegrationError.message(prefix + error.localizedDescription)
                }
            } catch {
                let failure = NSAlert(error: error)
                failure.runModal()
            }
        }
    }
}
