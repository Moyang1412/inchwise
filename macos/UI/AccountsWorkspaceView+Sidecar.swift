import AppKit
import Foundation

extension AccountsWorkspaceView {
    /// 浏览器助手 (the sidecar): a separate, logged-in Chrome per account. It reads followers and plays from the pages you're signed in to
    /// (no TikHub quota) and hands them to 待审. Rows come
    /// from 积微's own accounts, matched to the sidecar's browser profiles by name.
    func buildSidecarControlSection() {
        sidecarHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let card = PanelUI.makeCard(radius: 12, raised: true)

        let title = PanelUI.makeActionButton(sidecarExpanded ? "收起浏览器助手" : "浏览器助手：从已登录的网页取数据…", target: self,
                                             action: #selector(toggleSidecarDetails(_:)))
        let running = SidecarBridgeService.shared.isWidgetServerRunning
        let statusPill = StatusDotLabel(text: running ? "小组件网关运行中" : "不花 TikHub 额度",
                                        tint: running ? .systemGreen : NSColor.systemGray)
        let hdr = NSStackView(views: [title, statusPill, NSView()])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.spacing = 8

        let explain = PanelUI.makeCaption("浏览器助手是积微旁边的一个小程序（用 Node.js 运行），会为每个账号开一个单独的 Chrome。你在里面登录一次各平台，之后它从登录后的页面读粉丝数和评论。"
                                          + "粉丝数直接生效，「今天」和曲线跟着更新（不会改你手填的数）。和 TikHub 两种方式可以同时用。它只读，不会替你发布或评论。", size: 11)

        // Rows (and the config read) only while expanded: this section is rebuilt on every 账号 reload.
        var brandRows: [NSView] = []
        if sidecarExpanded {
            let profiles = SidecarBridgeService.shared.profileNames()
            var platformsByBrand: [String: [String]] = [:]
            var order: [String] = []
            for account in store.accounts where account.enabled {
                if platformsByBrand[account.brand] == nil { order.append(account.brand) }
                let name = PanelUI.displayPlatformName(account.platform)
                if !(platformsByBrand[account.brand] ?? []).contains(name) { platformsByBrand[account.brand, default: []].append(name) }
            }
            brandRows = order.prefix(12).map {
                sidecarBrandRow(brand: $0, platforms: platformsByBrand[$0] ?? [], profile: SidecarBridgeService.profile(for: $0, in: profiles))
            }
        }

        let collectBtn = PanelUI.makeActionButton("用登录账号刷新全部", target: self, action: #selector(collectSidecarTapped))
        let widgetBtn = PanelUI.makeActionButton(running ? "停止小组件" : "启动 iPhone 小组件", target: self, action: #selector(toggleWidgetServerTapped))
        let copyWidgetBtn = PanelUI.makeActionButton("复制小组件地址", target: self, action: #selector(copyWidgetInstallURLTapped))
        let scanBtn = PanelUI.makeActionButton("扫描投递", target: self, action: #selector(scanAgentInboxTapped))
        let actions = NSStackView(views: [collectBtn, widgetBtn, copyWidgetBtn, scanBtn, NSView()])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 6
        for btn in [collectBtn, widgetBtn, copyWidgetBtn, scanBtn] {
            btn.controlSize = .small
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        actions.setClippingResistancePriority(.defaultLow, for: .horizontal)
        [scanBtn, copyWidgetBtn].enumerated().forEach { index, view in
            actions.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: Float(800 + index * 50)), for: view)
        }

        sidecarStatusLabel.font = ThemeTokens.Typography.caption
        sidecarStatusLabel.textColor = .secondaryLabelColor
        sidecarStatusLabel.lineBreakMode = .byWordWrapping
        sidecarStatusLabel.maximumNumberOfLines = 10
        sidecarStatusLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        // No usable Node.js (found on the last try): say why, and let the user point at the node they have.
        var nodeRow: [NSView] = []
        let problem = SidecarBridgeService.shared.lastNodeProblem
        if sidecarExpanded, !problem.isEmpty {
            let note = PanelUI.makeCaption(problem, size: 11)
            note.textColor = .systemOrange
            let pick = PanelUI.makeActionButton("选择 node…", target: self, action: #selector(pickNodeTapped))
            pick.controlSize = .small
            pick.identifier = NSUserInterfaceItemIdentifier("accounts.sidecar.pick-node")
            pick.setContentCompressionResistancePriority(.required, for: .horizontal)
            note.setContentCompressionResistancePriority(.init(249), for: .horizontal)
            let row = NSStackView(views: [note, pick])
            row.alignment = .centerY
            row.spacing = 8
            nodeRow = [row]
        }
        let details = NSStackView(views: [explain] + nodeRow + brandRows + [actions])
        details.orientation = .vertical
        details.alignment = .width
        details.spacing = 8
        details.isHidden = !sidecarExpanded
        sidecarDetails = details
        let stack = NSStackView(views: [hdr, details, sidecarStatusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        [hdr, details, sidecarStatusLabel].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }

        PanelUI.pin(stack, inside: card, insets: NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14))
        PanelUI.addFullWidthRow(card, to: sidecarHost)
    }

    /// One account: its photo, its name as 积微 shows it, the platforms it has here, and 登录 / 体检 / 采集.
    private func sidecarBrandRow(brand: String, platforms: [String], profile: String?) -> NSView {
        let avatar = BrandAvatarView.forBrand(brand, store: store, diameter: 22)
        let name = NSTextField(labelWithString: brand)
        name.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let detailText = platforms.joined(separator: "、") + (profile == nil ? " · 首次点击自动开通浏览器" : "")
        let detail = PanelUI.makeInlineCaption(detailText, size: 11, horizontalCompression: .defaultLow)
        detail.toolTip = detail.stringValue
        var views: [NSView] = [avatar, name, detail, NSView()]
        for (title, action) in [("登录", #selector(sidecarLoginTapped(_:))), ("体检", #selector(sidecarDoctorTapped(_:))),
                                ("采集", #selector(sidecarCollectTapped(_:))), ("拉评论", #selector(sidecarCommentsTapped(_:)))] {
            let button = PanelUI.makeActionButton(title, target: self, action: action)
            button.controlSize = .small
            button.identifier = NSUserInterfaceItemIdentifier(profile ?? brand)
            button.toolTip = brand
            button.isEnabled = true
            views.append(button)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    func openSidecarLogin(for account: AccountRecord) {
        sidecarExpanded = true
        sidecarRenderKey = nil
        reload()
        let profiles = SidecarBridgeService.shared.profileNames()
        let resolved = SidecarBridgeService.profile(for: account.brand, in: profiles) ?? account.brand
        runLogin(brand: resolved, shownAs: account.brand)
    }

    /// 「选择 node…」: an open panel at the usual folders; the choice is checked (version ≥ 22.5) and remembered.
    @objc func pickNodeTapped() {
        let panel = NSOpenPanel()
        panel.message = "选择 node 可执行文件（在终端里运行 which node 可以看到它在哪）"
        panel.prompt = "使用这个 node"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sidecarStatusLabel.stringValue = "正在检查这个 node…"
        SidecarBridgeService.shared.useNode(at: url) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .found(_, let version):
                self.sidecarStatusLabel.stringValue = "已改用 Node.js \(version)（\(url.path)），可以重新点「登录」了。"
            case .tooOld, .missing:
                UserDefaults.standard.removeObject(forKey: NodeLocator.overrideKey)
                self.sidecarStatusLabel.stringValue = SidecarBridgeService.problem(for: outcome)
            }
            self.sidecarRenderKey = nil
            self.reload()
        }
    }

    @objc private func toggleSidecarDetails(_ sender: NSButton) {
        sidecarExpanded.toggle()
        sidecarRenderKey = nil
        if window != nil { Motion.crossfade(sidecarHost, duration: Motion.reveal, key: "sidecar.toggle") }
        reload()
    }

    @objc private func sidecarLoginTapped(_ sender: NSButton) {
        guard let profile = sender.identifier?.rawValue, !profile.isEmpty else { return }
        runLogin(brand: profile, shownAs: sender.toolTip ?? profile)
    }

    @objc private func sidecarDoctorTapped(_ sender: NSButton) {
        guard let profile = sender.identifier?.rawValue, !profile.isEmpty else { return }
        runDoctor(brand: profile, shownAs: sender.toolTip ?? profile)
    }

    /// Every listed work's comments for this account's brand, one after another — saved on this Mac for 复盘.
    @objc private func sidecarCommentsTapped(_ sender: NSButton) {
        guard let profile = sender.identifier?.rawValue, !profile.isEmpty else { return }
        let shown = sender.toolTip ?? profile
        sidecarStatusLabel.stringValue = "正在用「\(shown)」的专用 Chrome 逐条读作品评论，作品多时要几分钟…"
        SidecarBridgeService.shared.collectComments(brand: profile, targetBrand: shown, work: nil, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            let summary = WorkComments.summary(from: res.output)
            self.sidecarStatusLabel.stringValue = res.ok
                ? "「\(shown)」" + (summary ?? "评论拉取完成") + (summary?.hasPrefix("拉到") == true ? "到「复盘」里点开作品就能看。" : "")
                : "「\(shown)」拉评论失败：\(res.errorText.isEmpty ? (summary ?? res.output) : res.errorText)"
            // 复盘 may already show one of these works: let it read the new files.
            self.onMutated?()
        }
    }

    @objc private func sidecarCollectTapped(_ sender: NSButton) {
        guard let profile = sender.identifier?.rawValue, !profile.isEmpty else { return }
        let shown = sender.toolTip ?? profile
        sidecarStatusLabel.stringValue = "正在从「\(shown)」的专用 Chrome 读取粉丝与播放…"
        SidecarBridgeService.shared.collectTelemetry(brand: profile, targetBrand: shown, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            self.sidecarStatusLabel.stringValue = res.ok
                ? "「\(shown)」" + (SidecarCollectReport.summary(from: res.output) ?? "采集完成。")
                : "「\(shown)」采集异常：\(res.errorText.isEmpty ? res.output : res.errorText)"
            self.store.load()
            self.reload()
            self.onMutated?()
        }
    }

    @objc func collectSidecarTapped() {
        sidecarStatusLabel.stringValue = "正在从所有账号的专用 Chrome 读取粉丝与播放…"
        let root = store.appRoot
        SidecarBridgeService.shared.collectTelemetry(brand: nil, appRoot: root) { [weak self] res in
            guard let self else { return }
            self.store.load()
            self.reload()
            self.onMutated?()
            if res.ok {
                self.sidecarStatusLabel.stringValue = SidecarCollectReport.summary(from: res.output) ?? "采集完成。"
            } else {
                self.sidecarStatusLabel.stringValue = "采集异常：\(res.errorText.isEmpty ? res.output : res.errorText)"
            }
        }
    }

    @objc func toggleWidgetServerTapped() {
        SidecarBridgeService.shared.toggleWidgetServer(appRoot: store.appRoot) { [weak self] out in
            guard let self else { return }
            self.sidecarStatusLabel.stringValue = out.message
            self.sidecarRenderKey = nil
            self.reload()
        }
    }

    @objc func copyWidgetInstallURLTapped() {
        guard let urlStr = SidecarBridgeService.shared.widgetInstallURLString() else {
            sidecarStatusLabel.stringValue = "未定位到 sidecar/config.json 或缺少 widgetToken"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlStr, forType: .string)
        sidecarStatusLabel.stringValue = "已复制 iPhone Scriptable 小组件安装地址：\(urlStr)"
        if let url = URL(string: urlStr), SidecarBridgeService.shared.isWidgetServerRunning {
            NSWorkspace.shared.open(url)
        }
    }

    private func runLogin(brand: String, shownAs shown: String) {
        sidecarStatusLabel.stringValue = "正在打开「\(shown)」的专用 Chrome 和已添加平台的登录页…"
        SidecarBridgeService.shared.openBrandLogin(brand: brand, targetBrand: shown, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            self.sidecarRenderKey = nil
            if res.ok {
                self.sidecarStatusLabel.stringValue = res.output
            } else {
                self.sidecarStatusLabel.stringValue = "打开失败：\(res.errorText.isEmpty ? res.output : res.errorText)"
            }
            self.reload()
        }
    }

    private func runDoctor(brand: String, shownAs shown: String) {
        sidecarStatusLabel.stringValue = "正在检查「\(shown)」的专用 Chrome 里各平台是否还登录着（约 15–60 秒）…"
        SidecarBridgeService.shared.runDoctor(brand: brand, targetBrand: shown, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            self.sidecarRenderKey = nil
            if !res.output.isEmpty {
                self.sidecarStatusLabel.stringValue = res.output
                    .replacingOccurrences(of: "：✅ ", with: "：")
                    .replacingOccurrences(of: "：❌ ", with: "：登录检查失败 · ")
            } else {
                self.sidecarStatusLabel.stringValue = res.ok ? "体检完成" : "体检失败：\(res.errorText)"
            }
            self.reload()
        }
    }
}
