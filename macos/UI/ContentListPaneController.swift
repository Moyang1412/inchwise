import AppKit
import Foundation

// MARK: - Content List Pane

private final class ContentKeyboardTable: NSTableView {
    var openSelection: (() -> Void)?
    /// Space toggles the glance; Esc closes it. Returns false when there was nothing to handle.
    var handlePreviewKey: ((UInt16) -> Bool)?
    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode), selectedRow >= 0, let openSelection {
            _ = handlePreviewKey?(53)
            openSelection()
        } else if [49, 53].contains(event.keyCode), event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  handlePreviewKey?(event.keyCode) == true {
            return
        } else {
            super.keyDown(with: event)
        }
    }
}

final class ContentListPaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate, NSMenuItemValidation {
    private enum Filter {
        case all, stage(PipelineStage), stalled

        var title: String {
            switch self {
            case .all: return "全部"
            case .stage(let stage): return stage.title
            case .stalled: return "卡住的"
            }
        }

        func includes(_ item: ContentItem, pipeline: ContentPipeline, now: Date) -> Bool {
            switch self {
            case .all: return true
            case .stage(let stage): return pipeline.stage(of: item) == stage
            case .stalled: return (pipeline.stalledDays(item, now: now) ?? 0) > 7
            }
        }
    }

    let store: WorkspaceStore
    var onSelectionChanged: ((String?) -> Void)?
    var onOpenMode: ((String, WorkspaceMode) -> Void)?
    /// Each workspace asks a different question of the same list (写到哪 / 批注 / 什么时候发), so rows show that.
    var workspaceMode: WorkspaceMode = .inbox {
        didSet { if workspaceMode != oldValue, isViewLoaded { tableViewReloadPreservingSelection() } }
    }
    var onMutated: (() -> Void)?
    var beforeSelectionMutation: ((@escaping () -> Void) -> Void)?
    var onDelete: ((String) -> Void)?
    /// Swipe right on a row: open the page for that item's next step.
    var onAdvance: ((String) -> Void)?
    var onDisplayModeChanged: ((Bool) -> Void)?
    var onSearchChanged: (() -> Void)?
    private var contextMenuItemID: String?

    private let searchField = NSSearchField()
    private weak var toolbarSearch: NSSearchToolbarItem?
    private let stageFilter = SoftPopupButton()
    private let countLabel: NSTextField = {
        let lbl = PanelUI.makeInlineCaption("", size: 11)
        lbl.font = ThemeTokens.Typography.mono
        lbl.lineBreakMode = .byClipping
        return lbl
    }()
    private let tableView = ContentKeyboardTable()
    let quickLook = ContentQuickLook()
    var tableViewForPreview: NSTableView? { tableView }
    private let tableScroll = NSScrollView()
    private let gridScroll = NSScrollView()
    private let gridStack = NSStackView()
    private var isGridMode = false
    private var syncingCovers = false
    private(set) var visibleItems: [ContentItem] = []
    private var renderedGeneration: Int?
    private var renderedStateHash: String?
    private var renderedSelection: String?
    private var renderedSearch = ""
    private var emptyCard: NSView?
    private weak var rootViewRef: NSView?

    private let filterOptions: [Filter] = [.all] + PipelineStage.allCases.map(Filter.stage) + [.stalled]
    private let editableStatuses = ["idea", "draft", "review", "ready", "scheduled", "published"]

