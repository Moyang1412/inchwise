import AppKit

/// Menu-bar glance at followers: 「↑412」 for today's gain across platforms; click for a per-platform popover.
/// Reads `FollowerTrends` only (no network). Refreshes on workspace changes, when the app gains or loses focus,
/// and when the popover opens — no polling.
@MainActor
final class FollowerStatusItemController: NSObject {
    static let enabledKey = "FollowerStatusItemEnabled"
    static let storeDidChange = Notification.Name("Inchwise.followerStatusItem.storeDidChange")
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) == nil ? true : defaults.bool(forKey: enabledKey)
    }

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let onOpenApp: () -> Void
    private let onOpenPlatform: ((String) -> Void)?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var renderedKey: String?
    private var lastRefreshNote: String?
    private var observers: [NSObjectProtocol] = []

    init(store: WorkspaceStore, defaults: UserDefaults = .standard, onOpenApp: @escaping () -> Void,
         onOpenPlatform: ((String) -> Void)? = nil) {
        self.store = store
        self.defaults = defaults
        self.onOpenApp = onOpenApp
        self.onOpenPlatform = onOpenPlatform
        super.init()
        popover.behavior = .transient
        popover.animates = true
    }

    var isInstalled: Bool { statusItem != nil }
    var statusTitleForTest: String { statusItem?.button?.title ?? "" }

    func install() {
        guard statusItem == nil else { refresh(); return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "app.cutloom.followers"
        if let button = item.button {
            let image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "粉丝")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
        renderedKey = nil
        refresh()
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification, Self.storeDidChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        // A refresh started anywhere (今天 / 复盘 / here) re-enables the popover button when it ends.
        observers.append(center.addObserver(forName: FollowerRefreshCoordinator.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.popover.isShown else { return }
                self.reloadShownPopover()
            }
        })
    }

    func uninstall() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        popover.close()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKey)
        enabled ? install() : uninstall()
    }

    /// Cheap: only rebuilds the title when the revision or the day changes.
    func refresh() {
        guard let button = statusItem?.button else { return }
        let day = FollowerAPI.day()
        let key = "\(store.snapshot.revision)|\(day)"
        guard key != renderedKey else { return }
        renderedKey = key
        let trend = store.followerTrend(days: 30, endingOn: day)
        if let delta = trend.todayDelta, trend.hasData {
            button.title = " " + (delta >= 0 ? "↑" : "↓") + abs(delta).formatted()
            button.toolTip = "今天全平台粉丝 \(delta >= 0 ? "+" : "")\(delta.formatted())"
        } else {
            button.title = ""
            button.toolTip = "全平台粉丝"
        }
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown { popover.performClose(sender); return }
        refresh()
        popover.contentViewController = makeContent()
        PopoverPlacement.showBelow(popover, of: sender)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Snapshot hook (called by selector from the snapshot fixtures): the real popover content.
    @objc func makeContentForSnapshot() -> NSViewController { makeContent() }

    private func makeContent() -> NSViewController {
        let day = FollowerAPI.day()
        let all = store.followerTrend(days: 30, endingOn: day)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.md
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)

        let caption = PanelUI.makeCaption("全平台粉丝")
        let total = NSTextField(labelWithString: all.currentFollowers.map { Self.compact($0) } ?? "—")
        total.font = ThemeTokens.Typography.followerTotal
        // Today's change from the accounts fetched today, and how many aren't yet — never a bare 「今天暂无数据」 when
        // most accounts have moved.
        let lagging = all.laggingAccounts.filter { ($0.latestDate ?? "") < day }
        let partial = all.perAccount.compactMap(\.todayDelta)
        let todayValue = all.todayDelta ?? (partial.isEmpty ? nil : partial.reduce(0, +))
        var todayText = todayValue.map { "今天 \($0 >= 0 ? "+" : "")\($0.formatted())" } ?? "今天还没取到"
        if !lagging.isEmpty, todayValue != nil { todayText += " · \(lagging.count) 个账号没更新" }
        let today = NSTextField(labelWithString: todayText)
        today.font = ThemeTokens.Typography.secondaryDigits
        today.textColor = todayValue.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? .secondaryLabelColor
        if !lagging.isEmpty, todayValue != nil, let font = today.font {
            // The change keeps its colour; 「· 1 个账号没更新」 reads as a quiet note after it.
            let text = NSMutableAttributedString(string: todayText, attributes: [.font: font, .foregroundColor: today.textColor ?? .labelColor])
            let note = (todayText as NSString).range(of: " · \(lagging.count) 个账号没更新")
            text.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: note)
            today.attributedStringValue = text
        }
        today.toolTip = lagging.isEmpty ? nil : "还没更新：" + lagging.map {
            "\(PanelUI.displayPlatformName($0.account.platform)) · \($0.account.displayName)"
        }.joined(separator: "、")
        let totalRow = NSStackView(views: [total, today])
        totalRow.alignment = .firstBaseline
        totalRow.spacing = ThemeTokens.Spacing.sm
        stack.addArrangedSubview(caption)
        stack.setCustomSpacing(2, after: caption)
        stack.addArrangedSubview(totalRow)

        let platforms = Set(all.perAccount.map(\.account.platform))
        let known = AccountRecord.supportedPlatforms.filter { platforms.contains($0) }
        let ordered = known + platforms.subtracting(known).sorted()
        if ordered.isEmpty {
            stack.addArrangedSubview(PanelUI.makeCaption("还没有账号数据。在「账号」里添加账号后，这里每天显示涨粉。"))
        }
        for platform in ordered {
            let trend = store.followerTrend(platform: platform, days: 30, endingOn: day)
            let name = StatusDotLabel.platform(platform)
            let count = NSTextField(labelWithString: trend.currentFollowers?.formatted() ?? "—")
            count.font = ThemeTokens.Typography.bodyDigits
            let behind = trend.perAccount.contains { ($0.latestDate ?? "") < day }
            let delta = NSTextField(labelWithString: trend.todayDelta.map { "\($0 >= 0 ? "+" : "")\($0.formatted())" } ?? (behind ? "未更新" : ""))
            delta.font = ThemeTokens.Typography.secondaryDigits
            delta.textColor = trend.todayDelta.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? (behind ? .systemOrange : .secondaryLabelColor)
            if trend.todayDelta == nil, behind { delta.toolTip = "这个平台有账号今天还没取到粉丝数" }
            delta.alignment = .right
            let chart = FollowerTrendView(points: trend.points, dailyDeltas: trend.dailyDeltas, defaults: defaults,
                                          compact: true, usesOwnFocus: false)
            chart.tint = PanelUI.platformColor(platform)
            chart.translatesAutoresizingMaskIntoConstraints = false
            chart.widthAnchor.constraint(equalToConstant: 96).isActive = true
            chart.heightAnchor.constraint(equalToConstant: 30).isActive = true
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            let row = NSStackView(views: [name, spacer, chart, count, delta])
            row.alignment = .centerY
            row.spacing = ThemeTokens.Spacing.sm
            count.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
            count.alignment = .right
            delta.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            let item = StatusPlatformRow(content: row) { [weak self] in
                guard let self else { return }
                self.popover.close()
                if let onOpenPlatform = self.onOpenPlatform { onOpenPlatform(platform) } else { self.onOpenApp() }
            }
            item.toolTip = "点击在积微中查看「\(PanelUI.displayPlatformName(platform))」"
            item.setAccessibilityLabel("\(PanelUI.displayPlatformName(platform))，粉丝 \(count.stringValue)\(delta.stringValue.isEmpty ? "" : "，今天 \(delta.stringValue)")")
            stack.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }

        let open = NSButton(title: "打开积微", target: self, action: #selector(openApp))
        open.bezelStyle = .rounded
        open.keyEquivalent = "\r"
        let captured = FollowerFreshness.lastCaptured(accountIDs: all.perAccount.map(\.account.id), in: store)
        let note = PanelUI.makeCaption(lastRefreshNote ?? captured.map { FollowerFreshness.text($0) + " 更新" } ?? "")
        let coordinator = FollowerRefreshCoordinator.shared
        let refresh = NSButton(title: coordinator.isRunning ? "正在刷新…" : "刷新", target: self, action: #selector(refreshFollowers(_:)))
        refresh.bezelStyle = .rounded
        refresh.isEnabled = !coordinator.isRunning
        refresh.toolTip = "只刷新今天还没更新的账号，走现有的次数预算"
        let footer = NSStackView(views: [note, NSView(), refresh, open])
        footer.alignment = .centerY
        stack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true

        let controller = NSViewController()
        controller.view = stack
        stack.widthAnchor.constraint(equalToConstant: 340).isActive = true
        return controller
    }

    /// Same flow and budget as the 今天 page's refresh (FollowerRefreshCoordinator); the popover rebuilds when done.
    @objc private func refreshFollowers(_ sender: NSButton) {
        sender.isEnabled = false
        sender.title = "正在刷新…"
        let store = self.store
        Task { @MainActor [weak self] in
            // manual: false — only accounts not yet refreshed today (复盘页「刷新全部」 is the forced path).
            let outcome = await FollowerRefreshCoordinator.shared.refresh(store: store, manual: false)
            guard let self else { return }
            switch outcome {
            case .updated(let accounts): self.lastRefreshNote = "已更新 \(accounts) 个账号"
            case .nothingToRefresh: self.lastRefreshNote = "今天都已更新"
            case .missingCredentials: self.lastRefreshNote = "缺少 TikHub 密钥，在设置里添加"
            case .failed(let message): self.lastRefreshNote = message
            case .alreadyRunning: self.lastRefreshNote = "已在刷新"
            }
            self.renderedKey = nil
            self.refresh()
            if self.popover.isShown { self.reloadShownPopover() }
        }
    }

    private func reloadShownPopover() {
        let next = makeContent()
        popover.contentViewController = next
        Motion.crossfade(next.view, duration: Motion.quick, key: "status.popover")
    }

    @objc private func openApp() {
        popover.close()
        onOpenApp()
    }

    static func compact(_ value: Int) -> String {
        value >= 10_000 ? String(format: "%.2f 万", Double(value) / 10_000) : value.formatted()
    }
}

private final class StatusPlatformRow: ThemedLayerView {
    private let onActivate: () -> Void
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let prev = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let over = hovering
            dynamicBackgroundProvider = over ? { ThemeTokens.cardSurface } : nil
            if window != nil { animateBackground(from: prev, duration: Motion.quick) }
        }
    }

    init(content: NSView, onActivate: @escaping () -> Void) {
        self.onActivate = onActivate
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.sm
        PanelUI.pin(content, inside: self, insets: NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { Motion.press(self, down: false); hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { Motion.press(self, down: true, amount: 0.985) }
    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onActivate() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func accessibilityPerformPress() -> Bool { onActivate(); return true }
}
