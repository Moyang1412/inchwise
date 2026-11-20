import AppKit

private final class DashboardButton: InlineActionButton {
    var handler: (() -> Void)?
    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero); self.title = title; bezelStyle = .rounded; target = self; action = #selector(tapped)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { handler?() }
}

final class FollowerDashboard: NSView, NSTextFieldDelegate {
    private lazy var refreshButton = DashboardButton("刷新全部") { [weak self] in self?.refresh(manual: true) }
    private var noteStatusExpiry: DispatchSourceTimer?
    let store: WorkspaceStore
    private let defaults: UserDefaults
    private let scrollView: NSScrollView
    let stack: NSStackView
    let status = NSTextField(wrappingLabelWithString: "")
    let note = NSTextField()
    var browse: (() -> Void)?
    var manage: (() -> Void)?
    private var busy = false
    private var requestTask: Task<Void, Never>?
    private var attempted = ""
    private var context = ""
    private var contextTitle = "全部账号"
    private var drafts = [String:String]()
    lazy var noteDrafts = EditDrafts(store: store)
    private var works = [FollowerWork]()
    private var activeAccount: AccountRecord?
    private var choices = [(String,String,String,String,String?)]()
    private var query = ""
    private var avatarURLs = [String:URL]()
    private let images = NSCache<NSURL,NSImage>()
    private var failures = [String:String]()
    private var platformHeaders: [String: NSView] = [:]
    private var pendingPlatformFocus: String?
    private var landingY: CGFloat?
    private(set) var focusedPlatform: String?

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        let (scroll, stack) = PanelUI.makeScrollStack(spacing: 16, insets: PanelUI.overviewInsets, maximumWidth: PanelUI.overviewWidth)
        self.scrollView = scroll
        self.stack = stack
        super.init(frame: .zero); PanelUI.pinFill(scroll, inside: self)
        note.placeholderString = "下一条想试什么？写一句就好"; note.target = self; note.action = #selector(saveNote)
        note.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    private func change(_ key: String, _ value: Any) throws {
        let previous = store.rawState[key]; store.rawState[key] = value
        do { try store.persist(reason: "follower_dashboard") } catch { store.rawState[key] = previous; throw error }
    }
    private func binding(_ account: AccountRecord) -> String? {
        FollowerRefreshCoordinator.binding(for: account, in: store)
    }
    private func row(_ views: [NSView]) {
        let line = NSStackView(views: views); line.spacing = 8; line.alignment = .centerY; PanelUI.addFullWidthRow(line,to:stack)
    }
    private func avatarView(_ platform: String,_ id: String) -> NSImageView {
        let view = NSImageView(); view.image = NSImage(systemSymbolName:"person.crop.circle",accessibilityDescription:"账号头像"); view.widthAnchor.constraint(equalToConstant:28).isActive = true; view.heightAnchor.constraint(equalToConstant:28).isActive = true
        if let url = avatarURLs[platform+":"+id] {
            if let image = images.object(forKey:url as NSURL) { view.image = image } else { Task { [weak self,weak view] in
                guard let data = await RemoteImageDownloader.preview(at: url), let image = NSImage(data: data) else { return }
                self?.images.setObject(image, forKey: url as NSURL)
                view?.image = image
            } }
        }; return view
    }
    private func button(_ title: String, _ handler: @escaping () -> Void) -> NSButton {
        let button = DashboardButton(title, handler); button.isEnabled = !busy; return button
    }
    private func accountLink(_ title: String = "确认账号", _ handler: @escaping () -> Void) -> NSButton {
        let link = button(title, handler)
        link.isBordered = false
        link.contentTintColor = .controlAccentColor
        link.font = ThemeTokens.Typography.secondary
        return link
    }
    private func scope(_ key: String, _ title: String) {
        drafts[context] = note.stringValue; context = key; contextTitle = title; note.stringValue = drafts[key] ?? ""
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === note else { return }
        drafts[context] = note.stringValue
        let key = "follower-note:\(context)"
        if note.stringValue.isEmpty { noteDrafts.clear(key) }
        else { noteDrafts.schedule(key: key, text: note.stringValue) }
    }

    func restoreNote(scope: String, text: String) {
        drafts[scope] = text
        if context == scope { note.stringValue = text }
    }

