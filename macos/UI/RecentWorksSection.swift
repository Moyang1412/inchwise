import AppKit

/// 今天 › 最近发布: the newest videos across every account as a strip of covers, so the page answers "what went out
/// lately and how is it doing" without opening 账号. A tile opens it in 复盘; the header link jumps to 排期.
final class RecentWorksSection: NSStackView {
    static let limit = 6

    var onOpenWork: ((String) -> Void)?
    var onOpenSchedule: (() -> Void)?

    private let store: WorkspaceStore
    private let summary = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    private let listStack = NSStackView()
    private let empty = NSStackView()
    private let emptyText = PanelUI.makeCaption("", size: 12)
    private(set) lazy var fetchButton = PanelUI.makePillButton("取一次作品", symbol: "arrow.down.circle", target: self, action: #selector(fetchTapped))
    /// Three cards fanning out while there's nothing yet; film running while a fetch is under way.
    private(set) lazy var emptyArt = LineArtView(.works, tint: BrandGlyphs.gradient(for: .inbox).1, size: CGSize(width: 112, height: 80))
    /// Tiles fan in once, right after a fetch brought them (not on every redraw).
    private var animateTiles = false
    private(set) var rows: [RecentWorkTile] = []
    private(set) var columnCount = 0
    private var fetching = false
    private(set) lazy var refreshLink = PanelUI.makePillButton("刷新作品", symbol: "arrow.clockwise", target: self, action: #selector(fetchTapped), style: .quiet)
    /// The last 取作品 outcome ("已刷新 3 个账号…；1 个账号失败，…"), kept until the next fetch.
    private(set) lazy var resultLabel: NSTextField = {
        let label = PanelUI.makeCaption("", size: 11)
        label.isHidden = true
        return label
    }()

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("today.recent-works")
        orientation = .vertical
        alignment = .leading
        spacing = ThemeTokens.Spacing.sm
        detachesHiddenViews = true

        let title = PanelUI.makeSectionTitle("最近发布")
        let calendarLink = PanelUI.makeInlineButton("在排期里看 →", target: self, action: #selector(scheduleTapped))
        let header = NSStackView(views: [title, summary, NSView(), refreshLink, calendarLink])
        header.alignment = .centerY
        header.distribution = .fill
        header.spacing = ThemeTokens.Spacing.sm
        PanelUI.addFullWidthRow(header, to: self)
        PanelUI.addFullWidthRow(resultLabel, to: self)

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = ThemeTokens.Spacing.md
        PanelUI.addFullWidthRow(listStack, to: self)
        let words = NSStackView(views: [emptyText, fetchButton])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = ThemeTokens.Spacing.sm
        empty.orientation = .horizontal
        empty.alignment = .centerY
        empty.spacing = ThemeTokens.Spacing.lg
        empty.addArrangedSubview(emptyArt)
        empty.addArrangedSubview(words)
        PanelUI.addFullWidthRow(empty, to: self)
    }

    /// Bound, enabled accounts — the ones a works fetch can reach.
    private var boundAccountIDs: [String] {
        store.accounts.filter { $0.enabled && FollowerRefreshCoordinator.binding(for: $0, in: store) != nil }.map(\.id)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reload(now: Date = Date()) {
        let works = store.allPublishedWorks()
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        summary.stringValue = Self.weekSummary(works, since: weekAgo)

        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        columnCount = 0
        listStack.isHidden = works.isEmpty
        empty.isHidden = !works.isEmpty
        let boundCount = boundAccountIDs.count
        refreshLink.isHidden = works.isEmpty || boundCount == 0
        let fullFetches = AccountWorksRefresher.needsFullFetch(boundAccountIDs, store: store)
        let perRefresh = AccountWorksRefresher.requestsPerRefresh(boundAccountIDs, store: store)
        refreshLink.title = fetching ? "正在刷新…" : fullFetches > 0 ? "刷新作品 · 首次拉全" : "刷新作品 · \(perRefresh) 次额度"
        refreshLink.toolTip = fullFetches > 0 ? "有 \(fullFetches) 个账号的作品还没拉全：翻页拉全，每页 1 次额度" : "每个账号取最新一页，共 \(perRefresh) 次额度"
        refreshLink.isEnabled = !fetching
        guard !works.isEmpty else {
            let bound = boundCount
            emptyText.stringValue = bound == 0 ? "先在账号页连接平台账号，发过的视频会列在这里。"
                : "还没取过作品。取一次，每个账号最近发的视频和播放、赞、评论就会出现在这里、排期和复盘里。"
            fetchButton.isHidden = bound == 0
            fetchButton.title = fetching ? "正在取作品…" : "取一次作品 · \(bound) 个账号"
            fetchButton.toolTip = "翻页拉全每个账号的作品，每页 1 次额度"
            fetchButton.isEnabled = !fetching
            emptyArt.isHidden = bound == 0 && !fetching
            emptyArt.art = fetching ? .fetching : .works
            return
        }
        rows = works.prefix(Self.limit).map { work in
            let tile = RecentWorkTile(work: work, store: store)
            tile.onActivate = { [weak self] in self?.onOpenWork?(work.id) }
            return tile
        }
        layoutTiles()
        if animateTiles {
            animateTiles = false
            layoutSubtreeIfNeeded()
            for (index, tile) in rows.enumerated() { Motion.enter(tile, delay: Double(index) * 0.06, offset: 18) }
        }
    }

    /// 「近 7 天发了 3 条 · 1.2万 播放」. Works the platform sent no date for can't be counted in or out, so they're
    /// named instead of letting "no new videos" stand.
    static func weekSummary(_ works: [PublishedWork], since weekAgo: Date) -> String {
        guard !works.isEmpty else { return "" }
        let thisWeek = works.filter { ($0.publishedAt ?? .distantPast) >= weekAgo }
        let undated = works.filter { $0.publishedAt == nil }.count
        let plays = thisWeek.compactMap(\.views).reduce(0, +)
        var parts = [thisWeek.isEmpty ? (undated > 0 ? "近 7 天没有带日期的新视频" : "近 7 天没有新视频") : "近 7 天发了 \(thisWeek.count) 条"]
        if plays > 0 { parts.append("\(PanelUI.formatMetricNumber(plays, compact: true)) 播放") }
        if undated > 0 { parts.append("\(undated) 条日期未知") }
        return parts.joined(separator: " · ")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResized), name: NSWindow.didResizeNotification, object: window)
        }
        layoutTiles()
    }

