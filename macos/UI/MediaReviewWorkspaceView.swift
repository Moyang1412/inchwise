import AVFoundation
import AVKit
import AppKit

// MARK: - 3. Media Review Workspace (审片: AVPlayerView + @mm:ss + QA)

final class MediaReviewWorkspaceView: NSView {
    private let store: WorkspaceStore
    var onRequestScanDirectory: (() -> Void)?
    var onMutated: (() -> Void)?

    private let qaBadge = PillBadgeView(text: "QA 待检", tint: .secondaryLabelColor)
    private let reviewBadge = PillBadgeView(text: "审片待定", tint: .secondaryLabelColor)
    private let notesBadge = PillBadgeView(text: "0 待改批注", tint: .secondaryLabelColor)

    private let assetScroll: NSScrollView
    private let assetStack: NSStackView
    private let previewHost = NSView()
    private let playerView = AVPlayerView()
    private let imagePreview = NSImageView()
    private let textScroll: NSScrollView
    private let textPreview: NSTextView
    private var emptyPreviewView: NSView!

    private let tcField = SoftTextField()
    private let noteCategory = SoftPopupButton()
    private let noteField = SoftTextField()
    private let notesScroll: NSScrollView
    private let notesStack: NSStackView
    private let qaTextView: NSTextView
    private let qaScroll: NSScrollView

    private var assets: [ResolvedAssetItem] = []
    private var selectedAssetPath: String?
    private var probedAssetPath: String?
    private var latestProbeReport: MediaProbeReport?
    private var lastLoadedItemID: String?
    private var itemControls: [NSControl] = []

    var hasActivePlayer: Bool { playerView.player != nil }
    var isItemActionEnabled: Bool { itemControls.allSatisfy(\.isEnabled) }

    func stopPlayback() {
        playerView.player?.pause()
        playerView.player = nil
    }

