import AppKit
import Foundation

struct ContentImportDecision: Sendable {
    let file: ScannedSourceFile
    let role: String
    let decision: String
}

@MainActor
final class ContentImportReviewController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private struct Row {
        let file: ScannedSourceFile
        var role: String
        var decision: String
    }

    private let scan: ContentDirectoryScan
    private var rows: [Row]
    private let tableView = NSTableView()
    private var panel: NSPanel!
    private var result: [ContentImportDecision]?

    init(scan: ContentDirectoryScan) {
        self.scan = scan
        self.rows = scan.files.map { file in
            Row(file: file, role: file.role, decision: file.role == "other" ? ImportDecision.quarantined.rawValue : ImportDecision.accepted.rawValue)
        }
        super.init()
    }

    func run() -> [ContentImportDecision]? {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 980, height: 620), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "确认内容目录关系 · \(scan.title)"
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let content = NSView(frame: panel.contentView?.bounds ?? .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = content

        let heading = NSTextField(labelWithString: "确认原始文件关系")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        heading.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(heading)

        let summary = NSTextField(labelWithString: "逐项确认文件角色。隔离或跳过项会保留为缺口，并阻止后续 staging。\n\(scan.files.count) 个文件 · \(ByteCountFormatter.string(fromByteCount: scan.totalBytes, countStyle: .file))\(scan.errors.isEmpty ? "" : " · 扫描缺口 \(scan.errors.count) 个")")
        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor
        summary.maximumNumberOfLines = 2
        summary.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(summary)

        let pathColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathColumn.title = "原始路径"
        pathColumn.width = 470
        let roleColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("role"))
        roleColumn.title = "角色"
        roleColumn.width = 170
        let decisionColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("decision"))
        decisionColumn.title = "关系决策"
        decisionColumn.width = 170
        tableView.addTableColumn(pathColumn)
        tableView.addTableColumn(roleColumn)
        tableView.addTableColumn(decisionColumn)
        tableView.headerView = NSTableHeaderView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 32
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = .separatorColor.withAlphaComponent(0.25)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        cancel.bezelStyle = .rounded
        cancel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(cancel)
        let confirm = AccentButton(title: "确认关系并建立索引", target: self, action: #selector(confirmAction))
        confirm.contentTintColor = .white
        confirm.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(confirm)

        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            summary.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            summary.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 5),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: summary.bottomAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: confirm.topAnchor, constant: -18),
            cancel.trailingAnchor.constraint(equalTo: confirm.leadingAnchor, constant: -10),
            cancel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            confirm.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            confirm.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            confirm.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])

        panel.center()
        panel.makeKeyAndOrderFront(nil)
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard response == .alertFirstButtonReturn else { return nil }
        return result
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, rows.indices.contains(row) else { return nil }
        let state = rows[row]
        switch tableColumn.identifier.rawValue {
        case "path":
            let field = NSTextField(labelWithString: state.file.relativePath)
            field.font = .systemFont(ofSize: 11)
            field.lineBreakMode = .byTruncatingMiddle
            field.toolTip = "\(state.file.sourcePath)\nsha256: \(state.file.sha256)\n\(state.file.bytes) bytes"
            return field
        case "role":
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: SourceDirectoryScanner.knownRoles)
            popup.selectItem(withTitle: state.role)
            popup.target = self
            popup.action = #selector(roleChanged(_:))
            popup.tag = row
            popup.bezelStyle = .rounded
            return popup
        case "decision":
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            for item in ImportDecision.allCases {
                popup.addItem(withTitle: item.title)
                popup.lastItem?.representedObject = item.rawValue
            }
            if let index = popup.itemArray.firstIndex(where: { ($0.representedObject as? String) == state.decision }) {
                popup.selectItem(at: index)
            }
            popup.target = self
            popup.action = #selector(decisionChanged(_:))
            popup.tag = row
            popup.bezelStyle = .rounded
            return popup
        default:
            return nil
        }
    }

    @objc private func roleChanged(_ sender: NSPopUpButton) {
        guard rows.indices.contains(sender.tag), let title = sender.selectedItem?.title else { return }
        rows[sender.tag].role = title
    }

    @objc private func decisionChanged(_ sender: NSPopUpButton) {
        guard rows.indices.contains(sender.tag), let value = sender.selectedItem?.representedObject as? String else { return }
        rows[sender.tag].decision = value
    }

    @objc private func confirmAction() {
        result = rows.map { ContentImportDecision(file: $0.file, role: $0.role, decision: $0.decision) }
        NSApp.stopModal(withCode: .alertFirstButtonReturn)
    }

    @objc private func cancelAction() {
        result = nil
        NSApp.stopModal(withCode: .alertSecondButtonReturn)
    }

    func windowWillClose(_ notification: Notification) {
        guard NSApp.modalWindow === panel else { return }
        cancelAction()
    }
}
