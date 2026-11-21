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
        store.statusMessage = "正在从对应品牌 Chrome 回读各平台链接与定时状态…"
        store.notify()
        let activity = PanelActivity.begin("回读平台链接")
        SidecarBridgeService.shared.syncEpisode(episodeID: item.id, appRoot: store.appRoot) { [weak self] res in
            PanelActivity.end(activity)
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
        guard commitPendingEdits(), let item = store.selectedItem else { return nil }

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
        store.statusMessage = "Sidecar 正在专用 Chrome 填表（「\(title)」），全部平台将停在待你发布…"
        store.notify()
        let activity = PanelActivity.begin("Chrome 填表")
        SidecarBridgeService.shared.runPublishBundle(bundleDir: bundleDir, brand: brandSel, appRoot: store.appRoot) { [weak self] res in
            PanelActivity.end(activity)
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

    func appendSidecarGateRows(itemID: String, to stack: NSStackView) {
        let eval = store.evaluatePublishBundleGates(
            for: itemID,
            brandOverride: selectedSidecarBrandOverride(),
            strict: true
        )
        let blockerCount = eval.findings.filter { $0.severity == .blocker }.count
        let warnCount = eval.findings.filter { $0.severity == .warning }.count

        let headerBadge: StatusDotLabel
        if blockerCount > 0 {
            headerBadge = StatusDotLabel(text: "Sidecar 门禁阻塞 \(blockerCount) 项", tint: .systemRed)
        } else if warnCount > 0 {
            headerBadge = StatusDotLabel(text: "Sidecar 可导出（\(warnCount) 条提醒）", tint: .systemOrange)
        } else {
            headerBadge = StatusDotLabel(text: "Sidecar 发布包就绪", tint: .systemGreen)
        }

        stack.addArrangedSubview(headerBadge)
        let brandCap = PanelUI.makeCaption("目标品牌：\(eval.resolvedBrand) · \(eval.activePlatforms.count) 端待填")
        PanelUI.addFullWidthRow(brandCap, to: stack)

        for f in eval.findings.prefix(6) {
            let isBlocker = f.severity == .blocker
            let icon = PanelUI.makeSymbolImageView(
                isBlocker ? "xmark.octagon" : "exclamationmark.triangle",
                description: isBlocker ? "阻塞" : "提醒",
                tint: isBlocker ? .systemRed : .systemOrange
            )
            let label = PanelUI.makeCaption("[\(f.platform)] \(f.message)", size: 13)
            label.font = ThemeTokens.Typography.bodyDigits
            label.textColor = .labelColor
            label.maximumNumberOfLines = 2
            let row = NSStackView(views: [icon, label])
            row.alignment = .top
            row.spacing = ThemeTokens.Spacing.sm
            PanelUI.addFullWidthRow(row, to: stack)
        }
    }

    func appendRecentReleaseRows(to stack: NSStackView) {
        let releases = store.allReleases().prefix(10)
        guard !releases.isEmpty else { return }
        PanelUI.addFullWidthRow(PanelUI.makeInlineCaption("最近排期与发布记录", size: 12), to: stack)
        let metadataStyle: [NSAttributedString.Key: Any] = [
            .font: ThemeTokens.Typography.secondary,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let detailStyle: [NSAttributedString.Key: Any] = [
            .font: ThemeTokens.Typography.caption,
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let dotFont = NSFont.systemFont(ofSize: 8)
        for release in releases {
            let platform = release["platform"] as? String ?? ""
            let status = PanelUI.statusPresentation(release["status"] as? String ?? "")
            let metadata = [(status.label, status.color)]
            let scheduledAt = release["scheduledAt"] as? String ?? ""
            let when = scheduledAt.isEmpty ? "未排期" : CalendarMonthView.formatMonthDayMinute(scheduledAt)
            let itemID = release["episodeId"] as? String ?? ""
            let title = store.items.first(where: { $0.id == itemID })?.title ?? itemID
            let archive = (release["stagingPath"] as? String).flatMap { $0.isEmpty ? nil : " · 归档：\($0)" } ?? ""
            let text = NSMutableAttributedString(attributedString: PlatformLogo.attachment(for: platform, font: NSFont.systemFont(ofSize: 11)))
            text.append(NSAttributedString(string: " \(PanelUI.displayPlatformName(platform))  ", attributes: metadataStyle))
            for (name, tint) in metadata {
                text.append(NSAttributedString(string: "●", attributes: [.font: dotFont, .foregroundColor: tint]))
                text.append(NSAttributedString(string: " \(name)  ", attributes: metadataStyle))
            }
            text.append(NSAttributedString(string: "\(when) · \(title)\(archive)", attributes: detailStyle))
            let row = PanelUI.makeCaption("")
            row.attributedStringValue = text
            PanelUI.addFullWidthRow(row, to: stack)
        }
    }
}
