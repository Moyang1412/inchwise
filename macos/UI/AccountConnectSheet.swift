import AppKit
import Foundation

@MainActor
final class AccountConnectSheet: NSObject, NSTextFieldDelegate {
    enum Mode: Equatable {
        case create(preselectedBrand: String?)
        case connect(AccountRecord)
        case edit(AccountRecord)
    }

    static let allTilePlatforms = ["B站", "小红书", "抖音", "视频号", "YouTube", "X", "Instagram", "TikTok"]
    static let browserOnlyPlatforms: Set<String> = ["X", "Instagram"]

    let store: WorkspaceStore
    let mode: Mode
    let sheetWindow: NSWindow
    var lookupTransport: IntegrationHTTP.Transport = IntegrationHTTP.production
    var tikHubKeyOverride: String?
    var sidecarDirectoryOverride: URL?
    var onConnected: ((AccountRecord) -> Void)?
    var onOpenSidecarLogin: ((AccountRecord) -> Void)?

    private(set) var selectedPlatform: String
    var creatingNewBrand = false
    private(set) var candidates: [FollowerCandidate] = []
    private(set) var selectedCandidateIndex = 0
    private var lookupTask: Task<Void, Never>?
    private var enrichTask: Task<Void, Never>?
    private var lookupRequestID = 0
    private var previewAvatarTask: Task<Void, Never>?
    private var previewRequestID = 0
    var isLookingUp = false
    var rebindExpanded = false

