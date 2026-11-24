import AppKit
import Foundation

// MARK: - Sidebar Pane

final class SidebarPaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    /// The page whose tile popped last (by page, not row).
    private var poppedMode: WorkspaceMode?
    private enum NavigationRow: Equatable {
        case mode(WorkspaceMode)
        case section(String)
    }

    // Roomier than the system default: 34 pt rows, 4 pt gaps, sections set off by 20 pt.
    static let rowHeight: CGFloat = 34
    static let rowSpacing: CGFloat = 4
    static let sectionGap: CGFloat = 20
    static let iconTextSpacing: CGFloat = 10
    private static let sectionTopInset: CGFloat = sectionGap - rowSpacing
    private static let sectionHeight: CGFloat = sectionTopInset + 18

    private let store: WorkspaceStore
    var onSelectMode: ((WorkspaceMode) -> Void)?

    /// Four places, no section headers.
    private let navigation: [NavigationRow] = WorkspaceMode.allCases.map { .mode($0) }
    private let sourceList = NSTableView()
    private var updatingSelection = false
    private lazy var activityButton = PanelUI.makeActionButton("", target: self, action: #selector(showActivity))
    private let activityPopover = NSPopover()

    init(store: WorkspaceStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = ThemedLayerView()
        root.dynamicBackgroundProvider = { SketchStyle.sidebarPaper }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("workspace"))
        column.resizingMask = .autoresizingMask
        sourceList.addTableColumn(column)
        sourceList.headerView = nil
        // The macOS 27 source-list material rasterizes its selection as solid black in window snapshots.
        if #available(macOS 27, *) { sourceList.style = .inset }
        else { sourceList.style = .sourceList }
        sourceList.backgroundColor = .clear
        sourceList.intercellSpacing = NSSize(width: 0, height: Self.rowSpacing)
        sourceList.rowHeight = Self.rowHeight
        sourceList.allowsEmptySelection = false
        sourceList.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        sourceList.dataSource = self
        sourceList.delegate = self
        sourceList.setAccessibilityLabel("工作区导航")
        // Selection already says where focus is; the exterior focus ring drew a blue box around the whole list.
        sourceList.focusRingType = .none
        // In a borderless scroll view that fills the sidebar, so the list style's own padding can never clip 账号.
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.focusRingType = .none
        scroll.documentView = sourceList
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        activityButton.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(activityButton)
        NotificationCenter.default.addObserver(self, selector: #selector(updateActivity), name: PanelActivity.changed, object: nil)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: activityButton.topAnchor, constant: -8),
            activityButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            activityButton.bottomAnchor.constraint(equalTo: root.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        view = root
        updateActivity()
    }

    @objc private func updateActivity() {
        let count = PanelActivity.entries.count
        activityButton.title = "\(count) 项进行中"
        Motion.setRevealed(activityButton, shown: count > 0)
        if count == 0 { activityPopover.close() }
        else if activityPopover.isShown { populateActivity() }
    }

    private func populateActivity() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        for (id, entry) in PanelActivity.entries.sorted(by: { $0.value.title < $1.value.title }) {
            let row = NSStackView(views: [PanelUI.makeSectionTitle(entry.title), PanelUI.makeCaption(entry.progress)])
            if entry.cancel != nil {
                let button = PanelUI.makeActionButton("取消", target: self, action: #selector(cancelActivity(_:)))
                button.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
                row.addArrangedSubview(button)
            }
            stack.addArrangedSubview(row)
        }
        let controller = NSViewController()
        controller.view = NSView()
        PanelUI.pin(stack, inside: controller.view)
        activityPopover.contentViewController = controller
        activityPopover.contentSize = controller.view.fittingSize
    }

    @objc private func showActivity() {
        populateActivity()
        activityPopover.behavior = .transient
        PopoverPlacement.showBelow(activityPopover, of: activityButton)
    }

    @objc private func cancelActivity(_ sender: NSButton) {
        guard let value = sender.identifier?.rawValue, let id = UUID(uuidString: value) else { return }
        sender.isEnabled = false
        PanelActivity.entries[id]?.cancel?()
    }

    func reload(activeMode: WorkspaceMode) {
        _ = view
        updatingSelection = true
        defer { updatingSelection = false }
        if let row = navigation.firstIndex(of: .mode(activeMode)), sourceList.selectedRow != row {
            sourceList.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { navigation.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch navigation[row] {
        case .mode: return Self.rowHeight
        case .section: return Self.sectionHeight
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .mode = navigation[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SketchSidebarRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch navigation[row] {
        case .mode(let mode): return makeNavigationCell(for: mode, isSelected: tableView.selectedRow == row)
        case .section(let title): return makeSectionHeader(title)
        }
    }

    private func makeSectionHeader(_ title: String) -> NSView {
        let header = NSView()
        let label = PanelUI.makeInlineCaption(title)
        label.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: header.topAnchor, constant: Self.sectionTopInset),
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor, constant: -8),
        ])
        return header
    }

    private func makeNavigationCell(for mode: WorkspaceMode, isSelected: Bool) -> NSTableCellView {
        // 积微's own glyph set (BrandGlyphs): monochrome sketchbook tile refreshed dynamically across appearances.
        let icon = BrandTileImageView(mode: mode)
        icon.imageScaling = .scaleNone
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
        ])
        let tile = icon

        let title = NSTextField(labelWithString: mode.title)
        title.font = ThemeTokens.Typography.body
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = "\(mode.title) (⌘\((WorkspaceMode.allCases.firstIndex(of: mode) ?? 0) + 1))"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let contents = NSStackView(views: [tile, title, spacer])
        contents.alignment = .centerY
        contents.spacing = Self.iconTextSpacing
        let cell = SidebarNavigationCell()
        cell.textField = title
        cell.imageView = icon
        cell.updateCountColor(isSelected: isSelected)
        PanelUI.pin(contents, inside: cell, insets: NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let selectedRow = sourceList.selectedRow
        for row in navigation.indices {
            let cell = sourceList.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarNavigationCell
            cell?.updateCountColor(isSelected: selectedRow == row)
        }
        popSelectedTile(selectedRow)
        guard !updatingSelection, navigation.indices.contains(selectedRow), case .mode(let mode) = navigation[selectedRow] else { return }
        onSelectMode?(mode)
    }

    /// The page you move to: its tile redraws itself (BrandGlyphs+Motion) (not at launch, and not again for the same page).
    private func popSelectedTile(_ row: Int) {
        // A reload can leave no row selected (-1); asking the table for that row's view would raise.
        guard navigation.indices.contains(row), row < sourceList.numberOfRows, case .mode(let mode) = navigation[row] else { return }
        let previous = poppedMode
        poppedMode = mode
        guard let previous, previous != mode, view.window?.isVisible == true,
              let icon = (sourceList.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView)?.imageView else { return }
        BrandGlyphs.animate(mode, over: icon)
    }
}

private final class SketchSidebarRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let rect = bounds.insetBy(dx: 6, dy: 1.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        SketchStyle.cardPaper.setFill()
        path.fill()
        SketchStyle.fillHatch(path, spacing: 6, color: SketchStyle.hatchStroke, lineWidth: 0.9)
        SketchStyle.inkStrongBorder.setStroke()
        path.lineWidth = 1.1
        path.stroke()
    }
}

private final class SidebarNavigationCell: NSTableCellView {
    var countLabel: NSTextField?

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            textField?.cell?.backgroundStyle = backgroundStyle
            countLabel?.cell?.backgroundStyle = backgroundStyle
        }
    }

    func updateCountColor(isSelected: Bool) {
        countLabel?.textColor = isSelected ? .secondaryLabelColor : .tertiaryLabelColor
    }
}

