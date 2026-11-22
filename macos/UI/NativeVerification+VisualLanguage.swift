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
    static func auditWindowToolbar(_ window: NSWindow, split: MainSplitViewController, modeTag: String, issues: inout [UIIssue]) {
        // The window is titled by its page, with no subtitle.
        if window.title != split.activeMode.title || !window.subtitle.isEmpty {
            issues.append(UIIssue(mode: modeTag, kind: "window-title", detail: "\(window.title) / \(window.subtitle)"))
        }
    }

    /// Numbers set in monospaced digits are statistics, which the visual language counts apart from bold labels.
    static func isMonospacedDigits(_ font: NSFont) -> Bool {
        let settings = font.fontDescriptor.object(forKey: .featureSettings) as? [[NSFontDescriptor.FeatureKey: Any]] ?? []
        return settings.contains {
            ($0[.typeIdentifier] as? Int) == kNumberSpacingType && ($0[.selectorIdentifier] as? Int) == kMonospacedNumbersSelector
        }
    }

    static func auditVisualLanguage(_ root: NSView, mode: String,
                                    issues: inout [UIIssue]) -> WorkspaceVisualMetrics {
        var nesting = 0
        var pillGroups = Set<ObjectIdentifier>()
        var bold: [String] = []
        var primary: [String] = []
        let statisticFonts = [ThemeTokens.Typography.statistic, ThemeTokens.Typography.followerTotal,
                              ThemeTokens.Typography.followerPlatformTotal]
        func isBoldLabel(_ font: NSFont?) -> Bool {
            guard let font, !statisticFonts.contains(font), !isMonospacedDigits(font) else { return false }
            return NSFontManager.shared.weight(of: font) >= 8
        }
        // Emphasis set inside attributed text (a bold name in a sentence) is bold text too; the label counts once.
        func hasBoldRun(_ text: NSAttributedString) -> Bool {
            var found = false
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, stop in
                guard isBoldLabel(value as? NSFont),
                      !(text.string as NSString).substring(with: range).allSatisfy(\.isWhitespace) else { return }
                found = true
                stop.pointee = true
            }
            return found
        }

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
            if let field = view as? NSTextField, !field.isEditable, !rowSelected, !field.stringValue.isEmpty,
               isBoldLabel(field.font) || hasBoldRun(field.attributedStringValue) {
                bold.append(field.stringValue)
            }
            if let button = view as? NSButton {
                if button is AccentButton || button.bezelColor == .controlAccentColor || button.keyEquivalent == "\r" {
                    primary.append(button.title)
                }
                let titledBold = !button.title.isEmpty && isBoldLabel(button.font)
                if !rowSelected, titledBold || hasBoldRun(button.attributedTitle) {
                    bold.append(button.title.isEmpty ? button.attributedTitle.string : button.title)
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
        return WorkspaceVisualMetrics(mode: mode, borderedContainerNesting: nesting, filledBadgeGroups: pillGroups.count,
                                      boldLabels: bold.count, primaryButtons: primary.count)
    }
}
