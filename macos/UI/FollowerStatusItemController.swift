import AppKit

/// Menu-bar glance at followers: 「↑412」 for today's gain across platforms; click for a detached monochrome
/// sketchbook pocket card. Reads `FollowerTrends` only (no network) and refreshes on workspace/focus changes.
@MainActor
final class FollowerStatusItemController: NSObject {
    private struct UncheckedStatusItemBox: @unchecked Sendable {
        let item: NSStatusItem
    }

    static let enabledKey = "FollowerStatusItemEnabled"
    static let brandKey = "Inchwise.statusItem.brand"
    static let storeDidChange = Notification.Name("Inchwise.followerStatusItem.storeDidChange")
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) == nil ? true : defaults.bool(forKey: enabledKey)
    }

    private let store: WorkspaceStore
    private let defaults: UserDefaults
    private let onOpenApp: () -> Void
    private let onOpenPlatform: ((String) -> Void)?
    private let onOpenBrandPlatform: ((String, String?) -> Void)?
    private var statusItem: NSStatusItem?
    private var panel: StatusPocketPanel?
    private var renderedKey: String?
    private var lastRefreshNote: String?
    private var observers: [NSObjectProtocol] = []
    private var dismissMonitors: [Any] = []
    private var resignObserver: NSObjectProtocol?
    private var lastAutoCloseOnButtonTime: TimeInterval = 0
    private var presentationToken: UInt64 = 0

    init(store: WorkspaceStore, defaults: UserDefaults = .standard, onOpenApp: @escaping () -> Void,
         onOpenPlatform: ((String) -> Void)? = nil,
         onOpenBrandPlatform: ((String, String?) -> Void)? = nil) {
        self.store = store
        self.defaults = defaults
        self.onOpenApp = onOpenApp
        self.onOpenPlatform = onOpenPlatform
        self.onOpenBrandPlatform = onOpenBrandPlatform
        super.init()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        dismissMonitors.forEach(NSEvent.removeMonitor)
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        let activePanel = panel
        let activeItemBox = statusItem.map(UncheckedStatusItemBox.init)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                activePanel?.onCancel = nil
                activePanel?.orderOut(nil)
                if let activeItem = activeItemBox?.item { NSStatusBar.system.removeStatusItem(activeItem) }
            }
        } else if activePanel != nil || activeItemBox != nil {
            DispatchQueue.main.async {
                activePanel?.onCancel = nil
                activePanel?.orderOut(nil)
                if let activeItem = activeItemBox?.item { NSStatusBar.system.removeStatusItem(activeItem) }
            }
        }
    }

    var isInstalled: Bool { statusItem != nil }
    var statusTitleForTest: String { statusItem?.button?.title ?? "" }
    var availableBrandsForTest: [String] { followerBrands }
    var selectedBrandForTest: String? { activeBrand }
    func selectBrandForTest(_ brand: String?) { selectBrand(brand) }
    private var isCardShown: Bool { panel?.isVisible == true }

    private var followerBrands: [String] {
        var seen = Set<String>()
        return store.accounts.filter(\.enabled).map(\.brand).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var activeBrand: String? {
        let brands = followerBrands
        guard brands.count > 1,
              let saved = defaults.string(forKey: Self.brandKey),
              brands.contains(saved) else { return nil }
        return saved
    }

    private func selectBrand(_ brand: String?) {
        if let brand, followerBrands.contains(brand) {
            defaults.set(brand, forKey: Self.brandKey)
        } else {
            defaults.removeObject(forKey: Self.brandKey)
        }
        if isCardShown { reloadShownCard() }
    }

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
        observers.append(center.addObserver(forName: FollowerRefreshCoordinator.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isCardShown else { return }
                self.reloadShownCard()
            }
        })
    }

    func uninstall() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        closeCard()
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
        if isCardShown { closeCard(); return }
        if ProcessInfo.processInfo.systemUptime - lastAutoCloseOnButtonTime < 0.25 { return }
        refresh()
        showCard(below: sender)
    }

    private func showCard(below button: NSStatusBarButton) {
        presentationToken &+= 1
        let token = presentationToken
        let maxHeight = Self.maxCardHeight(below: button)
        let controller = makeContent(maxHeight: maxHeight)
        controller.view.layoutSubtreeIfNeeded()
        let size = controller.view.fittingSize
        let pocket = panel ?? StatusPocketPanel()
        pocket.onCancel = { [weak self] in self?.closeCard() }
        pocket.contentViewController = controller
        pocket.setContentSize(size)
        let targetOrigin = Self.panelOrigin(for: size, below: button)
        Self.cancelPanelAnimation(pocket)
        pocket.setFrameOrigin(targetOrigin)
        pocket.alphaValue = 1
        pocket.invalidateShadow()
        panel = pocket
        installDismissMonitors()

        if Motion.reduced {
            pocket.orderFrontRegardless()
            pocket.makeKey()
            return
        }
        pocket.setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y + 4))
        pocket.alphaValue = 0
        pocket.orderFrontRegardless()
        pocket.makeKey()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.quick
            ctx.timingFunction = Motion.standardCurve
            pocket.animator().alphaValue = 1
            pocket.animator().setFrameOrigin(targetOrigin)
        }, completionHandler: { [weak self, weak pocket] in
            MainActor.assumeIsolated {
                guard let self, self.presentationToken == token, self.isCardShown else { return }
                pocket?.invalidateShadow()
            }
        })
    }

    private func closeCard(fromDismiss: Bool = false) {
        presentationToken &+= 1
        if fromDismiss, isPointerOverStatusButton() {
            lastAutoCloseOnButtonTime = ProcessInfo.processInfo.systemUptime
        }
        removeDismissMonitors()
        if let pocket = panel {
            Self.cancelPanelAnimation(pocket)
            pocket.orderOut(nil)
        }
    }

    private static func cancelPanelAnimation(_ pocket: NSPanel) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            pocket.animator().alphaValue = pocket.alphaValue
            pocket.animator().setFrameOrigin(pocket.frame.origin)
        }
    }

    private func isPointerOverStatusButton() -> Bool {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return false }
        let rect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        return rect.contains(NSEvent.mouseLocation)
    }

    private static func safeVisibleFrame(for screen: NSScreen?) -> NSRect {
        let base = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let dx = min(8, max(0, base.width / 4))
        let dy = min(6, max(0, base.height / 4))
        return base.insetBy(dx: dx, dy: dy)
    }

    private static func maxCardHeight(below button: NSStatusBarButton?) -> CGFloat {
        let visible = safeVisibleFrame(for: button?.window?.screen)
        return max(180, visible.height)
    }

    private static func panelOrigin(for size: NSSize, below button: NSStatusBarButton) -> NSPoint {
        guard let buttonWindow = button.window else {
            let visible = safeVisibleFrame(for: nil)
            let x = max(visible.minX, visible.maxX - size.width)
            let y = max(visible.minY, visible.maxY - size.height)
            return NSPoint(x: x.rounded(), y: y.rounded())
        }
        let anchorInWindow = button.convert(button.bounds, to: nil)
        let anchorOnScreen = buttonWindow.convertToScreen(anchorInWindow)
        let visible = safeVisibleFrame(for: buttonWindow.screen)
        let idealX = anchorOnScreen.midX - size.width / 2
        let clampedX = min(max(idealX, visible.minX), max(visible.minX, visible.maxX - size.width))
        let spaceBelow = anchorOnScreen.minY - 6 - visible.minY
        let spaceAbove = visible.maxY - (anchorOnScreen.maxY + 6)
        let maxY = max(visible.minY, visible.maxY - size.height)
        let idealY = (spaceBelow >= size.height || spaceBelow >= spaceAbove)
            ? (anchorOnScreen.minY - 6 - size.height)
            : (anchorOnScreen.maxY + 6)
        let clampedY = min(max(idealY, visible.minY), maxY)
        return NSPoint(x: clampedX.rounded(), y: clampedY.rounded())
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        if let globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.closeCard(fromDismiss: true) }
        }) { dismissMonitors.append(globalClick) }
        if let localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self, let pocket = self.panel, pocket.isVisible else { return event }
            if event.window === pocket { return event }
            if let buttonWindow = self.statusItem?.button?.window, event.window === buttonWindow {
                self.closeCard(fromDismiss: true)
                return nil
            }
            self.closeCard(fromDismiss: true)
            return event
        }) { dismissMonitors.append(localClick) }
        if let escKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.isCardShown, event.keyCode == 53 else { return event }
            self.closeCard()
            return nil
        }) { dismissMonitors.append(escKey) }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeCard(fromDismiss: true) }
        }
    }

    private func removeDismissMonitors() {
        dismissMonitors.forEach(NSEvent.removeMonitor)
        dismissMonitors.removeAll()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    /// Snapshot hook (called by selector from snapshot fixtures and self-tests): the real pocket card content.
    @objc func makeContentForSnapshot() -> NSViewController { makeContent(maxHeight: nil) }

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

    private static func makeSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return spacer
    }

    private func makeContent(maxHeight: CGFloat? = nil) -> NSViewController {
        let day = FollowerAPI.day()
        let brands = followerBrands
        let currentBrand = activeBrand
        let all = store.followerTrend(days: 30, endingOn: day, brand: currentBrand)
        let cardWidth: CGFloat = 344
        let innerWidth: CGFloat = cardWidth - 28
        let root = StatusPocketCardView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 14, bottom: 14, right: 14)

        if brands.count > 1 {
            let brandBar = StatusBrandBar(brands: brands, selectedBrand: currentBrand, maxWidth: innerWidth) { [weak self] chosen in
                self?.selectBrand(chosen)
            }
            stack.addArrangedSubview(brandBar)
            brandBar.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
            stack.setCustomSpacing(10, after: brandBar)
        }

        // Hero header: editorial 2-column balance (Total on left, hatched today badge + lagging note on right).
        let caption = PanelUI.makeCaption(currentBrand.map { "\($0) · 粉丝" } ?? "全平台粉丝", size: 11)
        caption.textColor = .secondaryLabelColor
        let total = NSTextField(labelWithString: all.currentFollowers.map { Self.compact($0) } ?? "—")
        total.font = NSFont.monospacedDigitSystemFont(ofSize: 25, weight: .bold)
        total.textColor = .labelColor
        let leftHero = NSStackView(views: [caption, total])
        leftHero.orientation = .vertical
        leftHero.alignment = .leading
        leftHero.spacing = 2

        let lagging = all.laggingAccounts.filter { ($0.latestDate ?? "") < day }
        let partial = all.perAccount.compactMap(\.todayDelta)
        let todayValue = all.todayDelta ?? (partial.isEmpty ? nil : partial.reduce(0, +))
        let badgeText = todayValue.map { "今日 \($0 >= 0 ? "+" : "")\($0.formatted())" } ?? "今日未取数"
        let badgeColor = todayValue.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? .secondaryLabelColor
        let deltaBadge = StatusDeltaBadgeView(text: badgeText, textColor: badgeColor)

        var rightViews: [NSView] = [deltaBadge]
        if !lagging.isEmpty {
            let lagLabel = PanelUI.makeCaption("\(lagging.count) 个账号未更新", size: 10.5)
            lagLabel.textColor = .tertiaryLabelColor
            lagLabel.toolTip = "还没更新：" + lagging.map {
                "\(PanelUI.displayPlatformName($0.account.platform)) · \($0.account.displayName)"
            }.joined(separator: "、")
            rightViews.append(lagLabel)
        }
        let rightHero = NSStackView(views: rightViews)
        rightHero.orientation = .vertical
        rightHero.alignment = .trailing
        rightHero.spacing = 4

        let hero = NSStackView(views: [leftHero, Self.makeSpacer(), rightHero])
        hero.alignment = .centerY
        hero.distribution = .fill
        hero.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.addArrangedSubview(hero)
        hero.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        stack.setCustomSpacing(12, after: hero)

        let topRule = StatusSketchDivider(strong: true)
        stack.addArrangedSubview(topRule)
        topRule.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        stack.setCustomSpacing(6, after: topRule)

        let rowsSection = makePlatformRowsSection(all: all, brand: currentBrand, day: day, innerWidth: innerWidth,
                                                maxHeight: maxHeight, hasBrandBar: brands.count > 1)
        stack.addArrangedSubview(rowsSection)
        rowsSection.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

        let bottomRule = StatusSketchDivider(strong: true)
        stack.setCustomSpacing(6, after: rowsSection)
        stack.addArrangedSubview(bottomRule)
        bottomRule.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        stack.setCustomSpacing(10, after: bottomRule)

        let captured = FollowerFreshness.lastCaptured(accountIDs: all.perAccount.map(\.account.id), in: store)
        let noteText = lastRefreshNote ?? captured.map { FollowerFreshness.text($0) + " 更新" } ?? ""
        let note = PanelUI.makeCaption(noteText, size: 11)
        note.textColor = .tertiaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.maximumNumberOfLines = 1
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if !noteText.isEmpty { note.toolTip = noteText }

        let coordinator = FollowerRefreshCoordinator.shared
        let refresh = QuietButton(title: coordinator.isRunning ? "刷新中…" : "刷新", target: self, action: #selector(refreshFollowers(_:)))
        refresh.controlSize = .small
        refresh.isEnabled = !coordinator.isRunning
        refresh.toolTip = "只刷新今天还没更新的账号，走现有的次数预算"
        refresh.setContentCompressionResistancePriority(.required, for: .horizontal)
        let open = AccentButton(title: "打开积微 ↗", target: self, action: #selector(openApp))
        open.controlSize = .small
        open.keyEquivalent = "\r"
        open.setContentCompressionResistancePriority(.required, for: .horizontal)
        let footer = NSStackView(views: [note, Self.makeSpacer(), refresh, open])
        footer.alignment = .centerY
        footer.spacing = 8
        footer.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
        stack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

        PanelUI.pinFill(stack, inside: root)
        root.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
        let controller = NSViewController()
        controller.view = root
        return controller
    }

    private func makePlatformRowsSection(all: FollowerTrend, brand: String?, day: String, innerWidth: CGFloat,
                                         maxHeight: CGFloat?, hasBrandBar: Bool) -> NSView {
        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        let platforms = Set(all.perAccount.map(\.account.platform))
        let known = AccountRecord.supportedPlatforms.filter { platforms.contains($0) }
        let ordered = known + platforms.subtracting(known).sorted()
        if ordered.isEmpty {
            let empty = PanelUI.makeCaption("还没有账号数据。在「账号」里添加账号后，这里每天显示涨粉。")
            empty.lineBreakMode = .byWordWrapping
            empty.preferredMaxLayoutWidth = innerWidth - 12
            rowsStack.addArrangedSubview(empty)
            rowsStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 10, right: 6)
            return rowsStack
        }
        for (idx, platform) in ordered.enumerated() {
            if idx > 0 {
                let sep = StatusSketchDivider(strong: false)
                rowsStack.addArrangedSubview(sep)
                sep.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
            }
            let trend = store.followerTrend(platform: platform, days: 30, endingOn: day, brand: brand)
            let name = StatusDotLabel.platform(platform)
            name.label.font = .systemFont(ofSize: 12.5, weight: .medium)
            name.label.textColor = .labelColor
            name.label.lineBreakMode = .byTruncatingTail
            name.label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            name.widthAnchor.constraint(lessThanOrEqualToConstant: 112).isActive = true
            let count = NSTextField(labelWithString: trend.currentFollowers?.formatted() ?? "—")
            count.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            count.alignment = .right
            count.setContentCompressionResistancePriority(.required, for: .horizontal)
            let behind = trend.perAccount.contains { ($0.latestDate ?? "") < day }
            let delta = NSTextField(labelWithString: trend.todayDelta.map { "\($0 >= 0 ? "+" : "")\($0.formatted())" } ?? (behind ? "未更新" : ""))
            delta.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            delta.textColor = trend.todayDelta.map { FollowerTrendAppearance.deltaColor($0, defaults: defaults) } ?? (behind ? .systemOrange : .secondaryLabelColor)
            if trend.todayDelta == nil, behind { delta.toolTip = "这个平台有账号今天还没取到粉丝数" }
            delta.alignment = .right
            delta.setContentCompressionResistancePriority(.required, for: .horizontal)

            let spark = StatusMiniSparklineView(points: trend.points, tint: PanelUI.platformColor(platform))
            spark.widthAnchor.constraint(equalToConstant: 72).isActive = true
            spark.heightAnchor.constraint(equalToConstant: 20).isActive = true

            let row = NSStackView(views: [name, Self.makeSpacer(), spark, count, delta])
            row.alignment = .centerY
            row.spacing = 8
            count.widthAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
            delta.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

            let item = StatusPlatformRow(content: row) { [weak self] in
                guard let self else { return }
                self.closeCard()
                if let onOpenBrandPlatform = self.onOpenBrandPlatform {
                    onOpenBrandPlatform(platform, brand)
                } else if let onOpenPlatform = self.onOpenPlatform {
                    onOpenPlatform(platform)
                } else {
                    self.onOpenApp()
                }
            }
            item.toolTip = "点击在积微中查看「\(PanelUI.displayPlatformName(platform))」"
            item.setAccessibilityLabel("\(PanelUI.displayPlatformName(platform))，粉丝 \(count.stringValue)\(delta.stringValue.isEmpty ? "" : "，今天 \(delta.stringValue)")")
            rowsStack.addArrangedSubview(item)
            item.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        }
        guard let maxHeight else { return rowsStack }
        let maxRowsHeight = max(84, maxHeight - (hasBrandBar ? 186 : 152))
        rowsStack.layoutSubtreeIfNeeded()
        guard rowsStack.fittingSize.height > maxRowsHeight else { return rowsStack }

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        PanelUI.pinFill(rowsStack, inside: doc)
        doc.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        scroll.heightAnchor.constraint(equalToConstant: maxRowsHeight).isActive = true
        return scroll
    }

    @objc private func refreshFollowers(_ sender: NSButton) {
        sender.isEnabled = false
        sender.title = "刷新中…"
        let store = self.store
        Task { @MainActor [weak self] in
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
            if self.isCardShown { self.reloadShownCard() }
        }
    }

    private func reloadShownCard() {
        guard isCardShown, let pocket = panel else { return }
        presentationToken &+= 1
        Self.cancelPanelAnimation(pocket)
        pocket.alphaValue = 1
        let maxHeight = Self.maxCardHeight(below: statusItem?.button)
        let next = makeContent(maxHeight: maxHeight)
        next.view.layoutSubtreeIfNeeded()
        let nextSize = next.view.fittingSize
        let nextOrigin: NSPoint
        if let button = statusItem?.button {
            nextOrigin = Self.panelOrigin(for: nextSize, below: button)
        } else {
            let visible = Self.safeVisibleFrame(for: pocket.screen)
            let clampedX = min(max(pocket.frame.minX, visible.minX), max(visible.minX, visible.maxX - nextSize.width))
            let clampedY = min(max(pocket.frame.maxY - nextSize.height, visible.minY), max(visible.minY, visible.maxY - nextSize.height))
            nextOrigin = NSPoint(x: clampedX.rounded(), y: clampedY.rounded())
        }
        pocket.contentViewController = next
        pocket.setFrame(NSRect(origin: nextOrigin, size: nextSize), display: true)
        pocket.invalidateShadow()
        Motion.crossfade(next.view, duration: Motion.quick, key: "status.pocket")
    }

    @objc private func openApp() {
        closeCard()
        onOpenApp()
    }

    static func compact(_ value: Int) -> String {
        value >= 10_000 ? String(format: "%.2f 万", Double(value) / 10_000) : value.formatted()
    }
}