    @objc private func windowResized() { layoutTiles() }

    /// Six covers in a row on a wide window, three (two rows) on a narrow one; a short last row keeps tile widths.
    private func layoutTiles() {
        guard !rows.isEmpty else { return }
        let columns = (window?.frame.width ?? 1400) >= 1280 ? 6 : 3
        guard columns != columnCount else { return }
        columnCount = columns
        listStack.arrangedSubviews.forEach { row in
            (row as? NSStackView)?.arrangedSubviews.forEach { $0.removeFromSuperview() }
            row.removeFromSuperview()
        }
        for start in stride(from: 0, to: rows.count, by: columns) {
            let group = Array(rows[start..<min(start + columns, rows.count)])
            let line = NSStackView(views: group + (group.count..<columns).map { _ in NSView() })
            line.distribution = .fillEqually
            line.alignment = .top
            line.spacing = ThemeTokens.Spacing.md
            PanelUI.addFullWidthRow(line, to: listStack)
        }
    }

    @objc private func scheduleTapped() { onOpenSchedule?() }

    @objc private func fetchTapped() {
        let ids = boundAccountIDs
        guard !fetching, !ids.isEmpty else { return }
        fetching = true
        let hadWorks = !store.allPublishedWorks().isEmpty
        reload()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await AccountWorksRefresher.refresh(store: self.store, accountIDs: ids)
            self.fetching = false
            self.animateTiles = true
            self.reload()
            // The first works ever: a small celebration from the strip.
            if !hadWorks, !self.rows.isEmpty { Motion.confetti(from: self.listStack, pieces: 26) }
            self.resultLabel.stringValue = summary
            self.resultLabel.isHidden = summary.isEmpty
        }
    }
}