    let headerTitleLabel = NSTextField(labelWithString: "")
    let headerSubtitleLabel = PanelUI.makeCaption("", size: 12)
    let brandSection = NSStackView()
    let brandPopup = SoftPopupButton()
    let brandField = SoftTextField()
    let platformSection = NSStackView()
    var tileButtons: [String: PlatformTileButton] = [:]
    let inputSection = NSStackView()
    let inputHintLabel = PanelUI.makeCaption("", size: 12)
    let inputField = SoftTextField()
    let lookupButton: QuietButton
    let sidecarHintLabel = PanelUI.makeCaption("", size: 11)
    let sidecarButton: QuietButton
    let editFieldsSection = NSStackView()
    let displayNameField = SoftTextField()
    let urlField = SoftTextField()
    let notesField = SoftTextField()
    let enabledCheckbox = NSButton(checkboxWithTitle: "启用该账号", target: nil, action: nil)
    let toggleRebindButton: QuietButton
    let candidateRow = NSStackView()
    let candidatePopup = SoftPopupButton()
    let previewCard = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true, raised: false)
    let previewAvatarContainer = NSView()
    let previewNameLabel = NSTextField(labelWithString: "")
    let previewMetaLabel = PanelUI.makeCaption("", size: 12)
    let previewDetailLabel = PanelUI.makeCaption("", size: 11)
    let statusLabel = PanelUI.makeCaption("", size: 11)
    let cancelButton: QuietButton
    let confirmButton: AccentButton

    init(store: WorkspaceStore, mode: Mode) {
        self.store = store
        self.mode = mode
        switch mode {
        case .create(let brand):
            let used = brand.map { b in Set(store.accounts.filter { $0.brand == b }.map(\.platform)) } ?? []
            self.selectedPlatform = AccountRecord.supportedPlatforms.first { !used.contains($0) } ?? "B站"
        case .connect(let account), .edit(let account):
            self.selectedPlatform = account.platform
        }
        self.sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 590),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        self.sheetWindow.isReleasedWhenClosed = false
        self.lookupButton = QuietButton(title: "查找", target: nil, action: nil)
        self.sidecarButton = QuietButton(title: "打开视频号助手扫码…", target: nil, action: nil)
        self.toggleRebindButton = QuietButton(title: "更换绑定主页…", target: nil, action: nil)
        self.cancelButton = QuietButton(title: "取消", target: nil, action: nil)
        self.confirmButton = AccentButton(title: "确认并连接", target: nil, action: nil)
        super.init()
        buildUI()
        configureInitialState()
        refreshState()
    }

    func present(in parentWindow: NSWindow?, completion: (() -> Void)? = nil) {
        guard let parentWindow else {
            sheetWindow.makeKeyAndOrderFront(nil)
            return
        }
        parentWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.cancelTasks()
            completion?()
        }
    }

    func dismiss() {
        cancelTasks()
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            sheetWindow.close()
        }
    }

    func cancelTasks() {
        lookupTask?.cancel()
        lookupTask = nil
        enrichTask?.cancel()
        enrichTask = nil
        previewAvatarTask?.cancel()
        previewAvatarTask = nil
    }

    func setInitialPlatform(_ platform: String) {
        selectedPlatform = platform
    }

    func resetLookupState() {
        lookupTask?.cancel()
        lookupTask = nil
        enrichTask?.cancel()
        enrichTask = nil
        previewAvatarTask?.cancel()
        previewAvatarTask = nil
        lookupRequestID &+= 1
        previewRequestID &+= 1
        isLookingUp = false
        candidates = []
        selectedCandidateIndex = 0
        statusLabel.stringValue = ""
        statusLabel.isHidden = true
    }

    func duplicatePlatformGuidance(for brand: String, platform: String) -> String? {
        guard case .create = mode, !brand.isEmpty else { return nil }
        let used = Set(store.accounts.filter { $0.brand == brand }.map(\.platform))
        guard used.contains(platform) else { return nil }
        if used.count >= AccountRecord.supportedPlatforms.count {
            return "该品牌已添加所有平台，请选择其他品牌或新建品牌。"
        }
        return "该品牌已添加 \(platform)，请选择其他平台或新建品牌。"
    }

    var selectedCandidate: FollowerCandidate? {
        guard candidates.indices.contains(selectedCandidateIndex) else { return nil }
        return candidates[selectedCandidateIndex]
    }

    var currentBrandName: String {
        switch mode {
        case .connect(let account):
            return account.brand
        case .edit:
            return brandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        case .create:
            if creatingNewBrand || existingBrands.isEmpty {
                return brandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return (brandPopup.selectedItem?.representedObject as? String) ?? ""
        }
    }

    var existingBrands: [String] {
        var seen = Set<String>()
        return store.accounts.compactMap { acc in
            let brand = acc.brand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !brand.isEmpty, seen.insert(brand).inserted else { return nil }
            return brand
        }
    }

    func selectPlatform(_ platform: String) {
        guard AccountRecord.supportedPlatforms.contains(platform) else {
            statusLabel.stringValue = "该平台暂未开放。"
            statusLabel.isHidden = false
            return
        }
        if case .create = mode, !creatingNewBrand, !existingBrands.isEmpty {
            let used = Set(store.accounts.filter { $0.brand == currentBrandName }.map(\.platform))
            if used.contains(platform) { return }
        }
        resetLookupState()
        selectedPlatform = platform
        refreshState()
    }

    @objc func brandPopupChanged() {
        resetLookupState()
        let isNew = (brandPopup.selectedItem?.representedObject as? String) == "__new__"
        creatingNewBrand = isNew
        if !isNew {
            let used = Set(store.accounts.filter { $0.brand == currentBrandName }.map(\.platform))
            if used.contains(selectedPlatform),
               let nextFree = AccountRecord.supportedPlatforms.first(where: { !used.contains($0) }) {
                selectedPlatform = nextFree
            }
        }
        refreshState()
        if isNew { sheetWindow.makeFirstResponder(brandField) }
    }

    @objc func candidatePopupChanged() {
        selectedCandidateIndex = max(0, candidatePopup.indexOfSelectedItem)
        refreshPreviewCard()
        enrichSelectedCandidateIfNeeded()
    }

    @objc func toggleRebindTapped() {
        rebindExpanded.toggle()
        if !rebindExpanded {
            resetLookupState()
        }
        refreshState()
    }

    @objc func lookupTapped() {
        if let guidance = duplicatePlatformGuidance(for: currentBrandName, platform: selectedPlatform) {
            showStatus(guidance, isError: true)
            return
        }
        let query = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            showStatus("请输入主页链接、作品链接、ID 或昵称。", isError: true)
            return
        }
        lookupTask?.cancel()
        enrichTask?.cancel()
        enrichTask = nil
        lookupRequestID &+= 1
        let requestID = lookupRequestID
        isLookingUp = true
        candidates = []
        selectedCandidateIndex = 0
        showStatus("正在查找 \(selectedPlatform) 账号…", isError: false)
        refreshState()

        let platform = selectedPlatform
        let root = store.appRoot
        let transport = lookupTransport
        lookupTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let key = self.tikHubKeyOverride ?? (try? self.store.integrationCredentials.credential(for: .tikHub)) ?? ""
                let found = try await FollowerLookup.resolveInput(
                    platform: platform,
                    input: query,
                    key: key,
                    workspaceRoot: root,
                    transport: transport
                )
                guard !Task.isCancelled, self.selectedPlatform == platform, self.lookupRequestID == requestID else { return }
                self.isLookingUp = false
                self.candidates = Array(found.prefix(8))
                self.selectedCandidateIndex = 0
                if self.candidates.isEmpty {
                    self.showStatus("未找到匹配的账号，请换一个关键词或作品链接。", isError: true)
                } else {
                    self.showStatus("找到 \(self.candidates.count) 个候选账号，请核对下方名片。", isError: false)
                    self.enrichSelectedCandidateIfNeeded()
                }
                self.refreshState()
            } catch is CancellationError {
                guard !Task.isCancelled, self.selectedPlatform == platform, self.lookupRequestID == requestID else { return }
                self.isLookingUp = false
                self.refreshState()
            } catch {
                guard !Task.isCancelled, self.selectedPlatform == platform, self.lookupRequestID == requestID else { return }
                self.isLookingUp = false
                self.showStatus(error.localizedDescription, isError: true)
                self.refreshState()
            }
        }
    }

    private func enrichSelectedCandidateIfNeeded() {
        guard let candidate = selectedCandidate,
              candidate.followers == nil || candidate.avatarURL == nil,
              let key = tikHubKeyOverride ?? (try? store.integrationCredentials.credential(for: .tikHub)),
              !key.isEmpty else { return }
        let idx = selectedCandidateIndex
        let platform = selectedPlatform
        let transport = lookupTransport
        let requestID = lookupRequestID
        enrichTask?.cancel()
        enrichTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let enriched = await FollowerLookup.enrichCandidate(candidate, platform: platform, key: key, transport: transport)
            guard !Task.isCancelled,
                  self.selectedPlatform == platform,
                  self.lookupRequestID == requestID,
                  self.candidates.indices.contains(idx),
                  self.candidates[idx].id == candidate.id else { return }
            self.candidates[idx] = enriched
            self.refreshPreviewCard()
        }
    }

    @objc func sidecarTapped() {
        let brand = currentBrandName
        guard !brand.isEmpty else {
            showStatus("请先填写或选择一个品牌名称。", isError: true)
            return
        }
        guard let account = ensureLocalAccountForSidecar(brand: brand) else { return }
        _ = SidecarBridgeService.shared.ensureBrandProfile(brand: account.brand, in: sidecarDirectoryOverride)
        dismiss()
        onConnected?(account)
        onOpenSidecarLogin?(account)
    }

    private func ensureLocalAccountForSidecar(brand: String) -> AccountRecord? {
        switch mode {
        case .connect(let account), .edit(let account):
            return account
        case .create:
            if let guidance = duplicatePlatformGuidance(for: brand, platform: selectedPlatform) {
                showStatus(guidance, isError: true)
                return nil
            }
            let rawInput = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = (!rawInput.isEmpty && !rawInput.contains("://")) ? rawInput : brand
            let handleURL = Self.browserOnlyPlatforms.contains(selectedPlatform) ? normalizedSocialURL(rawInput, platform: selectedPlatform) : ""
            switch store.createAccount(brand: brand, platform: selectedPlatform, displayName: display, url: handleURL) {
            case .success(let created):
                return created
            case .failure(let err):
                showStatus(err.localizedDescription, isError: true)
                return nil
            }
        }
    }

    @objc func confirmTapped() {
        switch mode {
        case .edit(var target):
            target.brand = currentBrandName
            target.displayName = displayNameField.stringValue
            target.url = urlField.stringValue
            target.notes = notesField.stringValue
            target.enabled = (enabledCheckbox.state == .on)
            switch store.updateAccount(target) {
            case .failure(let err):
                showStatus(err.localizedDescription, isError: true)
                return
            case .success(var saved):
                if let candidate = selectedCandidate {
                    if case .success(let bound) = store.bindAccount(
                        id: saved.id,
                        platform: saved.platform,
                        remoteID: candidate.id,
                        displayName: candidate.name,
                        url: candidate.profileURL?.absoluteString ?? saved.url
                    ) {
                        saved = bound
                    }
                    if let avatarURL = candidate.avatarURL {
                        store.recordAvatar(accountID: saved.id, remoteURL: avatarURL)
                    }
                    triggerInitialRefreshIfConfigured(for: saved)
                }
                dismiss()
                onConnected?(saved)
            }

        case .connect(let account):
            if Self.browserOnlyPlatforms.contains(account.platform) {
                var updated = account
                let rawHandle = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawHandle.isEmpty {
                    updated.url = normalizedSocialURL(rawHandle, platform: account.platform)
                    if updated.displayName.isEmpty || updated.displayName == updated.brand {
                        updated.displayName = rawHandle
                    }
                }
                if case .success(let saved) = store.updateAccount(updated) {
                    dismiss()
                    onConnected?(saved)
                }
                return
            }
            guard let candidate = selectedCandidate else {
                if !inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lookupTapped()
                } else {
                    showStatus("请先粘贴链接或输入名称并查找账号。", isError: true)
                }
                return
            }
            switch store.bindAccount(
                id: account.id,
                platform: account.platform,
                remoteID: candidate.id,
                displayName: candidate.name,
                url: candidate.profileURL?.absoluteString
            ) {
            case .failure(let err):
                showStatus(err.localizedDescription, isError: true)
            case .success(let saved):
                if let avatarURL = candidate.avatarURL {
                    store.recordAvatar(accountID: saved.id, remoteURL: avatarURL)
                }
                triggerInitialRefreshIfConfigured(for: saved)
                dismiss()
                onConnected?(saved)
            }

        case .create:
            let brand = currentBrandName
            guard !brand.isEmpty else {
                showStatus("请先填写品牌名称。", isError: true)
                return
            }
            guard AccountRecord.supportedPlatforms.contains(selectedPlatform) else {
                showStatus("该平台暂未开放。", isError: true)
                return
            }
            if let guidance = duplicatePlatformGuidance(for: brand, platform: selectedPlatform) {
                showStatus(guidance, isError: true)
                return
            }
            if let candidate = selectedCandidate {
                switch store.createAccount(
                    brand: brand,
                    platform: selectedPlatform,
                    displayName: candidate.name,
                    url: candidate.profileURL?.absoluteString ?? "",
                    followerBindingID: candidate.id
                ) {
                case .failure(let err):
                    showStatus(err.localizedDescription, isError: true)
                case .success(let created):
                    if let avatarURL = candidate.avatarURL {
                        store.recordAvatar(accountID: created.id, remoteURL: avatarURL)
                    }
                    triggerInitialRefreshIfConfigured(for: created)
                    dismiss()
                    onConnected?(created)
                }
                return
            }
            let typedDisplay = displayNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let typedInput = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackName = !typedDisplay.isEmpty ? typedDisplay : (!typedInput.isEmpty && !typedInput.contains("://") ? typedInput : brand)
            let fallbackURL = Self.browserOnlyPlatforms.contains(selectedPlatform)
                ? normalizedSocialURL(typedInput, platform: selectedPlatform)
                : (typedInput.hasPrefix("https://") ? typedInput : "")
            switch store.createAccount(brand: brand, platform: selectedPlatform, displayName: fallbackName, url: fallbackURL) {
            case .failure(let err):
                showStatus(err.localizedDescription, isError: true)
            case .success(let created):
                dismiss()
                onConnected?(created)
            }
        }
    }

    @objc func cancelTapped() { dismiss() }

    private func triggerInitialRefreshIfConfigured(for account: AccountRecord) {
        guard (try? store.integrationCredentials.credential(for: .tikHub)) != nil else { return }
        let store = self.store
        let accountID = account.id
        Task { @MainActor in
            _ = await FollowerRefreshCoordinator.shared.refresh(store: store, manual: true)
            _ = await AccountWorksRefresher.run(store: store, accountIDs: [accountID])
        }
    }

    private func normalizedSocialURL(_ raw: String, platform: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") { return trimmed }
        let handle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        if platform == "X" { return "https://x.com/\(handle)" }
        if platform == "Instagram" { return "https://www.instagram.com/\(handle)/" }
        return trimmed
    }

    func showStatus(_ message: String, isError: Bool) {
        statusLabel.stringValue = message
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        statusLabel.isHidden = message.isEmpty
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === inputField, commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if !Self.browserOnlyPlatforms.contains(selectedPlatform) {
                lookupTapped()
            } else {
                confirmTapped()
            }
            return true
        }
        return false
    }

    func loadPreviewAvatar(for candidate: FollowerCandidate) {
        previewAvatarTask?.cancel()
        previewRequestID &+= 1
        let requestID = previewRequestID
        setPreviewAvatarView(BrandAvatarView(name: candidate.name, diameter: 42, platform: selectedPlatform))
        guard let url = candidate.avatarURL else { return }
        previewAvatarTask = Task { @MainActor [weak self] in
            guard let data = await RemoteImageDownloader.preview(at: url),
                  !Task.isCancelled,
                  let image = NSImage(data: data),
                  let self, self.previewRequestID == requestID else { return }
            let iv = NSImageView(image: image)
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.cornerRadius = 21
            iv.layer?.masksToBounds = true
            iv.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iv.widthAnchor.constraint(equalToConstant: 42),
                iv.heightAnchor.constraint(equalToConstant: 42),
            ])
            self.setPreviewAvatarView(iv)
        }
    }

    private func setPreviewAvatarView(_ view: NSView) {
        previewAvatarContainer.subviews.forEach { $0.removeFromSuperview() }
        PanelUI.pinFill(view, inside: previewAvatarContainer)
    }
}
