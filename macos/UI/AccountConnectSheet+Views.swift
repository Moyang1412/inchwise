import AppKit
import Foundation

final class PlatformTileButton: NSView {
    let platform: String
    private let card = PanelUI.makeCard(radius: ThemeTokens.Radius.md, filled: true)
    private let logoView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subLabel = PanelUI.makeInlineCaption("", size: 10)
    var isSelectedCard: Bool = false {
        didSet { card.isSelectedCard = isSelectedCard }
    }
    var isEnabledTile = true {
        didSet {
            alphaValue = isEnabledTile ? 1.0 : 0.48
            card.onActivate = isEnabledTile ? activateHandler : nil
        }
    }
    var activateHandler: (() -> Void)? {
        didSet { card.onActivate = isEnabledTile ? activateHandler : nil }
    }

    init(platform: String) {
        self.platform = platform
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        identifier = NSUserInterfaceItemIdentifier("connect-sheet.tile.\(platform)")
        PanelUI.pinFill(card, inside: self)
        logoView.image = PlatformLogo.image(for: platform, size: 22)
        logoView.imageScaling = .scaleProportionallyDown
        logoView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            logoView.widthAnchor.constraint(equalToConstant: 22),
            logoView.heightAnchor.constraint(equalToConstant: 22),
        ])
        titleLabel.stringValue = PanelUI.displayPlatformName(platform)
        titleLabel.font = ThemeTokens.Typography.listTitle
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        subLabel.alignment = .center

        let col = NSStackView(views: [logoView, titleLabel, subLabel])
        col.orientation = .vertical
        col.alignment = .centerX
        col.spacing = 3
        col.detachesHiddenViews = true
        PanelUI.pin(col, inside: card, insets: NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateSubtitle(_ text: String?) {
        subLabel.stringValue = text ?? ""
        subLabel.isHidden = (text ?? "").isEmpty
    }
}

extension AccountConnectSheet {
    func buildUI() {
        let root = ThemedPaneBackgroundView()
        sheetWindow.contentView = root
        sheetWindow.minSize = NSSize(width: 580, height: 520)

        headerTitleLabel.font = ThemeTokens.Typography.pageTitle
        headerTitleLabel.textColor = .labelColor
        headerSubtitleLabel.maximumNumberOfLines = 2

        brandPopup.target = self
        brandPopup.action = #selector(brandPopupChanged)
        brandField.placeholderString = "输入品牌或创作者名称（如 墨点实验室）"

        brandSection.orientation = .vertical
        brandSection.alignment = .leading
        brandSection.spacing = 6
        brandSection.detachesHiddenViews = true
        let brandHeading = sectionHeading("1. 归属账号（品牌）")
        let brandRow = NSStackView(views: [brandPopup, brandField])
        brandRow.orientation = .horizontal
        brandRow.alignment = .centerY
        brandRow.spacing = 8
        brandPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        brandSection.addArrangedSubview(brandHeading)
        brandSection.addArrangedSubview(brandRow)
        brandRow.widthAnchor.constraint(equalTo: brandSection.widthAnchor).isActive = true

        platformSection.orientation = .vertical
        platformSection.alignment = .leading
        platformSection.spacing = 6
        platformSection.addArrangedSubview(sectionHeading("2. 选择平台"))
        let gridRows = NSStackView()
        gridRows.orientation = .vertical
        gridRows.alignment = .leading
        gridRows.spacing = 8
        for rowIndex in 0..<2 {
            let start = rowIndex * 4
            let slice = Self.allTilePlatforms[start..<min(start + 4, Self.allTilePlatforms.count)]
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for platform in slice {
                let tile = PlatformTileButton(platform: platform)
                tile.activateHandler = { [weak self] in self?.selectPlatform(platform) }
                tileButtons[platform] = tile
                row.addArrangedSubview(tile)
            }
            gridRows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: gridRows.widthAnchor).isActive = true
        }
        platformSection.addArrangedSubview(gridRows)
        gridRows.widthAnchor.constraint(equalTo: platformSection.widthAnchor).isActive = true

