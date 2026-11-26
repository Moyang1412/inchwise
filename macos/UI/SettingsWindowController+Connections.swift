import AppKit

/// 设置 › 账号与连接：API 密钥连通性测试、TikHub 本月已用额度进度条与本地环境体检。
extension SettingsWindowController {
    func connectionRows() -> [(String, NSView)] {
        let credentials = hooks.store.integrationCredentials
        var rows: [(String, NSView)] = IntegrationProvider.allCases.map { provider in
            let overrideKey = hooks.credentialOverride?(provider)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasOverride = (overrideKey?.isEmpty == false)
            let source = hasOverride ? "测试密钥已注入" : credentials.source(for: provider)
            let configured = hasOverride || source.hasPrefix("通过") || source.hasPrefix("已保存")
            let dotTint: NSColor = configured ? .systemGreen : .tertiaryLabelColor
            let status = StatusDotLabel(text: source, tint: dotTint)

            let feedback = connectionTestResults[provider] ?? .idle
            let testTitle = feedback == .testing ? "正在验证…" : "测试连接"
            let testBtn = button(testTitle, tip: "发起轻量只读请求验证 \(provider.rawValue) 密钥连通性") { [weak self] in
                self?.startConnectionTest(for: provider)
            }
            testBtn.isEnabled = configured && feedback != .testing
            testBtn.identifier = NSUserInterfaceItemIdentifier("settings.test-\(provider == .tikHub ? "tikhub" : "deepseek")")

            let topRow = NSStackView(views: [status, NSView(), testBtn])
            topRow.orientation = .horizontal
            topRow.alignment = .centerY
            topRow.spacing = 10

            var stackViews: [NSView] = [topRow]
            switch feedback {
            case .idle:
                break
            case .testing:
                stackViews.append(Self.note("正在连接 \(provider.rawValue)…"))
            case .success(let message):
                let okLabel = Self.note(message)
                okLabel.textColor = .systemGreen
                stackViews.append(okLabel)
            case .failure(let message):
                let errLabel = Self.note("验证失败：" + message)
                errLabel.textColor = .systemOrange
                stackViews.append(errLabel)
            }
            let column = Self.stack(stackViews)
            topRow.widthAnchor.constraint(lessThanOrEqualToConstant: 330).isActive = true
            return ("\(provider.rawValue)：", column)
        }

        rows.append(("本月额度：", quotaView(credentials: credentials)))

        let change = button("更改密钥…", tip: "粘贴或移除 DeepSeek / TikHub 的 API 密钥") { [weak self] in
            guard let self, let window = self.window else { return }
            IntegrationSettings.present(over: window, credentials: credentials) { [weak self] in self?.refresh() }
        }
        change.isEnabled = credentials.usesKeychain
        let hasLegacyKeychain = credentials.usesKeychain && IntegrationProvider.allCases.contains {
            credentials.configurationSource(for: $0) == .keychain
        }
        var keyButtons: [NSView] = [change]
        if hasLegacyKeychain {
            let migrate = button("转为免密保存…", tip: "把钥匙串里的现有密钥迁到本机 0600 私有文件，避免更新后反复弹钥匙串密码") { [weak self] in
                guard let self, let window = self.window else { return }
                do {
                    let moved = try credentials.migrateKeychainToLocalFile()
                    self.refresh()
                    if !moved.isEmpty {
                        let alert = NSAlert()
                        alert.messageText = "已改为免密保存"
                        alert.informativeText = "已将 \(moved.map(\.rawValue).joined(separator: "、")) 密钥迁入本机私有文件（0600），以后刷新和更新版本不再弹出钥匙串密码。"
                        alert.beginSheetModal(for: window)
                    }
                } catch {
                    let alert = NSAlert(error: error)
                    alert.beginSheetModal(for: window)
                }
            }
            keyButtons.append(migrate)
        }
        let buttonRow = NSStackView(views: keyButtons)
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 8
        rows.append(("", Self.stack([buttonRow, Self.note(credentials.usesKeychain
            ? (hasLegacyKeychain
                ? "当前密钥仍在钥匙串中；点「转为免密保存…」解锁最后一次后，后续刷新不再弹密码。"
                : "密钥默认保存在本机 0600 私有文件（免钥匙串弹窗）；环境变量优先。")
            : "独立工作区不访问本机凭据，请用启动进程的环境变量配置。")])))

        rows.append(("本地环境：", environmentView()))

        let accounts = button("管理账号…", tip: "打开「账号」页") { [hooks] in hooks.openAccounts() }
        rows.append(("平台账号：", Self.stack([accounts, Self.note("添加账号、导入粉丝快照、登录采集都在「账号」页。")])))
        return rows
    }

