import AppKit
import Foundation

/// Compact token-efficient inspection, deterministic creator preflight QA,
/// and automated layout invariant verification (`--list`, `--lint-item`, `--verify-ui`).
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
        let workspaceVisualMetrics: [WorkspaceVisualMetrics]
    }

    struct CreatorLintResult: Encodable {
        let ok: Bool
        let itemId: String
        let title: String
        let errors: [String]
        let warnings: [String]
    }

    /// Prints a compact workspace summary (~300 tokens vs 72KB raw state.json) for external agents/CLI.
    static func runListCLI(args: [String], store: WorkspaceStore) -> Int32 {
        var statusFilter: String? = nil
        if let si = args.firstIndex(of: "--status"), si + 1 < args.count {
            statusFilter = args[si + 1]
        }
        var limit = 50
        if let li = args.firstIndex(of: "--limit"), li + 1 < args.count, let v = Int(args[li + 1]), v > 0 {
            limit = v
        }

        let filtered = store.items.filter { item in
            if let st = statusFilter, !st.isEmpty, item.status != st { return false }
            return true
        }
        let items = Array(filtered.prefix(limit))

        if args.contains("--json") {
            let rows: [[String: Any]] = items.map { item in
                let openNotes = item.reviewNotes.filter { !$0.resolved }.count
                let views = store.metricsRows(for: item.id).compactMap {
                    (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue
                }.reduce(0, +)
                return [
                    "id": item.id,
                    "title": item.title,
                    "status": item.status,
                    "platform": item.platform ?? "",
                    "hasCover": store.synchronousCoverImage(for: item) != nil,
                    "openNotes": openNotes,
                    "unresolvedAssets": item.unresolvedCount,
                    "views": views,
                ]
            }
            let payload: [String: Any] = [
                "revision": store.snapshot.revision,
                "total": filtered.count,
                "shown": rows.count,
                "items": rows,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return 0
        }

        print("# Inchwise rev=r\(store.snapshot.revision) total=\(filtered.count) shown=\(items.count)")
        print("id\tstatus\tplatform\tcover\tblockers\tviews\ttitle")
        for item in items {
            let hasCover = store.synchronousCoverImage(for: item) != nil ? "yes" : "no"
            let blockers = item.reviewNotes.filter { !$0.resolved }.count + item.unresolvedCount
            let views = store.metricsRows(for: item.id).compactMap {
                (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue
            }.reduce(0, +)
            let cleanTitle = item.title.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            print("\(item.id)\t\(item.status)\t\(item.platform ?? "-")\t\(hasCover)\t\(blockers)\t\(views)\t\(cleanTitle)")
        }
        return 0
    }

    /// Runs zero-token deterministic QA checks on an item's script, hook pacing, and cover packaging readiness.
    static func evaluateCreatorItem(item: ContentItem, store: WorkspaceStore) -> CreatorLintResult {
        var errors: [String] = []
        var warnings: [String] = []

        let body = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { errors.append("标题为空") }

        let hookSource = !item.coreHook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? item.coreHook.trimmingCharacters(in: .whitespacesAndNewlines)
            : extractFirstSpokenSentence(from: body)

        let spokenHookCount = spokenCharCount(hookSource)
        if item.status != "idea" {
            if spokenHookCount == 0 {
                errors.append("缺少前 5 秒核心钩子（coreHook 或首段正文为空）")
            } else if spokenHookCount > 38 {
                warnings.append("前 5 秒钩子偏长（约 \(spokenHookCount) 字，按 240 字/分建议控制在 12~35 字）")
            }
        }

        if let hit = clichéOpeners.first(where: { hookSource.contains($0) }) {
            errors.append("开头命中低留存套话黑名单：「\(hit)」，请直接抛冲突或反常结论")
        }

        if let pkg = item.packagingOptions.first(where: { $0.isSelected }) ?? item.packagingOptions.first {
            let covChars = spokenCharCount(pkg.coverText)
            if covChars > 14 {
                warnings.append("封面大字超过安全区建议长度（\(covChars) 字，建议 ≤14 字以免移动端换行遮挡）")
            }
        } else if item.status == "ready" || item.status == "scheduled" {
            warnings.append("尚未配置封面文案包装（packagingOptions）")
        }

        if (item.status == "ready" || item.status == "scheduled" || item.status == "published") && store.synchronousCoverImage(for: item) == nil {
            warnings.append("条目已进入 \(item.status) 阶段但尚未关联封面图片")
        }

        let openNotes = item.reviewNotes.filter { !$0.resolved }.count
        if (item.status == "ready" || item.status == "scheduled") && openNotes > 0 {
            errors.append("存在 \(openNotes) 条未解决时间码审片批注，不可进入就绪/排期")
        }
        if item.unresolvedCount > 0 && (item.status == "ready" || item.status == "scheduled") {
            errors.append("存在 \(item.unresolvedCount) 个未确认素材映射")
        }

        if let videoURL = VideoContainerChecks.primaryVideoAssetURL(for: item.id, store: store) {
            let fs = VideoContainerChecks.inspectMP4Faststart(at: videoURL)
            if fs.isMP4 && !fs.isFaststart {
                warnings.append("成片 \(videoURL.lastPathComponent) 非 faststart（mdat 先于 moov），正式导出发布包将被阻塞")
            }
        }
        let switches = PublishGateRules.resolveRuleSwitches(for: item, store: store)
        let activePlatform = item.platform ?? ""
        let targetPlatforms = activePlatform.isEmpty ? PublishGateRules.allTargetPlatforms : [activePlatform]
        for p in targetPlatforms {
            let v = store.platformVariantData(for: item.id, platform: p)
            if v.title.isEmpty && v.body.isEmpty && p != activePlatform { continue }
            let findings = PublishGateRules.evaluatePlatformGate(
                item: item,
                platform: p,
                title: v.title.isEmpty ? item.title : v.title,
                body: v.body.isEmpty ? item.body : v.body,
                tags: v.tags.isEmpty ? item.tags : v.tags,
                durationSec: item.estimatedDurationSeconds > 0 ? item.estimatedDurationSeconds : nil,
                videoSizeBytes: nil,
                faststart: nil,
                hasCover: true,
                hasVideo: true,
                strictForPublishBundle: false,
                enableModelWarning: switches.modelWarning,
                enableCrossPlatformWarning: switches.crossPlatformWarning
            )
            for f in findings {
                let text = "[\(p)] \(f.message)"
                if !warnings.contains(text) { warnings.append(text) }
            }
        }

        return CreatorLintResult(ok: errors.isEmpty, itemId: item.id, title: item.title, errors: errors, warnings: warnings)
    }

    static func runLintItemCLI(args: [String], store: WorkspaceStore) -> Int32 {
        let targetID: String?
        if let idx = args.firstIndex(of: "--lint-item"), idx + 1 < args.count, !args[idx + 1].hasPrefix("--") {
            targetID = args[idx + 1]
        } else {
            targetID = store.selectedID ?? store.items.first?.id
        }
        guard let id = targetID, let item = store.items.first(where: { $0.id == id }) else {
            fputs("lint-item: 找不到目标条目\n", stderr)
            return 1
        }
        let res = evaluateCreatorItem(item: item, store: store)
        if let data = try? JSONEncoder().encode(res), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
        return res.ok ? 0 : 1
    }

    /// What verify-ui and the snapshot dump walk: the four simplified pages by default, the full set with 创作台 / 审片 on.
    static var workspaceCaptures: [(name: String, filename: String, mode: WorkspaceMode, inspectorCollapsed: Bool)] {
        guard AppFeatures.showsLegacyCreation else {
            return legacyWorkspaceCaptures.filter { ["inbox", "schedule", "insights", "accounts"].contains($0.name) }
        }
        return legacyWorkspaceCaptures
    }

    static let legacyWorkspaceCaptures: [(name: String, filename: String, mode: WorkspaceMode, inspectorCollapsed: Bool)] = [
        ("inbox", "01-inbox", .inbox, true),
        ("studio", "02-studio", .studio, true),
        ("review", "03-review", .review, true),
        ("schedule", "04-schedule", .schedule, true),
        ("insights", "05-insights", .insights, true),
        ("studio-inspector", "06-studio-inspector", .studio, false),
        ("accounts", "07-accounts", .accounts, true),
        ("insights-detail", "08-insights-detail", .insights, true),
    ]

    static let workspaceAppearances: [(tag: String, appearance: NSAppearance.Name, size: NSSize)] = [
        ("light", .aqua, NSSize(width: 1400, height: 880)),
        ("dark", .darkAqua, NSSize(width: 1400, height: 880)),
        ("compact-light", .aqua, NSSize(width: 1060, height: 700)),
    ]

    static func prepareWorkspace(_ mode: WorkspaceMode, showPostReviewDetail: Bool, inspectorCollapsed: Bool,
                                         split: MainSplitViewController, window: NSWindow, size: NSSize, itemID: String? = nil) {
        window.setContentSize(size)
        split.switchMode(mode, itemID: itemID, showPostReviewDetail: showPostReviewDetail)
        // AppKit can resize a window during a pane collapse. Restore the fixture width
        // before deciding whether the inspector and list can fit alongside one another.
        window.setContentSize(size)
        split.setInspectorCollapsed(inspectorCollapsed)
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
        guard let contentView = win.contentView else {
            win.close()
            return 1
        }

        if let snapshotDir {
            try? FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        }

        for (appTag, appName, winSize) in workspaceAppearances {
            win.appearance = NSAppearance(named: appName)
            for (name, _, mode, inspectorCollapsed) in workspaceCaptures {
                prepareWorkspace(mode, showPostReviewDetail: name == "insights-detail", inspectorCollapsed: inspectorCollapsed,
                                 split: split, window: win, size: winSize)

                let modeTag = "\(appTag):\(name)"
                modesChecked.append(modeTag)
                auditWindowToolbar(win, split: split, captureName: name, modeTag: modeTag, checkSearchWidth: appTag != "compact-light", issues: &issues)
                if contentView.bounds.width > winSize.width + 2 {
                    let paneWidths = split.splitViewItems.map { item -> String in
                        let w = Int(item.viewController.view.frame.width)
                        let fw = Int(item.viewController.view.fittingSize.width)
                        return "\(w)/fit=\(fw)\(item.isCollapsed ? "(c)" : "")"
                    }.joined(separator: ",")
                    issues.append(UIIssue(mode: modeTag, kind: "window-width-overflow", detail: "width=\(Int(contentView.bounds.width)) target=\(Int(winSize.width)) panes=[\(paneWidths)]"))
                }
                if !inspectorCollapsed, split.inspectorView.visibleRect.isEmpty {
                    issues.append(UIIssue(mode: modeTag, kind: "inspector-not-visible",
                                          detail: "inspector=\(split.inspectorView.frame) collapsed=\(split.inspectorItem.isCollapsed)"))
                }
                totalViews += auditHierarchy(view: contentView, mode: modeTag, windowRoot: contentView, issues: &issues)
                if store.items.count == 3 {
                    visualMetrics.append(auditVisualLanguage(contentView, split: split, mode: modeTag, issues: &issues))
                    let sidebarLabels = visibleWorkspaceControls(split.sidebarController.view).compactMap { ($0 as? NSTextField)?.stringValue }
                    if sidebarLabels.contains(where: { $0 == "织帧" || $0 == "积微" || $0.contains("视频创作台") || $0.hasPrefix("织帧 ·") }) {
                        issues.append(UIIssue(mode: modeTag, kind: "sidebar-brand-block", detail: sidebarLabels.joined(separator: "、")))
                    }
                    let buttons = visibleWorkspaceControls(split.detailController.view).compactMap { $0 as? NSButton }
                    if mode == .studio, buttons.contains(where: { $0.title == "保存" }) {
                        issues.append(UIIssue(mode: modeTag, kind: "studio-header", detail: "Expected no Save button"))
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

        let tools = IntegrationToolsWindow(credentials: IntegrationCredentials(usesKeychain: false, environment: [:]),
                                           currentScript: { nil }, saveReference: { _ in false })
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

        if let cover = view as? CoverThumbnailView, cover.superview != nil {
            let rectInWin = cover.convert(cover.bounds, to: windowRoot)
            if rectInWin.width < 12 || rectInWin.height < 12 {
                issues.append(UIIssue(mode: mode, kind: "collapsed-cover", detail: "CoverThumbnailView \(rectInWin.size)"))
            }
            if let superview = cover.superview, !(superview is NSScrollView), !(superview is NSClipView) {
                let svRect = superview.convert(superview.bounds, to: windowRoot)
                if rectInWin.minY < svRect.minY - 2 || rectInWin.maxY > svRect.maxY + 2 {
                    issues.append(UIIssue(mode: mode, kind: "clipped-cover", detail: "cover=\(rectInWin) super=\(svRect)"))
                }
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

    /// Low-retention openers; shared with 创作台 › 节奏's checklist.
    nonisolated static let clichéOpeners = ["大家好我是", "大家好，我是", "今天给大家分享", "废话不多说", "欢迎来到本期"]

    nonisolated static func extractFirstSpokenSentence(from body: String) -> String {
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("期号：") || line.hasPrefix("来源：") || line.hasPrefix("平台 ID：") {
                continue
            }
            return line
        }
        return ""
    }

    nonisolated static func spokenCharCount(_ text: String) -> Int {
        text.filter { !$0.isWhitespace && !$0.isNewline && !$0.isPunctuation }.count
    }

    @MainActor
    static func verifyPatternAndTimeline(store: WorkspaceStore, itemID: String, tempDir: URL) -> String? {
        store.selectedID = itemID
        guard let matrix = store.runCreatorPattern("hook_matrix_3x", preferRemote: false),
              matrix.contains("反常识打断") else {
            return "hook_matrix_3x failed"
        }
        guard let wisdom = store.runCreatorPattern("extract_wisdom_broll", preferRemote: false),
              wisdom.contains("一句话核心论点") else {
            return "extract_wisdom_broll failed"
        }
        guard let platformOut = store.runCreatorPattern("platform_native_rewrite", preferRemote: false),
              !platformOut.isEmpty else {
            return "platform_native_rewrite failed"
        }
        let chapters = ScriptTimelineExporter.exportChapters(script: platformOut, wpm: 240)
        let srt = ScriptTimelineExporter.exportSRT(script: platformOut, wpm: 240)
        guard !chapters.isEmpty, srt.contains("-->") else {
            return "ScriptTimelineExporter generated empty chapters or srt"
        }

        // Real ffmpeg + ffprobe integration check on generated 2s audio clip when installed
        if let ffmpeg = MediaToolchainService.shared.findBinary("ffmpeg") {
            let wav = tempDir.appendingPathComponent("probe-sample.wav")
            let mk = Process()
            mk.executableURL = ffmpeg
            mk.arguments = ["-nostdin", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=2", "-ar", "48000", wav.path]
            mk.standardInput = FileHandle.nullDevice
            mk.standardOutput = FileHandle.nullDevice
            mk.standardError = FileHandle.nullDevice
            if (try? mk.run()) != nil {
                mk.waitUntilExit()
                guard let probe = MediaToolchainService.shared.probeMediaSync(at: wav),
                      probe.audioSampleRateHz == 48000 else {
                    return "ffprobe real audio sample check failed"
                }
                guard MediaToolchainService.shared.analyzeAudioHealthSync(at: wav) != nil else {
                    return "ffmpeg silencedetect+loudnorm real check failed"
                }
            }
        }
        return nil
    }
}
