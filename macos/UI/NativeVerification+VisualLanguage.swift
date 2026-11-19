import AppKit

extension NativeVerification {
    struct WorkspaceVisualMetrics: Encodable {
        let mode: String
        let borderedContainerNesting: Int
        let filledBadgeGroups: Int
        let boldLabels: Int
        let primaryButtons: Int
    }

    @MainActor
    static func auditWindowToolbar(_ window: NSWindow, split: MainSplitViewController, captureName: String,
                                   modeTag: String, checkSearchWidth: Bool, issues: inout [UIIssue]) {
        let overview = !AppFeatures.showsLegacyCreation || ["inbox", "insights", "accounts"].contains(captureName)
        let itemTitle = overview ? nil : split.store.selectedItem?.title
        let pageTitle = split.activeMode.title
        if window.title != (itemTitle ?? pageTitle) || window.subtitle != (itemTitle == nil ? "" : pageTitle) {
            issues.append(UIIssue(mode: modeTag, kind: "window-title", detail: "\(window.title) / \(window.subtitle)"))
        }
        if captureName == "inbox", checkSearchWidth, AppFeatures.showsLegacyCreation {
            let search = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "search" }) as? NSSearchToolbarItem
            let width = search?.searchField.frame.width ?? 0
            if !(200...240).contains(width) {
                issues.append(UIIssue(mode: modeTag, kind: "toolbar-search-width", detail: "\(width) pt"))
            }
        }
    }

    static func auditVisualLanguage(_ root: NSView, split: MainSplitViewController, mode: String,
                                    issues: inout [UIIssue]) -> WorkspaceVisualMetrics {
        var nesting = 0
        var pillGroups = Set<ObjectIdentifier>()
        var bold: [String] = []
        var primary: [String] = []
        let statisticFonts = [ThemeTokens.Typography.statistic, ThemeTokens.Typography.followerTotal,
                              ThemeTokens.Typography.followerPlatformTotal]

        func visit(_ view: NSView, enclosingBorders: Int, selectedRow: Bool) {
            guard !view.isHidden, view.alphaValue > 0.01, !view.visibleRect.isEmpty else { return }
            let rowSelected = selectedRow || (view as? NSTableRowView)?.isSelected == true
            let bordered = (view as? ThemedLayerView)?.borderWidthValue ?? 0
            let isDropTarget = (view as? ThemedGlassCard)?.isDropHighlighted == true
            let borders = enclosingBorders + (bordered > 0 && !isDropTarget ? 1 : 0)
            nesting = max(nesting, borders - 1)

            if let pill = view as? PillBadgeView, pill.isFilled {
                let group = (pill.superview as? NSStackView).flatMap { $0.orientation == .horizontal ? $0 : nil }
                pillGroups.insert(ObjectIdentifier(group.map { $0 as NSView } ?? pill))
            }
            if let field = view as? NSTextField, !field.isEditable, !rowSelected,
               let font = field.font, !statisticFonts.contains(font),
               !field.stringValue.isEmpty, NSFontManager.shared.weight(of: font) >= 8 {
                bold.append(field.stringValue)
            }
            if let button = view as? NSButton {
                if button is AccentButton || button.bezelColor == .controlAccentColor || button.keyEquivalent == "\r" {
                    primary.append(button.title)
                }
                if !rowSelected, let font = button.font,
                   !button.title.isEmpty, NSFontManager.shared.weight(of: font) >= 8 {
                    bold.append(button.title)
                }
            }
            for child in view.subviews {
                visit(child, enclosingBorders: borders, selectedRow: rowSelected)
            }
        }

        visit(root, enclosingBorders: 0, selectedRow: false)
        if nesting > 0 {
            issues.append(UIIssue(mode: mode, kind: "bordered-container-nesting", detail: "\(nesting)"))
        }
        if pillGroups.count > 1 {
            issues.append(UIIssue(mode: mode, kind: "multiple-filled-badge-groups", detail: "\(pillGroups.count)"))
        }
        if bold.count > 3 {
            issues.append(UIIssue(mode: mode, kind: "excess-bold-labels", detail: bold.joined(separator: "、")))
        }
        if primary.count > 1 {
            issues.append(UIIssue(mode: mode, kind: "multiple-primary-actions", detail: primary.joined(separator: "、")))
        }
        if !split.listItem.isCollapsed {
            let rows = split.listController.inspectVisibleListRows()
            if rows.count != split.store.items.count {
                issues.append(UIIssue(mode: mode, kind: "list-rows-not-visible", detail: "\(rows.count) / \(split.store.items.count)"))
            }
            if !rows.placeholderRows.isEmpty {
                issues.append(UIIssue(mode: mode, kind: "list-placeholder-cover", detail: "\(rows.placeholderRows)"))
            }
        }
        return WorkspaceVisualMetrics(mode: mode, borderedContainerNesting: nesting, filledBadgeGroups: pillGroups.count,
                                      boldLabels: bold.count, primaryButtons: primary.count)
    }
}
