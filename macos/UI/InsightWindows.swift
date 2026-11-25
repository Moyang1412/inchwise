import AppKit
import UniformTypeIdentifiers

/// 周报 and 复盘规律: one window each, opened from 复盘's header or the 工作区 menu, rebuilt from the store each time
/// they're shown or the data changes. Nothing in them is sent anywhere.
@MainActor
final class InsightWindows {
    static let shared = InsightWindows()
    private var weekly: WeeklyReportWindowController?
    private var patterns: ReviewPatternsWindowController?

    func showWeeklyReport(store: WorkspaceStore, openWork: @escaping (String) -> Void) {
        if weekly == nil || weekly?.store !== store { weekly = WeeklyReportWindowController(store: store, openWork: openWork) }
        weekly?.reload()
        weekly?.showWindow(nil)
        weekly?.window?.makeKeyAndOrderFront(nil)
    }

    func showPatterns(store: WorkspaceStore, openWork: @escaping (String) -> Void) {
        if patterns == nil || patterns?.store !== store { patterns = ReviewPatternsWindowController(store: store, openWork: openWork) }
        patterns?.reload()
        patterns?.showWindow(nil)
        patterns?.window?.makeKeyAndOrderFront(nil)
    }

    var weeklyForTest: WeeklyReportWindowController? { weekly }
    var patternsForTest: ReviewPatternsWindowController? { patterns }
}

/// A titled window with a header row and a scrolling column, shared by both.
@MainActor
class InsightWindowController: NSWindowController, NSWindowDelegate {
    let store: WorkspaceStore
    let openWork: (String) -> Void
    let header = NSStackView()
    let scroll: NSScrollView
    let column: NSStackView

    init(store: WorkspaceStore, title: String, autosave: String, openWork: @escaping (String) -> Void) {
        self.store = store
        self.openWork = openWork
        (scroll, column) = PanelUI.makeScrollStack(spacing: 12, insets: NSEdgeInsets(top: 8, left: 24, bottom: 24, right: 24))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 720),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        window.title = title
        window.minSize = NSSize(width: 520, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        // Remembered for the main workspace only: a `--root` copy (snapshots, tests) leaves the app's defaults alone.
        if store.integrationCredentials.usesKeychain { window.setFrameAutosaveName(autosave) }
        if window.frame.origin == .zero { window.center() }
        header.alignment = .centerY
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 14, left: 24, bottom: 10, right: 24)
        let root = ThemedPaneBackgroundView()
        let rule = StatusSketchDivider(strong: true)
        [header, rule, scroll].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; root.addSubview($0) }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rule.topAnchor.constraint(equalTo: header.bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            rule.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: rule.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Coming back to the window shows what changed meanwhile (a refresh, a note saved in 复盘).
    func windowDidBecomeKey(_ notification: Notification) { reload() }

    func reload() {}

    func clearColumn() { column.arrangedSubviews.forEach { $0.removeFromSuperview() } }

    func add(_ view: NSView, spacingAfter: CGFloat? = nil) {
        PanelUI.addFullWidthRow(view, to: column)
        if let spacingAfter { column.setCustomSpacing(spacingAfter, after: view) }
    }

    /// A section heading, with room above it (the rows before it sit close together).
    func addHeading(_ text: String) {
        if let last = column.arrangedSubviews.last { column.setCustomSpacing(20, after: last) }
        add(Self.heading(text), spacingAfter: 6)
    }

    static func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        label.textColor = SketchStyle.ink
        return label
    }

    static func body(_ text: String, color: NSColor = .labelColor, size: CGFloat = 13) -> NSTextField {
        let label = SelfSizingWrapLabel(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: size)
        label.textColor = color
        label.isSelectable = true
        label.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        return label
    }

    static func toneColor(_ tone: Int) -> NSColor { tone > 0 ? .systemGreen : tone < 0 ? .systemOrange : .secondaryLabelColor }
}

// MARK: - 周报

final class WeeklyReportWindowController: InsightWindowController {
    private(set) var weekStart: Date
    private let titleLabel = NSTextField(labelWithString: "")
    private(set) var nextButton: NSButton?
    private(set) var copyButton: NSButton?
    private var copyFeedbackTimer: DispatchSourceTimer?
    private(set) var report: WeeklyReport?
    private var targets: [ClosureTarget] = []
    private var rowTargets: [ClosureTarget] = []

