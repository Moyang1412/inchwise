import AVFoundation
import AppKit

extension MediaReviewWorkspaceView {
    private func parseTimecode(_ text: String) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 { return parts[0] * 60 + parts[1] }
            if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        }
        return Double(trimmed) ?? 0
    }

    @objc func selectAssetTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < assets.count else { return }
        selectedAssetPath = assets[sender.tag].resolvedPath
        reload()
    }

    @objc func focusNoteComposerTapped() {
        if tcField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            grabTimecodeTapped()
        }
        window?.makeFirstResponder(noteField)
    }

    @objc func grabTimecodeTapped() {
        let secs = max(0, playerView.player?.currentTime().seconds ?? 0)
        let total = Int(secs.rounded())
        tcField.stringValue = String(format: "%02d:%02d", total / 60, total % 60)
    }

    @objc func captureFrameCoverTapped() {
        guard let item = store.selectedItem else { return }
        let targetID = item.id
        if let asset = playerView.player?.currentItem?.asset as? AVURLAsset {
            let secs = max(0, playerView.player?.currentTime().seconds ?? 0.5)
            qaTextView.string = "正在后台截取当前画面作为封面…"
            updateQAEmptyOverlay()
            store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: asset.url, at: secs, requireSameSelection: true) { [weak self] msg in
                guard let self, self.store.selectedID == targetID else { return }
                self.qaTextView.string = msg
                self.updateQAEmptyOverlay()
                self.onMutated?()
                self.reload()
            }
        } else {
            let panel = NSOpenPanel()
            panel.title = "选择本地视频截帧或上传封面图片"
            panel.canChooseFiles = true
            if panel.runModal() == .OK, let url = panel.url {
                if ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) {
                    qaTextView.string = "正在后台截取封面帧…"
                    updateQAEmptyOverlay()
                    store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: url, at: 0.5, requireSameSelection: true) { [weak self] msg in
                        guard let self, self.store.selectedID == targetID else { return }
                        self.qaTextView.string = msg
                        self.updateQAEmptyOverlay()
                        self.onMutated?()
                        self.reload()
                    }
                } else {
                    _ = store.setCoverImage(itemID: targetID, from: url)
                    onMutated?()
                    reload()
                }
            }
        }
    }

    @objc func addNoteTapped() {
        guard let item = store.selectedItem else { return }
        let msg = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        guard store.addReviewNote(itemID: item.id, timecodeSeconds: parseTimecode(tcField.stringValue), category: noteCategory.titleOfSelectedItem ?? "画面", note: msg, assetPath: selectedAssetPath) else { return }
        noteDrafts.clear("review-note:\(item.id)")
        restoredNotes.removeValue(forKey: item.id)
        noteField.stringValue = ""
        onMutated?()
        reload()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === noteField, let itemID = lastLoadedItemID else { return }
        restoredNotes[itemID] = noteField.stringValue
        let key = "review-note:\(itemID)"
        if noteField.stringValue.isEmpty { noteDrafts.clear(key) }
        else { noteDrafts.schedule(key: key, text: noteField.stringValue) }
    }

    func restoreNote(itemID: String, text: String) {
        restoredNotes[itemID] = text
        if lastLoadedItemID == itemID { noteField.stringValue = text }
    }

    func discardNote(itemID: String) {
        restoredNotes.removeValue(forKey: itemID)
        if lastLoadedItemID == itemID { noteField.stringValue = "" }
        noteDrafts.clear("review-note:\(itemID)")
    }

    @objc func seekToNoteTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.reviewNotes.count else { return }
        let note = item.reviewNotes[sender.tag]
        if let assetPath = note.assetPath, assetPath != selectedAssetPath {
            selectedAssetPath = assetPath
            showPreview(path: assetPath)
        }
        tcField.stringValue = note.formattedTimecode
        playerView.player?.seek(
            to: CMTime(seconds: note.timecodeSeconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    @objc func toggleNoteTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.reviewNotes.count else { return }
        store.toggleReviewNoteResolved(itemID: item.id, noteID: item.reviewNotes[sender.tag].id)
        onMutated?()
        reload()
    }

    @objc func importAssetTapped() {
        let targetID = store.selectedID
        let panel = NSOpenPanel()
        panel.title = "选择要关联的本地音视频或图片素材"
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            qaTextView.string = "正在校验并关联素材「\(url.lastPathComponent)」…"
            updateQAEmptyOverlay()
            store.importAssetAsync(at: url, forItemID: targetID) { [weak self] _ in
                guard let self, self.store.selectedID == targetID else { return }
                self.selectedAssetPath = nil
                self.onMutated?()
                self.reload()
            }
        }
    }

    @objc func scanDirTapped() { onRequestScanDirectory?() }
    func qaStatusBadgeInfo(_ raw: String) -> (String, NSColor) {
        switch raw {
        case "passed": return ("自检通过", .systemGreen)
        case "failed": return ("自检阻塞", .systemRed)
        default: return ("待自检", .secondaryLabelColor)
        }
    }

    func reviewStatusBadgeInfo(_ raw: String) -> (String, NSColor) {
        switch raw {
        case "passed": return ("审片通过", .systemGreen)
        case "changes_requested": return ("退回修改", .systemOrange)
        default: return ("待审片", .secondaryLabelColor)
        }
    }

    func updateQAEmptyOverlay() {
        let hasText = !qaTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        qaEmptyOverlay.isHidden = hasText
    }

    @objc func runQATapped() {
        guard let item = store.selectedItem else { return }
        var lines = store.runAutomatedQA(contentID: item.id).lines
        if let report = latestProbeReport {
            lines.append("")
            lines.append("— 音视频参数实测 —")
            lines.append(contentsOf: report.summaryLines)
        }
        qaTextView.string = lines.joined(separator: "\n")
        updateQAEmptyOverlay()
        onMutated?()
        reload()
    }

    @objc func auditAudioTapped() {
        guard let item = store.selectedItem else { return }
        guard let path = selectedAssetPath,
              MediaReviewWorkspaceView.supportedMediaExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased()) else {
            qaTextView.string = "请先在左侧选择一条已关联的 MP4/MOV/M4V/MP3/WAV/M4A 素材，再执行音频与气口体检。"
            updateQAEmptyOverlay()
            return
        }
        let assetURL = URL(fileURLWithPath: path)
        qaTextView.string = "正在检测「\(assetURL.lastPathComponent)」的响度与冷场气口…"
        updateQAEmptyOverlay()
        MediaToolchainService.shared.analyzeAudioHealth(at: assetURL) { [weak self] report in
            guard let self else { return }
            guard let report else {
                self.qaTextView.string = "未能解析音频轨（请确认本机已安装 ffmpeg 且文件包含有效音轨）。"
                self.updateQAEmptyOverlay()
                return
            }
            self.qaTextView.string = report.summaryLines.joined(separator: "\n")
            self.updateQAEmptyOverlay()
            guard !report.silenceSegments.isEmpty || !report.warnings.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "音频与气口体检完成"
            alert.informativeText = report.summaryLines.joined(separator: "\n")
            if !report.silenceSegments.isEmpty {
                alert.addButton(withTitle: "写入冷场时间码批注 (\(min(8, report.silenceSegments.count))处)")
            }
            alert.addButton(withTitle: "导出 -16 LUFS 响度均衡版…")
            alert.addButton(withTitle: "仅查看报告")
            let resp = alert.runModal()
            if !report.silenceSegments.isEmpty, resp == .alertFirstButtonReturn {
                for seg in report.silenceSegments.prefix(8) {
                    self.store.addReviewNote(
                        itemID: item.id,
                        timecodeSeconds: seg.startSeconds,
                        category: "音频",
                        note: String(format: "检测到冷场停顿 %.1fs（建议剪紧气口）", seg.durationSeconds),
                        assetPath: path
                    )
                }
                self.onMutated?()
                self.reload()
            } else if (!report.silenceSegments.isEmpty && resp == .alertSecondButtonReturn) ||
                        (report.silenceSegments.isEmpty && resp == .alertFirstButtonReturn) {
                let savePanel = NSSavePanel()
                savePanel.title = "导出响度均衡版本 (-16 LUFS)"
                let base = assetURL.deletingPathExtension().lastPathComponent
                let ext = assetURL.pathExtension
                savePanel.nameFieldStringValue = "\(base)-loudnorm.\(ext)"
                if savePanel.runModal() == .OK, let dest = savePanel.url {
                    self.qaTextView.string += "\n正在生成响度均衡文件…"
                    self.updateQAEmptyOverlay()
                    MediaToolchainService.shared.normalizeLoudness(at: assetURL, to: dest) { [weak self] ok, msg in
                        self?.qaTextView.string += "\n\(ok ? "✓" : "✕") \(msg)"
                        self?.updateQAEmptyOverlay()
                    }
                }
            }
        }
    }

    func appendProbeReportToQA(_ report: MediaProbeReport) {
        let probeBlock = report.summaryLines.joined(separator: "\n")
        if qaTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            qaTextView.string = "— 音视频参数实测 —\n\(probeBlock)"
        } else if !qaTextView.string.contains(report.fileName) {
            qaTextView.string += "\n\n— 音视频参数实测 —\n\(probeBlock)"
        }
        updateQAEmptyOverlay()
    }

    @objc func passReviewTapped() {
        guard let item = store.selectedItem else { return }
        qaTextView.string = store.completeContentReview(contentID: item.id, evidence: "原生审片室确认通过")
        updateQAEmptyOverlay()
        onMutated?()
        reload()
    }

    @objc func requestChangesTapped() {
        guard let item = store.selectedItem else { return }
        qaTextView.string = store.recordContentReview(contentID: item.id, state: "changes_requested", evidence: "审片退回修改（存在待改批注）")
        updateQAEmptyOverlay()
        onMutated?()
        reload()
    }
}