    func focusPlatform(_ platform: String) {
        guard store.accounts.contains(where: { $0.enabled && $0.platform == platform }) else { return }
        pendingPlatformFocus = platform
        if platformHeaders[platform] == nil { reload() }
        if pendingPlatformFocus == platform { revealPlatform(platform) }
        if pendingPlatformFocus == platform {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingPlatformFocus == platform else { return }
                self.revealPlatform(platform)
            }
        }
    }

    private func revealPlatform(_ platform: String) {
        guard let header = platformHeaders[platform], let document = scrollView.documentView,
              !isHiddenOrHasHiddenAncestor else { return }
        (window?.contentView ?? self).layoutSubtreeIfNeeded()
        let clip = scrollView.contentView
        guard clip.bounds.height > 0, header.bounds.height > 0 else { return }
        let top = header.convert(header.bounds, to: document).minY - ThemeTokens.Spacing.sm
        scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        pendingPlatformFocus = nil
        focusedPlatform = platform
        landingY = clip.bounds.minY
    }

    private func scroll(to origin: NSPoint) {
        let clip = scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    func reload() {
        let savedOrigin = scrollView.contentView.bounds.origin
        let isAtLanding = landingY.map { abs($0 - savedOrigin.y) < 1 } ?? false
        let platformToReveal = pendingPlatformFocus ?? (isAtLanding ? focusedPlatform : nil)
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        platformHeaders.removeAll(keepingCapacity: true)
        refreshButton.toolTip = "每月共用 $1 上限 · 每次查询保守预留 $0.01，包含失败或中断的请求。"
        refreshButton.isEnabled = !busy
        refreshButton.controlSize = .large
        refreshButton.bezelColor = .controlAccentColor
        let header = [PanelUI.overviewTitle("复盘"), NSView(), button("添加账号…") { [weak self] in self?.searchPrompt() }, refreshButton]
        row(busy ? header + [DashboardButton("取消请求") { [weak self] in self?.requestTask?.cancel() }] : header)
        if !status.stringValue.isEmpty { row([status]) }

        let enabled = store.accounts.filter(\.enabled)
        let bound = enabled.filter { binding($0) != nil }.count
        let stats = NSStackView(views: [
            MetricCardView(title: "启用账号", value: PanelUI.formatMetricNumber(enabled.count)),
            MetricCardView(title: "已确认账号", value: PanelUI.formatMetricNumber(bound)),
            MetricCardView(title: "待确认账号", value: PanelUI.formatMetricNumber(enabled.count - bound)),
        ])
        stats.distribution = .fillEqually
        stats.alignment = .top
        stats.spacing = ThemeTokens.Spacing.lg
        PanelUI.addFullWidthRow(stats, to: stack)

        let grouped = Dictionary(grouping: enabled, by: \.brand)
        let disconnected = grouped.filter { !$0.key.isEmpty && $0.value.count > 1 && $0.value.allSatisfy { binding($0) == nil } }
        // A link from Today can reveal a platform whose accounts were collapsed by brand.
        let fallbackPlatform = (pendingPlatformFocus ?? focusedPlatform).flatMap { platform -> String? in
            let hasRegularGroup = FollowerAPI.platforms.contains(platform)
                && enabled.contains { $0.platform == platform && disconnected[$0.brand] == nil }
            return hasRegularGroup ? nil : platform
        }
        for brand in disconnected.keys.sorted() {
            guard let accounts = disconnected[brand]?.filter({ $0.platform != fallbackPlatform }), !accounts.isEmpty else { continue }
            let platformCount = Set(accounts.map(\.platform)).count
            let label = PanelUI.makeCaption("\(brand) · \(platformCount) 个平台未连接", size: 12)
            let confirm = accountLink { [weak self] in self?.chooseAccountToBind(accounts) }
            addAccountRow([label, NSView(), confirm], action: confirm, to: stack, revealOnHover: false)
        }
        // One grouped block for all platforms (no stacked per-platform cards); platforms are small headers inside it.
        let platformsCard = PanelUI.makeCard()
        let group = NSStackView()
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = ThemeTokens.Spacing.sm
        PanelUI.pin(group, inside: platformsCard)
        var platforms = FollowerAPI.platforms
        if let fallbackPlatform, !platforms.contains(fallbackPlatform) { platforms.append(fallbackPlatform) }
        let day = FollowerAPI.day()
        for platform in platforms {
            let accounts = enabled.filter { $0.platform == platform && (disconnected[$0.brand] == nil || platform == fallbackPlatform) }
            guard !accounts.isEmpty else { continue }
            if let last = group.arrangedSubviews.last { group.setCustomSpacing(ThemeTokens.Spacing.lg, after: last) }
            let platformHeader = StatusDotLabel(text: platform, tint: PanelUI.platformColor(platform), dotSize: 6)
            platformHeader.identifier = NSUserInterfaceItemIdentifier("review-followers-platform-\(platform)")
            platformHeaders[platform] = platformHeader
            group.addArrangedSubview(platformHeader)
            let canConnect = FollowerAPI.platforms.contains(platform)
            for account in accounts {
                if !canConnect || binding(account) == nil {
                    let name = PanelUI.makeCaption("\(account.displayName) · 未连接", size: 12)
                    let confirm = accountLink(canConnect ? "确认账号" : "管理账号") { [weak self] in
                        guard let self else { return }
                        if canConnect {
                            self.searchPrompt(account)
                        } else {
                            self.store.selectedAccountID = account.id
                            self.manage?()
                        }
                    }
                    addAccountRow([name, NSView(), confirm], action: confirm, to: group, revealOnHover: false)
                    continue
                }
                let trend = store.followerTrend(accountID: account.id, days: 30, endingOn: day)
                let week = store.followerTrend(accountID: account.id, days: 7, endingOn: day)
                let delta = week.periodDelta.map { "较一周前 \($0 >= 0 ? "+" : "")\($0)" } ?? "缺少对照"
                let name = NSTextField(labelWithString: account.displayName)
                name.lineBreakMode = .byTruncatingTail
                name.toolTip = account.displayName
                name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let metrics = PanelUI.makeCaption(trend.latestFollowers.map { "\(platform == "YouTube" ? "约 " : "")\($0.formatted()) · \(delta)" } ?? "—", size: 12)
                metrics.font = ThemeTokens.Typography.secondaryDigits
                metrics.toolTip = trend.latestDate.map { "数据日期：\($0)" }
                let action = accountLink("最近作品") { [weak self] in self?.openWorks(account) }
                addAccountRow([name, metrics, NSView(), action], action: action, to: group)
                name.widthAnchor.constraint(equalTo: group.widthAnchor, multiplier: 0.28).isActive = true
                let chart = FollowerTrendView(points: trend.points, dailyDeltas: trend.dailyDeltas,
                                              defaults: defaults, compact: true)
                chart.tint = PanelUI.platformColor(platform)
                if let first = trend.points.first?.date {
                    chart.markers = store.publishMarkers(from: first, to: day).filter { $0.platforms.contains(platform) }
                }
                chart.identifier = NSUserInterfaceItemIdentifier("review-followers-account-\(account.id)")
                chart.setAccessibilityLabel("\(account.displayName)粉丝走势")
                PanelUI.addFullWidthRow(chart, to: group)
                if let error = failures[account.id] {
                    PanelUI.addFullWidthRow(NSTextField(wrappingLabelWithString: error), to: group)
                }
            }
        }
        if !platformHeaders.isEmpty { PanelUI.addFullWidthRow(platformsCard, to: stack) }
        if !choices.isEmpty {
            row([PanelUI.makeSectionTitle("认领搜索结果"),NSView(),button("都不是，换主页链接…") { [weak self] in self?.searchPrompt() }]); for choice in choices {
                row([avatarView(choice.0,choice.1),NSTextField(labelWithString:"\(choice.0) · \(choice.2) · \(choice.3)"),NSView(),button("看最近作品") { [weak self] in self?.preview(choice.0,choice.1) },button("这是我的") { [weak self] in self?.claim(choice) }])
            }
        }
        if let account = activeAccount {
            row([PanelUI.makeSectionTitle("\(account.platform) · \(account.displayName)的作品"),NSView(),button("返回全部账号") { [weak self] in self?.activeAccount = nil; self?.works = []; self?.scope("","全部账号"); self?.reload() }]); for work in works { workRow(work, account: account) }
        }
        row([PanelUI.makeSectionTitle("一句话复盘 · \(contextTitle)",size:13)]); row([note]); let notes = store.rawState["followerReviewNotes"] as? [[String:String]] ?? []; for entry in notes.filter({ ($0["scope"] ?? "") == context }).suffix(5).reversed() { row([NSTextField(wrappingLabelWithString:(entry["date"] ?? "")+"  "+(entry["text"] ?? ""))]) }
        row([button("历史作品复盘…") { [weak self] in self?.browse?() },button("账号管理…") { [weak self] in self?.manage?() },NSView()]);
        if let platformToReveal {
            revealPlatform(platformToReveal)
        } else if savedOrigin.y > 0, !isHiddenOrHasHiddenAncestor {
            landingY = nil
            (window?.contentView ?? self).layoutSubtreeIfNeeded()
            scroll(to: savedOrigin)
        }
        if store.integrationCredentials.usesKeychain, attempted != day, window != nil, !busy { attempted = day; refresh(manual:false) }
    }
    // The only action on a row (e.g. 确认账号 on an unconnected account) stays visible; secondary ones reveal on hover.
    private func addAccountRow(_ views: [NSView], action: NSButton, to stack: NSStackView, revealOnHover: Bool = true) {
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        let row = NSStackView(views: views)
        row.alignment = .centerY
        row.spacing = ThemeTokens.Spacing.sm
        PanelUI.pinFill(row, inside: card)
        if revealOnHover { card.revealOnHover([action]) }
        PanelUI.addFullWidthRow(card, to: stack)
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { DispatchQueue.main.async { [weak self] in self?.reload() } } }
    private func chooseAccountToBind(_ accounts: [AccountRecord]) {
        let alert = NSAlert()
        alert.messageText = "选择要确认的账号"
        for account in accounts { alert.addButton(withTitle: "\(account.platform) · \(account.displayName)") }
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if accounts.indices.contains(index) { searchPrompt(accounts[index]) }
    }
    @objc private func saveNote() {
        noteStatusExpiry?.cancel()
        let value = note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { window?.makeFirstResponder(note); return }
        var notes = store.rawState["followerReviewNotes"] as? [[String: String]] ?? []
        notes.append(["scope": context, "text": value, "date": FollowerAPI.day()])
        do {
            try change("followerReviewNotes", notes)
            noteDrafts.clear("follower-note:\(context)")
            note.stringValue = ""
            drafts[context] = nil
            status.stringValue = store.lastPersistWarning ?? "复盘已保存"
            reload()
            noteStatusExpiry = PanelUI.feedbackTimer(after: .seconds(4)) { [weak self] in
                guard let self, self.status.stringValue == "复盘已保存" else { return }
                self.status.stringValue = ""
                self.reload()
            }
        } catch {
            status.stringValue = "未保存：\(error.localizedDescription)"
        }
    }
    private func run(_ message: String, allowUnconfiguredLookup: Bool = false,
                     _ work: @escaping (String) async throws -> Void) {
        runActivity(message) { [self] in
            let key: String
            do { key = try store.integrationCredentials.credential(for: .tikHub) }
            catch IntegrationError.missingKey where allowUnconfiguredLookup { key = "" }
            try await IntegrationLimits.$deadline.withValue(.now + .seconds(IntegrationLimits.followerBatch)) {
                try await work(key)
            }
        }
    }
    private func runActivity(_ message: String, sourceButton: NSButton? = nil, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }; busy = true; status.stringValue = message; reload()
        let cancel: () -> Void = { [weak self] in self?.requestTask?.cancel() }
        let start: (@escaping () -> Void) -> Void = { [self] finish in
            requestTask = Task { @MainActor in
                do {
                    try await work()
                } catch is CancellationError {
                    status.stringValue = "已取消，未写入本次结果。"
                } catch { status.stringValue = error.localizedDescription }
                requestTask = nil
                busy = false
                finish()
                reload()
            }
        }
        if let sourceButton {
            sourceButton.isEnabled = true
            PanelUI.run(sourceButton, title: message, cancel: cancel, operation: start)
        } else {
            let activity = PanelActivity.begin(message, cancel: cancel)
            start { PanelActivity.end(activity) }
        }
    }
    private func refresh(manual: Bool) {
        let coordinator = FollowerRefreshCoordinator.shared
        guard !busy, !coordinator.isRunning else { return }
        guard coordinator.hasAccountsToRefresh(store: store, manual: manual) else {
            if manual { status.stringValue = "请先确认账号。"; reload() }
            return
        }
        let previousStatus = status.stringValue
        runActivity("正在刷新粉丝数…", sourceButton: manual ? refreshButton : nil) { [self] in
            let outcome = await coordinator.refresh(store: store, manual: manual) { report in
                for id in report.succeeded.keys { failures[id] = nil }
                for (id, failure) in report.failed { failures[id] = failure }
                status.stringValue = FollowerRefreshCoordinator.summary(for: report)
            }
            switch outcome {
            case .updated: break
            case .nothingToRefresh: status.stringValue = manual ? "请先确认账号。" : previousStatus
            case .missingCredentials: status.stringValue = IntegrationError.missingKey(.tikHub).localizedDescription
            case .failed(let message): status.stringValue = message
            case .alreadyRunning: status.stringValue = previousStatus
            }
        }
    }
    func searchPrompt(_ existing: AccountRecord? = nil) {
        guard !busy else { return }
        let alert = NSAlert()
        alert.messageText = existing.map { "确认\($0.platform)账号" } ?? "添加平台账号"
        alert.informativeText = "输入昵称或抖音号，或粘贴账号主页链接及分享文本。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = existing?.displayName ?? query
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "查找账号")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        query = value
        choices = []
        avatarURLs = [:]

        if existing?.platform == "抖音" || (existing == nil && FollowerLookup.douyinLink(in: value) != nil) {
            searchDouyin(value, existing: existing)
            return
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        if let match = detector?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
           let url = match.url, let host = url.host?.lowercased(),
           let range = Range(match.range, in: value),
           (["xhslink.com", "xhslink.cn", "space.bilibili.com", "www.xiaohongshu.com", "xiaohongshu.com", "www.youtube.com", "youtube.com"].contains(host)
                || value[range].lowercased().hasPrefix("http://") || value[range].lowercased().hasPrefix("https://")) {
            searchOtherHomepage(url, host: host, existing: existing)
            return
        }

        run("正在查找账号…") { [self] key in
            let platforms = existing.map { [$0.platform] } ?? FollowerAPI.platforms
            let report = try await AccountRefreshReport<[FollowerCandidate]>.collect(platforms) { platform in
                try await FollowerLookup.find(platform: platform, input: value, key: key, workspaceRoot: store.appRoot)
            }
            var messages = [String]()
            for platform in platforms {
                if let matches = report.succeeded[platform] {
                    appendChoices(matches, platform: platform, existing: existing)
                } else if let failure = report.failed[platform] {
                    messages.append("\(platform)：\(failure)")
                }
            }
            if !report.skippedByDeadline.isEmpty { messages.append("\(report.skippedByDeadline.count) 个平台超时未完成，可稍后重试") }
            if !report.skippedOffline.isEmpty { messages.append("网络不可用，跳过 \(report.skippedOffline.count) 个平台") }
            if let message = report.stoppedMessage { messages.append(message) }
            if !choices.isEmpty { messages.insert("找到 \(choices.count) 个候选，确认后才绑定。", at: 0) }
            status.stringValue = messages.joined(separator: "；")
        }
    }

    private func searchDouyin(_ value: String, existing: AccountRecord?) {
        if let candidate = FollowerLookup.douyinHomepageCandidate(in: value) {
            choices = [("抖音", candidate.id, existing?.displayName ?? candidate.name, candidate.handle, existing?.id)]
            status.stringValue = "请确认主页账号。"
            reload()
            return
        }
        run("正在查找抖音账号…", allowUnconfiguredLookup: true) { [self] key in
            let matches = try await FollowerLookup.find(platform: "抖音", input: value, key: key, workspaceRoot: store.appRoot)
            try Task.checkCancellation()
            appendChoices(matches, platform: "抖音", existing: existing)
            status.stringValue = "找到 \(choices.count) 个候选，确认后才绑定。"
        }
    }

    private func searchOtherHomepage(_ url: URL, host: String, existing: AccountRecord?) {
        let parts = url.pathComponents.filter { $0 != "/" }
        let id = parts.last ?? ""
        let platform: String?
        let resolve: Bool
        switch host {
        case "space.bilibili.com" where parts.count == 1 && UInt64(id) != nil:
            platform = "B站"; resolve = false
        case "xhslink.com", "xhslink.cn":
            platform = "小红书"; resolve = true
        case "www.xiaohongshu.com", "xiaohongshu.com":
            platform = parts.count == 3 && parts.prefix(2) == ["user", "profile"] ? "小红书" : nil
            resolve = false
        case "www.youtube.com", "youtube.com":
            platform = "YouTube"; resolve = parts.first != "channel"
        default:
            platform = nil; resolve = false
        }
        guard let platform, existing == nil || existing?.platform == platform, !id.isEmpty,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil,
              platform != "YouTube" || resolve || (parts.count == 2 && id.hasPrefix("UC")) else {
            status.stringValue = "未识别该平台的主页链接，请改用账号名称。"
            reload()
            return
        }
        if resolve {
            run("正在识别主页…") { [self] key in
                let (resolvedID, name) = try await FollowerAPI.resolve(platform, url: url, key: key)
                try Task.checkCancellation()
                choices = [(platform, resolvedID, existing?.displayName ?? name, resolvedID, existing?.id)]
                status.stringValue = "请确认这个主页，或先查看最近作品。"
            }
        } else {
            choices = [(platform, id, existing?.displayName ?? id, id, existing?.id)]
            status.stringValue = "请确认主页账号。"
            reload()
        }
    }

    private func appendChoices(_ candidates: [FollowerCandidate], platform: String, existing: AccountRecord?) {
        for candidate in candidates.prefix(8) {
            choices.append((platform, candidate.id, candidate.name, candidate.handle, existing?.id))
            avatarURLs[platform + ":" + candidate.id] = candidate.avatarURL
        }
    }

    private func claim(_ choice: (String,String,String,String,String?)) {
        let (platform, remoteID, name, _, existingID) = choice
        defer { reload() }
        do {
            if store.accounts.contains(where: { $0.platform == platform && binding($0) == remoteID }) {
                status.stringValue = "这个账号已经绑定，不会重复添加。"
                return
            }
            let matches = store.accounts.filter {
                $0.platform == platform && ($0.displayName == name || $0.displayName == query) && binding($0) == nil
            }
            let existing = existingID.flatMap(store.account(byID:))
            if existingID != nil && (existing?.platform != platform || existing.flatMap(binding) != nil) {
                status.stringValue = "本地账号已变化，请从对应行重新确认。"
                return
            }
            if matches.count > 1 && existing == nil {
                status.stringValue = "本地有多个同名档案，请从对应行点「确认账号」。"
                return
            }
            let account: AccountRecord
            if let existing = existing ?? matches.first {
                account = existing
                var bindings = store.rawState["platformBindings"] as? [String: [String: String]] ?? [:]
                bindings[account.id] = ["id": remoteID, "platform": platform]
                do { try change("platformBindings", bindings) }
                catch { store.reloadFromDiskAfterFailure(); throw error }
                store.notify()
            } else {
                account = try store.createAccount(brand: name, platform: platform, displayName: name, followerBindingID: remoteID).get()
            }
            if let avatar = avatarURLs[platform + ":" + remoteID] { store.recordAvatar(accountID: account.id, remoteURL: avatar) }
            choices.removeAll { $0.0 == platform }
            attempted = ""
            status.stringValue = "已绑定 \(platform) · \(name)"
        } catch { status.stringValue = error.localizedDescription }
    }
    private func preview(_ platform: String,_ id: String) {
        run("正在查最近作品…") { key in let found = FollowerAPI.works(try await FollowerAPI.request(.works,platform:platform,value:id,key:key)); self.status.stringValue = found.isEmpty ? "未返回可显示的作品。" : found.prefix(3).map(\.1).joined(separator:"\n") }
    }
    private func workRow(_ work: FollowerWork, account: AccountRecord) {
        let stats = [("播放", work.views), ("赞", work.likes), ("评论", work.comments)].compactMap { label, value in value.map { "\(label) \($0.formatted())" } }
        let caption = (stats.isEmpty ? ["暂无数据"] : stats).joined(separator: " · ")
        let title = WorkTitle.split(work.title, platform: account.platform).title
        let linked = store.linkedItemID(platform: account.platform, workID: work.id) != nil
        let badge = PanelUI.makeCaption(linked ? "已关联" : "未关联", size: 11)
        badge.toolTip = linked ? "数据会写入该条目的复盘" : "在检查器里绑定这条作品的发布链接后，刷新即可写入复盘数据"
        let text = NSStackView(views: [NSTextField(wrappingLabelWithString: title), PanelUI.makeCaption(caption, size: 11)]); text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
        row([text, NSView(), badge, button("写复盘") { [weak self] in self?.scope(account.id + ":" + work.id, title); self?.reload(); self?.window?.makeFirstResponder(self?.note) }])
    }
    private func openWorks(_ account: AccountRecord) {
        guard binding(account) != nil else { return }
        activeAccount = account
        scope(account.id, account.displayName)
        works = store.followerWorks(accountID: account.id)
        runActivity("正在查最近作品…") { [self] in
            status.stringValue = await AccountWorksRefresher.refresh(store: store, accountIDs: [account.id])
            works = store.followerWorks(accountID: account.id)
        }
    }
}
