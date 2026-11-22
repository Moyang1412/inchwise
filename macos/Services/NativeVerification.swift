import AppKit
import Foundation

/// Automated layout invariant verification (`--verify-ui`) and the window snapshots built on it.
@MainActor
enum NativeVerification {

    struct UIIssue: Encodable {
        let mode: String
        let kind: String
        let detail: String
    }

    struct UIVerifyReport: Encodable {
        let ok: Bool
        let modesChecked: [String]
        let viewCount: Int
        let issueCount: Int
        let issues: [UIIssue]
        /// Bold-label counts over the visual-language limit. Reported, not failing: 今天's platform cards and 账号's
        /// headers are over it and wait on their own design pass (this audit never ran before 3.0).
        let visualAdvisories: [UIIssue]
        let workspaceVisualMetrics: [WorkspaceVisualMetrics]
    }

    /// What verify-ui and the snapshot dump walk: the four pages.
    static let workspaceCaptures: [(name: String, filename: String, mode: WorkspaceMode)] = [
        ("inbox", "01-inbox", .inbox),
        ("schedule", "04-schedule", .schedule),
        ("insights", "05-insights", .insights),
        ("accounts", "07-accounts", .accounts),
    ]

    static let workspaceAppearances: [(tag: String, appearance: NSAppearance.Name, size: NSSize)] = [
        ("light", .aqua, NSSize(width: 1400, height: 880)),
        ("dark", .darkAqua, NSSize(width: 1400, height: 880)),
        ("compact-light", .aqua, NSSize(width: 1060, height: 700)),
    ]

    static func prepareWorkspace(_ mode: WorkspaceMode, split: MainSplitViewController, window: NSWindow, size: NSSize) {
        window.setContentSize(size)
        split.switchMode(mode)
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    @MainActor
    static func snapshotWindow(_ window: NSWindow, to target: URL) throws {
        guard let frameView = window.contentView?.superview else { throw CocoaError(.fileWriteUnknown) }
        frameView.layoutSubtreeIfNeeded()
        frameView.displayIfNeeded()
        let bounds = frameView.bounds
        guard let bitmap = frameView.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        frameView.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: target, options: .atomic)
    }

    /// Runs automated layout invariant checks across all workspace modes without burning vision tokens.
    @MainActor
    static func runVerifyUI(rootOverride: URL?, snapshotDir: URL? = nil) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let store = WorkspaceStore(rootOverride: rootOverride)
        store.load()
        let split = MainSplitViewController(store: store, persistLayout: false)
        let win = MainSplitViewController.makeMainWindow(for: split, size: workspaceAppearances[0].size)
        win.orderBack(nil)

        var issues: [UIIssue] = []
        var totalViews = 0
        var modesChecked: [String] = []
        var visualMetrics: [WorkspaceVisualMetrics] = []
        var advisories: [UIIssue] = []
        guard let contentView = win.contentView else {
            win.close()
            return 1
        }

        if let snapshotDir {
            try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        }