    init(store: WorkspaceStore) {
        self.store = store
        (assetScroll, assetStack) = PanelUI.makeScrollStack(spacing: 6)
        (textScroll, textPreview) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 12, weight: .regular))
        (notesScroll, notesStack) = PanelUI.makeScrollStack(spacing: 6)
        (qaScroll, qaTextView) = PanelUI.makeTextView(editable: false, font: .monospacedSystemFont(ofSize: 11.5, weight: .regular))
        super.init(frame: .zero)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        let importAssetBtn = PanelUI.makeActionButton("导入素材…", target: self, action: #selector(importAssetTapped))
        let scanDirBtn = PanelUI.makeActionButton("扫描项目目录…", target: self, action: #selector(scanDirTapped))
        let qaBtn = PanelUI.makeActionButton("运行机器 QA", target: self, action: #selector(runQATapped))
        let audioBtn = PanelUI.makeActionButton("音频/气口体检", target: self, action: #selector(auditAudioTapped))
        let passBtn = PanelUI.makeActionButton("审片通过", target: self, action: #selector(passReviewTapped), prominent: true)
        let rejectBtn = PanelUI.makeActionButton("退回修改", target: self, action: #selector(requestChangesTapped))

        let topBar = NSStackView(views: [qaBadge, reviewBadge, notesBadge, NSView(), importAssetBtn, scanDirBtn, audioBtn, qaBtn, passBtn, rejectBtn])
        topBar.orientation = .horizontal
        topBar.alignment = .centerY
        topBar.spacing = 6
        topBar.translatesAutoresizingMaskIntoConstraints = false

        // Middle left: linked assets
        let assetCard = PanelUI.makeCard()
        let assetTitle = PanelUI.makeSectionTitle("关联素材文件")
        assetTitle.translatesAutoresizingMaskIntoConstraints = false
        assetScroll.translatesAutoresizingMaskIntoConstraints = false
        assetCard.addSubview(assetTitle)
        assetCard.addSubview(assetScroll)
        NSLayoutConstraint.activate([
            assetCard.widthAnchor.constraint(equalToConstant: 250),
            assetTitle.topAnchor.constraint(equalTo: assetCard.topAnchor, constant: 12),
            assetTitle.leadingAnchor.constraint(equalTo: assetCard.leadingAnchor, constant: 12),
            assetTitle.trailingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: -12),
            assetScroll.topAnchor.constraint(equalTo: assetTitle.bottomAnchor, constant: 8),
            assetScroll.leadingAnchor.constraint(equalTo: assetCard.leadingAnchor, constant: 10),
            assetScroll.trailingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: -10),
            assetScroll.bottomAnchor.constraint(equalTo: assetCard.bottomAnchor, constant: -10),
        ])

        // Middle right: preview player or structured empty card
        let playerCard = PanelUI.makeCard()
        playerView.controlsStyle = .inline
        imagePreview.imageScaling = .scaleProportionallyUpOrDown
        emptyPreviewView = PanelUI.makeEmptyState(
            symbol: "film",
            title: "尚未关联可预览的音视频 / 图片成片",
            subtitle: "从本地导入 mp4/mov 成片或扫描项目目录后，可在此直接原位播放并用「@ 当前时间码」打点批注。",
            actionTitle: "导入视频 / 封面素材…",
            target: self,
            action: #selector(importAssetTapped)
        )
        [playerView, imagePreview, textScroll, emptyPreviewView].forEach {
            PanelUI.pinFill($0!, inside: previewHost)
            $0!.isHidden = true
        }
        emptyPreviewView.isHidden = false
        PanelUI.pin(previewHost, inside: playerCard, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))

        let middle = NSView()
        middle.translatesAutoresizingMaskIntoConstraints = false
        assetCard.translatesAutoresizingMaskIntoConstraints = false
        playerCard.translatesAutoresizingMaskIntoConstraints = false
        middle.addSubview(assetCard)
        middle.addSubview(playerCard)
        NSLayoutConstraint.activate([
            assetCard.topAnchor.constraint(equalTo: middle.topAnchor),
            assetCard.leadingAnchor.constraint(equalTo: middle.leadingAnchor),
            assetCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            playerCard.topAnchor.constraint(equalTo: middle.topAnchor),
            playerCard.leadingAnchor.constraint(equalTo: assetCard.trailingAnchor, constant: 12),
            playerCard.trailingAnchor.constraint(equalTo: middle.trailingAnchor),
            playerCard.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
        ])

        // Bottom: Timecode Notes + Automated QA Output
        let notesCard = PanelUI.makeCard()
        let notesTitle = PanelUI.makeSectionTitle("时间码审片批注（点击时间码跳转）")
        notesTitle.translatesAutoresizingMaskIntoConstraints = false
        let grabTcBtn = PanelUI.makeActionButton("@ 当前时间点", target: self, action: #selector(grabTimecodeTapped))
        let frameCoverBtn = PanelUI.makeActionButton("截当前帧设封面", target: self, action: #selector(captureFrameCoverTapped))
        tcField.placeholderString = "00:05"
        tcField.widthAnchor.constraint(equalToConstant: 66).isActive = true
        noteCategory.addItems(withTitles: ["画面", "节奏", "字幕", "音频", "钩子"])
        noteField.placeholderString = "写下具体修改意见…"
        let addNoteBtn = PanelUI.makeActionButton("添加批注", target: self, action: #selector(addNoteTapped), prominent: true)
        let composer = NSStackView(views: [grabTcBtn, frameCoverBtn, tcField, noteCategory, noteField, addNoteBtn])
        composer.orientation = .horizontal
        composer.alignment = .centerY
        composer.spacing = 6
        composer.translatesAutoresizingMaskIntoConstraints = false
        notesScroll.translatesAutoresizingMaskIntoConstraints = false
        notesCard.addSubview(notesTitle)
        notesCard.addSubview(composer)
        notesCard.addSubview(notesScroll)
        NSLayoutConstraint.activate([
            notesTitle.topAnchor.constraint(equalTo: notesCard.topAnchor, constant: 12),
            notesTitle.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            notesTitle.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            composer.topAnchor.constraint(equalTo: notesTitle.bottomAnchor, constant: 8),
            composer.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            composer.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            notesScroll.topAnchor.constraint(equalTo: composer.bottomAnchor, constant: 8),
            notesScroll.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            notesScroll.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            notesScroll.bottomAnchor.constraint(equalTo: notesCard.bottomAnchor, constant: -12),
        ])

        let qaCard = PanelUI.makeCard()
        let qaTitle = PanelUI.makeSectionTitle("机器 QA 与审片门禁报告")
        qaTitle.translatesAutoresizingMaskIntoConstraints = false
        qaScroll.translatesAutoresizingMaskIntoConstraints = false
        qaCard.addSubview(qaTitle)
        qaCard.addSubview(qaScroll)
        NSLayoutConstraint.activate([
            qaTitle.topAnchor.constraint(equalTo: qaCard.topAnchor, constant: 12),
            qaTitle.leadingAnchor.constraint(equalTo: qaCard.leadingAnchor, constant: 12),
            qaTitle.trailingAnchor.constraint(equalTo: qaCard.trailingAnchor, constant: -12),
            qaScroll.topAnchor.constraint(equalTo: qaTitle.bottomAnchor, constant: 8),
            qaScroll.leadingAnchor.constraint(equalTo: qaCard.leadingAnchor, constant: 12),
            qaScroll.trailingAnchor.constraint(equalTo: qaCard.trailingAnchor, constant: -12),
            qaScroll.bottomAnchor.constraint(equalTo: qaCard.bottomAnchor, constant: -12),
        ])

        let bottom = NSView()
        bottom.translatesAutoresizingMaskIntoConstraints = false
        notesCard.translatesAutoresizingMaskIntoConstraints = false
        qaCard.translatesAutoresizingMaskIntoConstraints = false
        bottom.addSubview(notesCard)
        bottom.addSubview(qaCard)
        NSLayoutConstraint.activate([
            bottom.heightAnchor.constraint(equalToConstant: 230),
            notesCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            notesCard.leadingAnchor.constraint(equalTo: bottom.leadingAnchor),
            notesCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            qaCard.topAnchor.constraint(equalTo: bottom.topAnchor),
            qaCard.leadingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: 12),
            qaCard.trailingAnchor.constraint(equalTo: bottom.trailingAnchor),
            qaCard.bottomAnchor.constraint(equalTo: bottom.bottomAnchor),
            notesCard.widthAnchor.constraint(equalTo: qaCard.widthAnchor, multiplier: 1.25),
        ])

        addSubview(topBar)
        addSubview(middle)
        addSubview(bottom)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            topBar.heightAnchor.constraint(equalToConstant: 36),

            middle.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            middle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            middle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

            bottom.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 12),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        itemControls = [importAssetBtn, scanDirBtn, audioBtn, qaBtn, passBtn, rejectBtn, grabTcBtn, frameCoverBtn, tcField, noteCategory, noteField, addNoteBtn]
    }

    func reload() {
        guard let item = store.selectedItem else {
            lastLoadedItemID = nil
            assets = []
            selectedAssetPath = nil
            probedAssetPath = nil
            latestProbeReport = nil
            stopPlayback()
            qaBadge.update(text: "QA: —", tint: .secondaryLabelColor)
            reviewBadge.update(text: "审片: —", tint: .secondaryLabelColor)
            notesBadge.update(text: "0 批注", tint: .secondaryLabelColor)
            assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "tray", title: "未选中内容条目", subtitle: "请先从左侧列表选择一条内容后再关联成片与时间码批注。"), to: assetStack)
            notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "text.bubble", title: "暂无时间码批注", subtitle: "选中内容后可添加或跳转时间码批注。"), to: notesStack)
            qaTextView.string = ""
            imagePreview.image = nil
            textPreview.string = ""
            showPreview(path: nil)
            itemControls.forEach { $0.isEnabled = false }
            return
        }
        itemControls.forEach { $0.isEnabled = true }
        if lastLoadedItemID != item.id {
            lastLoadedItemID = item.id
            selectedAssetPath = nil
            probedAssetPath = nil
            latestProbeReport = nil
            stopPlayback()
            tcField.stringValue = ""
            noteField.stringValue = ""
        }
        let wf = store.contentWorkflow(for: item.id)
        let openNotes = item.reviewNotes.filter { !$0.resolved }.count

        qaBadge.update(text: "QA: \(wf.qa)", tint: wf.qa == "passed" ? .systemGreen : (wf.qa == "failed" ? .systemRed : .secondaryLabelColor))
        reviewBadge.update(text: "审片: \(wf.review)", tint: wf.review == "passed" ? .systemGreen : (wf.review == "changes_requested" ? .systemOrange : .secondaryLabelColor))
        notesBadge.update(text: "\(openNotes) 条未解决批注", tint: openNotes > 0 ? .systemOrange : .systemGreen)

        assets = store.resolvedAssets(for: item.id)
        if selectedAssetPath == nil || !assets.contains(where: { $0.resolvedPath == selectedAssetPath }) {
            selectedAssetPath = assets.first(where: { !$0.resolvedPath.isEmpty })?.resolvedPath
        }
        assetStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if assets.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "doc.badge.plus", title: "暂无关联素材", subtitle: "点击右上角导入素材或扫描项目目录"), to: assetStack)
            showPreview(path: nil)
        } else {
            for (idx, asset) in assets.enumerated() {
                let rowCard = PanelUI.makeCard(radius: 8)
                rowCard.isSelectedCard = (!asset.resolvedPath.isEmpty && asset.resolvedPath == selectedAssetPath)
                let roleBadge = PillBadgeView(text: asset.role, tint: .systemIndigo)
                let btn = NSButton(title: asset.displayName, target: self, action: #selector(selectAssetTapped(_:)))
                btn.isBordered = false
                btn.alignment = .left
                btn.font = .systemFont(ofSize: 12, weight: .medium)
                btn.toolTip = asset.resolvedPath
                btn.tag = idx
                let r = NSStackView(views: [roleBadge, btn])
                r.orientation = .horizontal
                r.alignment = .centerY
                r.spacing = 6
                PanelUI.pin(r, inside: rowCard, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
                PanelUI.addFullWidthRow(rowCard, to: assetStack)
            }
            showPreview(path: selectedAssetPath)
        }

        notesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if item.reviewNotes.isEmpty {
            PanelUI.addFullWidthRow(PanelUI.makeEmptyState(symbol: "text.bubble", title: "暂无时间码批注", subtitle: "输入 mm:ss 或在播放成片时点击「@ 当前时间点」即可记录。"), to: notesStack)
        } else {
            for (idx, n) in item.reviewNotes.enumerated() {
                let card = PanelUI.makeCard(radius: 8)
                let seekBtn = PanelUI.makeActionButton(n.formattedTimecode, target: self, action: #selector(seekToNoteTapped(_:)))
                seekBtn.tag = idx
                let catBadge = PillBadgeView(text: n.category, tint: .systemPurple)
                let text = NSTextField(labelWithString: n.note)
                text.font = .systemFont(ofSize: 12)
                text.textColor = n.resolved ? .secondaryLabelColor : .labelColor
                let toggleBtn = PanelUI.makeActionButton(n.resolved ? "已解决 ✓" : "待修改", target: self, action: #selector(toggleNoteTapped(_:)), prominent: !n.resolved)
                toggleBtn.tag = idx
                let row = NSStackView(views: [seekBtn, catBadge, text, NSView(), toggleBtn])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 6
                PanelUI.pin(row, inside: card, insets: NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8))
                PanelUI.addFullWidthRow(card, to: notesStack)
            }
        }
    }

    private func showPreview(path: String?) {
        playerView.isHidden = true
        imagePreview.isHidden = true
        textScroll.isHidden = true
        emptyPreviewView.isHidden = true

        guard let path, FileManager.default.fileExists(atPath: path) else {
            playerView.player?.pause()
            playerView.player = nil
            if let item = store.selectedItem, let cover = store.coverImage(for: item) {
                imagePreview.image = cover
                imagePreview.isHidden = false
            } else {
                emptyPreviewView.subviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = (store.selectedItem != nil) }
                emptyPreviewView.isHidden = false
            }
            return
        }
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "mp3", "wav", "m4a"].contains(ext) {
            playerView.isHidden = false
            if (playerView.player?.currentItem?.asset as? AVURLAsset)?.url != url {
                playerView.player = AVPlayer(url: url)
            }
            if probedAssetPath != path {
                probedAssetPath = path
                latestProbeReport = nil
                MediaToolchainService.shared.probeMedia(at: url) { [weak self] report in
                    guard let self, self.selectedAssetPath == path, let report else { return }
                    self.latestProbeReport = report
                    self.appendProbeReportToQA(report)
                }
            } else if let report = latestProbeReport {
                appendProbeReportToQA(report)
            }
        } else if ["png", "jpg", "jpeg", "webp", "heic", "gif"].contains(ext), let img = NSImage(contentsOf: url) {
            playerView.player?.pause()
            imagePreview.image = img
            imagePreview.isHidden = false
        } else if let str = try? String(contentsOf: url, encoding: .utf8) {
            playerView.player?.pause()
            textPreview.string = String(str.prefix(20_000))
            textScroll.isHidden = false
        } else {
            emptyPreviewView.isHidden = false
        }
    }

    private func parseTimecode(_ text: String) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 { return parts[0] * 60 + parts[1] }
            if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        }
        return Double(trimmed) ?? 0
    }

    @objc private func selectAssetTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < assets.count else { return }
        selectedAssetPath = assets[sender.tag].resolvedPath
        reload()
    }

    @objc private func grabTimecodeTapped() {
        let secs = max(0, playerView.player?.currentTime().seconds ?? 0)
        let total = Int(secs.rounded())
        tcField.stringValue = String(format: "%02d:%02d", total / 60, total % 60)
    }

    @objc private func captureFrameCoverTapped() {
        guard let item = store.selectedItem else { return }
        let targetID = item.id
        if let asset = playerView.player?.currentItem?.asset as? AVURLAsset {
            let secs = max(0, playerView.player?.currentTime().seconds ?? 0.5)
            qaTextView.string = "⏳ 正在后台截取封面帧，完成后自动回填…"
            store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: asset.url, at: secs, requireSameSelection: true) { [weak self] msg in
                guard let self, self.store.selectedID == targetID else { return }
                self.qaTextView.string = msg
                self.onMutated?()
                self.reload()
            }
        } else {
            let panel = NSOpenPanel()
            panel.title = "选择本地视频截取封面或上传图片"
            panel.canChooseFiles = true
            if panel.runModal() == .OK, let url = panel.url {
                if ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) {
                    qaTextView.string = "⏳ 正在后台截取封面帧，完成后自动回填…"
                    store.extractVideoFrameAsCoverAsync(itemID: targetID, assetURL: url, at: 0.5, requireSameSelection: true) { [weak self] msg in
                        guard let self, self.store.selectedID == targetID else { return }
                        self.qaTextView.string = msg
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

    @objc private func addNoteTapped() {
        guard let item = store.selectedItem else { return }
        let msg = noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        store.addReviewNote(itemID: item.id, timecodeSeconds: parseTimecode(tcField.stringValue), category: noteCategory.titleOfSelectedItem ?? "画面", note: msg, assetPath: selectedAssetPath)
        noteField.stringValue = ""
        onMutated?()
        reload()
    }

    @objc private func seekToNoteTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.reviewNotes.count else { return }
        let note = item.reviewNotes[sender.tag]
        if let assetPath = note.assetPath, assetPath != selectedAssetPath {
            selectedAssetPath = assetPath
            showPreview(path: assetPath)
        }
        playerView.player?.seek(to: CMTime(seconds: note.timecodeSeconds, preferredTimescale: 600))
    }

    @objc private func toggleNoteTapped(_ sender: NSButton) {
        guard let item = store.selectedItem, sender.tag < item.reviewNotes.count else { return }
        store.toggleReviewNoteResolved(itemID: item.id, noteID: item.reviewNotes[sender.tag].id)
        onMutated?()
        reload()
    }

    @objc private func importAssetTapped() {
        let targetID = store.selectedID
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            qaTextView.string = "⏳ 正在后台校验哈希并导入素材「\(url.lastPathComponent)」…"
            store.importAssetAsync(at: url, forItemID: targetID) { [weak self] _ in
                guard let self, self.store.selectedID == targetID else { return }
                self.selectedAssetPath = nil
                self.onMutated?()
                self.reload()
            }
        }
    }

    @objc private func scanDirTapped() { onRequestScanDirectory?() }

    @objc private func runQATapped() {
        guard let item = store.selectedItem else { return }
        var lines = store.runAutomatedQA(contentID: item.id).lines
        if let report = latestProbeReport {
            lines.append("")
            lines.append("— ffprobe 音视频实测 —")
            lines.append(contentsOf: report.summaryLines)
        }
        qaTextView.string = lines.joined(separator: "\n")
        onMutated?()
        reload()
    }

    @objc private func auditAudioTapped() {
        guard let item = store.selectedItem else { return }
        guard let path = selectedAssetPath,
              ["mp4", "mov", "m4v", "mp3", "wav", "m4a"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) else {
            qaTextView.string = "请先在左侧选择一条关联的音频或视频素材，再运行音频/气口体检。"
            return
        }
        let assetURL = URL(fileURLWithPath: path)
        qaTextView.string = "⏳ 正在调用 ffmpeg 对「\(assetURL.lastPathComponent)」执行响度 (EBU R128) 与冷场气口检测…"
        MediaToolchainService.shared.analyzeAudioHealth(at: assetURL) { [weak self] report in
            guard let self else { return }
            guard let report else {
                self.qaTextView.string = "未能解析音频流（请确认本机已安装 ffmpeg 且文件包含有效音轨）。"
                return
            }
            self.qaTextView.string = report.summaryLines.joined(separator: "\n")
            guard !report.silenceSegments.isEmpty || !report.warnings.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = "ffmpeg 音频与气口体检完成"
            alert.informativeText = report.summaryLines.joined(separator: "\n")
            if !report.silenceSegments.isEmpty {
                alert.addButton(withTitle: "写入冷场 @时间码批注 (\(min(8, report.silenceSegments.count))处)")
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
                savePanel.title = "导出 EBU R128 (-16 LUFS) 响度均衡版本"
                let base = assetURL.deletingPathExtension().lastPathComponent
                let ext = assetURL.pathExtension
                savePanel.nameFieldStringValue = "\(base)-loudnorm.\(ext)"
                if savePanel.runModal() == .OK, let dest = savePanel.url {
                    self.qaTextView.string += "\n⏳ 正在生成 -16 LUFS 均衡版…"
                    MediaToolchainService.shared.normalizeLoudness(at: assetURL, to: dest) { [weak self] ok, msg in
                        self?.qaTextView.string += "\n\(ok ? "✅" : "❌") \(msg)"
                    }
                }
            }
        }
    }

    private func appendProbeReportToQA(_ report: MediaProbeReport) {
        let probeBlock = report.summaryLines.joined(separator: "\n")
        if qaTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            qaTextView.string = "— ffprobe 音视频实测 —\n\(probeBlock)"
        } else if !qaTextView.string.contains(report.fileName) {
            qaTextView.string += "\n\n— ffprobe 音视频实测 —\n\(probeBlock)"
        }
    }

    @objc private func passReviewTapped() {
        guard let item = store.selectedItem else { return }
        qaTextView.string = store.completeContentReview(contentID: item.id, evidence: "AppKit 原位审片确认通过")
        onMutated?()
        reload()
    }

    @objc private func requestChangesTapped() {
        guard let item = store.selectedItem else { return }
        qaTextView.string = store.recordContentReview(contentID: item.id, state: "changes_requested", evidence: "审片退回修改（存在未闭环批注）")
        onMutated?()
        reload()
    }
}