        inputField.delegate = self
        lookupButton.target = self
        lookupButton.action = #selector(lookupTapped)
        sidecarButton.target = self
        sidecarButton.action = #selector(sidecarTapped)
        toggleRebindButton.target = self
        toggleRebindButton.action = #selector(toggleRebindTapped)
        candidatePopup.target = self
        candidatePopup.action = #selector(candidatePopupChanged)

        let lookupRow = NSStackView(views: [inputField, lookupButton])
        lookupRow.orientation = .horizontal
        lookupRow.alignment = .centerY
        lookupRow.spacing = 8
        lookupButton.setContentHuggingPriority(.required, for: .horizontal)

        let sidecarRow = NSStackView(views: [sidecarHintLabel, NSView(), sidecarButton])
        sidecarRow.orientation = .horizontal
        sidecarRow.alignment = .centerY
        sidecarRow.spacing = 8
        sidecarButton.setContentHuggingPriority(.required, for: .horizontal)

        candidateRow.orientation = .horizontal
        candidateRow.alignment = .centerY
        candidateRow.spacing = 8
        candidateRow.addArrangedSubview(PanelUI.makeCaption("切换候选：", size: 11))
        candidateRow.addArrangedSubview(candidatePopup)
        candidateRow.isHidden = true

        buildPreviewCard()
        buildEditFieldsSection()

        inputSection.orientation = .vertical
        inputSection.alignment = .leading
        inputSection.spacing = 8
        inputSection.detachesHiddenViews = true
        inputSection.addArrangedSubview(sectionHeading("3. 识别并预览主页"))
        inputSection.addArrangedSubview(inputHintLabel)
        inputSection.addArrangedSubview(lookupRow)
        inputSection.addArrangedSubview(sidecarRow)
        inputSection.addArrangedSubview(candidateRow)
        inputSection.addArrangedSubview(previewCard)
        for fullWidth in [inputHintLabel, lookupRow, sidecarRow, candidateRow, previewCard] {
            fullWidth.widthAnchor.constraint(equalTo: inputSection.widthAnchor).isActive = true
        }

