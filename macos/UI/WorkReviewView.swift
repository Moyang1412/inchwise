import AppKit
import AVKit

/// 复盘: pick a published video on the left (grouped by the day it went out; ↑/↓ move through them); on the right, its
/// numbers set against the account's other videos, the local cut playing in place, and two notes — 哪里不足 / 下次怎么改,
/// with what the previous review said to change. Notes save as you type.
final class WorkReviewView: NSView, NSSearchFieldDelegate {
    static let listWidth: CGFloat = 300
    private static let selectionKey = "CutLoom.workReview.selected"
    private static let filterKey = "CutLoom.workReview.filter"

    var onOpenAccounts: (() -> Void)?
    var onOpenWeeklyReport: (() -> Void)?
    var onOpenPatterns: (() -> Void)?

    let store: WorkspaceStore
    let defaults: UserDefaults
    private(set) var works: [PublishedWork] = []
    var listRows: [ReviewListRow] = []
    /// Median plays per account, for the list's 「↑32%」 and the verdict.
    private(set) var medians: [String: Double] = [:]
    private var renderedList: ListContent?
    private var revealedWorkID: String?
    var selectedWorkID: String? {
        didSet { if selectedWorkID != oldValue { defaults.set(selectedWorkID, forKey: Self.selectionKey) } }
    }

