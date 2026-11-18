import AppKit
import Foundation

// MARK: - Content List Pane

final class ContentListPaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    private let store: WorkspaceStore
    var onSelectionChanged: ((String?) -> Void)?
    var onOpenMode: ((String, WorkspaceMode) -> Void)?
    var onMutated: (() -> Void)?
    var beforeSelectionMutation: ((@escaping () -> Void) -> Void)?
    var onNewIdea: (() -> Void)?
    var onQuickCapture: (() -> Void)?
    private var contextMenuItemID: String?

    private let searchField = NSSearchField()
    private let statusFilter = SoftPopupButton()
    private let viewModeSeg = NSSegmentedControl(labels: ["列表", "封面墙"], trackingMode: .selectOne, target: nil, action: nil)
    private let countLabel: NSTextField = {
        let lbl = PanelUI.makeInlineCaption("", size: 11)
        lbl.lineBreakMode = .byClipping
        return lbl
    }()
    private let tableView = NSTableView()
    private let tableScroll = NSScrollView()
    private let gridScroll = NSScrollView()
    private let gridStack = NSStackView()
    private var isGridMode = false
    private var visibleItems: [ContentItem] = []
    private var renderedGeneration: Int?
    private var renderedStateHash: String?
    private var renderedSelection: String?
    private var emptyCard: NSView?
    private weak var rootViewRef: NSView?

    private let filterOptions: [(title: String, value: String?)] = [
        ("全部状态", nil),
        ("灵感", "idea"),
        ("草稿", "draft"),
        ("待审", "review"),
        ("就绪", "ready"),
        ("已排期", "scheduled"),
        ("已发布", "published"),
    ]

    init(store: WorkspaceStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = ThemedPaneBackgroundView()

        searchField.placeholderString = "搜索标题、期号、标签… (⌘F)"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        filterOptions.forEach { statusFilter.addItem(withTitle: $0.title) }
        statusFilter.target = self
        statusFilter.action = #selector(filterChanged)

        let newBtn = PanelUI.makeActionButton("新建", target: self, action: #selector(newTapped))
        newBtn.toolTip = "新建选题 ⌘N"
        let capBtn = PanelUI.makeActionButton("快速记一笔", target: self, action: #selector(captureTapped))
        let topBtns = NSStackView(views: [statusFilter, NSView(), newBtn, capBtn])
        topBtns.orientation = .horizontal
        topBtns.alignment = .centerY
        topBtns.spacing = 6
        topBtns.translatesAutoresizingMaskIntoConstraints = false

        viewModeSeg.selectedSegment = 0
        viewModeSeg.segmentStyle = .texturedRounded
        viewModeSeg.target = self
        viewModeSeg.action = #selector(viewModeChanged)

        viewModeSeg.controlSize = .small
        viewModeSeg.setContentCompressionResistancePriority(.required, for: .horizontal)
        let syncCovBtn = PanelUI.makeActionButton("批量补封面", target: self, action: #selector(syncCoversTapped))
        syncCovBtn.toolTip = "从已绑定的作品链接为缺少封面的选题补图"
        syncCovBtn.controlSize = .small
        let metaRow = NSStackView(views: [countLabel, NSView(), viewModeSeg, syncCovBtn])
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = 6
        metaRow.translatesAutoresizingMaskIntoConstraints = false

        let tableCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        tableCol.title = "内容队列"
        tableView.addTableColumn(tableCol)
        tableView.headerView = nil
        tableView.rowHeight = 72
        tableView.intercellSpacing = NSSize(width: 0, height: 6)
        tableView.selectionHighlightStyle = .none
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        let ctxMenu = NSMenu(title: "内容操作")
        ctxMenu.delegate = self
        tableView.menu = ctxMenu

        PanelUI.configureScrollView(tableScroll)
        tableScroll.documentView = tableView
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        PanelUI.configureScrollView(gridScroll)
        let gridDoc = FlippedView()
        gridDoc.translatesAutoresizingMaskIntoConstraints = false
        gridStack.orientation = .vertical
        gridStack.alignment = .leading
        gridStack.spacing = 10
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        gridDoc.addSubview(gridStack)
        gridScroll.documentView = gridDoc
        gridScroll.translatesAutoresizingMaskIntoConstraints = false
        gridScroll.isHidden = true
        NSLayoutConstraint.activate([
            gridDoc.widthAnchor.constraint(equalTo: gridScroll.contentView.widthAnchor),
            gridStack.topAnchor.constraint(equalTo: gridDoc.topAnchor, constant: 4),
            gridStack.leadingAnchor.constraint(equalTo: gridDoc.leadingAnchor, constant: 4),
            gridStack.trailingAnchor.constraint(equalTo: gridDoc.trailingAnchor, constant: -4),
            gridStack.bottomAnchor.constraint(equalTo: gridDoc.bottomAnchor, constant: -8),
        ])

        root.addSubview(searchField)
        root.addSubview(topBtns)
        root.addSubview(metaRow)
        root.addSubview(tableScroll)
        root.addSubview(gridScroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            topBtns.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            topBtns.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            topBtns.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            metaRow.topAnchor.constraint(equalTo: topBtns.bottomAnchor, constant: 8),
            metaRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            metaRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            tableScroll.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 6),
            tableScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            tableScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            tableScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),

            gridScroll.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 6),
            gridScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            gridScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            gridScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        rootViewRef = root
        view = root
    }

    @objc private func resetFiltersTapped() {
        searchField.stringValue = ""
        statusFilter.selectItem(at: 0)
        reload()
    }

    func focusSearch() {
        view.window?.makeFirstResponder(searchField)
    }

    func reload() {
        renderedGeneration = store.itemsGeneration
        renderedStateHash = store.snapshot.hash
        renderedSelection = store.selectedID
        let savedTableOrigin = tableScroll.contentView.bounds.origin
        let savedGridOrigin = gridScroll.contentView.bounds.origin
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let idx = max(0, statusFilter.indexOfSelectedItem)
        let filterValue = idx < filterOptions.count ? filterOptions[idx].value : nil

        visibleItems = store.items.filter { item in
            if let filterValue, item.status != filterValue { return false }
            if q.isEmpty { return true }
            let hay = [item.title, item.body, item.audienceMyth, item.coreHook, item.tags.joined(separator: " "), item.platform ?? ""].joined(separator: " ").lowercased()
            return hay.contains(q)
        }
        countLabel.stringValue = "共 \(visibleItems.count) 条"
        emptyCard?.removeFromSuperview()
        emptyCard = nil

        if visibleItems.isEmpty {
            tableScroll.isHidden = true
            gridScroll.isHidden = true
            let empty: NSView
            if store.items.isEmpty {
                empty = PanelUI.makeEmptyState(symbol: "tray", title: "还没有视频选题", subtitle: "用上方「新建」或「文件 → 新建选题」（⌘N）创建第一条内容。")
            } else {
                empty = PanelUI.makeEmptyState(symbol: "magnifyingglass", title: "没有匹配的内容", subtitle: "当前搜索或状态筛选条件下暂无条目。", actionTitle: "清空筛选条件", target: self, action: #selector(resetFiltersTapped))
            }
            empty.translatesAutoresizingMaskIntoConstraints = false
            rootViewRef?.addSubview(empty)
            if let root = rootViewRef {
                NSLayoutConstraint.activate([
                    empty.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                    empty.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: 24),
                    empty.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 12),
                    empty.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12),
                ])
            }
            emptyCard = empty
        } else {
            tableScroll.isHidden = isGridMode
            gridScroll.isHidden = !isGridMode
        }
        if isGridMode {
            rebuildCoverGrid()
            gridScroll.contentView.scroll(to: savedGridOrigin)
            gridScroll.reflectScrolledClipView(gridScroll.contentView)
        } else {
            tableView.reloadData()
            if let selectedID = store.selectedID, let rowIdx = visibleItems.firstIndex(where: { $0.id == selectedID }) {
                tableView.selectRowIndexes(IndexSet(integer: rowIdx), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
            tableScroll.contentView.scroll(to: savedTableOrigin)
            tableScroll.reflectScrolledClipView(tableScroll.contentView)
        }
    }

    func refreshForStoreChanges() {
        if renderedGeneration != store.itemsGeneration || renderedStateHash != store.snapshot.hash || renderedSelection != store.selectedID {
            reload()
        }
    }

    private func rebuildCoverGrid() {
        gridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let pairs = stride(from: 0, to: visibleItems.count, by: 2).map { start -> [ContentItem] in
            Array(visibleItems[start..<min(start + 2, visibleItems.count)])
        }
        for pair in pairs {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for item in pair {
                row.addArrangedSubview(makeGridCard(item))
            }
            if pair.count == 1 {
                row.addArrangedSubview(NSView())
            }
            PanelUI.addFullWidthRow(row, to: gridStack)
        }
    }

    private func makeGridCard(_ item: ContentItem) -> NSView {
        let isSelected = (item.id == store.selectedID)
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        card.isSelectedCard = isSelected
        let thumb = CoverThumbnailView()
        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.configure(item: item, image: store.coverImage(for: item), compact: false)
        thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
        thumb.onClick = { [weak self] in self?.onSelectionChanged?(item.id) }
        thumb.onDropFileURL = { [weak self] url in
            _ = self?.store.setCoverImage(itemID: item.id, from: url)
            self?.reload()
        }

        let title = NSTextField(wrappingLabelWithString: item.title)
        title.font = .systemFont(ofSize: 11.5, weight: .semibold)
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true

        let st = PanelUI.statusPresentation(item.status)
        let meta = PillBadgeView(text: "\(st.label) · \(PanelUI.displayPlatformName(item.platform))", tint: PanelUI.platformColor(item.platform))

        let col = NSStackView(views: [thumb, title, meta])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 5
        thumb.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        title.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 6, left: 6, bottom: 8, right: 6))
        return card
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = visibleItems[row]
        let isSelected = (item.id == store.selectedID)
        let cell = NSTableCellView()

        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md)
        card.isSelectedCard = isSelected

        let thumb = CoverThumbnailView()
        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.configure(item: item, image: store.coverImage(for: item), compact: true)
        thumb.widthAnchor.constraint(equalToConstant: 56).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 32).isActive = true
        thumb.onDropFileURL = { [weak self] url in
            _ = self?.store.setCoverImage(itemID: item.id, from: url)
            self?.reload()
        }

        let title = NSTextField(labelWithString: item.title)
        title.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        title.textColor = .labelColor
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail

        let st = PanelUI.statusPresentation(item.status)
        let stPill = PillBadgeView(text: st.label, tint: st.color)
        stPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        let platName = PanelUI.displayPlatformName(item.platform)
        let platPill = PillBadgeView(text: platName, tint: PanelUI.platformColor(item.platform))
        platPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        let badges = NSStackView(views: [stPill, platPill])
        badges.orientation = .horizontal
        badges.alignment = .centerY
        badges.spacing = 4
        badges.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let openNotes = item.reviewNotes.filter { !$0.resolved }.count
        var extraParts: [String] = []
        if let issue = PanelUI.extractIssueSummary(from: item.body) {
            extraParts.append(issue.replacingOccurrences(of: "期号：", with: "#"))
        }
        if openNotes > 0 { extraParts.append("\(openNotes)批注") }
        if !extraParts.isEmpty {
            let meta = NSTextField(labelWithString: extraParts.joined(separator: " • "))
            meta.font = NSFont.systemFont(ofSize: 10)
            meta.textColor = openNotes > 0 ? .systemOrange : .secondaryLabelColor
            meta.lineBreakMode = .byTruncatingTail
            meta.maximumNumberOfLines = 1
            meta.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meta.setContentHuggingPriority(.defaultLow, for: .horizontal)
            badges.addArrangedSubview(meta)
        }

        let textCol = NSStackView(views: [title, badges])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 5
        textCol.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.widthAnchor.constraint(equalTo: textCol.widthAnchor).isActive = true
        badges.widthAnchor.constraint(lessThanOrEqualTo: textCol.widthAnchor).isActive = true

        let rowStack = NSStackView(views: [thumb, textCol])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 10

        PanelUI.pin(rowStack, inside: card, insets: NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 9))
        PanelUI.pin(card, inside: cell, insets: NSEdgeInsets(top: 1, left: 2, bottom: 1, right: 2))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        let id = (row >= 0 && row < visibleItems.count) ? visibleItems[row].id : nil
        if let id, id != store.selectedID {
            onSelectionChanged?(id)
        }
    }

    func controlTextDidChange(_ obj: Notification) { reload() }
    @objc private func filterChanged() { reload() }
    @objc private func viewModeChanged() {
        isGridMode = (viewModeSeg.selectedSegment == 1)
        reload()
    }
    @objc private func syncCoversTapped() {
        store.syncAllMissingCovers { [weak self] _ in self?.reload() }
    }
    @objc private func newTapped() { onNewIdea?() }
    @objc private func captureTapped() { onQuickCapture?() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        let targetItem: ContentItem? = (row >= 0 && row < visibleItems.count) ? visibleItems[row] : store.selectedItem
        guard let item = targetItem else { return }
        contextMenuItemID = item.id

        let openStudio = NSMenuItem(title: "在「制作」中打开", action: #selector(ctxOpenStudio), keyEquivalent: "")
        openStudio.target = self
        let openReview = NSMenuItem(title: "在「审片」中打开", action: #selector(ctxOpenReview), keyEquivalent: "")
        openReview.target = self
        let dupItem = NSMenuItem(title: "复制「\(item.title)」", action: #selector(ctxDuplicateItem), keyEquivalent: "")
        dupItem.target = self
        let delItem = NSMenuItem(title: "删除此条目…", action: #selector(ctxDeleteItem), keyEquivalent: "")
        delItem.target = self

        [openStudio, openReview, NSMenuItem.separator(), dupItem, delItem].forEach { menu.addItem($0) }
    }

    @objc private func ctxOpenStudio() {
        guard let id = contextMenuItemID else { return }
        onOpenMode?(id, .studio)
    }

    @objc private func ctxOpenReview() {
        guard let id = contextMenuItemID else { return }
        onOpenMode?(id, .review)
    }

    @objc private func ctxDuplicateItem() {
        guard let id = contextMenuItemID else { return }
        mutateSelection { _ = self.store.duplicateItem(id: id) }
    }

    @objc private func ctxDeleteItem() {
        guard let id = contextMenuItemID,
              let item = store.items.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除「\(item.title)」？"
        alert.informativeText = "将从工作台队列移除此条目。没有单条撤销；「文件 → 从最近备份恢复整库…」也会回退其他改动。"
        alert.addButton(withTitle: "确认删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            mutateSelection { _ = self.store.deleteItem(id: id) }
        }
    }

    private func mutateSelection(_ mutation: @escaping () -> Void) {
        let apply = { [self] in mutation(); onMutated?(); reload() }
        if let beforeSelectionMutation { beforeSelectionMutation(apply) } else { apply() }
    }
}