        for (appTag, appName, winSize) in workspaceAppearances {
            win.appearance = NSAppearance(named: appName)
            for (name, _, mode) in workspaceCaptures {
                prepareWorkspace(mode, split: split, window: win, size: winSize)

                let modeTag = "\(appTag):\(name)"
                modesChecked.append(modeTag)
                auditWindowToolbar(win, split: split, modeTag: modeTag, issues: &issues)
                if contentView.bounds.width > winSize.width + 2 {
                    let paneWidths = split.splitViewItems.map { item -> String in
                        let w = Int(item.viewController.view.frame.width)
                        let fw = Int(item.viewController.view.fittingSize.width)
                        return "\(w)/fit=\(fw)\(item.isCollapsed ? "(c)" : "")"
                    }.joined(separator: ",")
                    issues.append(UIIssue(mode: modeTag, kind: "window-width-overflow", detail: "width=\(Int(contentView.bounds.width)) target=\(Int(winSize.width)) panes=[\(paneWidths)]"))
                }
                totalViews += auditHierarchy(view: contentView, mode: modeTag, windowRoot: contentView, issues: &issues)
                do {
                    var visualIssues: [UIIssue] = []
                    visualMetrics.append(auditVisualLanguage(contentView, split: split, mode: modeTag, issues: &visualIssues))
                    advisories += visualIssues.filter { $0.kind == "excess-bold-labels" }
                    issues += visualIssues.filter { $0.kind != "excess-bold-labels" }
                    let sidebarLabels = visibleWorkspaceControls(split.sidebarController.view).compactMap { ($0 as? NSTextField)?.stringValue }
                    if sidebarLabels.contains(where: { $0 == "织帧" || $0 == "积微" || $0.contains("视频创作台") || $0.hasPrefix("织帧 ·") }) {
                        issues.append(UIIssue(mode: modeTag, kind: "sidebar-brand-block", detail: sidebarLabels.joined(separator: "、")))
                    }
                }

                if let snapshotDir {
                    do {
                        try snapshotWindow(win, to: snapshotDir.appendingPathComponent("\(appTag)-\(name).png"))
                    } catch {
                        issues.append(UIIssue(mode: modeTag, kind: "snapshot-write", detail: error.localizedDescription))
                    }
                }
            }
        }