/// One cover in 最近发布: the cover, a two-line title, the platform with plays, and who posted it when.
final class RecentWorkTile: ThemedLayerView {
    let work: PublishedWork
    var onActivate: (() -> Void)?
    private weak var title: NSTextField?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let previous = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let hovered = hovering
            dynamicBackgroundProvider = hovered ? { NSColor.labelColor.withAlphaComponent(0.05) } : nil
            if window != nil { animateBackground(from: previous, duration: Motion.quick) }
        }
    }

    init(work: PublishedWork, store: WorkspaceStore) {
        self.work = work
        super.init(frame: .zero)
        cornerRadiusValue = 10
        let cover = WorkCoverView(platform: work.platform, imageURL: work.coverFileURL, size: NSSize(width: 16, height: 9),
                                  radius: 8, flexibleWidth: true)
        let title = NSTextField(wrappingLabelWithString: work.title.isEmpty ? "（无标题）" : work.title)
        title.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byWordWrapping
        title.cell?.truncatesLastVisibleLine = true
        title.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        title.toolTip = work.title
        // Always two lines tall, so a row of tiles lines up whatever the titles' lengths.
        title.heightAnchor.constraint(equalToConstant: ceil((title.font?.boundingRectForFont.height ?? 16) * 2) + 1).isActive = true
        self.title = title
        fullTitle = title.stringValue
        if let published = work.publishedAt, Calendar.current.isDateInToday(published) {
            let badge = ThemedLayerView()
            badge.dynamicBackgroundProvider = { SketchStyle.primaryFill }
            badge.cornerRadiusValue = 4
            let text = NSTextField(labelWithString: "今天")
            text.font = NSFont.systemFont(ofSize: 10, weight: .medium)   // badges are never bold
            text.textColor = SketchStyle.primaryText
            PanelUI.pin(text, inside: badge, insets: NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 6))
            badge.translatesAutoresizingMaskIntoConstraints = false
            cover.addSubview(badge)
            NSLayoutConstraint.activate([badge.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 6),
                                         badge.topAnchor.constraint(equalTo: cover.topAnchor, constant: 6)])
        }

        let plays = work.views.map { " · \(PanelUI.formatMetricNumber($0, compact: true)) 播放" } ?? ""
        let platform = StatusDotLabel.platform(work.platform, text: PanelUI.displayPlatformName(work.platform) + plays)
        platform.label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        platform.label.textColor = .secondaryLabelColor
        let account = store.account(byID: work.accountID)
        let who = account.map { $0.displayName.isEmpty ? $0.brand : $0.displayName } ?? work.brand
        let when = work.publishedAt.map { Self.dateFormatter.string(from: $0) }
        let meta = PanelUI.makeInlineCaption([who, when].compactMap { $0 }.joined(separator: " · "), size: 11, horizontalCompression: .defaultLow)
        meta.textColor = .tertiaryLabelColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        for view in [cover, title, platform, meta] as [NSView] { PanelUI.addFullWidthRow(view, to: stack) }
        stack.setCustomSpacing(8, after: cover)
        PanelUI.pin(stack, inside: self, insets: NSEdgeInsets(top: 6, left: 6, bottom: 8, right: 6))

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([work.title, PanelUI.displayPlatformName(work.platform) + plays, who, when].compactMap { $0 }.joined(separator: "，"))
        setAccessibilityHelp("在复盘里打开")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    /// A wrapping label needs its width to break into two lines instead of truncating the first.
    /// It also breaks a two-line title near its middle, so 「地铁换乘为什么总要走很」 never leaves 「远」 alone below.
    override func layout() {
        if let title, title.preferredMaxLayoutWidth != max(0, bounds.width - 12) {
            title.preferredMaxLayoutWidth = max(0, bounds.width - 12)
            if let font = title.font {
                let wrapped = TitleWrap.balanced(fullTitle, font: font, width: title.preferredMaxLayoutWidth)
                if wrapped != title.stringValue { title.stringValue = wrapped }
            }
        }
        super.layout()
    }

    private var fullTitle = ""

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) {
        Motion.press(self, down: false)
        hovering = false
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { Motion.press(self, down: true) }

    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onActivate?() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}
