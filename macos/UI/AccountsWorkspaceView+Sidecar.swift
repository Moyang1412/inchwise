import AppKit
import Foundation

extension AccountsWorkspaceView {
    func buildSidecarControlSection() {
        sidecarHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let card = PanelUI.makeCard(radius: 12)

        let title = PanelUI.makeActionButton(sidecarExpanded ? "收起采集与诊断" : "展开采集与诊断…", target: self, action: #selector(toggleSidecarDetails(_:)))
        let running = SidecarBridgeService.shared.isWidgetServerRunning
        let statusPill = PillBadgeView(
            text: running ? "小组件网关运行中" : "Sidecar 就绪",
            tint: running ? .systemGreen : ThemeTokens.brandBlue
        )
        let hdr = NSStackView(views: [title, statusPill, NSView()])
        hdr.orientation = .horizontal
        hdr.alignment = .centerY
        hdr.spacing = 8

        let loginModianBtn = PanelUI.makeActionButton("登录墨点 (9333)", target: self, action: #selector(loginModianChromeTapped))
        let loginMoyangBtn = PanelUI.makeActionButton("登录莫扬 (9334)", target: self, action: #selector(loginMoyangChromeTapped))
        let docModianBtn = PanelUI.makeActionButton("体检墨点", target: self, action: #selector(doctorModianTapped))
        let docMoyangBtn = PanelUI.makeActionButton("体检莫扬", target: self, action: #selector(doctorMoyangTapped))
        let row1 = NSStackView(views: [loginModianBtn, loginMoyangBtn, docModianBtn, docMoyangBtn, NSView()])
        row1.orientation = .horizontal
        row1.alignment = .centerY
        row1.spacing = 6

        let collectBtn = PanelUI.makeActionButton("采集双品牌 → 待审", target: self, action: #selector(collectSidecarTapped), prominent: true)
        let widgetBtn = PanelUI.makeActionButton(running ? "停止小组件" : "启动小组件 (:8787)", target: self, action: #selector(toggleWidgetServerTapped))
        let copyWidgetBtn = PanelUI.makeActionButton("复制小组件地址", target: self, action: #selector(copyWidgetInstallURLTapped))
        let row2 = NSStackView(views: [collectBtn, widgetBtn, copyWidgetBtn, NSView()])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 6

        for btn in [loginModianBtn, loginMoyangBtn, docModianBtn, docMoyangBtn, collectBtn, widgetBtn, copyWidgetBtn] {
            btn.controlSize = .small
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        sidecarStatusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        sidecarStatusLabel.textColor = .secondaryLabelColor
        sidecarStatusLabel.lineBreakMode = .byWordWrapping
        sidecarStatusLabel.maximumNumberOfLines = 10
        sidecarStatusLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let scanBtn = PanelUI.makeActionButton("扫描投递", target: self, action: #selector(scanAgentInboxTapped))
        let seedBtn = PanelUI.makeActionButton("补齐 7 端", target: self, action: #selector(seedExtendedAccountsTapped))
        let row3 = NSStackView(views: [scanBtn, seedBtn, NSView()])
        let details = NSStackView(views: [row1, row2, row3])
        details.orientation = .vertical
        details.alignment = .width
        details.spacing = 6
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

    @objc private func toggleSidecarDetails(_ sender: NSButton) {
        sidecarExpanded.toggle()
        sidecarDetails?.isHidden = !sidecarExpanded
        sender.title = sidecarExpanded ? "收起采集与诊断" : "展开采集与诊断…"
    }

    @objc func loginModianChromeTapped() {
        runLogin(brand: "墨点实验室")
    }

    @objc func loginMoyangChromeTapped() {
        runLogin(brand: "莫扬")
    }

    @objc func doctorModianTapped() {
        runDoctor(brand: "墨点实验室")
    }

    @objc func doctorMoyangTapped() {
        runDoctor(brand: "莫扬")
    }

    @objc func collectSidecarTapped() {
        sidecarStatusLabel.stringValue = "⏳ 正在从双品牌专用 Chrome 抓取粉丝与已发布播放，写入 CutLoom 待审队列…"
        let root = store.appRoot
        SidecarBridgeService.shared.collectTelemetry(brand: nil, appRoot: root) { [weak self] res in
            guard let self else { return }
            self.store.load()
            self.reload()
            self.onMutated?()
            if res.ok {
                self.sidecarStatusLabel.stringValue = "✅ 采集完成并已投递至待审队列（请在本页上方与「今天」页核对采纳）。\n" + res.output.prefix(280)
            } else {
                self.sidecarStatusLabel.stringValue = "❌ 采集异常：\(res.errorText.isEmpty ? res.output : res.errorText)"
            }
        }
    }

    @objc func toggleWidgetServerTapped() {
        let out = SidecarBridgeService.shared.toggleWidgetServer(appRoot: store.appRoot)
        sidecarStatusLabel.stringValue = out.message
        buildSidecarControlSection()
    }

    @objc func copyWidgetInstallURLTapped() {
        guard let urlStr = SidecarBridgeService.shared.widgetInstallURLString() else {
            sidecarStatusLabel.stringValue = "⚠ 未定位到 sidecar/config.json 或缺少 widgetToken"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlStr, forType: .string)
        sidecarStatusLabel.stringValue = "已复制 iPhone Scriptable 小组件安装地址：\(urlStr)"
        if let url = URL(string: urlStr), SidecarBridgeService.shared.isWidgetServerRunning {
            NSWorkspace.shared.open(url)
        }
    }

    private func runLogin(brand: String) {
        sidecarStatusLabel.stringValue = "⏳ 正在唤醒「\(brand)」专用 Chrome 窗口并打开 7 端登录页…"
        SidecarBridgeService.shared.openBrandLogin(brand: brand, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            if res.ok {
                self.sidecarStatusLabel.stringValue = "✅ \(res.output)"
            } else {
                self.sidecarStatusLabel.stringValue = "❌ 打开失败：\(res.errorText.isEmpty ? res.output : res.errorText)"
            }
        }
    }

    private func runDoctor(brand: String) {
        sidecarStatusLabel.stringValue = "⏳ 正在对「\(brand)」专用 Chrome 执行 7 端登录态体检（约 15–60 秒）…"
        SidecarBridgeService.shared.runDoctor(brand: brand, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            if !res.output.isEmpty {
                self.sidecarStatusLabel.stringValue = res.output
            } else {
                self.sidecarStatusLabel.stringValue = res.ok ? "✅ 体检完成" : "❌ 体检失败：\(res.errorText)"
            }
        }
    }
}