    private func quotaView(credentials: IntegrationCredentials) -> NSView {
        let support = hooks.budgetSupportDirectory
            ?? (credentials.usesKeychain ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first : nil)
        guard let support else {
            return Self.stack([Self.note("独立工作区不读取本机额度记录。")])
        }
        do {
            let usage = try FollowerAPI.monthlyUsage(support: support)
            let cost = Double(usage.used) * 0.01
            let usedText = ChineseNumberParser.format(usage.used)
            let limitText = ChineseNumberParser.format(usage.limit)
            let digits = NSTextField(labelWithString: "本月已用 \(usedText) / \(limitText) 次 · 约 $\(String(format: "%.2f", cost))")
            digits.font = ThemeTokens.Typography.secondaryDigits
            digits.textColor = usage.used >= usage.limit ? .systemRed : .labelColor
            digits.identifier = NSUserInterfaceItemIdentifier("settings.tikhub-quota")

            let fraction = Double(usage.used) / Double(max(1, usage.limit))
            let bar = QuotaProgressBar(fraction: fraction, overLimit: usage.used >= usage.limit)
            let note = Self.note("每月上限 5,000 次（约 $50）；超额将自动暂停请求以免超支。")
            return Self.stack([digits, bar, note])
        } catch {
            let warning = Self.note("额度记录异常：" + error.localizedDescription)
            warning.textColor = .systemOrange
            return Self.stack([warning])
        }
    }

    private func environmentView() -> NSView {
        let recheck = button(isCheckingEnvironment ? "正在检测…" : "重新检测", tip: "检测本机 yt-dlp、ffmpeg、Node.js 和 Chrome 状态") { [weak self] in
            self?.startEnvironmentCheck()
        }
        recheck.isEnabled = !isCheckingEnvironment
        recheck.identifier = NSUserInterfaceItemIdentifier("settings.env-recheck")

        let summaryText: String
        let summaryTint: NSColor
        if isCheckingEnvironment {
            summaryText = "正在检测…"
            summaryTint = .tertiaryLabelColor
        } else if let report = environmentReport {
            summaryText = "\(report.readyCount) / \(report.tools.count) 项已就绪"
            summaryTint = report.readyCount == report.tools.count ? .systemGreen : .systemOrange
        } else {
            summaryText = "打开此页时自动检测"
            summaryTint = .tertiaryLabelColor
        }
        let summaryDot = StatusDotLabel(text: summaryText, tint: summaryTint)
        let topRow = NSStackView(views: [recheck, summaryDot])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 10

        var items: [NSView] = [topRow]
        if let report = environmentReport {
            for tool in report.tools {
                items.append(contentsOf: environmentToolViews(tool))
            }
        } else {
            for name in ["yt-dlp", "ffmpeg", "Node.js", "Chrome"] {
                items.append(StatusDotLabel(text: "\(name)：检测中…", tint: .tertiaryLabelColor))
            }
        }
        return Self.stack(items)
    }

    private func environmentToolViews(_ tool: LocalEnvironmentCheck.ToolReport) -> [NSView] {
        switch tool.status {
        case .ready(let path, let version):
            let verPart = version.map { " · \($0)" } ?? ""
            let dot = StatusDotLabel(text: "\(tool.name)：已就绪\(verPart)", tint: .systemGreen)
            dot.toolTip = path
            return [dot]
        case .outdated(let path, let version, let requirement):
            let dot = StatusDotLabel(text: "\(tool.name)：版本过旧（\(version)）", tint: .systemOrange)
            dot.toolTip = path
            let hint = Self.note("要求 \(requirement)")
            return [dot, hint]
        case .missing(let hint):
            let dot = StatusDotLabel(text: "\(tool.name)：未检测到", tint: .systemOrange)
            return [dot, Self.note(hint)]
        }
    }

    func triggerEnvironmentCheckIfNeeded() {
        guard environmentReport == nil, !isCheckingEnvironment else { return }
        startEnvironmentCheck()
    }

