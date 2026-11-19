import AppKit

/// List gestures: the drag preview card and two-finger swipe row actions.
extension ContentListPaneController {
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
        let pipeline = store.contentPipeline
        session.enumerateDraggingItems(options: [], for: tableView, classes: [NSPasteboardItem.self]) { draggingItem, index, _ in
            let rows = Array(rowIndexes)
            guard rows.indices.contains(index), self.visibleItems.indices.contains(rows[index]) else { return }
            let item = self.visibleItems[rows[index]]
            let image = ContentDragPreview.image(title: item.title, stage: pipeline.stage(of: item),
                                                 platform: item.platform, cover: self.store.coverImage(for: item))
            // Centre the card under the pointer instead of the full-width row snapshot.
            let local = tableView.convert(tableView.window?.convertPoint(fromScreen: screenPoint) ?? .zero, from: nil)
            let frame = NSRect(x: local.x - image.size.width / 2, y: local.y - image.size.height / 2,
                               width: image.size.width, height: image.size.height)
            draggingItem.setDraggingFrame(frame, contents: image)
        }
    }

    /// Two-finger swipe: right edge 删除 (undoable via ⌘Z), left edge 下一步.
    func tableView(_ tableView: NSTableView, rowActionsForRow row: Int, edge: NSTableView.RowActionEdge) -> [NSTableViewRowAction] {
        guard visibleItems.indices.contains(row) else { return [] }
        let id = visibleItems[row].id
        switch edge {
        case .trailing:
            let delete = NSTableViewRowAction(style: .destructive, title: "删除") { [weak self] _, _ in
                tableView.rowActionsVisible = false
                self?.onDelete?(id)
            }
            delete.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "删除")
            return [delete]
        case .leading:
            let next = store.contentPipeline.nextAction(for: visibleItems[row], now: Date())
            let advance = NSTableViewRowAction(style: .regular, title: next.title) { [weak self] _, _ in
                tableView.rowActionsVisible = false
                self?.onAdvance?(id)
            }
            advance.backgroundColor = .controlAccentColor
            advance.image = NSImage(systemSymbolName: "arrow.right.circle", accessibilityDescription: next.title)
            return [advance]
        @unknown default:
            return []
        }
    }
}

extension ContentListPaneController {
    /// Test hook: swipe action titles for a visible row (leading first, then trailing).
    func rowActionTitlesForTest(row: Int) -> [String] {
        let table = NSTableView()
        return (tableView(table, rowActionsForRow: row, edge: .leading) + tableView(table, rowActionsForRow: row, edge: .trailing)).map(\.title)
    }
}

extension ContentListPaneController {
    /// Space: glance at the selected row; Space again or Esc closes. Moving the selection while open follows it.
    @discardableResult
    func handlePreviewKey(_ keyCode: UInt16) -> Bool {
        if keyCode == 53 {
            guard quickLook.isShown else { return false }
            quickLook.close()
            return true
        }
        guard let table = tableViewForPreview,
              table.selectedRow >= 0, visibleItems.indices.contains(table.selectedRow),
              let look = store.quickLook(itemID: visibleItems[table.selectedRow].id) else { return false }
        let rowRect = table.rect(ofRow: table.selectedRow)
        quickLook.toggle(look, relativeTo: rowRect, of: table)
        return true
    }

    func refreshQuickLookForSelection() {
        guard quickLook.isShown, let table = tableViewForPreview, table.selectedRow >= 0,
              visibleItems.indices.contains(table.selectedRow) else { return }
        let id = visibleItems[table.selectedRow].id
        guard id != quickLook.shownItemID, let look = store.quickLook(itemID: id) else { return }
        quickLook.toggle(look, relativeTo: table.rect(ofRow: table.selectedRow), of: table)
    }
}