        statusLabel.maximumNumberOfLines = 2
        statusLabel.isHidden = true

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)

        let footer = NSStackView(views: [statusLabel, NSView(), cancelButton, confirmButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8

        let body = NSStackView(views: [
            headerTitleLabel, headerSubtitleLabel, brandSection, platformSection,
            editFieldsSection, inputSection, footer,
        ])
        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 12
        body.detachesHiddenViews = true
        for view in [headerSubtitleLabel, brandSection, platformSection, editFieldsSection, inputSection, footer] {
            view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        PanelUI.pin(body, inside: root, insets: NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20))
    }

    private func buildPreviewCard() {
        previewAvatarContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            previewAvatarContainer.widthAnchor.constraint(equalToConstant: 42),
            previewAvatarContainer.heightAnchor.constraint(equalToConstant: 42),
        ])
        previewNameLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        previewNameLabel.textColor = .labelColor
        previewNameLabel.lineBreakMode = .byTruncatingTail
        previewMetaLabel.maximumNumberOfLines = 1
        previewDetailLabel.maximumNumberOfLines = 1

        let textCol = NSStackView(views: [previewNameLabel, previewMetaLabel, previewDetailLabel])
        textCol.orientation = .vertical
        textCol.alignment = .leading
        textCol.spacing = 2
        let row = NSStackView(views: [previewAvatarContainer, textCol, NSView()])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        PanelUI.pin(row, inside: previewCard, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        previewCard.isHidden = true
    }

    private func buildEditFieldsSection() {
        displayNameField.placeholderString = "主页显示名"
        urlField.placeholderString = "主页链接（可选）"
        notesField.placeholderString = "备注（可选）"
        let row1 = NSStackView(views: [
            PanelUI.makeFormField(label: "主页显示名", control: displayNameField),
            PanelUI.makeFormField(label: "主页链接", control: urlField),
        ])
        row1.distribution = .fillEqually
        row1.spacing = 10
        let row2 = NSStackView(views: [notesField, enabledCheckbox, toggleRebindButton])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 10

        editFieldsSection.orientation = .vertical
        editFieldsSection.alignment = .leading
        editFieldsSection.spacing = 8
        editFieldsSection.addArrangedSubview(row1)
        editFieldsSection.addArrangedSubview(row2)
        row1.widthAnchor.constraint(equalTo: editFieldsSection.widthAnchor).isActive = true
        row2.widthAnchor.constraint(equalTo: editFieldsSection.widthAnchor).isActive = true
        editFieldsSection.isHidden = true
    }

    private func sectionHeading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = ThemeTokens.Typography.listTitle
        label.textColor = .labelColor
        return label
    }

    private func firstUnusedPlatform(for brand: String) -> String? {
        let used = Set(store.accounts.filter { $0.brand == brand }.map(\.platform))
        return AccountRecord.supportedPlatforms.first { !used.contains($0) }
    }

    func configureInitialState() {
        brandPopup.removeAllItems()
        for brand in existingBrands {
            brandPopup.addItem(withTitle: brand)
            brandPopup.lastItem?.representedObject = brand
        }
        brandPopup.addItem(withTitle: "＋ 新建品牌…")
        brandPopup.lastItem?.representedObject = "__new__"

        switch mode {
        case .create(let preselected):
            if let preselected, let idx = existingBrands.firstIndex(of: preselected) {
                brandPopup.selectItem(at: idx)
                creatingNewBrand = false
                if let free = firstUnusedPlatform(for: preselected) {
                    setInitialPlatform(free)
                }
            } else if let preselected {
                let newIdx = brandPopup.indexOfItem(withRepresentedObject: "__new__")
                if newIdx >= 0 { brandPopup.selectItem(at: newIdx) }
                creatingNewBrand = true
                brandField.stringValue = preselected
                setInitialPlatform(AccountRecord.supportedPlatforms.first ?? "B站")
            } else if existingBrands.isEmpty {
                creatingNewBrand = true
                setInitialPlatform(AccountRecord.supportedPlatforms.first ?? "B站")
            } else if let free = firstUnusedPlatform(for: existingBrands[0]) {
                brandPopup.selectItem(at: 0)
                creatingNewBrand = false
                setInitialPlatform(free)
            } else if let (idx, free) = existingBrands.enumerated().lazy.compactMap({ i, b in
                firstUnusedPlatform(for: b).map { (i, $0) }
            }).first {
                brandPopup.selectItem(at: idx)
                creatingNewBrand = false
                setInitialPlatform(free)
            } else {
                let newIdx = brandPopup.indexOfItem(withRepresentedObject: "__new__")
                if newIdx >= 0 { brandPopup.selectItem(at: newIdx) }
                creatingNewBrand = true
                setInitialPlatform(AccountRecord.supportedPlatforms.first ?? "B站")
            }
        case .connect(let account):
            brandField.stringValue = account.brand
            inputField.stringValue = account.url.isEmpty ? account.displayName : account.url
        case .edit(let account):
            brandField.stringValue = account.brand
            displayNameField.stringValue = account.displayName
            urlField.stringValue = account.url
            notesField.stringValue = account.notes
            enabledCheckbox.state = account.enabled ? .on : .off
            inputField.stringValue = account.url.isEmpty ? account.displayName : account.url
        }
    }

    func refreshState() {
        let isEdit: Bool
        let isConnect: Bool
        switch mode {
        case .create(let brand):
            isEdit = false; isConnect = false
            headerTitleLabel.stringValue = brand.map { "给「\($0)」添加平台" } ?? "新增账号"
            headerSubtitleLabel.stringValue = "选好品牌和平台后，可直接粘贴任意一条作品链或主页链，实时预览并一键连接。"
        case .connect(let account):
            isEdit = false; isConnect = true
            headerTitleLabel.stringValue = "连接 \(PanelUI.displayPlatformName(account.platform)) · \(account.brand)"
            headerSubtitleLabel.stringValue = "绑定真实主页后，每天自动刷新粉丝趋势与作品数据。"
        case .edit(let account):
            isEdit = true; isConnect = false
            headerTitleLabel.stringValue = "编辑「\(account.brand)」· \(PanelUI.displayPlatformName(account.platform))"
            headerSubtitleLabel.stringValue = "修改显示名、备注或启用状态；如需换绑主页可点下方「更换绑定主页…」。"
        }
        sheetWindow.title = headerTitleLabel.stringValue

        brandSection.isHidden = isConnect
        brandPopup.isHidden = isEdit || existingBrands.isEmpty
        brandField.isHidden = !isEdit && !creatingNewBrand && !existingBrands.isEmpty

        platformSection.isHidden = isConnect || isEdit
        let usedPlatforms: Set<String> = {
            guard case .create = mode, !creatingNewBrand, !existingBrands.isEmpty else { return [] }
            return Set(store.accounts.filter { $0.brand == currentBrandName }.map(\.platform))
        }()
        let blockedGuidance: String? = {
            guard case .create = mode, !creatingNewBrand, !existingBrands.isEmpty else { return nil }
            return duplicatePlatformGuidance(for: currentBrandName, platform: selectedPlatform)
        }()
        let isBlockedDuplicate = blockedGuidance != nil
        for platform in Self.allTilePlatforms {
            guard let tile = tileButtons[platform] else { continue }
            let supported = AccountRecord.supportedPlatforms.contains(platform)
            let used = usedPlatforms.contains(platform)
            tile.isEnabledTile = supported && !used
            tile.isSelectedCard = (platform == selectedPlatform) && !used
            if !supported {
                tile.updateSubtitle("暂未开放")
                tile.toolTip = "该平台暂未开放"
            } else if used {
                tile.updateSubtitle("已添加")
                tile.toolTip = "该品牌已添加 \(platform)"
            } else {
                tile.updateSubtitle(nil)
                tile.toolTip = nil
            }
        }

        editFieldsSection.isHidden = !isEdit
        toggleRebindButton.title = rebindExpanded ? "收起更换绑定" : "更换绑定主页…"
        inputSection.isHidden = isEdit && !rebindExpanded

        let isWeChat = selectedPlatform == "视频号"
        let isBrowserOnly = Self.browserOnlyPlatforms.contains(selectedPlatform)
        lookupButton.isHidden = isBrowserOnly
        lookupButton.isEnabled = !isLookingUp && !isBlockedDuplicate
        lookupButton.title = isLookingUp ? "查找中…" : (isWeChat ? "识别账号" : "查找")
        sidecarButton.isHidden = !(isWeChat || isBrowserOnly)
        sidecarButton.isEnabled = !isBlockedDuplicate
        sidecarHintLabel.isHidden = !(isWeChat || isBrowserOnly)

        inputHintLabel.stringValue = inputHint(for: selectedPlatform)
        inputField.placeholderString = inputPlaceholder(for: selectedPlatform)
        if isWeChat {
            sidecarHintLabel.stringValue = "方式二：零 API 额度 · 用浏览器助手扫码登录视频号助手（可采 30 天粉丝曲线）"
            sidecarButton.title = "打开视频号助手扫码…"
        } else if isBrowserOnly {
            sidecarHintLabel.stringValue = "可在浏览器助手登录采集粉丝，或直接保存后手动录入快照"
            sidecarButton.title = "保存并打开浏览器助手登录…"
        }

        refreshPreviewCard()

        if isEdit {
            confirmButton.title = selectedCandidate == nil ? "保存修改" : "保存并更换绑定"
        } else if isConnect {
            confirmButton.title = isBrowserOnly ? "保存账号" : "确认并连接"
        } else {
            confirmButton.title = selectedCandidate != nil ? "确认并连接" : (isBrowserOnly ? "保存账号" : "保存本地账号")
        }
        confirmButton.isEnabled = !isBlockedDuplicate
        if let blockedGuidance {
            showStatus(blockedGuidance, isError: true)
        }
    }

    func refreshPreviewCard() {
        candidatePopup.removeAllItems()
        for (idx, c) in candidates.enumerated() {
            let fansText = c.followers.map { " · \(PanelUI.formatMetricNumber($0, compact: true))粉" } ?? ""
            candidatePopup.addItem(withTitle: "\(idx + 1). \(c.name)（\(c.handle)）\(fansText)")
        }
        candidateRow.isHidden = candidates.count <= 1
        if candidates.indices.contains(selectedCandidateIndex) {
            candidatePopup.selectItem(at: selectedCandidateIndex)
        }

        guard let candidate = selectedCandidate else {
            previewCard.isHidden = true
            return
        }
        previewCard.isHidden = false
        previewNameLabel.stringValue = candidate.name
        let fansText: String
        if let followers = candidate.followers {
            fansText = "\(PanelUI.formatMetricNumber(followers)) 粉丝"
        } else if selectedPlatform == "视频号" {
            fansText = "微信公开主页隐藏粉丝数（确认后自动拉取作品）"
        } else {
            fansText = "粉丝数将在确认后自动同步"
        }
        previewMetaLabel.stringValue = "@\(candidate.handle) · \(fansText)"
        previewDetailLabel.stringValue = selectedPlatform == "视频号"
            ? "ID: \(candidate.id) · 确认后自动拉取作品；粉丝数请点「扫码采粉丝…」或浏览器助手采集"
            : "ID: \(candidate.id) · 确认后将自动触发首份粉丝与作品拉取"
        loadPreviewAvatar(for: candidate)
    }

    private func inputHint(for platform: String) -> String {
        switch platform {
        case "视频号":
            return "方式一（推荐）：粘贴任意一条自己的视频号分享链接（weixin.qq.com/sph/...），自动反解绑定并拉取作品。"
        case "B站":
            return "支持 B站空间链接（space.bilibili.com/...）、任意一条视频链接（b23.tv / bilibili.com/video/...），或 UID / 昵称。"
        case "小红书":
            return "支持小红书主页链接、任意一条笔记分享链接（xhslink.com/...），或昵称搜索。"
        case "抖音":
            return "支持抖音主页链接、任意一条视频分享链接（v.douyin.com/...），或抖音号 / 昵称。"
        case "YouTube":
            return "支持频道链接（youtube.com/@...）、任意一条视频链接（youtu.be/...），或 @handle、频道名。"
        case "TikTok":
            return "支持 TikTok 主页链接（tiktok.com/@...）、任意一条视频链接（vm.tiktok.com、vt.tiktok.com、tiktok.com/t/...），或 @handle、昵称。"
        case "X", "Instagram":
            return "输入 @handle 或主页链接（此平台暂不支持 TikHub 自动拉取作品，可通过浏览器助手采集粉丝）。"
        default:
            return "输入主页链接或账号名称。"
        }
    }

    private func inputPlaceholder(for platform: String) -> String {
        switch platform {
        case "视频号": return "https://weixin.qq.com/sph/... 或输入视频号昵称"
        case "B站": return "space.bilibili.com/123456 或 b23.tv/... 或昵称"
        case "小红书": return "xhslink.com/... 或 xiaohongshu.com/user/profile/... 或昵称"
        case "抖音": return "v.douyin.com/... 或抖音号 / 昵称"
        case "YouTube": return "@handle 或 youtube.com/watch?v=... 或频道名"
        case "TikTok": return "@handle 或 tiktok.com/@... 或 vm.tiktok.com/..."
        case "X": return "@inchwise_app 或 https://x.com/..."
        case "Instagram": return "@inchwise_app 或 https://www.instagram.com/..."
        default: return ""
        }
    }
}
