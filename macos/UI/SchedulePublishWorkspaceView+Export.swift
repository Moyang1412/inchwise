import AppKit
import Foundation

extension SchedulePublishWorkspaceView {
    @objc func exportPublishBundleTapped() {
        guard let result = prepareAndExportSidecarBundle() else { return }
        let alert = NSAlert()
        if result.ok {
            alert.alertStyle = .informational
            alert.messageText = "Sidecar 发布包导出成功"
            var info = "已写入：\(result.publishJSONURL.path)\n待填平台：\(result.exportedPlatforms.joined(separator: "、"))"
            if !result.skippedPlatforms.isEmpty {
                info += "\n自动跳过：\(result.skippedPlatforms.joined(separator: "、"))"
            }
            if !result.warnings.isEmpty {
                info += "\n\n提醒（不阻塞发布）：\n" + result.warnings.map { "• [\($0.platform)] \($0.message)" }.joined(separator: "\n")
            }
            alert.informativeText = info
            alert.addButton(withTitle: "立即拉起 Chrome 填表")
            alert.addButton(withTitle: "在 Finder 中显示")
            alert.addButton(withTitle: "好的")
            let choice = alert.runModal()
            if choice == .alertFirstButtonReturn {
                launchSidecarRun(bundleDir: result.bundleDir, title: store.selectedItem?.title ?? "")
            } else if choice == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([result.publishJSONURL])
            }
        } else {
            alert.alertStyle = .warning
            alert.messageText = "发布包门禁未通过（已拦截导出）"
            alert.informativeText = result.blockers.map { "• [\($0.platform)] \($0.message)" }.joined(separator: "\n")
            alert.addButton(withTitle: "返回修改")
            alert.runModal()
        }
    }

    @objc func exportAndRunSidecarTapped() {
        guard let result = prepareAndExportSidecarBundle() else { return }
        if !result.ok {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "发布包门禁未通过（未启动 Chrome）"
            alert.informativeText = result.blockers.map { "• [\($0.platform)] \($0.message)" }.joined(separator: "\n")
            alert.addButton(withTitle: "返回修改")
            alert.runModal()
            return
        }
        launchSidecarRun(bundleDir: result.bundleDir, title: store.selectedItem?.title ?? "")
    }

    @objc func syncSidecarTapped() {
        guard let item = store.selectedItem else { return }
        store.statusMessage = "⏳ 正在从对应品牌 Chrome 回读各平台链接与定时状态…"
        store.notify()
        SidecarBridgeService.shared.syncEpisode(episodeID: item.id, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            let alert = NSAlert()
            alert.alertStyle = res.ok ? .informational : .warning
            alert.messageText = res.ok ? "平台链接与定时状态回读完成" : "回读发布状态失败"
            alert.informativeText = res.output.isEmpty ? res.errorText : res.output
            alert.addButton(withTitle: "好的")
            alert.runModal()
            self.reload()
            self.onMutated?()
        }
    }

    private func prepareAndExportSidecarBundle() -> PublishBundleExportResult? {
        commitPendingEdits()
        guard let item = store.selectedItem else { return nil }

        let rows = store.rawState["items"] as? [[String: Any]] ?? []
        let row = rows.first { ($0["id"] as? String) == item.id } ?? [:]
        var derived16x9: URL?
        if let rawCovers = row["covers"] as? [String: String],
           rawCovers["16x9"] == nil,
           let path4x3 = rawCovers["4x3"],
           FileManager.default.fileExists(atPath: path4x3) {
            let coverOut = store.appRoot
                .appendingPathComponent("exports/publish/\(store.safeFilename(item.id))/封面/cover-16x9.png")
            if CoverService.shared.deriveBlurred16x9Cover(from4x3URL: URL(fileURLWithPath: path4x3), to: coverOut) {
                derived16x9 = coverOut
            }
        }

        let brandSel = selectedSidecarBrandOverride()
        let result = store.exportPublishBundle(
            itemID: item.id,
            brandOverride: brandSel,
            preDerived16x9CoverURL: derived16x9
        )
        reload()
        onMutated?()
        return result
    }

    private func launchSidecarRun(bundleDir: URL, title: String) {
        let brandSel = selectedSidecarBrandOverride()
        store.statusMessage = "⏳ Sidecar 正在专用 Chrome 填表（「\(title)」），全部平台将停在待你发布…"
        store.notify()
        SidecarBridgeService.shared.runPublishBundle(bundleDir: bundleDir, brand: brandSel, appRoot: store.appRoot) { [weak self] res in
            guard let self else { return }
            let alert = NSAlert()
            alert.alertStyle = res.ok ? .informational : .warning
            alert.messageText = res.ok ? "Chrome 自动填表已到位（待你点最终发布）" : "Chrome 填表过程提示"
            alert.informativeText = res.output.isEmpty ? res.errorText : res.output
            alert.addButton(withTitle: "好的")
            alert.runModal()
            self.reload()
            self.onMutated?()
        }
    }

    func selectedSidecarBrandOverride() -> String? {
        let title = sidecarBrandPopup.titleOfSelectedItem ?? ""
        if title == "墨点实验室" || title == "莫扬" {
            return title
        }
        return nil
    }

    func appendSidecarGateRows(itemID: String) {
        let eval = store.evaluatePublishBundleGates(
            for: itemID,
            brandOverride: selectedSidecarBrandOverride(),
            strict: true
        )
        let blockerCount = eval.findings.filter { $0.severity == .blocker }.count
        let warnCount = eval.findings.filter { $0.severity == .warning }.count

        let headerBadge: PillBadgeView
        if blockerCount > 0 {
            headerBadge = PillBadgeView(text: "Sidecar 门禁阻塞 \(blockerCount) 项", tint: .systemRed)
        } else if warnCount > 0 {
            headerBadge = PillBadgeView(text: "Sidecar 可导出（\(warnCount) 条提醒）", tint: .systemOrange)
        } else {
            headerBadge = PillBadgeView(text: "Sidecar 发布包就绪", tint: .systemGreen)
        }

        let brandCap = PanelUI.makeCaption("目标品牌：\(eval.resolvedBrand) · \(eval.activePlatforms.count) 端待填", size: 11)
        brandCap.lineBreakMode = .byTruncatingTail
        brandCap.setContentCompressionResistancePriority(.init(249), for: .horizontal)
        let hdrRow = NSStackView(views: [headerBadge, brandCap, NSView()])
        hdrRow.orientation = .horizontal
        hdrRow.alignment = .centerY
        hdrRow.spacing = 6
        PanelUI.addFullWidthRow(hdrRow, to: specStack)

        for f in eval.findings.prefix(6) {
            let dot = f.severity == .blocker ? "✗" : "⚠"
            let color: NSColor = f.severity == .blocker ? .systemRed : .systemOrange
            let lbl = PanelUI.makeCaption("\(dot) [\(f.platform)] \(f.message)", size: 11)
            lbl.textColor = color
            lbl.lineBreakMode = .byWordWrapping
            lbl.maximumNumberOfLines = 2
            PanelUI.addFullWidthRow(lbl, to: specStack)
        }
    }
}
