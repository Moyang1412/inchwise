import AppKit

/// 账号 › 对标账号: other people's accounts on the selected platform, each with its followers, the week's change, how
/// its newest videos do against yours, and its three most-played recent videos. Adding one and 刷新 spend TikHub quota
/// (two requests per account); everything shown is from the last fetch.
final class BenchmarkSection: NSView {
    private let store: WorkspaceStore
    private let stack = NSStackView()
    private let rowsHost = NSStackView()
    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "对标账号")
        label.font = ThemeTokens.Typography.listTitle
        return label
    }()
    private let metaLabel = PanelUI.makeInlineCaption("", size: 11, horizontalCompression: .defaultLow)
    private lazy var addButton = PanelUI.makeInlineButton("添加…", target: self, action: #selector(addTapped))
    private lazy var refreshButton = PanelUI.makeInlineButton("刷新", target: self, action: #selector(refreshTapped))
    private var account: AccountRecord?
    private var busy = false
    private var status = ""
    private var targets: [ClosureTarget] = []

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("accounts.benchmarks")
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        PanelUI.pinFill(stack, inside: self)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let header = NSStackView(views: [titleLabel, metaLabel, NSView(), refreshButton, addButton])
        header.alignment = .firstBaseline
        header.spacing = ThemeTokens.Spacing.sm
        PanelUI.addFullWidthRow(header, to: stack)
        rowsHost.orientation = .vertical
        rowsHost.alignment = .width
        rowsHost.spacing = 8
        PanelUI.addFullWidthRow(rowsHost, to: stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(account: AccountRecord?) {
        self.account = account
        render()
    }

    private var platform: String? { account.map { PanelUI.displayPlatformName($0.platform) } }
    private var shown: [BenchmarkAccount] { platform.map { store.benchmarkAccounts(platform: $0) } ?? [] }

    /// The selected account's own usual: the median of its videos at least a day old.
    private func ownMedian() -> (Double, String)? {
        guard let account else { return nil }
        let works = store.publishedWorks(accountID: account.id).filter {
            guard let published = $0.publishedAt else { return false }
            return Date().timeIntervalSince(published) >= 86_400
        }
        let basis = works.first?.reviewBasis.label ?? "播放"
        let values = works.compactMap { $0.reviewBasis.label == basis ? $0.reviewBasis.value.map(Double.init) : nil }
        return values.count >= 3 ? WorkComparison.median(values).map { ($0, basis) } : nil
    }

    func render() {
        targets.removeAll()
        rowsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isHidden = account == nil
        let benchmarks = shown
        let cost = benchmarks.count * BenchmarkRefresher.requestsPerAccount
        refreshButton.isHidden = benchmarks.isEmpty
        refreshButton.isEnabled = !busy && store.integrationCredentials.usesKeychain
        refreshButton.title = busy ? "正在刷新…" : "刷新（\(cost) 次额度）"
        refreshButton.toolTip = "每个对标账号取一次粉丝数和最新一页作品，各 1 次 TikHub 额度"
        addButton.isEnabled = !busy && store.integrationCredentials.usesKeychain
        addButton.toolTip = store.integrationCredentials.usesKeychain ? "粘贴同平台对方主页的链接" : "独立工作区不联网，加不了对标账号"
        metaLabel.stringValue = status.isEmpty ? (benchmarks.isEmpty ? "看看同平台别人的作品表现，和你的平常比" : "\(platform ?? "") · \(benchmarks.count) 个") : status
        let own = ownMedian()
        for benchmark in benchmarks { PanelUI.addFullWidthRow(row(store.benchmarkSummary(benchmark), own: own), to: rowsHost) }
    }

    private func row(_ summary: BenchmarkSummary, own: (Double, String)?) -> NSView {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        let name = NSTextField(labelWithString: summary.account.name)
        name.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        // The facts after it truncate first; the name keeps its width.
        name.setContentCompressionResistancePriority(.init(700), for: .horizontal)
        var facts: [String] = []
        if let followers = summary.followers { facts.append("粉丝 \(PanelUI.formatMetricNumber(followers, compact: true))") }
        if let delta = summary.weekDelta { facts.append("一周 \(WeeklyReport.signed(delta))") }
        if let fetched = summary.worksFetchedAt { facts.append("\(AccountWorksSection.relative(fetched))更新") }
        if facts.isEmpty { facts.append(busy ? "正在取…" : "还没取到数据，点「刷新」") }
        let meta = PanelUI.makeInlineCaption(facts.joined(separator: " · "), size: 11.5, horizontalCompression: .defaultLow)
        meta.textColor = .secondaryLabelColor
        meta.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let more = NSButton(title: "", target: nil, action: nil)
        more.bezelStyle = .inline
        more.isBordered = false
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "更多")
        more.toolTip = "打开主页或移除"
        let menuTarget = ClosureTarget { [weak self, weak more] _ in
            guard let self, let more else { return }
            self.showMenu(for: summary.account, from: more)
        }
        targets.append(menuTarget)
        more.target = menuTarget
        more.action = #selector(ClosureTarget.fire(_:))
        let top = NSStackView(views: [name, meta, NSView(), more])
        top.alignment = .firstBaseline
        top.spacing = 8
        var rows: [NSView] = [top]

        if let theirs = summary.medianCount() {
            var text = "最近作品\(summary.basis)中位数 \(PanelUI.formatMetricNumber(Int(theirs.rounded()), compact: true))"
            if let (mine, basis) = own, basis == summary.basis, mine > 0 {
                let ratio = theirs / mine
                text += ratio >= 1.05 ? "，是你的 \(String(format: "%.1f", ratio)) 倍" : ratio <= 0.95 ? "，你的是它的 \(String(format: "%.1f", 1 / ratio)) 倍" : "，和你差不多"
            }
            let line = PanelUI.makeInlineCaption(text, size: 12, horizontalCompression: .defaultLow)
            rows.append(line)
        }
        let top3 = summary.works.sorted {
            let left = summary.basis == "赞" ? ($0.likes ?? 0) : ($0.views ?? 0)
            let right = summary.basis == "赞" ? ($1.likes ?? 0) : ($1.views ?? 0)
            return left > right
        }.prefix(3)
        for work in top3 {
            let value = summary.basis == "赞" ? work.likes : work.views
            let label = "「\(work.title)」" + (value.map { " · \(summary.basis == "赞" ? "赞 " : "")\(PanelUI.formatMetricNumber($0, compact: true))" } ?? "")
                + (work.publishedAt.map { " · \(PublishedWorkFormat.day($0))" } ?? "")
            let url = work.url.flatMap(URL.init(string:))
            let target = ClosureTarget { _ in if let url { NSWorkspace.shared.open(url) } }
            targets.append(target)
            let button = PanelUI.makeInlineButton(label, target: target, action: #selector(ClosureTarget.fire(_:)))
            button.font = NSFont.systemFont(ofSize: 12)
            button.lineBreakMode = .byTruncatingTail
            button.setContentCompressionResistancePriority(.init(200), for: .horizontal)
            button.toolTip = url == nil ? nil : "在平台打开"
            button.isEnabled = url != nil
            rows.append(button)
        }
        let column = NSStackView(views: rows)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 4
        top.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        PanelUI.pin(column, inside: card, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 10))
        return card
    }

    private func showMenu(for account: BenchmarkAccount, from view: NSView) {
        let menu = NSMenu()
        if let url = account.url.flatMap(URL.init(string:)) {
            let open = NSMenuItem(title: "打开主页", action: #selector(ClosureTarget.fire(_:)), keyEquivalent: "")
            let target = ClosureTarget { _ in NSWorkspace.shared.open(url) }
            targets.append(target)
            open.target = target
            menu.addItem(open)
        }
        let remove = NSMenuItem(title: "移除「\(account.name)」…", action: #selector(ClosureTarget.fire(_:)), keyEquivalent: "")
        let target = ClosureTarget { [weak self] _ in
            self?.confirmRemoveBenchmark(account)
        }
        targets.append(target)
        remove.target = target
        menu.addItem(remove)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    private func confirmRemoveBenchmark(_ account: BenchmarkAccount) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "移除对标账号「\(account.name)」？"
        alert.informativeText = "会删除已缓存的粉丝与近期作品记录，不会影响你自己的账号数据。"
        alert.addButton(withTitle: "取消")
        let remove = alert.addButton(withTitle: "移除")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            do { try self.store.removeBenchmark(id: account.id); self.status = "" } catch { self.status = error.localizedDescription }
            if self.window != nil { Motion.crossfade(self.rowsHost, duration: Motion.quick, key: "benchmarks.render") }
            self.render()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    @objc private func refreshTapped() {
        guard !busy, store.integrationCredentials.usesKeychain else { return }
        let ids = shown.map(\.id)
        busy = true
        status = ""
        render()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await BenchmarkRefresher.refresh(store: self.store, ids: ids)
            self.busy = false
            self.status = outcome.summary
            self.render()
        }
    }

    @objc private func addTapped() {
        guard let platform, let window else { return }
        let alert = NSAlert()
        alert.messageText = "添加\(platform)对标账号"
        alert.informativeText = "粘贴对方\(platform)主页的链接\(platform == "B站" ? "，或直接填 UID" : "")。添加后会马上取一次粉丝和最新作品（2 次 TikHub 额度）；"
            + "短链接要多用 1 次额度先解析。对标账号只在这里和你比，不算进今天、菜单栏和小组件。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = platform == "B站" ? "https://space.bilibili.com/…" : "主页链接"
        alert.accessoryView = field
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.add(field.stringValue, platform: platform)
        }
    }

    private func add(_ input: String, platform: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        busy = true
        status = "正在添加…"
        render()
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.busy = false; self.render() }
            do {
                var binding = BenchmarkAccount.parse(text, platform: platform)
                var name = ""
                if binding == nil {
                    let resolved = try await BenchmarkRefresher.resolve(text, platform: platform, store: self.store)
                    binding = resolved.id
                    name = resolved.name
                }
                guard let binding else { return }
                if self.store.accounts.contains(where: { PanelUI.displayPlatformName($0.platform) == platform
                    && FollowerRefreshCoordinator.binding(for: $0, in: self.store) == binding }) {
                    self.status = "这是你自己的账号，不用加成对标。"
                    return
                }
                let url = text.hasPrefix("http") ? text : nil
                let account = try self.store.addBenchmark(platform: platform, binding: binding, name: name, url: url)
                self.busy = false
                self.status = "正在取「\(account.name)」的数据…"
                self.render()
                self.busy = true
                self.status = (await BenchmarkRefresher.refresh(store: self.store, ids: [account.id])).summary
            } catch {
                self.status = error.localizedDescription
            }
        }
    }
}
