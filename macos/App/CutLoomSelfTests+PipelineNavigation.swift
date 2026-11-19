import AppKit

extension AppDelegate {
    @MainActor
    static func verifyPipelineNavigation(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        let sidebar = SidebarPaneController(store: store)
        let now = Date()
        let timestamps = ISO8601DateFormatter()
        func daysAgo(_ days: Int) -> String {
            timestamps.string(from: now.addingTimeInterval(-Double(days) * 86_400))
        }

        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants(of: $0) }
        }

        guard let navigation = descendants(of: sidebar.view).first(where: { $0 is NSTableView }) as? NSTableView else {
            return "pipeline navigation: missing sidebar table"
        }
        func sidebarNumbers() -> [String: [String]] {
            var numbers: [String: [String]] = [:]
            for row in 0..<sidebar.numberOfRows(in: navigation) {
                guard let cell = sidebar.tableView(navigation, viewFor: navigation.tableColumns.first, row: row) as? NSTableCellView,
                      let titleLabel = cell.textField else { continue }
                numbers[titleLabel.stringValue] = descendants(of: cell).compactMap {
                    guard let label = $0 as? NSTextField, label !== titleLabel, !label.isHidden else { return nil }
                    return label.stringValue
                }
            }
            return numbers
        }

        sidebar.reload(activeMode: .inbox)
        let expectedRows = ["今天", "制作", "创作台", "审片", "排期", "数据", "复盘", "账号"]
        let iconModes: [String: WorkspaceMode] = [
            "今天": .inbox, "创作台": .studio, "审片": .review, "排期": .schedule, "复盘": .insights, "账号": .accounts,
        ]
        guard sidebar.numberOfRows(in: navigation) == expectedRows.count,
              navigation.intercellSpacing.height == SidebarPaneController.rowSpacing else {
            return "pipeline navigation: sidebar row count or spacing changed"
        }
        for (row, expectedTitle) in expectedRows.enumerated() {
            guard let view = sidebar.tableView(navigation, viewFor: navigation.tableColumns.first, row: row) else {
                return "pipeline navigation: sidebar row missing for \(expectedTitle)"
            }
            let rowHeight = sidebar.tableView(navigation, heightOfRow: row)
            view.frame = NSRect(x: 0, y: 0, width: 184, height: rowHeight)
            view.layoutSubtreeIfNeeded()
            let isSelectable = sidebar.tableView(navigation, shouldSelectRow: row)
            if let mode = iconModes[expectedTitle] {
                guard isSelectable, rowHeight == SidebarPaneController.rowHeight, let cell = view as? NSTableCellView,
                      let title = cell.textField, title.stringValue == expectedTitle, title.font == ThemeTokens.Typography.body,
                      let tile = cell.imageView, tile.image === BrandGlyphs.tile(for: mode),
                      tile.frame.size == NSSize(width: 22, height: 22) else {
                    return "pipeline navigation: incorrect sidebar row or icon for \(expectedTitle)"
                }
                let textRect = cell.convert(title.alignmentRect(forFrame: title.bounds), from: title)
                guard textRect.minX - cell.convert(tile.bounds, from: tile).maxX == SidebarPaneController.iconTextSpacing else {
                    return "pipeline navigation: incorrect sidebar icon spacing for \(expectedTitle)"
                }
            } else {
                guard !isSelectable, let title = view.subviews.first as? NSTextField,
                      title.stringValue == expectedTitle, title.font == ThemeTokens.Typography.caption,
                      title.textColor == .tertiaryLabelColor,
                      view.bounds.maxY - title.frame.maxY + navigation.intercellSpacing.height == SidebarPaneController.sectionGap else {
                    return "pipeline navigation: incorrect sidebar section for \(expectedTitle)"
                }
            }
        }
        guard sidebarNumbers().count == WorkspaceMode.allCases.count,
              sidebarNumbers().values.allSatisfy(\.isEmpty) else {
            return "pipeline navigation: empty sidebar displays zero or lacks a row"
        }

        func makeItem(_ title: String, body: String = "") -> String? {
            store.createItem(title: title, body: body)
            return store.errorMessage == nil ? store.selectedID : nil
        }
        guard let stale = makeItem("停在灵感"), let script = makeItem("正在写稿", body: "先写了一句。"),
              let review = makeItem("有审片批注"), let approved = makeItem("已通过审片"),
              let old = makeItem("老作品待补数据"), let recent = makeItem("新作品待补数据"),
              let measured = makeItem("已补数据") else { return "pipeline navigation: create fixture failed" }
        guard store.addReviewNote(itemID: review, timecodeSeconds: 1, category: "画面", note: "改首帧"),
              store.addReviewNote(itemID: review, timecodeSeconds: 2, category: "字幕", note: "改字幕"),
              store.recordContentReview(contentID: approved, state: "passed", evidence: "已检查").hasPrefix("人工审阅已通过") else {
            return "pipeline navigation: review fixture failed"
        }
        for (id, days) in [(old, 4), (recent, 1), (measured, 5)] {
            let result = store.bindPublishedRelease(itemID: id, platform: "B站", platformPostId: id,
                                                    url: nil, publishedAt: daysAgo(days))
            guard result.hasPrefix("已绑定") else { return "pipeline navigation: release fixture failed" }
        }
        guard store.recordVideoMetric(itemID: measured, platform: "B站", intValues: ["views": 0], doubleValues: [:]) == "已记录指标快照",
              var episodes = store.rawState["episodes"] as? [[String: Any]],
              let staleIndex = episodes.firstIndex(where: { ($0["id"] as? String) == stale }),
              var items = store.rawState["items"] as? [[String: Any]],
              let itemIndex = items.firstIndex(where: { ($0["id"] as? String) == stale }) else {
            return "pipeline navigation: metrics or dates fixture failed"
        }
        episodes[staleIndex]["updatedAt"] = daysAgo(10)
        items[itemIndex]["createdAt"] = daysAgo(10)
        store.rawState["episodes"] = episodes
        store.rawState["items"] = items
        store.rebuildItems()

        sidebar.reload(activeMode: .studio)
        let counters = sidebarNumbers()
        let expectedCounts = [0, 2, 1, 1, 1, 0]
        for (mode, expected) in zip(WorkspaceMode.allCases, expectedCounts) {
            guard store.contentPipeline.attentionCount(for: mode, now: now) == expected,
                  counters[mode.title] == (expected == 0 ? [] : [String(expected)]) else {
                return "pipeline navigation: unexpected sidebar count for \(mode.title)"
            }
        }

        let list = ContentListPaneController(store: store)
        list.reload()
        let views = descendants(of: list.view)
        guard let filter = views.first(where: { $0 is NSPopUpButton }) as? NSPopUpButton,
              let table = views.first(where: { $0 is NSTableView }) as? NSTableView,
              filter.itemTitles == ["全部", "灵感", "写稿", "成片", "审片", "排期", "已发", "复盘", "卡住的"] else {
            return "pipeline navigation: missing or incorrect stage filter"
        }
        func filterTo(_ title: String) {
            filter.selectItem(withTitle: title)
            _ = filter.sendAction(filter.action, to: filter.target)
        }
        func firstRow() -> NSTableCellView? {
            guard list.numberOfRows(in: table) > 0 else { return nil }
            return list.tableView(table, viewFor: table.tableColumns.first, row: 0) as? NSTableCellView
        }

        filterTo("写稿")
        guard let scriptItem = store.items.first(where: { $0.id == script }),
              scriptItem.status == "idea", list.numberOfRows(in: table) == 1,
              let scriptRow = firstRow(), scriptRow.textField?.stringValue == scriptItem.title,
              descendants(of: scriptRow).compactMap({ $0 as? StatusDotLabel }).first?.label.stringValue == "写稿" else {
            return "pipeline navigation: list row or filter uses a saved status instead of the derived stage"
        }
        filterTo("卡住的")
        guard list.numberOfRows(in: table) == 1, firstRow()?.textField?.stringValue == "停在灵感" else {
            return "pipeline navigation: stalled filter did not isolate the dated item"
        }
        list.showAllStages()
        guard filter.titleOfSelectedItem == "全部", list.numberOfRows(in: table) == store.items.count else {
            return "pipeline navigation: show all did not reset stage selection"
        }
        return nil
    }
}
