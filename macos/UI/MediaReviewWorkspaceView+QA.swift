import AVFoundation
import AppKit
import UniformTypeIdentifiers

extension MediaReviewWorkspaceView {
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
        tcField.stringValue = TimecodedReviewNote.clock(playerView.player?.currentTime().seconds ?? 0)
    }

    @objc func captureFrameCoverTapped(_ sender: NSButton) {
        guard let item = store.selectedItem else { return }
        let targetID = item.id
        let loading = { [weak self] in
            guard let self, self.store.selectedID == targetID else { return }
            self.qaReportText = "正在读取…"
        }
        let complete = { [weak self] (message: String) in
            guard let self, self.store.selectedID == targetID else { return }
            self.qaReportText = message
            self.onMutated?()
            self.reload()
        }
        if let asset = playerView.player?.currentItem?.asset as? AVURLAsset {
            let time = playerView.player?.currentTime().seconds ?? 0.5
            PanelUI.run(sender, title: "正在截帧…") { finish in
                store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: asset.url, at: time.isFinite ? max(0, time) : 0.5,
                                                   requireSameSelection: true, loading: loading) { message in finish(); complete(message) }
            }
        } else {
            let panel = NSOpenPanel()
            panel.title = "选择本地视频截帧或上传封面图片"
            panel.canChooseFiles = true
            if panel.runModal() == .OK, let url = panel.url {
                if ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) {
                    store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: url, at: 0.5, requireSameSelection: true,
                                                       loading: loading, completion: complete)
                } else {
                    store.setCoverImageAsync(itemID: targetID, from: url, loading: loading, completion: complete)
                }
            }
        }
    }

    @objc func addNoteTapped() {
        guard let item = store.selectedItem else { return }
        let msg = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        guard let seconds = TimecodedReviewNote.parse(tcField.stringValue) else {
            store.statusMessage = "时间码看不懂：「\(tcField.stringValue)」。写成 分:秒，比如 01:30"
            store.notify()
            NSSound.beep()
            window?.makeFirstResponder(tcField)
            return
        }
        guard store.addReviewNote(itemID: item.id, timecodeSeconds: seconds, category: noteCategory.titleOfSelectedItem ?? "画面", note: msg, assetPath: selectedAssetPath) else { return }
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
        pickReviewAsset(videoOnly: false)
    }

    @objc func importVideoTapped() {
        pickReviewAsset(videoOnly: true)
    }

    private func pickReviewAsset(videoOnly: Bool) {
        let targetID = store.selectedID
        let panel = NSOpenPanel()
        panel.title = videoOnly ? "关联成片" : "选择要关联的本地音视频或图片素材"
        panel.canChooseFiles = true
        if videoOnly { panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie] }
        if panel.runModal() == .OK, let url = panel.url {
            importReviewAsset(url, targetID: targetID)
        }
    }

    func importReviewAsset(_ url: URL, targetID: String?) {
        guard let targetID else { return }
        let activity = PanelActivity.begin("关联素材")
        store.importAssetAsync(at: url, forItemID: targetID) { [weak self] _ in
            PanelActivity.end(activity)
            guard let self, self.store.selectedID == targetID else { return }
            self.selectedAssetPath = nil
            self.onMutated?()
            self.reload()
        }
    }

    @objc func scanDirTapped() { onRequestScanDirectory?() }
    func renderQAReport() {
        let report = ReviewReportPresentation(qaReportText)
        qaTextView.textStorage?.setAttributedString(report.attributedText)
        qaEmptyOverlay.isHidden = !report.isEmpty
    }

    @objc func runQATapped(_ sender: Any? = nil) {
        guard let item = store.selectedItem else { return }
        // Hashing the originals reads every byte (GBs on a slow drive): off the main thread, then the rest here.
        let files = store.qaLinkedFiles(contentID: item.id)
        let button = sender as? NSButton
        button?.isEnabled = false
        qaReportText = "正在校验 \(files.count) 个原始文件…"
        renderQAReport()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let mismatches = WorkspaceStore.qaHashMismatches(files)
            DispatchQueue.main.async {
                button?.isEnabled = true
                guard let self, self.store.selectedItem?.id == item.id else { return }
                self.finishQA(itemID: item.id, hashMismatches: mismatches)
            }
        }
    }

    private func finishQA(itemID: String, hashMismatches: Int) {
        var lines = store.runAutomatedQA(contentID: itemID, hashMismatches: hashMismatches).lines
        if let report = latestProbeReport {
            lines.append("")
            lines.append("— 音视频参数实测 —")
            lines.append(contentsOf: report.summaryLines)
        }
        qaReportText = lines.joined(separator: "\n")
        onMutated?()
        reload()
    }

    @objc func auditAudioTapped() {
        guard let item = store.selectedItem else { return }
        guard let path = selectedAssetPath,
              MediaReviewWorkspaceView.supportedMediaExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased()) else {
            qaReportText = "⚠ 请先在左侧选择一条已关联的 MP4/MOV/M4V/MP3/WAV/M4A 素材，再执行音频与气口体检。"
            return
        }
        let assetURL = URL(fileURLWithPath: path)
        qaReportText = "正在检测「\(assetURL.lastPathComponent)」的响度与冷场气口…"
        MediaToolchainService.shared.analyzeAudioHealth(at: assetURL) { [weak self] report in
            guard let self, self.store.selectedID == item.id, self.selectedAssetPath == path else { return }
            guard let report else {
                self.qaReportText = "✗ 未能解析音频轨（请确认本机已安装 ffmpeg 且文件包含有效音轨）。"
                return
            }
            self.qaReportText = report.summaryLines.joined(separator: "\n")
            guard !report.silenceSegments.isEmpty || !report.warnings.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "音频与气口体检完成"
            alert.informativeText = ReviewReportPresentation(self.qaReportText).plainText
            if !report.silenceSegments.isEmpty {
                alert.addButton(withTitle: "写入冷场时间码批注（\(min(8, report.silenceSegments.count)) 处）")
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
                    self.qaReportText += "\n正在生成响度均衡文件…"
                    MediaToolchainService.shared.normalizeLoudness(at: assetURL, to: dest) { [weak self] ok, msg in
                        guard let self, self.store.selectedID == item.id, self.selectedAssetPath == path else { return }
                        self.qaReportText += "\n\(ok ? "✓" : "✗") \(msg)"
                    }
                }
            }
        }
    }

    func appendProbeReportToQA(_ report: MediaProbeReport) {
        let probeBlock = report.summaryLines.joined(separator: "\n")
        if qaReportText.isEmpty {
            qaReportText = "— 音视频参数实测 —\n\(probeBlock)"
        } else if !qaReportText.contains(report.fileName) {
            qaReportText += "\n\n— 音视频参数实测 —\n\(probeBlock)"
        }
    }

    @objc func passReviewTapped() {
        guard let item = store.selectedItem else { return }
        qaReportText = store.completeContentReview(contentID: item.id, evidence: "原生审片室确认通过")
        onMutated?()
        reload()
    }

    @objc func requestChangesTapped() {
        guard let item = store.selectedItem else { return }
        qaReportText = store.recordContentReview(contentID: item.id, state: "changes_requested", evidence: "审片退回修改（存在待改批注）")
        onMutated?()
        reload()
    }
}
