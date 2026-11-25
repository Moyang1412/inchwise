import AppKit
import UniformTypeIdentifiers

@MainActor
final class IntegrationToolsWindow: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    private let credentials: IntegrationCredentials
    private let toolPicker = SoftPopupButton(frame: .zero, pullsDown: false)
    private let voicePicker = SoftPopupButton(frame: .zero, pullsDown: false)
    private let fileLabel = NSTextField(labelWithString: "未选择文件")
    private let help = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let credentialLabel = NSTextField(labelWithString: "")
    private let input = NSTextView()
    private let output = NSTextView()
    private let inputHint = NSTextField(labelWithString: "")
    private var fileRow: NSStackView!
    private var inputBox: ThemedLayerView!
    private var inputScroll: NSScrollView!
    private var outputBox: ThemedLayerView!
    private var runButton: NSButton!
    private var cancelButton: NSButton!
    private var copyButton: NSButton!
    private var saveButton: NSButton!
    private var richLayout: NSButton!
    private let spinner = NSProgressIndicator()

    private var file: URL?
    private var result: IntegrationResult?
    private var task: Task<Void, Never>?
    private var activeRequest: UUID?
    private var activityID: UUID?
    private var tool: IntegrationTool { IntegrationTool.allCases[max(0, toolPicker.indexOfSelectedItem)] }
    private var text: String { input.string.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(credentials: IntegrationCredentials) {
        self.credentials = credentials
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 810, height: 625),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "AI 与数据工具"
        panel.minSize = NSSize(width: 630, height: 550)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        buildContent(in: panel)
        switchTool()
        panel.center()
    }

    required init?(coder: NSCoder) { nil }

    func present(_ initial: IntegrationTool? = nil) {
        if let initial { selectTool(initial) }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        refreshCredential()
    }

    func selectTool(_ initial: IntegrationTool) {
        guard activeRequest == nil, initial != tool else { return }
        toolPicker.selectItem(withTitle: initial.rawValue)
        switchTool()
    }

    func windowWillClose(_ notification: Notification) {
        cancelRequest()
    }

    func textDidChange(_ notification: Notification) { reloadControls() }

    private func buildContent(in window: NSWindow) {
        let content = ThemedPaneBackgroundView(frame: .zero)
        window.contentView = content
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ThemeTokens.Spacing.sm
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: ThemeTokens.Spacing.lg),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -ThemeTokens.Spacing.lg),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: ThemeTokens.Spacing.xl),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -ThemeTokens.Spacing.xl),
        ])
        func fullWidth(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let disclosure = NSTextField(wrappingLabelWithString: "点击运行才向所选服务发送输入，可能产生 API 费用。结果先预览，不会自动写入工作区。")
        styleSecondary(disclosure)
        fullWidth(disclosure)

        toolPicker.addItems(withTitles: IntegrationTool.allCases.map(\.rawValue))
        toolPicker.target = self
        toolPicker.action = #selector(switchTool)
        toolPicker.setAccessibilityLabel("选择工具")
        toolPicker.setContentHuggingPriority(.required, for: .horizontal)
        toolPicker.setContentCompressionResistancePriority(.required, for: .horizontal)
        voicePicker.addItems(withTitles: DeepSeekClient.Voice.allCases.map(\.title))
        voicePicker.setAccessibilityLabel("配音音色")
        voicePicker.setContentHuggingPriority(.required, for: .horizontal)
        voicePicker.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        richLayout = NSButton(checkboxWithTitle: "读取图表与版面", target: nil, action: nil)
        richLayout.setContentHuggingPriority(.required, for: .horizontal)
        richLayout.setContentCompressionResistancePriority(.required, for: .horizontal)
        let settings = PanelUI.makeInlineButton("服务设置…", target: self, action: #selector(showSettings))
        settings.setContentHuggingPriority(.required, for: .horizontal)
        settings.setContentCompressionResistancePriority(.required, for: .horizontal)
        credentialLabel.setContentHuggingPriority(.required, for: .horizontal)
        credentialLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        fullWidth(row([toolPicker, voicePicker, richLayout, topSpacer, credentialLabel, settings]))
        styleSecondary(help)
        styleSecondary(credentialLabel)
        fullWidth(help)

        let fileButton = PanelUI.makeActionButton("选择文件…", target: self, action: #selector(chooseFile))
        styleSecondary(fileLabel)
        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileRow = row([fileButton, fileLabel])
        fullWidth(fileRow)

        styleSecondary(inputHint)
        fullWidth(inputHint)
        input.delegate = self
        input.setAccessibilityLabel("工具输入")
        inputScroll = scroll(for: input, editable: true)
        inputBox = paperFrame(around: inputScroll, minHeight: 86, fixedHeight: true)
        fullWidth(inputBox)

        runButton = PanelUI.makeActionButton("运行", target: self, action: #selector(runTool), prominent: true)
        runButton.keyEquivalent = "\r"
        runButton.keyEquivalentModifierMask = [.command]
        cancelButton = PanelUI.makeActionButton("取消请求", target: self, action: #selector(cancelRequest))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.widthAnchor.constraint(equalToConstant: 18).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 18).isActive = true
        status.lineBreakMode = .byTruncatingTail
        status.maximumNumberOfLines = 1
        status.setAccessibilityLabel("运行状态")
        styleSecondary(status)
        fullWidth(row([runButton, cancelButton, spinner, status]))

        let resultRule = StatusSketchDivider(strong: false)
        fullWidth(resultRule)
        let resultHeading = PanelUI.makeSectionTitle("结果预览")
        fullWidth(resultHeading)
        output.setAccessibilityLabel("结果预览")
        let outputScroll = scroll(for: output, editable: false)
        outputScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        outputBox = paperFrame(around: outputScroll, minHeight: 105, fixedHeight: false)
        outputBox.setContentHuggingPriority(.defaultLow, for: .vertical)
        fullWidth(outputBox)

        copyButton = PanelUI.makeInlineButton("复制文本", target: self, action: #selector(copyResult))
        saveButton = PanelUI.makeActionButton("存为文本…", target: self, action: #selector(saveResult))
        let bottomSpacer = NSView()
        bottomSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        bottomSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        fullWidth(row([bottomSpacer, copyButton, saveButton]))
    }

    private func paperFrame(around scrollView: NSScrollView, minHeight: CGFloat, fixedHeight: Bool) -> ThemedLayerView {
        let box = ThemedLayerView()
        box.dynamicBackgroundProvider = { SketchStyle.cardPaper }
        box.dynamicBorderProvider = { SketchStyle.inkBorder }
        box.borderWidthValue = 1
        box.cornerRadiusValue = ThemeTokens.Radius.md
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(scrollView)
        var constraints = [
            scrollView.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
            scrollView.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 1),
            scrollView.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -1),
            scrollView.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        ]
        constraints.append(fixedHeight ? box.heightAnchor.constraint(equalToConstant: minHeight)
                           : box.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight))
        NSLayoutConstraint.activate(constraints)
        return box
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.detachesHiddenViews = true
        return stack
    }

    private func scroll(for textView: NSTextView, editable: Bool) -> NSScrollView {
        let scroll = ThemedScrollView(frame: .zero)
        PanelUI.configureScrollView(scroll)
        scroll.drawsBackground = false
        textView.frame = scroll.contentView.bounds
        textView.font = ThemeTokens.Typography.body
        textView.textColor = .labelColor
        textView.insertionPointColor = SketchStyle.ink
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isEditable = editable
        textView.allowsUndo = editable
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 8, height: 7)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        scroll.documentView = textView
        return scroll
    }

    private func styleSecondary(_ label: NSTextField) {
        label.textColor = .secondaryLabelColor
        label.font = ThemeTokens.Typography.secondary
    }

    @objc private func switchTool() {
        file = nil
        fileLabel.stringValue = "未选择文件"
        fileLabel.toolTip = nil
        input.string = ""
        inputHint.stringValue = tool.placeholder
        help.stringValue = tool.hint
        fileRow.isHidden = !tool.needsFile
        inputBox.isHidden = !tool.needsText
        inputHint.isHidden = !tool.needsText
        voicePicker.isHidden = tool != .narration
        richLayout.isHidden = tool != .documentQuestion
        updateStatus("")
        setResult(nil)
        refreshCredential()
    }

    private func refreshCredential() {
        credentialLabel.stringValue = credentials.source(for: tool.provider)
    }

    @objc func showSettings() {
        if let window { IntegrationSettings.present(over: window, credentials: credentials) { [weak self] in self?.refreshCredential() } }
    }

    @objc private func chooseFile() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        switch tool {
        case .transcription: panel.allowedContentTypes = [.audio, .movie, .video]
        case .imageResearch: panel.allowedContentTypes = DeepSeekClient.imageTypes.keys.compactMap { UTType(filenameExtension: $0) }
        case .ocr: panel.allowedContentTypes = DeepSeekClient.ocrExtensions.compactMap { UTType(filenameExtension: $0) }
        case .documentQuestion: panel.allowedContentTypes = (DeepSeekClient.ocrExtensions + DeepSeekClient.textExtensions).compactMap { UTType(filenameExtension: $0) }
        default: return
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.file = url
            self.fileLabel.stringValue = url.lastPathComponent
            self.fileLabel.toolTip = url.path
            self.reloadControls()
        }
    }

    @objc private func runTool() {
        guard activeRequest == nil, window?.attachedSheet == nil, runButton.isEnabled else { return }
        let selectedTool = tool
        let key: String
        do { key = try credentials.credential(for: selectedTool.provider) }
        catch { showError(error); return }
        let selectedFile = file
        let selectedText = text
        let layout = richLayout.state == .on
        let voice = DeepSeekClient.Voice.allCases[max(0, voicePicker.indexOfSelectedItem)]
        let id = UUID()
        activeRequest = id
        activityID = PanelActivity.begin(selectedTool.provider.rawValue) { [weak self] in self?.cancelRequest() }
        setResult(nil, placeholder: selectedTool == .transcription ? "正在本机提取音轨…" : "正在等待 \(selectedTool.provider.rawValue) 返回结果…")
        updateStatus("运行中 · \(selectedTool.provider.rawValue)")
        task = Task { [weak self] in
            do {
                let result = try await IntegrationToolRunner.run(selectedTool, input: selectedText, file: selectedFile, key: key,
                                                                 voice: voice, richLayout: layout) { [weak self] index, total in
                    await self?.showProgress(index, of: total, request: id)
                }
                guard let self, self.finish(id) else { return }
                self.setResult(result)
                self.updateStatus(result.partial ? "部分结果 · 请查看提示" : (result.hasNoResults ? "没有结果" : "完成 · 尚未保存"))
            } catch {
                guard let self, self.finish(id) else { return }
                if error is CancellationError { self.setResult(nil, placeholder: "已取消等待。已提交的请求可能仍被服务处理或计费。") }
                else { self.showError(error) }
            }
        }
    }

    private func showProgress(_ index: Int, of total: Int, request: UUID) {
        guard activeRequest == request else { return }
        updateStatus("正在转写第 \(index) / \(total) 段")
        if let activityID { PanelActivity.update(activityID, progress: "\(index) / \(total) 段") }
    }

    @objc private func cancelRequest() {
        guard activeRequest != nil else { return }
        task?.cancel()
        if let activeRequest { _ = finish(activeRequest) }
        setResult(nil, placeholder: "已取消等待。已提交的请求可能仍被服务处理或计费。")
        updateStatus("已取消")
    }

    private func finish(_ request: UUID) -> Bool {
        guard activeRequest == request else { return false }
        if let activityID { PanelActivity.end(activityID) }
        activityID = nil
        activeRequest = nil
        task = nil
        return true
    }

    private func setResult(_ value: IntegrationResult?, placeholder: String = "运行后，结果会显示在这里。") {
        result = value
        output.string = value?.text ?? placeholder
        output.scrollRangeToVisible(NSRange(location: 0, length: 0))
        reloadControls()
    }

    private func updateStatus(_ message: String, isError: Bool = false) {
        status.stringValue = message
        status.toolTip = message.isEmpty ? nil : message
        status.textColor = isError ? .systemRed : SketchStyle.inkMuted
    }

    private func showError(_ error: Error) {
        setResult(nil, placeholder: error.localizedDescription)
        updateStatus("未完成", isError: true)
    }

    private func reloadControls() {
        let busy = activeRequest != nil
        toolPicker.isEnabled = !busy
        voicePicker.isEnabled = !busy
        richLayout.isEnabled = !busy
        input.isEditable = !busy
        fileRow.arrangedSubviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = !busy }
        runButton.isEnabled = !busy && (!tool.needsFile || file != nil) && (!tool.needsText || !text.isEmpty)
        cancelButton.isEnabled = busy
        copyButton.isEnabled = !busy && result?.audio == nil && result?.hasNoResults == false
        saveButton.isEnabled = !busy && result?.hasNoResults == false
        saveButton.title = result?.audio != nil ? "导出 WAV…" : "存为文本…"
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    @objc private func copyResult() {
        guard let result, result.audio == nil, !result.hasNoResults else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.text, forType: .string)
        updateStatus("已复制")
    }

    @objc private func saveResult() {
        guard let result, !result.hasNoResults, let window, window.attachedSheet == nil else { return }
        if let audio = result.audio {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(result.title).wav"
            panel.allowedContentTypes = [.wav]
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try audio.write(to: url, options: .atomic)
                    self?.updateStatus("已导出 WAV：\(url.lastPathComponent)")
                } catch { self?.updateStatus("导出失败：\(error.localizedDescription)", isError: true) }
            }
        } else if result.partial {
            let alert = NSAlert()
            alert.messageText = "保存这份不完整的结果？"
            alert.informativeText = "文件开头会注明结果不完整。"
            alert.addButton(withTitle: "保存部分结果")
            alert.addButton(withTitle: "取消")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.store(result) }
            }
        } else {
            store(result)
        }
    }

    /// A text result saved as Markdown: its title, where it came from, then the text.
    private func store(_ result: IntegrationResult) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(result.title).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            var lines = ["# \(result.title)", ""]
            if let source = result.sourceURL { lines += ["来源：\(source.absoluteString)", ""] }
            if result.partial { lines += ["> 结果不完整。", ""] }
            do {
                try (lines.joined(separator: "\n") + result.text + "\n").write(to: url, atomically: true, encoding: .utf8)
                self?.updateStatus("已存为 \(url.lastPathComponent)")
            } catch { self?.updateStatus("保存失败：\(error.localizedDescription)", isError: true) }
        }
    }
}