    init(store: WorkspaceStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = ThemedLayerView()
        root.dynamicBackgroundProvider = { .textBackgroundColor }

        // The glass toolbar can render translucent text as full-strength label color.
        var placeholderColor = NSColor.placeholderTextColor
        if #available(macOS 26, *) {
            placeholderColor = NSColor(name: nil) { appearance in
                var color = NSColor.placeholderTextColor
                appearance.performAsCurrentDrawingAppearance {
                    if let placeholder = color.usingColorSpace(.sRGB) {
                        color = NSColor.windowBackgroundColor.blended(
                            withFraction: placeholder.alphaComponent, of: placeholder.withAlphaComponent(1)
                        ) ?? color
                    }
                }
                return color
            }
        }
        searchField.placeholderAttributedString = NSAttributedString(string: "搜索", attributes: [
            .font: ThemeTokens.Typography.body,
            .foregroundColor: placeholderColor,
        ])
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)

        stageFilter.addItems(withTitles: filterOptions.map(\.title))
        stageFilter.target = self
        stageFilter.action = #selector(filterChanged)
        stageFilter.controlSize = .small
        stageFilter.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        stageFilter.setAccessibilityLabel("筛选内容阶段")

        let metaRow = NSStackView(views: [stageFilter, NSView(), countLabel])
        metaRow.orientation = .horizontal
        metaRow.alignment = .centerY
        metaRow.spacing = ThemeTokens.Spacing.sm
        metaRow.translatesAutoresizingMaskIntoConstraints = false

        let tableCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        tableCol.title = "内容队列"
        tableView.addTableColumn(tableCol)
        tableView.headerView = nil
        tableView.handlePreviewKey = { [weak self] key in self?.handlePreviewKey(key) ?? false }
        tableView.openSelection = { [weak self] in
            guard let self, let id = self.store.selectedID else { return }
            self.onOpenMode?(id, .studio)
        }
        tableView.style = .fullWidth
        tableView.rowHeight = 52
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .regular
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.registerForDraggedTypes([.fileURL])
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

        root.addSubview(metaRow)
        root.addSubview(tableScroll)
        root.addSubview(gridScroll)
        NSLayoutConstraint.activate([
            metaRow.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 12),
            metaRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            metaRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),

            tableScroll.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 8),
            tableScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tableScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tableScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            gridScroll.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 6),
            gridScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            gridScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            gridScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        rootViewRef = root
        view = root
    }

    @objc private func resetFiltersTapped() {
        clearFilters()
        reload()
    }

    func showAllStages() {
        _ = view
        clearFilters()
        if isGridMode { setDisplayMode(isGrid: false) }
        else { reload() }
    }

    private func clearFilters() {
        searchField.stringValue = ""
        stageFilter.selectItem(at: 0)
    }

    func focusSearch() {
        toolbarSearch?.beginSearchInteraction()
    }

    func attachSearch(to item: NSSearchToolbarItem) {
        _ = view
        item.searchField = searchField
        toolbarSearch = item
    }

    func reload() {
        _ = view
        renderedGeneration = store.itemsGeneration
        renderedStateHash = store.snapshot.hash
        renderedSelection = store.selectedID
        let savedTableOrigin = tableScroll.contentView.bounds.origin
        let savedGridOrigin = gridScroll.contentView.bounds.origin
        let q = searchQuery
        renderedSearch = q
        let idx = stageFilter.indexOfSelectedItem
        let filter = filterOptions.indices.contains(idx) ? filterOptions[idx] : .all
        let pipeline = store.contentPipeline
        let now = Date()

        visibleItems = store.items.filter { item in
            guard filter.includes(item, pipeline: pipeline, now: now) else { return false }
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
                empty = PanelUI.makeEmptyState(symbol: "tray", brand: .inbox, title: "还没有视频选题", subtitle: "按 ⌘N 或点工具栏的加号，新建第一条选题。")
            } else {
                empty = PanelUI.makeEmptyState(symbol: "magnifyingglass", title: "没有匹配的内容", subtitle: "当前搜索或阶段筛选条件下暂无条目。", actionTitle: "清空筛选条件", target: self, action: #selector(resetFiltersTapped))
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
            rebuildCoverGrid(pipeline: pipeline)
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

    private func tableViewReloadPreservingSelection() {
        guard !isGridMode, tableView.numberOfRows > 0 else { return }
        tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<tableView.numberOfRows), columnIndexes: IndexSet(integer: 0))
    }

    func refreshForStoreChanges() {
        if renderedGeneration != store.itemsGeneration || renderedStateHash != store.snapshot.hash || renderedSelection != store.selectedID {
            reload()
        } else if !tableScroll.isHidden {
            // A decoded cover can arrive without a store revision or selection change.
            forEachVisibleCell { row, cell in cell.updateCover(store.coverImage(for: visibleItems[row])) }
        }
    }

    private func forEachVisibleCell(_ visit: (Int, ContentListCellView) -> Void) {
        let range = tableView.rows(in: tableView.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<NSMaxRange(range) where visibleItems.indices.contains(row) {
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ContentListCellView {
                visit(row, cell)
            }
        }
    }

    func inspectVisibleListRows() -> (count: Int, placeholderRows: [Int]) {
        guard isViewLoaded, !tableScroll.isHidden else { return (0, []) }
        var count = 0
        var placeholders: [Int] = []
        forEachVisibleCell { row, cell in
            count += 1
            if cell.showsPlaceholderCover { placeholders.append(row) }
        }
        return (count, placeholders)
    }

    private func rebuildCoverGrid(pipeline: ContentPipeline) {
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
                row.addArrangedSubview(makeGridCard(item, stage: pipeline.stage(of: item)))
            }
            if pair.count == 1 {
                row.addArrangedSubview(NSView())
            }
            PanelUI.addFullWidthRow(row, to: gridStack)
        }
    }

    private func makeGridCard(_ item: ContentItem, stage: PipelineStage) -> NSView {
        let isSelected = (item.id == store.selectedID)
        let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: false)
        card.isSelectedCard = isSelected
        let thumb = CoverThumbnailView()
        thumb.cornerRadius = ThemeTokens.Radius.sm
        thumb.liftsOnHover = true
        thumb.configure(item: item, image: store.coverImage(for: item), compact: false)
        thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
        thumb.onClick = { [weak self] in self?.onSelectionChanged?(item.id) }
        thumb.onDropFileURL = { [weak self] url in
            _ = self?.store.setCoverImage(itemID: item.id, from: url)
            self?.reload()
        }

        let title = NSTextField(wrappingLabelWithString: item.title)
        title.font = ThemeTokens.Typography.listTitle
        title.maximumNumberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = item.title
        title.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true

        let meta = NSStackView(views: [StatusDotLabel(text: stage.title, tint: stage.dotColor)])
        meta.orientation = .horizontal
        meta.spacing = ThemeTokens.Spacing.xs
        if let platform = item.platform, !platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            meta.addArrangedSubview(StatusDotLabel(text: PanelUI.displayPlatformName(platform), tint: PanelUI.platformColor(platform), dotSize: 6))
        }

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

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard visibleItems.indices.contains(row) else { return nil }
        let payload = NSPasteboardItem()
        payload.setString(visibleItems[row].id, forType: CalendarMonthView.contentDragType)
        return payload
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ContentListRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = visibleItems[row]
        return ContentListCellView(item: item, stage: store.contentPipeline.stage(of: item), image: store.coverImage(for: item),
                                   context: ContentListCellView.context(for: item, in: workspaceMode))
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard ThemeTokens.acceptMediaFileURL(from: info) != nil else { return [] }
        let actualRow = tableView.row(at: tableView.convert(info.draggingLocation, from: nil))
        guard visibleItems.indices.contains(actualRow) else { return [] }
        tableView.setDropRow(actualRow, dropOperation: .on)
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard visibleItems.indices.contains(row), let url = ThemeTokens.acceptMediaFileURL(from: info) else { return false }
        _ = store.setCoverImage(itemID: visibleItems[row].id, from: url)
        reload()
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        let id = (row >= 0 && row < visibleItems.count) ? visibleItems[row].id : nil
        if let id, id != store.selectedID {
            onSelectionChanged?(id)
        }
        refreshQuickLookForSelection()
    }

    func controlTextDidChange(_ obj: Notification) { searchChanged() }
    private var searchQuery: String { searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    @objc private func searchChanged() {
        let query = searchQuery
        guard query != renderedSearch else { return }
        if !query.isEmpty { onSearchChanged?() }
        reload()
    }
    @objc private func filterChanged() { reload() }
    @objc func changeDisplayMode(_ sender: NSMenuItem) {
        setDisplayMode(isGrid: sender.tag == 1)
    }

    var isShowingCoverWall: Bool { isGridMode }

    func setDisplayMode(isGrid: Bool) {
        guard isGrid != isGridMode else { return }
        isGridMode = isGrid
        onDisplayModeChanged?(isGridMode)
        reload()
    }

    func restoreDisplayMode(isGrid: Bool) { isGridMode = isGrid }

    func displayModeMenuItem() -> NSMenuItem {
        let display = NSMenuItem(title: "内容列表显示方式", action: nil, keyEquivalent: "")
        let options = NSMenu(title: display.title)
        for (tag, title) in ["列表", "封面墙"].enumerated() {
            let option = NSMenuItem(title: title, action: #selector(changeDisplayMode(_:)), keyEquivalent: "")
            option.target = self
            option.tag = tag
            option.state = (tag == 1) == isGridMode ? .on : .off
            options.addItem(option)
        }
        display.submenu = options
        return display
    }

    func syncCoversMenuItem() -> NSMenuItem {
        let action = NSMenuItem(title: syncingCovers ? "正在补封面…" : "批量补封面",
                                action: #selector(syncCoversTapped), keyEquivalent: "")
        action.target = self
        action.toolTip = "从已绑定的作品链接为缺少封面的选题补图"
        action.isEnabled = !syncingCovers
        return action
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(syncCoversTapped) || !syncingCovers
    }

    @objc func syncCoversTapped() {
        guard !syncingCovers else { return }
        syncingCovers = true
        let activity = PanelActivity.begin("正在补封面…")
        store.syncAllMissingCovers { [weak self] _ in
            PanelActivity.end(activity)
            self?.syncingCovers = false
            self?.reload()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        let targetItem: ContentItem? = (row >= 0 && row < visibleItems.count) ? visibleItems[row] : store.selectedItem
        guard let item = targetItem else { return }
        contextMenuItemID = item.id

        let openStudio = NSMenuItem(title: "在「创作台」中打开", action: #selector(ctxOpenStudio), keyEquivalent: "")
        openStudio.target = self
        let openReview = NSMenuItem(title: "在「审片」中打开", action: #selector(ctxOpenReview), keyEquivalent: "")
        openReview.target = self
        let copyTitle = NSMenuItem(title: "复制标题", action: #selector(ctxCopyTitle), keyEquivalent: "")
        copyTitle.target = self
        let dupItem = NSMenuItem(title: "复制条目", action: #selector(ctxDuplicateItem), keyEquivalent: "")
        dupItem.target = self
        let delItem = NSMenuItem(title: "删除此条目", action: #selector(ctxDeleteItem), keyEquivalent: "")
        delItem.target = self

        let statusItem = NSMenuItem(title: "移到状态", action: nil, keyEquivalent: "")
        statusItem.submenu = NSMenu(title: statusItem.title)
        for value in editableStatuses {
            let entry = NSMenuItem(title: PanelUI.statusPresentation(value).label, action: #selector(ctxSetStatus(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = value
            entry.state = value == item.status ? .on : .off
            statusItem.submenu?.addItem(entry)
        }
        [openStudio, openReview, NSMenuItem.separator(), copyTitle, dupItem, statusItem, NSMenuItem.separator(), delItem].forEach { menu.addItem($0) }
        MenuSymbols.apply(to: menu)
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
        if let id = contextMenuItemID { onDelete?(id) }
    }

    @objc private func ctxCopyTitle() {
        guard let title = store.items.first(where: { $0.id == contextMenuItemID })?.title else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(title, forType: .string)
    }

    @objc private func ctxSetStatus(_ sender: NSMenuItem) {
        guard let id = contextMenuItemID, let status = sender.representedObject as? String else { return }
        mutateSelection {
            guard var item = self.store.items.first(where: { $0.id == id }) else { return }
            item.status = status
            _ = self.store.update(item: item)
        }
    }

    private func mutateSelection(_ mutation: @escaping () -> Void) {
        let apply = { [self] in mutation(); onMutated?(); reload() }
        if let beforeSelectionMutation { beforeSelectionMutation(apply) } else { apply() }
    }
}

