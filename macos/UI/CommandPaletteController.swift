import AppKit

// MARK: - Command Palette (⌘K)

struct PaletteAction {
    let title: String
    let subtitle: String
    let shortcut: String
    let run: () -> Void
}

final class CommandPaletteController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private var allActions: [PaletteAction] = []
    private var filtered: [PaletteAction] = []

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "命令面板"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.center()
        super.init(window: panel)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        searchField.placeholderString = "输入动作、工作区或内容标题… (Enter 执行)"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        col.title = "命令"
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(executeSelected)

        let scroll = NSScrollView()
        PanelUI.configureScrollView(scroll)
        scroll.documentView = tableView
        scroll.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(searchField)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    func present(over parentWindow: NSWindow?, actions: [PaletteAction]) {
        self.allActions = actions
        self.filtered = actions
        searchField.stringValue = ""
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        if let parentWindow, let win = window {
            let pf = parentWindow.frame
            win.setFrameOrigin(NSPoint(x: pf.midX - win.frame.width / 2, y: pf.midY - win.frame.height / 2 + 60))
        }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func controlTextDidChange(_ obj: Notification) {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filtered = q.isEmpty ? allActions : allActions.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
        tableView.reloadData()
        if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { executeSelected(); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { window?.close(); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let next = min(filtered.count - 1, max(0, tableView.selectedRow + 1))
            if next >= 0 { tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false) }
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let prev = max(0, tableView.selectedRow - 1)
            if !filtered.isEmpty { tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false) }
            return true
        }
        return false
    }

    @objc private func executeSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let action = filtered[row]
        window?.close()
        action.run()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let action = filtered[row]
        let cell = NSTableCellView()
        let title = NSTextField(labelWithString: action.title)
        title.font = ThemeTokens.Typography.listTitle
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = action.title
        let sub = NSTextField(labelWithString: action.subtitle)
        sub.font = ThemeTokens.Typography.caption
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        sub.toolTip = action.subtitle
        let sc = NSTextField(labelWithString: action.shortcut)
        sc.font = ThemeTokens.Typography.mono
        sc.textColor = .tertiaryLabelColor
        sc.alignment = .right
        sc.setContentHuggingPriority(.required, for: .horizontal)

        let left = NSStackView(views: [title, sub])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 1
        let rowStack = NSStackView(views: [left, NSView(), sc])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        PanelUI.pin(rowStack, inside: cell, insets: NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8))
        return cell
    }
}