    func startEnvironmentCheck() {
        environmentTask?.cancel()
        environmentGeneration &+= 1
        let generation = environmentGeneration
        isCheckingEnvironment = true
        refresh()
        environmentTask = Task { @MainActor [weak self] in
            await self?.runEnvironmentCheckNow(generation: generation)
        }
    }

    @MainActor
    func runEnvironmentCheckNow(generation: UInt64? = nil) async {
        let activeGeneration: UInt64
        if let generation {
            guard generation == environmentGeneration, !Task.isCancelled else { return }
            activeGeneration = generation
        } else {
            environmentTask?.cancel()
            environmentGeneration &+= 1
            activeGeneration = environmentGeneration
            isCheckingEnvironment = true
            refresh()
        }
        let checker = hooks.environmentChecker
        let report = await checker()
        guard activeGeneration == environmentGeneration, !Task.isCancelled else {
            if activeGeneration == environmentGeneration {
                isCheckingEnvironment = false
                environmentTask = nil
                refresh()
            }
            return
        }
        environmentReport = report
        isCheckingEnvironment = false
        environmentTask = nil
        refresh()
    }

    func startConnectionTest(for provider: IntegrationProvider) {
        connectionTasks[provider]?.cancel()
        connectionGenerations[provider, default: 0] &+= 1
        let generation = connectionGenerations[provider, default: 0]
        connectionTestResults[provider] = .testing
        refresh()
        connectionTasks[provider] = Task { @MainActor [weak self] in
            await self?.runConnectionTest(for: provider, generation: generation)
        }
    }

    @MainActor
    func runConnectionTest(for provider: IntegrationProvider, generation: UInt64? = nil) async {
        let activeGeneration: UInt64
        if let generation {
            guard generation == connectionGenerations[provider, default: 0], !Task.isCancelled else { return }
            activeGeneration = generation
        } else {
            connectionTasks[provider]?.cancel()
            connectionGenerations[provider, default: 0] &+= 1
            activeGeneration = connectionGenerations[provider, default: 0]
            connectionTestResults[provider] = .testing
            refresh()
        }
        defer {
            if activeGeneration == connectionGenerations[provider, default: 0] {
                connectionTasks[provider] = nil
            }
        }
        do {
            let key: String
            if let override = hooks.credentialOverride?(provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !override.isEmpty {
                key = override
            } else {
                key = try hooks.store.integrationCredentials.credential(for: provider)
            }
            let summary: String
            switch provider {
            case .tikHub:
                let diag = try await FollowerAPI.testTikHubConnection(key: key, transport: hooks.tikHubTransport)
                summary = diag.summary
            case .deepSeek:
                summary = try await DeepSeekClient(key: key, transport: hooks.deepSeekTransport).testConnection()
            }
            guard activeGeneration == connectionGenerations[provider, default: 0], !Task.isCancelled else { return }
            connectionTestResults[provider] = .success(summary)
        } catch is CancellationError {
            guard activeGeneration == connectionGenerations[provider, default: 0] else { return }
            connectionTestResults[provider] = .idle
            refresh()
            return
        } catch {
            guard activeGeneration == connectionGenerations[provider, default: 0], !Task.isCancelled else { return }
            connectionTestResults[provider] = .failure(error.localizedDescription)
        }
        refresh()
    }
}

private final class QuotaProgressBar: NSView {
    private let fraction: Double
    private let overLimit: Bool

    init(fraction: Double, overLimit: Bool) {
        self.fraction = min(1, max(0, fraction))
        self.overLimit = overLimit
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 320),
            heightAnchor.constraint(equalToConstant: 7),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        let trackRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = trackRect.height / 2
        let track = NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius)
        SketchStyle.subtlePaper.setFill()
        track.fill()
        SketchStyle.inkBorder.setStroke()
        track.lineWidth = 0.85
        track.stroke()

        let fillWidth = trackRect.width * fraction
        if fillWidth >= 2 {
            let fillRect = NSRect(x: trackRect.minX, y: trackRect.minY, width: fillWidth, height: trackRect.height)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
            let fillColor: NSColor = overLimit ? .systemRed : (fraction >= 0.85 ? .systemOrange : SketchStyle.primaryFill)
            fillColor.setFill()
            fillPath.fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
