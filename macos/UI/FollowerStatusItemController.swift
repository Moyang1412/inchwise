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
            button.image = Self.makeMenuBarIcon()
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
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

    /// Minimalist 18×18 template menu-bar glyph echoing the A5 wireframe phyllotaxis app icon.
    private static func makeMenuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return false }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let golden = CGFloat.pi * (3 - sqrt(5))
            let count = 8
            let maxR: CGFloat = 6.1
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.setStrokeColor(NSColor.black.cgColor)
            for k in 0..<count {
                let t = CGFloat(k) / CGFloat(count - 1)
                let r = maxR * sqrt(t)
                let a = CGFloat(k) * golden - .pi / 2
                let p = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
                if k == 0 {
                    let dotR: CGFloat = 1.45
                    ctx.fillEllipse(in: CGRect(x: p.x - dotR, y: p.y - dotR, width: dotR * 2, height: dotR * 2))
                } else {
                    let ringR: CGFloat = 1.05 + t * 0.85
                    ctx.setLineWidth(0.95 + t * 0.35)
                    ctx.strokeEllipse(in: CGRect(x: p.x - ringR, y: p.y - ringR, width: ringR * 2, height: ringR * 2))
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "积微粉丝"
        return image
    }

    private func makeContent() -> NSViewController {
        let day = FollowerAPI.day()
        let all = store.followerTrend(days: 30, endingOn: day)
        let root = StatusPopoverPaperView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.sm
        stack.edgeInsets = NSEdgeInsets(top: 15, left: 16, bottom: 14, right: 16)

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
        stack.setCustomSpacing(10, after: totalRow)

        let topRule = StatusSketchDivider()
        stack.addArrangedSubview(topRule)
        topRule.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        stack.setCustomSpacing(10, after: topRule)

        let platforms = Set(all.perAccount.map(\.account.platform))
        let known = AccountRecord.supportedPlatforms.filter { platforms.contains($0) }
        let ordered = known + platforms.subtracting(known).sorted()
        if ordered.isEmpty {
            stack.addArrangedSubview(PanelUI.makeCaption("还没有账号数据。在「账号」里添加账号后，这里每天显示涨粉。"))
        }
        for platform in ordered {
            let trend = store.followerTrend(platform: platform, days: 30, endingOn: day)
            let name = StatusDotLabel.platform(platform)
            name.setContentCompressionResistancePriority(.required, for: .horizontal)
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
            chart.widthAnchor.constraint(equalToConstant: 88).isActive = true
            chart.heightAnchor.constraint(equalToConstant: 28).isActive = true
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            let row = NSStackView(views: [name, spacer, chart, count, delta])
            row.alignment = .centerY
            row.spacing = ThemeTokens.Spacing.sm
            count.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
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

        let bottomRule = StatusSketchDivider()
        stack.setCustomSpacing(10, after: stack.arrangedSubviews.last ?? topRule)
        stack.addArrangedSubview(bottomRule)
        bottomRule.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        stack.setCustomSpacing(10, after: bottomRule)

        let open = AccentButton(title: "打开积微", target: self, action: #selector(openApp))
        open.controlSize = .small
        open.keyEquivalent = "\r"
        let captured = FollowerFreshness.lastCaptured(accountIDs: all.perAccount.map(\.account.id), in: store)
        let note = PanelUI.makeCaption(lastRefreshNote ?? captured.map { FollowerFreshness.text($0) + " 更新" } ?? "")
        let coordinator = FollowerRefreshCoordinator.shared
        let refresh = QuietButton(title: coordinator.isRunning ? "正在刷新…" : "刷新", target: self, action: #selector(refreshFollowers(_:)))
        refresh.controlSize = .small
        refresh.isEnabled = !coordinator.isRunning
        refresh.toolTip = "只刷新今天还没更新的账号，走现有的次数预算"
        let footer = NSStackView(views: [note, NSView(), refresh, open])
        footer.alignment = .centerY
        footer.spacing = ThemeTokens.Spacing.sm
        stack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true

        PanelUI.pin(stack, inside: root)
        root.widthAnchor.constraint(equalToConstant: 372).isActive = true
        let controller = NSViewController()
        controller.view = root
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

private final class StatusPopoverPaperView: NSView {
    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        SketchStyle.paper.setFill()
        dirtyRect.intersection(bounds).fill()
        let band = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 96))
        let visible = dirtyRect.intersection(band)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return }
        let step: CGFloat = 14
        let dark = ThemeTokens.isDark(effectiveAppearance)
        let dotBase: CGFloat = dark ? 0.14 : 0.085
        let firstX = max(step, floor(visible.minX / step) * step)
        let firstY = max(step, floor(visible.minY / step) * step)
        var y = firstY
        while y < min(band.maxY, visible.maxY + 1) {
            let fade = max(0, 1 - y / band.height)
            SketchStyle.ink.withAlphaComponent(dotBase * fade).setFill()
            var x = firstX
            while x < min(bounds.width, visible.maxX + 1) {
                NSBezierPath(ovalIn: NSRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3)).fill()
                x += step
            }
            y += step
        }
    }
}

private final class StatusSketchDivider: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0 else { return }
        SketchStyle.drawDashedLine(from: NSPoint(x: 0, y: 0.5), to: NSPoint(x: bounds.width, y: 0.5),
                                   color: SketchStyle.inkBorder, lineWidth: 0.75, dash: [3, 3])
    }
}

private final class StatusPlatformRow: ThemedLayerView {
    private let onActivate: () -> Void
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let prev = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let over = hovering
            dynamicBackgroundProvider = { over ? SketchStyle.inkWash : SketchStyle.cardPaper }
            dynamicBorderProvider = { over ? SketchStyle.inkStrongBorder : SketchStyle.inkBorder }
            if window != nil { animateBackground(from: prev, duration: Motion.quick) }
        }
    }

    init(content: NSView, onActivate: @escaping () -> Void) {
        self.onActivate = onActivate
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.md
        borderWidthValue = 0.85
        dynamicBackgroundProvider = { SketchStyle.cardPaper }
        dynamicBorderProvider = { SketchStyle.inkBorder }
        PanelUI.pin(content, inside: self, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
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