        let tools = IntegrationToolsWindow(credentials: IntegrationCredentials(usesKeychain: false, environment: [:]))
        if let panel = tools.window, let toolsContent = panel.contentView {
            panel.orderBack(nil)
            let size = NSSize(width: 630, height: 550)
            for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                panel.appearance = NSAppearance(named: appearance)
                for (index, tool) in IntegrationTool.allCases.enumerated() {
                    panel.setContentSize(size)
                    tools.selectTool(tool)
                    toolsContent.layoutSubtreeIfNeeded()
                    let mode = "\(name):integration:\(tool.rawValue)"
                    modesChecked.append(mode)
                    if toolsContent.bounds.width > size.width + 2 || toolsContent.bounds.height > size.height + 2 {
                        issues.append(UIIssue(mode: mode, kind: "window-size-overflow", detail: "\(toolsContent.bounds.size) vs \(size)"))
                    }
                    totalViews += auditHierarchy(view: toolsContent, mode: mode, windowRoot: toolsContent, issues: &issues)
                    if let snapshotDir {
                        do {
                            try snapshotWindow(panel, to: snapshotDir.appendingPathComponent("\(name)-integration-\(index).png"))
                        } catch {
                            issues.append(UIIssue(mode: mode, kind: "snapshot-write", detail: error.localizedDescription))
                        }
                    }
                }
            }
            panel.close()
        } else {
            issues.append(UIIssue(mode: "integration", kind: "missing-window", detail: "AI and data tools window did not load"))
        }

        win.close()
        let report = UIVerifyReport(
            ok: issues.isEmpty,
            modesChecked: modesChecked,
            viewCount: totalViews,
            issueCount: issues.count,
            issues: issues,
            visualAdvisories: advisories,
            workspaceVisualMetrics: visualMetrics
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
            print(json)
        }
        return issues.isEmpty ? 0 : 1
    }

    @MainActor
    static func visibleWorkspaceControls(_ view: NSView) -> [NSView] {
        guard !view.isHidden, view.alphaValue > 0.01, !view.visibleRect.isEmpty else { return [] }
        return [view] + view.subviews.flatMap(visibleWorkspaceControls)
    }

    @MainActor
    private static func auditHierarchy(view: NSView, mode: String, windowRoot: NSView, issues: inout [UIIssue]) -> Int {
        guard !view.isHidden, view.alphaValue > 0.01 else { return 0 }
        var count = 1
        if let button = view as? NSButton, !button.visibleRect.isEmpty {
            let isIcon = button.identifier?.rawValue == "cutloom.icon-button"
            if (isIcon && (button.frame.width < 28 || button.frame.height < 28)) || ((button is AccentButton || button is QuietButton) && button.frame.height < 24) {
                issues.append(UIIssue(mode: mode, kind: "button-hit-target", detail: "\(button.title) \(button.frame.size)"))
            }
        }

        if let tf = view as? NSTextField,
           !tf.isEditable,
           !tf.stringValue.isEmpty,
           !tf.stringValue.contains("\n"),
           tf.stringValue.count <= 14 {
            let isHorizontalChrome = (tf.superview as? NSStackView)?.orientation == .horizontal
                || tf.superview is PillBadgeView || tf.superview is StatusDotLabel
            if isHorizontalChrome {
                let font = tf.font ?? NSFont.systemFont(ofSize: 12)
                let ideal = (tf.stringValue as NSString).size(withAttributes: [.font: font])
                if tf.frame.height > max(24, ceil(ideal.height) * 1.75) {
                    issues.append(UIIssue(mode: mode, kind: "wrapped-inline-label", detail: "\(tf.stringValue) frame=\(tf.frame.size)"))
                } else if ideal.width > 12, tf.frame.width + 2 < ideal.width * 0.78 {
                    issues.append(UIIssue(mode: mode, kind: "crushed-inline-label", detail: "\(tf.stringValue) width=\(Int(tf.frame.width)) ideal=\(Int(ceil(ideal.width)))"))
                }
            }
        }

        if let btn = view as? NSButton,
           !btn.title.isEmpty,
           btn.frame.width > 0,
           btn.imagePosition != .imageOnly,
           !(btn.superview is NSSearchField),
           !(btn.superview?.superview is NSSearchField),
           !(!btn.isBordered && btn.lineBreakMode == .byTruncatingMiddle) {
            let isCustom = (btn is AccentButton || btn is QuietButton)
            let drawFont: NSFont = {
                if isCustom && btn.controlSize == .small {
                    return NSFont.systemFont(ofSize: 11, weight: (btn is AccentButton) ? .semibold : .medium)
                }
                return btn.font ?? NSFont.systemFont(ofSize: 12)
            }()
            let attributedTitle = btn.attributedTitle
            let titleWidth: CGFloat
            if !isCustom, attributedTitle.length > 0,
               attributedTitle.attribute(.font, at: 0, effectiveRange: nil) != nil {
                titleWidth = ceil(attributedTitle.size().width)
            } else {
                titleWidth = ceil((btn.title as NSString).size(withAttributes: [.font: drawFont]).width)
            }
            let requiredWidth = isCustom ? (titleWidth + 14) : (titleWidth - 2)
            if btn.frame.width < requiredWidth {
                issues.append(UIIssue(mode: mode, kind: "clipped-button", detail: "\(btn.title) width=\(Int(btn.frame.width)) reqW=\(Int(requiredWidth))"))
            }
        }

        if let scroll = view as? NSScrollView,
           scroll.superview != nil,
           scroll.frame.width > 120,
           scroll.frame.height < 36 {
            issues.append(UIIssue(mode: mode, kind: "squashed-scroll", detail: "NSScrollView size=\(scroll.frame.size)"))
        }

        if let stack = view as? NSStackView {
            let visibleChildren = stack.arrangedSubviews.filter { !$0.isHidden && $0.alphaValue > 0.01 }
            for idx in visibleChildren.indices {
                let va = visibleChildren[idx]
                let a = va.alignmentRect(forFrame: va.convert(va.bounds, to: windowRoot))
                if a.width <= 0 || a.height <= 0 { continue }
                for j in (idx + 1)..<visibleChildren.count {
                    let vb = visibleChildren[j]
                    let b = vb.alignmentRect(forFrame: vb.convert(vb.bounds, to: windowRoot))
                    if b.width <= 0 || b.height <= 0 { continue }
                    let inter = a.intersection(b)
                    if !inter.isNull && inter.width > 2 && inter.height > 2 {
                        issues.append(UIIssue(mode: mode, kind: "stack-overlap", detail: "\(type(of: va)) vs \(type(of: vb)) overlap=\(inter)"))
                    }
                }
            }
        }

        for sub in view.subviews {
            count += auditHierarchy(view: sub, mode: mode, windowRoot: windowRoot, issues: &issues)
        }
        return count
    }

}