    /// The column's head is the work left to do — 「已复盘 3 / 30」 and a bar — not a third 「复盘」 under the toolbar's.
    private let progressTitle = NSTextField(labelWithString: "")
    let progressBar = ReviewProgressBar()
    private let listMeta = PanelUI.makeInlineCaption("", size: 12, horizontalCompression: .defaultLow)
    private lazy var filterControl: NSSegmentedControl = {
        let control = NSSegmentedControl(labels: ["全部", "待复盘"], trackingMode: .selectOne, target: self, action: #selector(filterChanged))
        control.controlSize = .small
        control.selectedSegment = defaults.integer(forKey: Self.filterKey) == 1 ? 1 : 0
        control.setAccessibilityLabel("复盘筛选")
        return control
    }()
    let brandPopup = NSPopUpButton()
    let searchField = NSSearchField()
    let platformPopup = NSPopUpButton()
    let performancePopup = NSPopUpButton()
    /// The filter the list shows now: put back when the open work's notes can't be saved before leaving it.
    private var shownFilter = (segment: 0, brand: 0, platform: "全部平台", performance: 0, search: "")
    private let listStack: NSStackView
    private let listScroll: NSScrollView
    private let listEmpty = NSStackView()

    let detailScroll: NSScrollView
    let detailStack: NSStackView
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let metaRow = NSStackView()
    /// 抖音's post text under the title, two lines at most — the title alone is what 抖音 calls the first line.
    let captionLabel = SelfSizingWrapLabel(wrappingLabelWithString: "")
    let metricsRow = NSStackView()
    lazy var stage = WorkVideoStage(owner: self)
    let shortcomingsEditor = WorkNoteEditor(title: "哪里不足", placeholder: "看片时最可惜的地方。不知道从哪写？点上面的词起个头",
                                            starters: ["开头慢", "节奏拖", "信息太满", "画面单调", "标题不准", "结尾仓促"])
    let improvementsEditor = WorkNoteEditor(title: "下次怎么改", placeholder: "下一条具体换成什么做法——越具体，下次越用得上",
                                            starters: ["先给结论", "砍掉铺垫", "加对比画面", "只讲一件事", "标题带数字"])
    let stepsView = ReviewStepsView()
    let verdictHost = NSStackView()
    /// 增长曲线: this video's count by age, against the account's other videos at the same age.
    let growthHost = NSStackView()
    var growthChartForTest: WorkGrowthChartView?
    var verdictForTest: WorkVerdict?
    var peerStripForTest: PeerStripView?
    let savedLabel = PanelUI.makeInlineCaption("", size: 11)
    let previousCallout = NSStackView()
    var saveTimer: DispatchSourceTimer?
    var loadedNoteWorkID: String?
    /// The notes as last loaded or saved. The editors only count as edited when they differ from this — not when the
    /// store does, which after restoring a backup would write the old text back over the restored notes.
    var noteBaseline = (shortcomings: "", improvements: "")
    /// Whether the open work's linked cut is on disk — checked when the work opens or the link changes, not per keystroke.
    var linkedVideoExists = false
    /// 评论区 (WorkReviewView+Comments): the section, which work shows all its comments, pulls running, their outcome.
    let commentsHost = NSStackView()
    var commentsExpandedWorkID: String?
    /// What the comments section last showed (renderComments skips a redraw that would show the same).
    var renderedCommentsKey: String?
    /// A work just marked reviewed: if the reload that follows the save replaces its row, the new row draws the check.
    var celebrating: (workID: String, until: Date)?
    var commentsFetchingWorkIDs: Set<String> = []
    var commentsStatus: [String: String] = [:]
    var aiInsightByWorkID: [String: (stamp: String, insight: AICommentInsight)] = [:]
    var aiInsightLoadingWorkIDs: Set<String> = []
    var aiInsightErrorByWorkID: [String: String] = [:]
    var aiInsightTasks: [String: Task<Void, Never>] = [:]
    var aiInsightGenerations: [String: UInt64] = [:]
    var deepSeekTransportForTest: IntegrationHTTP.Transport = IntegrationHTTP.production
    var deepSeekKeyOverrideForTest: String? = nil
    private let detailEmpty = NSView()

    init(store: WorkspaceStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        (listScroll, listStack) = PanelUI.makeScrollStack(spacing: 2, insets: NSEdgeInsets(top: 4, left: 10, bottom: 12, right: 10))
        (detailScroll, detailStack) = PanelUI.makeScrollStack(spacing: 14, insets: NSEdgeInsets(top: 20, left: 24, bottom: 24, right: 24), maximumWidth: 860)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("work-review")
        selectedWorkID = defaults.string(forKey: Self.selectionKey)
        buildList()
        buildDetail()
        NotificationCenter.default.addObserver(self, selector: #selector(mediaChanged), name: .accountAvatarsDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        aiInsightTasks.values.forEach { $0.cancel() }
    }

    private func buildList() {
        brandPopup.controlSize = .small
        brandPopup.target = self
        brandPopup.action = #selector(filterChanged)
        brandPopup.setAccessibilityLabel("按账号筛选")

        searchField.controlSize = .small
        searchField.placeholderString = "搜索标题、作者或平台…"
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(filterChanged)
        searchField.setAccessibilityLabel("搜索作品")
        searchField.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        platformPopup.controlSize = .small
        platformPopup.target = self
        platformPopup.action = #selector(filterChanged)
        platformPopup.addItem(withTitle: "全部平台")
        platformPopup.setAccessibilityLabel("按平台筛选")
        platformPopup.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        performancePopup.controlSize = .small
        performancePopup.target = self
        performancePopup.action = #selector(filterChanged)
        performancePopup.addItems(withTitles: ["全部表现", "跑赢平常 ↑", "低迷待诊 ↓"])
        performancePopup.setAccessibilityLabel("按表现筛选")
        performancePopup.setContentCompressionResistancePriority(.init(249), for: .horizontal)

        progressTitle.font = NSFont.systemFont(ofSize: 15, weight: .medium)   // the work's own title is the bold one
        listMeta.textColor = .secondaryLabelColor
        let titleRow = NSStackView(views: [progressTitle, NSView(), listMeta])
        titleRow.alignment = .firstBaseline
        let filters = NSStackView(views: [filterControl, NSView(), brandPopup])
        filters.alignment = .centerY
        let subFilters = NSStackView(views: [platformPopup, performancePopup])
        subFilters.orientation = .horizontal
        subFilters.distribution = .fillEqually
        subFilters.alignment = .centerY
        subFilters.spacing = 6
        // Across all videos rather than one: what kinds do better, and the week at a glance.
        let patterns = PanelUI.makeInlineButton("看规律", target: self, action: #selector(openPatternsTapped))
        patterns.toolTip = "什么样的作品跑赢平常：发布时间、标题、复盘时写下的问题，以及观众在问什么"
        let weekly = PanelUI.makeInlineButton("周报", target: self, action: #selector(openWeeklyReportTapped))
        weekly.toolTip = "这一周的涨粉、发布的作品和下周要做的事"
        let links = NSStackView(views: [patterns, weekly, NSView()])
        links.spacing = 14
        let header = NSStackView(views: [titleRow, progressBar, searchField, filters, subFilters, links])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 8
        header.setCustomSpacing(10, after: progressBar)
        header.edgeInsets = NSEdgeInsets(top: 20, left: 18, bottom: 8, right: 14)
        header.setCustomSpacing(10, after: subFilters)
        [titleRow, progressBar, searchField, filters, subFilters, links].forEach {
            $0.widthAnchor.constraint(equalTo: header.widthAnchor, constant: -32).isActive = true
        }

        let column = NSView()
        let hairline = ThemedLayerView()
        hairline.dynamicBackgroundProvider = { ThemeTokens.hairlineBorder }
        [header, listScroll, hairline, column].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        [header, listScroll].forEach(column.addSubview)
        addSubview(column)
        addSubview(hairline)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.widthAnchor.constraint(equalToConstant: Self.listWidth),
            header.topAnchor.constraint(equalTo: column.topAnchor),
            header.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            listScroll.bottomAnchor.constraint(equalTo: column.bottomAnchor),
            hairline.leadingAnchor.constraint(equalTo: column.trailingAnchor),
            hairline.topAnchor.constraint(equalTo: topAnchor),
            hairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairline.widthAnchor.constraint(equalToConstant: 0.5),
        ])

        listEmpty.orientation = .vertical
        listEmpty.alignment = .leading
        listEmpty.spacing = 8
        listEmpty.edgeInsets = NSEdgeInsets(top: 12, left: 8, bottom: 0, right: 8)

        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detailScroll)
        NSLayoutConstraint.activate([
            detailScroll.topAnchor.constraint(equalTo: topAnchor),
            detailScroll.leadingAnchor.constraint(equalTo: hairline.trailingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: Data

    /// The works of the chosen account (all when none is chosen) — what the progress counts.
    var brandWorks: [PublishedWork] {
        let list = store.allPublishedWorks()
        guard brandPopup.indexOfSelectedItem > 0, let brand = brandPopup.titleOfSelectedItem else { return list }
        return list.filter { $0.brand == brand }
    }

    var selectedPlatformFilter: String? {
        guard platformPopup.indexOfSelectedItem > 0, let title = platformPopup.titleOfSelectedItem else { return nil }
        return title
    }

    var trimmedSearchQuery: String {
        searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func orderedPlatforms(in list: [PublishedWork]) -> [String] {
        let present = Set(list.map { PanelUI.displayPlatformName($0.platform) })
        let canonical = AccountRecord.supportedPlatforms.filter { present.contains($0) }
        let extra = present.subtracting(AccountRecord.supportedPlatforms).sorted()
        return canonical + extra
    }

    private func matchesExtraFilters(_ work: PublishedWork) -> Bool {
        if let platform = selectedPlatformFilter, PanelUI.displayPlatformName(work.platform) != platform {
            return false
        }
        let perfIndex = performancePopup.indexOfSelectedItem
        if perfIndex == 1 {
            let tone = ReviewPace.make(value: work.reviewBasis.value, median: medians[work.id])?.tone ?? 0
            if tone <= 0 { return false }
        } else if perfIndex == 2 {
            let tone = ReviewPace.make(value: work.reviewBasis.value, median: medians[work.id])?.tone ?? 0
            if tone >= 0 { return false }
        }
        let query = trimmedSearchQuery
        if !query.isEmpty {
            let author = store.account(byID: work.accountID)
            let hit = work.title.localizedCaseInsensitiveContains(query)
                || work.brand.localizedCaseInsensitiveContains(query)
                || work.platform.localizedCaseInsensitiveContains(query)
                || PanelUI.displayPlatformName(work.platform).localizedCaseInsensitiveContains(query)
                || (work.caption?.localizedCaseInsensitiveContains(query) ?? false)
                || (author?.displayName.localizedCaseInsensitiveContains(query) ?? false)
                || (author?.notes.localizedCaseInsensitiveContains(query) ?? false)
                || (author?.url.localizedCaseInsensitiveContains(query) ?? false)
            if !hit { return false }
        }
        return true
    }

    /// The list. Under 待复盘 the open work stays listed after its notes save, rather than vanishing mid-sentence.
    private var filteredWorks: [PublishedWork] {
        brandWorks.filter { work in
            if filterControl.selectedSegment == 1, work.hasReview && work.id != selectedWorkID {
                return false
            }
            return matchesExtraFilters(work)
        }
    }

    func reload() {
        let all = store.allPublishedWorks()
        let brands = Array(Set(all.map(\.brand))).sorted()
        let chosen = brandPopup.indexOfSelectedItem > 0 ? brandPopup.titleOfSelectedItem : nil
        brandPopup.removeAllItems()
        brandPopup.addItems(withTitles: ["全部账号"] + brands)
        if let chosen, brands.contains(chosen) { brandPopup.selectItem(withTitle: chosen) } else { brandPopup.selectItem(at: 0) }
        brandPopup.isHidden = brands.count < 2

        refreshPlatformPopup(preserving: selectedPlatformFilter)

        syncShownFilter()
        medians = ReviewPace.medians(all)
        updateProgress()
        works = filteredWorks
        if selectedWorkID.flatMap(store.publishedWork(id:)) == nil { selectedWorkID = works.first?.id }
        let revealed = revealedWorkID
        let rebuilt = renderList()
        renderDetail()
        // Scrolling there lays the whole list out: only when the list or the open work changed.
        if rebuilt || revealed != selectedWorkID || !selectedRowVisible { revealSelectedRow() }
    }

    /// Rebuilds the list only when what it shows changed (works, their pace, the day the headings count from);
    /// rows whose work is unchanged are kept rather than made and measured again. Returns whether it rebuilt.
    @discardableResult
    private func renderList() -> Bool {
        let shown = ListContent(works: works, medians: works.map { medians[$0.id] }, day: FollowerAPI.day(),
                                timeZone: TimeZone.current.identifier)
        if !works.isEmpty, shown == renderedList {
            listRows.forEach { $0.isSelectedRow = $0.work.id == selectedWorkID; $0.reconcileReviewed() }
            return false
        }
        // Rows give a local time: kept only while the time zone is the one they were made in.
        let sameZone = renderedList?.timeZone == shown.timeZone
        renderedList = shown
        let reusable = sameZone ? Dictionary(listRows.map { ($0.work.id, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        listRows.removeAll()
        listEmpty.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !works.isEmpty else {
            let all = store.allPublishedWorks()
            let hasExtraFilters = selectedPlatformFilter != nil || performancePopup.indexOfSelectedItem > 0 || !trimmedSearchQuery.isEmpty
            // 待复盘 with nothing left: everything is written up, which deserves more than "no works".
            let allDone = !all.isEmpty && !hasExtraFilters && filterControl.selectedSegment == 1 && brandWorks.allSatisfy({ $0.hasReview })
            let text = all.isEmpty ? "连接账号、取一次作品后，发过的视频会列在这里。"
                : allDone ? "这些视频都复盘过了。下一条发出来，记得回来写两句。"
                : hasExtraFilters ? "当前筛选下没有匹配的视频。" : "这个筛选下没有作品。"
            if all.isEmpty || allDone {
                let art = LineArtView(allDone ? .allDone : .works, tint: BrandGlyphs.gradient(for: .insights).0, size: CGSize(width: 112, height: 80))
                listEmpty.addArrangedSubview(art)
            }
            listEmpty.addArrangedSubview(PanelUI.makeCaption(text, size: 12))
            if all.isEmpty {
                listEmpty.addArrangedSubview(PanelUI.makePillButton("去账号连接平台", symbol: "link", target: self, action: #selector(openAccountsTapped),
                                                                    tint: BrandGlyphs.gradient(for: .insights).1))
            } else if hasExtraFilters {
                listEmpty.addArrangedSubview(PanelUI.makePillButton("清除筛选", symbol: "xmark.circle", target: self,
                                                                    action: #selector(clearExtraFiltersTapped),
                                                                    tint: BrandGlyphs.gradient(for: .insights).1, style: .quiet))
            }
            PanelUI.addFullWidthRow(listEmpty, to: listStack)
            return true
        }
        var lastDay: String?
        for work in works {
            let day = work.publishedAt.map(FollowerAPI.day) ?? ""
            if day != lastDay {
                let header = PanelUI.makeInlineCaption(Self.dayHeading(work.publishedAt), size: 11)
                header.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                header.textColor = .tertiaryLabelColor
                let wrap = NSStackView(views: [header])
                wrap.edgeInsets = NSEdgeInsets(top: lastDay == nil ? 4 : 14, left: 8, bottom: 3, right: 8)
                PanelUI.addFullWidthRow(wrap, to: listStack)
                lastDay = day
            }
            let kept = reusable[work.id].flatMap { $0.work == work && $0.median == medians[work.id] ? $0 : nil }
            let row = kept ?? makeListRow(work)
            row.isSelectedRow = work.id == selectedWorkID
            row.reconcileReviewed()
            listRows.append(row)
            PanelUI.addFullWidthRow(row, to: listStack)
            if kept == nil, let celebrating, celebrating.workID == work.id {
                self.celebrating = nil
                if Date() < celebrating.until { row.setReviewed(work.hasReview, celebrate: true) }
            }
        }
        return true
    }
    private struct ListContent: Equatable { let works: [PublishedWork]; let medians: [Double?]; let day: String; let timeZone: String }

    /// The open work's row is at least partly on screen (returning to 复盘 brings it back into view otherwise).
    private var selectedRowVisible: Bool {
        guard let row = listRows.first(where: { $0.work.id == selectedWorkID }), row.window != nil else { return false }
        return listScroll.contentView.bounds.intersects(row.convert(row.bounds, to: listScroll.contentView))
    }

    /// 「已复盘 3 / 30」, the bar, 「还剩 27 条」 and the filter's 「待复盘 27」.
    func updateProgress() {
        let all = brandWorks
        let reviewed = all.filter(\.hasReview).count
        let left = all.count - reviewed
        progressTitle.stringValue = all.isEmpty ? "复盘" : "已复盘 \(reviewed) / \(all.count)"
        listMeta.stringValue = all.isEmpty ? "" : left == 0 ? "全部写完了 🎉" : "还剩 \(left) 条"
        progressBar.fraction = all.isEmpty ? 0 : CGFloat(reviewed) / CGFloat(all.count)
        progressBar.isHidden = all.isEmpty
        filterControl.setLabel(left > 0 ? "待复盘 \(left)" : "待复盘", forSegment: 1)
    }

    /// A list row: the day sits in the group heading, so the row gives the time.
    func makeListRow(_ work: PublishedWork) -> ReviewListRow {
        let rowWidth = Self.listWidth - 20
        let row = ReviewListRow(work: work, median: medians[work.id], rowWidth: rowWidth)
        row.onActivate = { [weak self] in
            self?.select(workID: work.id)
            self?.window?.makeFirstResponder(self)
        }
        return row
    }

    /// 「今天」「昨天」「11月18日 周三」, with the year when it isn't this one.
    static func dayHeading(_ date: Date?) -> String {
        guard let date else { return "日期未知" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? "M月d日 EEE" : "yyyy年M月d日 EEE"
        return format.string(from: date)
    }

    override var acceptsFirstResponder: Bool { true }

    /// ↑/↓ step through the list (when the notes aren't being typed in — they take the keys then).
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: step(1)
        case 126: step(-1)
        default: super.keyDown(with: event)
        }
    }

    func step(_ delta: Int) {
        guard !works.isEmpty else { return }
        let current = works.firstIndex { $0.id == selectedWorkID } ?? (delta > 0 ? -1 : works.count)
        let next = min(max(current + delta, 0), works.count - 1)
        if next != current { select(workID: works[next].id) }
    }

    func select(workID: String) {
        guard store.publishedWork(id: workID) != nil else { return }
        // Notes that didn't save (disk full, a write conflict) live only in the editors; opening another work would
        // load its notes over them. Stay here until they save.
        guard commitNotes() || workID == loadedNoteWorkID else {
            setSavedStatus("笔记没有保存成功，先留在这一条，内容还在", tone: .systemOrange, animated: true)
            NSSound.beep()
            listRows.forEach { $0.isSelectedRow = $0.work.id == selectedWorkID }
            return
        }
        let switched = selectedWorkID != workID
        selectedWorkID = workID
        if !works.contains(where: { $0.id == workID }) {
            // 待复盘 keeps the open work listed; another account/platform/search filter clears so the target opens.
            if !brandWorks.contains(where: { $0.id == workID }) {
                brandPopup.selectItem(at: 0)
                refreshPlatformPopup(preserving: selectedPlatformFilter)
            }
            if selectedPlatformFilter != nil || performancePopup.indexOfSelectedItem > 0 || !trimmedSearchQuery.isEmpty {
                platformPopup.selectItem(at: 0)
                performancePopup.selectItem(at: 0)
                searchField.stringValue = ""
            }
            works = filteredWorks
            if !works.contains(where: { $0.id == workID }), filterControl.selectedSegment != 0 {
                filterControl.selectedSegment = 0
                defaults.set(0, forKey: Self.filterKey)
                works = filteredWorks
            }
            updateProgress()
            renderList()
            syncShownFilter()
        }
        listRows.forEach { $0.isSelectedRow = $0.work.id == workID }
        if switched, window != nil { Motion.crossfade(detailScroll, duration: Motion.quick, key: "review.switch") }
        renderDetail()
        revealSelectedRow()
    }

    /// Scrolls the list to the selected row. Lays the list out first: a fresh list has no row frames yet, and scrolling
    /// to an unplaced row lands somewhere in the middle (复盘 opened from another page showed a list with no selection).
    func revealSelectedRow() {
        guard window != nil, let row = listRows.first(where: { $0.work.id == selectedWorkID }) else { return }
        revealedWorkID = selectedWorkID
        listScroll.layoutSubtreeIfNeeded()
        if listRows.first === row {
            listScroll.contentView.scroll(to: .zero)
            listScroll.reflectScrolledClipView(listScroll.contentView)
        } else {
            row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -24))
        }
    }

    private func refreshPlatformPopup(preserving preferredTitle: String?) {
        let platforms = orderedPlatforms(in: brandWorks)
        platformPopup.removeAllItems()
        platformPopup.addItems(withTitles: ["全部平台"] + platforms)
        if let preferredTitle, platforms.contains(preferredTitle) {
            platformPopup.selectItem(withTitle: preferredTitle)
        } else {
            platformPopup.selectItem(at: 0)
        }
        platformPopup.isEnabled = !platforms.isEmpty
    }

    /// A new filter: the counts follow it, and if the open work isn't in it any more, the first one that is opens
    /// (after its notes save) — so the list, the counts and the editors never speak of different works.
    @objc func filterChanged() {
        let previousWorkID = selectedWorkID
        defaults.set(filterControl.selectedSegment, forKey: Self.filterKey)
        refreshPlatformPopup(preserving: selectedPlatformFilter)
        let visible = brandWorks.filter { work in
            (filterControl.selectedSegment == 0 || !work.hasReview) && matchesExtraFilters(work)
        }
        if !visible.contains(where: { $0.id == selectedWorkID }) {
            guard commitNotes() else {
                // Unsaved notes stay with the work they're about: the filter goes back rather than strand them.
                filterControl.selectedSegment = shownFilter.segment
                brandPopup.selectItem(at: shownFilter.brand)
                refreshPlatformPopup(preserving: shownFilter.platform)
                performancePopup.selectItem(at: shownFilter.performance)
                searchField.stringValue = shownFilter.search
                defaults.set(shownFilter.segment, forKey: Self.filterKey)
                return
            }
            // Nothing left under this filter: an empty detail, not the last brand's work still open for notes.
            selectedWorkID = visible.first?.id
        }
        syncShownFilter()
        works = filteredWorks
        updateProgress()
        if window != nil { Motion.crossfade(listScroll, duration: Motion.quick, key: "review.filter") }
        renderList()
        if previousWorkID != selectedWorkID, window != nil { Motion.crossfade(detailScroll, duration: Motion.quick, key: "review.switch") }
        renderDetail()
        revealSelectedRow()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as AnyObject? === searchField else { return }
        filterChanged()
    }

    @objc private func clearExtraFiltersTapped() {
        platformPopup.selectItem(at: 0)
        performancePopup.selectItem(at: 0)
        searchField.stringValue = ""
        filterChanged()
    }

    @objc private func openAccountsTapped() { onOpenAccounts?() }
    @objc private func openPatternsTapped() { onOpenPatterns?() }
    @objc private func openWeeklyReportTapped() { onOpenWeeklyReport?() }

    @objc private func mediaChanged() {
        // Its parent is what hides on other pages: check the whole chain, or every cover reloads an unseen list.
        guard !isHiddenOrHasHiddenAncestor, window != nil else { return }
        listRows.forEach { $0.needsDisplay = true }
        reload()
    }

    private func syncShownFilter() {
        shownFilter = (
            filterControl.selectedSegment,
            brandPopup.indexOfSelectedItem,
            platformPopup.titleOfSelectedItem ?? "全部平台",
            performancePopup.indexOfSelectedItem,
            searchField.stringValue
        )
    }

    var detailEmptyView: NSView { detailEmpty }
}
