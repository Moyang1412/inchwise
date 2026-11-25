import AppKit
import Foundation

@MainActor
final class BenchmarkAccountAddSheet: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let platforms = ["自动识别平台", "抖音", "TikTok", "B站", "小红书", "YouTube"]

    let store: WorkspaceStore
    let sheetWindow: NSWindow

    var lookupTransport: IntegrationHTTP.Transport = IntegrationHTTP.production
    var tikHubKeyOverride: String?
    var onAdded: ((BenchmarkAccount) -> Void)?

    private(set) var resolveTask: Task<Void, Never>?
    private var resolveGeneration = 0
    private(set) var isResolving = false

    let headerTitleLabel = NSTextField(labelWithString: "添加对标博主")
    let headerSubtitleLabel = PanelUI.makeCaption(
        "粘贴抖音、TikTok、B站、小红书或 YouTube 主页链接，或直接填 B站 UID、TikTok 或 YouTube 的 @handle；添加后会立即拉取粉丝与近期作品（2 次 TikHub 额度，短链或用户名解析另计 1 次）。",
        size: 12
    )
    let platformPopup = SoftPopupButton()
    let detectedPlatformLabel = PanelUI.makeInlineCaption("", size: 11.5, horizontalCompression: .defaultLow)
    let inputField = SoftTextField()
    let hintLabel = PanelUI.makeCaption("", size: 11)
    let spinner = NSProgressIndicator()
    let statusLabel = PanelUI.makeCaption("", size: 11)
    let cancelButton: QuietButton
    let confirmButton: AccentButton

    init(store: WorkspaceStore) {
        self.store = store
        self.sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 350),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        self.sheetWindow.isReleasedWhenClosed = false
        self.cancelButton = QuietButton(title: "取消", target: nil, action: nil)
        self.confirmButton = AccentButton(title: "添加", target: nil, action: nil)
        super.init()
        buildUI()
        refreshPlatformGuidance()
    }

    func present(in parentWindow: NSWindow?, completion: (() -> Void)? = nil) {
        guard let parentWindow else {
            sheetWindow.makeKeyAndOrderFront(nil)
            sheetWindow.makeFirstResponder(inputField)
            return
        }
        parentWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.cancelResolving()
            completion?()
        }
        sheetWindow.makeFirstResponder(inputField)
    }

    func dismiss() {
        cancelResolving()
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            sheetWindow.close()
        }
    }

    func cancelResolving() {
        resolveGeneration &+= 1
        resolveTask?.cancel()
        resolveTask = nil
        isResolving = false
        refreshControls()
    }

    func awaitPendingResolutionForTest() async {
        await resolveTask?.value
    }

    var selectedExplicitPlatform: String? {
        platformPopup.indexOfSelectedItem > 0 ? platformPopup.titleOfSelectedItem : nil
    }

    var detectedPlatform: String? {
        let text = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return BenchmarkWorkspaceView.inferBloggerPlatform(from: text)
    }

    private func buildUI() {
        let root = ThemedPaneBackgroundView()
        sheetWindow.delegate = self
        sheetWindow.contentView = root
        sheetWindow.title = "添加对标博主"
        sheetWindow.minSize = NSSize(width: 480, height: 320)

        headerTitleLabel.font = ThemeTokens.Typography.pageTitle
        headerTitleLabel.textColor = .labelColor
        headerSubtitleLabel.maximumNumberOfLines = 3

        platformPopup.addItems(withTitles: Self.platforms)
        platformPopup.target = self
        platformPopup.action = #selector(platformPopupChanged)
        platformPopup.setAccessibilityLabel("选择对标平台")
        platformPopup.setContentHuggingPriority(.required, for: .horizontal)
        platformPopup.setContentCompressionResistancePriority(.required, for: .horizontal)

        detectedPlatformLabel.textColor = SketchStyle.inkMuted
        let platformRow = NSStackView(views: [platformPopup, detectedPlatformLabel, NSView()])
        platformRow.orientation = .horizontal
        platformRow.alignment = .centerY
        platformRow.spacing = 10

        inputField.delegate = self
        inputField.setAccessibilityLabel("博主主页链接或账号")
        sheetWindow.initialFirstResponder = inputField

        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.maximumNumberOfLines = 2

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.widthAnchor.constraint(equalToConstant: 16).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 16).isActive = true

        statusLabel.maximumNumberOfLines = 2
        statusLabel.isHidden = true

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.identifier = NSUserInterfaceItemIdentifier("benchmark-add-sheet.cancel")

        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)
        confirmButton.keyEquivalent = "\r"
        confirmButton.identifier = NSUserInterfaceItemIdentifier("benchmark-add-sheet.confirm")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [spinner, statusLabel, spacer, cancelButton, confirmButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.detachesHiddenViews = true

        let platformBox = PanelUI.makeFormField(label: "平台", control: platformRow)
        let inputBox = PanelUI.makeFormField(label: "主页链接或账号", control: inputField)
        platformRow.widthAnchor.constraint(equalTo: platformBox.widthAnchor).isActive = true
        inputField.widthAnchor.constraint(equalTo: inputBox.widthAnchor).isActive = true

        let body = NSStackView(views: [headerTitleLabel, headerSubtitleLabel, platformBox, inputBox, hintLabel, footer])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 12
        body.detachesHiddenViews = true
        for row in [headerSubtitleLabel, platformBox, inputBox, hintLabel, footer] {
            row.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        PanelUI.pin(body, inside: root, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
    }

    func windowWillClose(_ notification: Notification) {
        cancelResolving()
    }

    @objc func platformPopupChanged() {
        clearErrorIfNeeded()
        refreshPlatformGuidance()
    }

    func controlTextDidChange(_ obj: Notification) {
        clearErrorIfNeeded()
        refreshPlatformGuidance()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === inputField, commandSelector == #selector(NSResponder.insertNewline(_:)) {
            confirmTapped()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTapped()
            return true
        }
        return false
    }

    @objc func cancelTapped() {
        dismiss()
    }

    @objc func confirmTapped() {
        guard !isResolving else { return }
        let text = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showStatus("请输入博主主页链接、B站 UID 或 @handle。", isError: true)
            return
        }
        guard let platform = selectedExplicitPlatform ?? BenchmarkWorkspaceView.inferBloggerPlatform(from: text) else {
            if text.hasPrefix("@") {
                showStatus("输入 @handle 时请在上方选择 TikTok 或 YouTube。", isError: true)
            } else {
                showStatus("没识别出平台，请在上方下拉框选择平台或粘贴完整主页链接。", isError: true)
            }
            return
        }
        guard store.benchmarkAccounts().count < BenchmarkAccount.limit else {
            showStatus("对标账号最多 \(BenchmarkAccount.limit) 个。", isError: true)
            return
        }

        if let binding = BenchmarkAccount.parse(text, platform: platform) {
            finishAdding(platform: platform, binding: binding, name: "", input: text)
            return
        }

        isResolving = true
        refreshControls()
        showStatus("正在识别 \(platform) 账号…", isError: false)
        resolveGeneration &+= 1
        let generation = resolveGeneration
        let store = self.store
        let keyOverride = self.tikHubKeyOverride
        let transport = self.lookupTransport
        resolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolved = try await BenchmarkRefresher.resolve(
                    text,
                    platform: platform,
                    store: store,
                    keyOverride: keyOverride,
                    transport: transport
                )
                guard !Task.isCancelled, self.resolveGeneration == generation else { return }
                self.isResolving = false
                self.refreshControls()
                self.finishAdding(platform: platform, binding: resolved.id, name: resolved.name, input: text)
            } catch is CancellationError {
                guard self.resolveGeneration == generation else { return }
                self.isResolving = false
                self.refreshControls()
            } catch {
                guard self.resolveGeneration == generation else { return }
                self.isResolving = false
                self.refreshControls()
                self.showStatus(error.localizedDescription, isError: true)
            }
        }
    }

    private func finishAdding(platform: String, binding: String, name: String, input: String) {
        if store.accounts.contains(where: {
            PanelUI.displayPlatformName($0.platform) == platform
                && FollowerRefreshCoordinator.binding(for: $0, in: store) == binding
        }) {
            showStatus("这是你自己的账号，不用加成对标。", isError: true)
            return
        }
        if let existing = store.benchmarkAccounts(platform: platform).first(where: { $0.binding == binding }) {
            showStatus("已添加过「\(existing.name)」。", isError: true)
            return
        }
        guard store.benchmarkAccounts().count < BenchmarkAccount.limit else {
            showStatus("对标账号最多 \(BenchmarkAccount.limit) 个。", isError: true)
            return
        }
        do {
            let url = input.hasPrefix("http") ? input : nil
            let account = try store.addBenchmark(platform: platform, binding: binding, name: name, url: url)
            dismiss()
            onAdded?(account)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func refreshPlatformGuidance() {
        let explicit = selectedExplicitPlatform
        let inferred = detectedPlatform
        let text = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        if let explicit {
            detectedPlatformLabel.stringValue = "已选择：\(explicit)"
        } else if let inferred {
            detectedPlatformLabel.stringValue = "已识别：\(inferred)"
        } else if text.hasPrefix("@") {
            detectedPlatformLabel.stringValue = "请在左侧选择 TikTok 或 YouTube"
        } else {
            detectedPlatformLabel.stringValue = "粘贴链接后自动识别"
        }

        let effective = explicit ?? inferred
        switch effective {
        case "B站":
            inputField.placeholderString = "https://space.bilibili.com/数字 或纯数字 UID"
            hintLabel.stringValue = "支持 space.bilibili.com 主页链接或纯数字 UID（不消耗额外解析额度）。"
        case "抖音":
            inputField.placeholderString = "https://www.douyin.com/user/… 或分享短链"
            hintLabel.stringValue = "支持抖音主页链接、v.douyin.com 短链或 MS4 开头的 sec_uid。"
        case "TikTok":
            inputField.placeholderString = "https://www.tiktok.com/@handle 或 @handle"
            hintLabel.stringValue = "支持 tiktok.com/@handle 主页链、短链或直接输入 @handle。"
        case "小红书":
            inputField.placeholderString = "https://www.xiaohongshu.com/user/profile/… 或 xhslink"
            hintLabel.stringValue = "支持小红书主页链接、xhslink 短链或 24 位 user_id。"
        case "YouTube":
            inputField.placeholderString = "https://www.youtube.com/@handle 或直接输入 @handle"
            hintLabel.stringValue = "支持 https://www.youtube.com/@handle 、https://www.youtube.com/channel/UC… 主页链接或直接输入 @handle。"
        default:
            inputField.placeholderString = "https://space.bilibili.com/… 或主页分享链接"
            hintLabel.stringValue = "只填 @handle 时，请在上方下拉框选择 TikTok 或 YouTube。"
        }
    }

    private func refreshControls() {
        platformPopup.isEnabled = !isResolving
        inputField.isEnabled = !isResolving
        confirmButton.isEnabled = !isResolving
        confirmButton.title = isResolving ? "识别中…" : "添加"
        if isResolving { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func clearErrorIfNeeded() {
        if !statusLabel.isHidden && statusLabel.textColor == .systemRed {
            statusLabel.stringValue = ""
            statusLabel.isHidden = true
        }
    }

    func showStatus(_ message: String, isError: Bool) {
        statusLabel.stringValue = message
        statusLabel.textColor = isError ? .systemRed : SketchStyle.inkMuted
        statusLabel.isHidden = message.isEmpty
    }
}