    init(store: WorkspaceStore, openWork: @escaping (String) -> Void, now: Date = Date()) {
        // On Monday the new week has nothing in it yet: open on the week that just ended.
        let current = WeeklyReport.week(containing: now)
        weekStart = now.timeIntervalSince(current.start) < 86_400 ? WeeklyReport.week(containing: current.start.addingTimeInterval(-1)).start : current.start
        super.init(store: store, title: "周报", autosave: "CutLoomWeeklyReport", openWork: openWork)
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .medium)
        titleLabel.textColor = SketchStyle.ink
        let previous = button("‹ 上一周", tip: "看上一周") { [weak self] in self?.move(by: -1) }
        let next = button("下一周 ›", tip: "看下一周") { [weak self] in self?.move(by: 1) }
        let copy = button("复制", tip: "把周报以 Markdown 文字复制到剪贴板") { [weak self] in self?.copyMarkdown() }
        let save = button("存为 Markdown…", tip: "存成 .md 文件") { [weak self] in self?.saveMarkdown() }
        nextButton = next
        copyButton = copy
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        for view in [previous, titleLabel, next, spacer, copy, save] as [NSView] { header.addArrangedSubview(view) }
    }

    private func button(_ title: String, tip: String, _ action: @escaping () -> Void) -> QuietButton {
        let target = ClosureTarget { _ in action() }
        targets.append(target)
        let button = QuietButton(title: title, target: target, action: #selector(ClosureTarget.fire(_:)))
        button.controlSize = .small
        button.toolTip = tip
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func move(by weeks: Int) {
        let calendar = WeeklyReport.calendar
        guard let moved = calendar.date(byAdding: .weekOfYear, value: weeks, to: weekStart),
              moved <= WeeklyReport.week(containing: Date()).start else { return }
        weekStart = moved
        if window?.isVisible == true { Motion.crossfade(scroll, duration: Motion.quick, key: "weekly.week") }
        reload()
    }

    func copyMarkdown() {
        guard let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown, forType: .string)
        guard let copyButton else { return }
        copyButton.title = "已复制 ✓"
        Motion.pop(copyButton, from: 0.94)
        copyFeedbackTimer?.cancel()
        copyFeedbackTimer = PanelUI.feedbackTimer(after: .milliseconds(1800)) { [weak self] in
            guard let self else { return }
            self.copyFeedbackTimer = nil
            if let btn = self.copyButton {
                Motion.crossfade(btn, duration: Motion.quick, key: "weekly.copy")
                btn.title = "复制"
            }
        }
    }

    private func saveMarkdown() {
        guard let report, let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "积微周报 \(report.title.replacingOccurrences(of: " ", with: "")).md"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            try? report.markdown.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    override func reload() {
        let report = store.weeklyReport(weekOf: weekStart)
        self.report = report
        let thisWeek = WeeklyReport.week(containing: Date()).start == report.interval.start
        titleLabel.stringValue = (thisWeek ? "本周 · " : "") + report.title
        nextButton?.isEnabled = !thisWeek
        nextButton?.toolTip = thisWeek ? "已经是本周" : "看下一周"
        rowTargets.removeAll()
        clearColumn()

        addHeading("粉丝")
        if let total = report.totalDelta {
            let line = NSMutableAttributedString(string: "这一周共 ", attributes: [.font: NSFont.systemFont(ofSize: 13)])
            line.append(NSAttributedString(string: WeeklyReport.signed(total), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium), .foregroundColor: Self.toneColor(total.signum())]))
            if let previous = report.previousTotalDelta {
                line.append(NSAttributedString(string: "　上周 \(WeeklyReport.signed(previous))",
                                               attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
            }
            let label = NSTextField(labelWithAttributedString: line)
            add(label, spacingAfter: 4)
        } else {
            add(Self.body("这一周还没有可比的粉丝数：要有这周和上周末的数字才算得出涨了多少（每天自动刷新会记一次）。",
                          color: .secondaryLabelColor), spacingAfter: 6)
        }
        for account in report.accounts {
            var text = "\(account.platform) · \(account.name)　" + (account.delta.map(WeeklyReport.signed) ?? "没有记到")
            if let followers = account.followers { text += "，现在 \(PanelUI.formatMetricNumber(followers))" }
            if let previous = account.previousDelta { text += "（上周 \(WeeklyReport.signed(previous))）" }
            add(Self.body(text, color: .secondaryLabelColor, size: 12.5), spacingAfter: 2)
        }

        addHeading("发布的作品")
        if report.works.isEmpty { add(Self.body("这一周没有发布作品。", color: .secondaryLabelColor)) }
        for work in report.works { add(workRow(work), spacingAfter: 4) }
        if let best = report.best, report.worst != nil {
            var text = "最好的一条：「\(best.title)」" + (best.versus.map { "，" + WeeklyReport.versusPhrase($0) } ?? "")
            if let worst = report.worst, worst.id != best.id {
                text += "\n最弱的一条：「\(worst.title)」" + (worst.versus.map { "，" + WeeklyReport.versusPhrase($0) } ?? "")
                    + (worst.tone < 0 ? "。去复盘看看是哪一步没留住人。" : "")
            }
            add(Self.body(text, size: 12.5))
        }

        addHeading("复盘")
        let unreviewed = report.works.filter { !$0.reviewed }.count
        var reviewText = report.reviewedThisWeek == 0 ? "这一周没有写复盘笔记。" : "这一周写了 \(report.reviewedThisWeek) 条复盘笔记。"
        if unreviewed > 0 { reviewText += "这周发的作品还有 \(unreviewed) 条没复盘。" }
        if !report.problems.isEmpty { reviewText += "\n常写的问题：" + report.problems.map { "\($0.0)（\($0.1) 次）" }.joined(separator: "、") }
        add(Self.body(reviewText, color: .secondaryLabelColor, size: 12.5))
        if !report.nextSteps.isEmpty {
            addHeading("下周要做")
            add(Self.body(report.nextSteps.map { "· " + $0 }.joined(separator: "\n"), size: 12.5))
        }
        let footnote = Self.body("数字来自这台 Mac 上记下的粉丝和作品数据；「平常」是同一账号其他作品的中位数。复制或存成 Markdown 后可以贴到任何地方。",
                                 color: .tertiaryLabelColor, size: 11)
        add(footnote)
    }

    private func workRow(_ work: WeeklyReport.WorkLine) -> NSView {
        let title = NSButton(title: "「\(work.title)」", target: nil, action: nil)
        title.isBordered = false
        title.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        title.contentTintColor = SketchStyle.ink
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        title.toolTip = "在复盘里打开这条"
        let target = ClosureTarget { [weak self] _ in self?.openWork(work.id) }
        rowTargets.append(target)
        title.target = target
        title.action = #selector(ClosureTarget.fire(_:))
        var meta = "\(work.platform) · \(WeeklyReport.dayText(work.publishedAt))"
        if let value = work.value { meta += " · \(work.basis) \(PanelUI.formatMetricNumber(value, compact: true))" }
        if !work.reviewed { meta += " · 还没复盘" }
        let metaLabel = PanelUI.makeInlineCaption(meta, size: 11.5, horizontalCompression: .defaultLow)
        metaLabel.textColor = .secondaryLabelColor
        let versus = NSTextField(labelWithString: work.versus.map(WeeklyReport.versusPhrase) ?? "还没法比")
        versus.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        versus.textColor = Self.toneColor(work.tone)
        let row = NSStackView(views: [title, metaLabel, NSView(), versus])
        row.alignment = .firstBaseline
        row.spacing = 6
        return row
    }
}

// MARK: - 复盘规律

final class ReviewPatternsWindowController: InsightWindowController {
    private let brandPopup = SoftPopupButton()
    private let audienceHost = NSStackView()
    private(set) var patterns: ReviewPatterns?
    private var targets: [ClosureTarget] = []
    private var menuTargets: [ClosureTarget] = []
    private var audienceLoadGeneration = 0

    init(store: WorkspaceStore, openWork: @escaping (String) -> Void) {
        super.init(store: store, title: "复盘规律", autosave: "CutLoomReviewPatterns", openWork: openWork)
        let title = NSTextField(labelWithString: "什么样的作品跑赢平常")
        title.font = NSFont.systemFont(ofSize: 17, weight: .medium)
        title.textColor = SketchStyle.ink
        brandPopup.controlSize = .small
        brandPopup.setContentHuggingPriority(.required, for: .horizontal)
        brandPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        let target = ClosureTarget { [weak self] _ in
            guard let self else { return }
            if self.window?.isVisible == true { Motion.crossfade(self.scroll, duration: Motion.quick, key: "patterns.brand") }
            self.reload()
        }
        targets.append(target)
        brandPopup.target = target
        brandPopup.action = #selector(ClosureTarget.fire(_:))
        brandPopup.setAccessibilityLabel("按账号筛选")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        for view in [title, spacer, brandPopup] as [NSView] { header.addArrangedSubview(view) }
    }

    private var brand: String? { brandPopup.indexOfSelectedItem > 0 ? brandPopup.titleOfSelectedItem : nil }

    override func reload() {
        let brands = Array(Set(store.allPublishedWorks().map(\.brand))).sorted()
        let chosen = brand
        brandPopup.removeAllItems()
        brandPopup.addItems(withTitles: ["全部账号"] + brands)
        if let chosen, brands.contains(chosen) { brandPopup.selectItem(withTitle: chosen) } else { brandPopup.selectItem(at: 0) }
        brandPopup.isHidden = brands.count < 2

        let patterns = store.reviewPatterns(brand: brand)
        self.patterns = patterns
        menuTargets.removeAll()
        clearColumn()
        add(Self.body("每条作品按「它的播放 ÷ 同账号其他作品的中位数」算（不公开播放的平台按赞），只算发布满 7 天的。"
                      + "一组至少 \(ReviewPatterns.minimumGroup) 条才显示。样本少的时候只当参考。",
                      color: .secondaryLabelColor, size: 12), spacingAfter: 16)
        if patterns.dimensions.isEmpty {
            let text = patterns.sampleCount < ReviewPatterns.minimumSample
                ? "能用来比的作品有 \(patterns.sampleCount) 条，攒到 \(ReviewPatterns.minimumSample) 条就能看规律。刷新作品、多发几条就会有。"
                : "\(patterns.sampleCount) 条作品还分不出明显的组（每组至少 \(ReviewPatterns.minimumGroup) 条），再攒一些。"
            add(Self.body(text, color: .secondaryLabelColor))
        }
        for dimension in patterns.dimensions { add(dimensionView(dimension), spacingAfter: 18) }
        addAudienceSection()
    }

    private func dimensionView(_ dimension: ReviewPatterns.Dimension) -> NSView {
        var rows: [NSView] = [Self.heading(dimension.title)]
        if let finding = dimension.finding { rows.append(Self.body(finding, size: 12.5)) }
        let scale = max(dimension.groups.map { abs(log($0.median)) }.max() ?? 0, log(1.5))   // a full bar is at least 1.5× (or ⅔) the usual
        for group in dimension.groups {
            let label = NSTextField(labelWithString: group.label)
            label.font = NSFont.systemFont(ofSize: 12.5)
            label.widthAnchor.constraint(equalToConstant: 140).isActive = true
            label.lineBreakMode = .byTruncatingTail
            let versus = ReviewPatterns.versus(group.median)
            let bar = PatternBarView(value: log(group.median) / scale, tone: versus.tone)
            let text = NSTextField(labelWithString: versus.text == "持平" ? "持平" : versus.text)
            text.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            text.textColor = Self.toneColor(versus.tone)
            text.widthAnchor.constraint(equalToConstant: 64).isActive = true
            let count = NSTextField(labelWithString: "\(group.count) 条")
            count.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            count.textColor = .tertiaryLabelColor
            let row = NSStackView(views: [label, bar, text, count, NSView()])
            row.alignment = .centerY
            row.spacing = 10
            let groupRow = PatternGroupRow(content: row)
            let works = group.workIDs.compactMap { store.publishedWork(id: $0) }
            let titles = works.prefix(6).map { "「\($0.title)」" }
            groupRow.toolTip = (titles.isEmpty ? [] : titles + ["点击在复盘中打开"]).joined(separator: "\n")
            if !works.isEmpty {
                groupRow.onActivate = { [weak self, weak groupRow] in
                    guard let self, let groupRow else { return }
                    if works.count == 1 {
                        self.openWork(works[0].id)
                        return
                    }
                    self.presentGroupMenu(works: works, anchoredTo: groupRow)
                }
            }
            groupRow.setAccessibilityLabel("\(group.label)，\(versus.text)，\(group.count) 条作品")
            rows.append(groupRow)
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private func presentGroupMenu(works: [PublishedWork], anchoredTo view: NSView) {
        menuTargets.removeAll()
        let menu = NSMenu(title: "作品列表")
        for work in works.prefix(15) {
            let basis = work.reviewBasis
            let metric = basis.value.map { " · \(basis.label) \(PanelUI.formatMetricNumber($0, compact: true))" } ?? ""
            let item = NSMenuItem(title: "\(work.title)（\(PanelUI.displayPlatformName(work.platform))\(metric)）",
                                  action: #selector(ClosureTarget.fire(_:)), keyEquivalent: "")
            let target = ClosureTarget { [weak self] _ in self?.openWork(work.id) }
            menuTargets.append(target)
            item.target = target
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 8, y: view.bounds.maxY), in: view)
    }

    /// 观众在问: the questions across every video with pulled comments — topics for the next ones.
    private func addAudienceSection() {
        audienceLoadGeneration &+= 1
        let generation = audienceLoadGeneration
        let requestedBrand = brand
        addHeading("观众在问")
        audienceHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        audienceHost.orientation = .vertical
        audienceHost.alignment = .leading
        audienceHost.spacing = 6
        PanelUI.addFullWidthRow(Self.body("正在整理本机评论…", color: .secondaryLabelColor, size: 12.5), to: audienceHost)
        add(audienceHost)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.store.commentInsights(brand: requestedBrand)
            guard self.audienceLoadGeneration == generation else { return }
            self.renderAudience(result)
        }
    }

    private func renderAudience(_ result: (insights: CommentInsights, works: Int)?) {
        if window?.isVisible == true { Motion.crossfade(audienceHost, duration: Motion.reveal, key: "patterns.audience") }
        audienceHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let (insights, works) = result else {
            PanelUI.addFullWidthRow(Self.body("还没有拉取过评论。在复盘里打开一条作品，点「拉取评论」后，这里会汇总大家在问什么。", color: .secondaryLabelColor, size: 12.5), to: audienceHost)
            return
        }
        PanelUI.addFullWidthRow(Self.body("\(works) 条作品的 \(insights.summary)", color: .secondaryLabelColor, size: 12.5), to: audienceHost)
        if !insights.keywords.isEmpty {
            PanelUI.addFullWidthRow(Self.body("常提到：" + insights.keywords.map { "\($0.0)（\($0.1)）" }.joined(separator: "、"), size: 12.5), to: audienceHost)
        }
        for question in insights.questions {
            let likes = question.likes > 0 ? "　♥ \(PanelUI.formatMetricNumber(question.likes, compact: true))" : ""
            PanelUI.addFullWidthRow(Self.body("· " + question.text + likes, size: 12.5), to: audienceHost)
        }
        PanelUI.addFullWidthRow(Self.body("评论只在这台 Mac 上读，不发给任何模型或服务。", color: .tertiaryLabelColor, size: 11), to: audienceHost)
    }
}

/// A bar from the middle: right and green above usual, left and orange below. `value` is −1…1.
final class PatternBarView: NSView {
    private let value: Double
    private let tone: Int

    init(value: Double, tone: Int) {
        self.value = max(min(value, 1), -1)
        self.tone = tone
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 180).isActive = true
        heightAnchor.constraint(equalToConstant: 12).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let mid = bounds.midX
        SketchStyle.inkFaint.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 3), xRadius: 3, yRadius: 3).fill()
        let width = CGFloat(abs(value)) * (bounds.width / 2)
        let rect = NSRect(x: value >= 0 ? mid : mid - width, y: 1, width: max(width, 1.5), height: bounds.height - 2)
        InsightWindowController.toneColor(tone == 0 ? 0 : tone).withAlphaComponent(tone == 0 ? 0.55 : 0.85).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5).fill()
        SketchStyle.inkBorder.setFill()
        NSRect(x: mid - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }
}

/// Interactive pattern row: subtle hover surface, pointing cursor, click opens the group's work(s) in 复盘.
private final class PatternGroupRow: ThemedLayerView {
    var onActivate: (() -> Void)?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            let prev = layer?.presentation()?.backgroundColor ?? layer?.backgroundColor
            let over = hovering
            dynamicBackgroundProvider = over ? { SketchStyle.inkWash } : nil
            if window != nil { animateBackground(from: prev, duration: Motion.quick) }
        }
    }

    init(content: NSView) {
        super.init(frame: .zero)
        cornerRadiusValue = ThemeTokens.Radius.sm
        PanelUI.pin(content, inside: self, insets: NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard onActivate != nil else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { if onActivate != nil { hovering = true } }
    override func mouseExited(with event: NSEvent) { Motion.press(self, down: false); hovering = false }
    override func resetCursorRects() { if onActivate != nil { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseDown(with event: NSEvent) {
        guard onActivate != nil else { super.mouseDown(with: event); return }
        Motion.press(self, down: true, amount: 0.992)
    }
    override func mouseUp(with event: NSEvent) {
        Motion.press(self, down: false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onActivate?() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func accessibilityPerformPress() -> Bool { guard let onActivate else { return false }; onActivate(); return true }
}
