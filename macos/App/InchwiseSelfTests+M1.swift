import AppKit
import Darwin
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyM1Features(root: URL) -> String? {
        if let err = verifyM1CapabilityGating(root: root.appendingPathComponent("gating")) { return err }
        if let err = verifyM1AccountConnectSheet(root: root.appendingPathComponent("sheet")) { return err }
        if let err = verifyM1SidecarAutoProvision(root: root.appendingPathComponent("sidecar")) { return err }
        print("m1-features: PASS (capability gating, AccountConnectSheet visual language & bind flow, Sidecar auto-provision)")
        return nil
    }

    @MainActor
    private static func verifyM1CapabilityGating(root: URL) -> String? {
        func buttonTitles(in view: NSView) -> [String] {
            let own = (view as? NSButton).map { [$0.title] } ?? []
            return own + view.subviews.flatMap { buttonTitles(in: $0) }
        }
        let store = WorkspaceStore(rootOverride: root)
        let works = AccountWorksSection(store: store)
        works.frame = NSRect(x: 0, y: 0, width: 640, height: 260)

        let wechat = AccountRecord(id: "m1_wc", brand: "测试品牌", platform: "视频号", displayName: "测试视频号")
        works.show(account: wechat)
        let wcButtons = buttonTitles(in: works)
        guard wcButtons.contains("粘贴作品链接绑定…"), wcButtons.contains("扫码登录视频号助手…") else {
            return "M1 gating: 视频号 empty state missing dual-channel buttons (\(wcButtons))"
        }

        let bilibili = AccountRecord(id: "m1_bili", brand: "测试品牌", platform: "B站", displayName: "测试B站")
        works.show(account: bilibili)
        guard buttonTitles(in: works).contains("连接…") else {
            return "M1 gating: B站 empty state missing 连接…"
        }

        let xAccount = AccountRecord(id: "m1_x", brand: "测试品牌", platform: "X", displayName: "测试X")
        works.show(account: xAccount)
        let xButtons = buttonTitles(in: works)
        guard !xButtons.contains("连接…"), xButtons.contains("打开浏览器助手登录…"), xButtons.contains("去录入快照") else {
            return "M1 gating: X empty state mismatch (\(xButtons))"
        }

        // Bound WeChat account with no real followers shows 「扫码采粉丝…」 in 账号 platform table,
        // and skips TikHub follower polling once a real browser: snapshot exists.
        let wcRoot = root.appendingPathComponent("wc_row")
        let wcStore = WorkspaceStore(rootOverride: wcRoot)
        wcStore.load()
        guard case .success(let boundWC) = wcStore.createAccount(
            brand: "视频号测试", platform: "视频号", displayName: "测试号",
            followerBindingID: "v2_060000231003b20faec8c4eb8b1cc6d1cd01ed36b07782b05842e61c68d3a1bc839de8ea2ab8@finder"
        ) else {
            return "M1 gating: failed to create bound WeChat account"
        }
        let accountsView = AccountsWorkspaceView(store: wcStore)
        accountsView.frame = NSRect(x: 0, y: 0, width: 960, height: 640)
        accountsView.reload()
        guard let wcRow = accountsView.platformRows[boundWC.id],
              buttonTitles(in: wcRow).contains("扫码采粉丝…") else {
            return "M1 gating: bound WeChat row without real followers should offer 扫码采粉丝…"
        }
        let coordinator = FollowerRefreshCoordinator()
        guard coordinator.refreshCount(store: wcStore, manual: true) >= 1 else {
            return "M1 gating: bound WeChat without browser snapshot should still be eligible once"
        }
        guard case .success = wcStore.recordAccountSnapshot(
            accountId: boundWC.id, date: FollowerAPI.day(), followers: 0, source: "api:TikHub"
        ) else {
            return "M1 gating: failed to seed placeholder zero snapshot for WeChat"
        }
        let reloadedWCStore = WorkspaceStore(rootOverride: wcRoot)
        if reloadedWCStore.accountSnapshots.contains(where: { $0.accountId == boundWC.id && $0.followers == 0 && $0.source == "api:TikHub" }) {
            return "M1 gating: reload should prune historical api:TikHub zero snapshots on 视频号"
        }
        guard case .success = reloadedWCStore.recordAccountSnapshot(
            accountId: boundWC.id, date: FollowerAPI.day(), followers: 1280, source: "browser:test"
        ) else {
            return "M1 gating: failed to record browser snapshot for WeChat"
        }
        if coordinator.refreshCount(store: reloadedWCStore, manual: true) != 0 {
            return "M1 gating: WeChat with browser follower snapshot should not waste TikHub follower refresh"
        }
        return nil
    }

    @MainActor
    private static func verifyM1AccountConnectSheet(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let sheet = AccountConnectSheet(store: store, mode: .create(preselectedBrand: nil))
        guard let content = sheet.sheetWindow.contentView else { return "M1 sheet: missing contentView" }
        content.frame = NSRect(x: 0, y: 0, width: 640, height: 590)
        content.layoutSubtreeIfNeeded()

        // Verify VisualLanguage invariants on AccountConnectSheet in both Light & Dark appearances.
        for (name, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
            sheet.sheetWindow.appearance = appearance
            content.layoutSubtreeIfNeeded()
            var issues: [NativeVerification.UIIssue] = []
            let metrics = NativeVerification.auditVisualLanguage(content, mode: "m1-sheet-\(name)", issues: &issues)
            guard issues.isEmpty else {
                return "M1 sheet VisualLanguage failed (\(name)): \(issues.map { "\($0.kind):\($0.detail)" }.joined(separator: ", ")) (metrics=\(metrics))"
            }
        }

        // Test 1-step bindAccount + AccountConnectSheet confirm flow for a bound existing account.
        guard case .success(let unbound) = store.createAccount(brand: "向导测试", platform: "视频号", displayName: "测试号") else {
            return "M1 sheet: failed to create fixture account"
        }
        guard FollowerRefreshCoordinator.binding(for: unbound, in: store) == nil else {
            return "M1 sheet: newly created account should start unbound"
        }
        let finderID = "v2_060000231003b20faec8c4e48b1ac6d4ca05eb35b077@finder"
        guard case .success(let bound) = store.bindAccount(id: unbound.id, platform: "视频号", remoteID: finderID, displayName: "向导视频号") else {
            return "M1 sheet: bindAccount failed"
        }
        guard bound.displayName == "向导视频号",
              FollowerRefreshCoordinator.binding(for: bound, in: store) == finderID else {
            return "M1 sheet: bindAccount did not persist platformBindings"
        }

        // Test 1-step AccountConnectSheet lookup -> preview -> confirm with mocked HTTP transport.
        let wizard = AccountConnectSheet(store: store, mode: .create(preselectedBrand: nil))
        wizard.brandPopupChanged()
        if wizard.brandPopup.indexOfItem(withRepresentedObject: "__new__") >= 0 {
            wizard.brandPopup.selectItem(at: wizard.brandPopup.indexOfItem(withRepresentedObject: "__new__"))
            wizard.brandPopupChanged()
        }
        wizard.brandField.stringValue = "向导新品牌"
        wizard.selectPlatform("视频号")
        wizard.tikHubKeyOverride = "fixture-key"
        wizard.inputField.stringValue = "https://weixin.qq.com/sph/m1wizard"
        wizard.lookupTransport = { req in
            let url = req.url!
            let body: String
            if url.path == "/api/v1/wechat_channels/v2/fetch_video_detail" {
                body = #"{"code":200,"data":{"id":"w1","username":"\#(finderID)","nickname":"向导测试视频号","head_url":"https://wx.qlogo.cn/mmhead/wizard","title":"视频"}}"#
            } else {
                body = #"{"code":200,"data":{"username":"\#(finderID)","nickname":"向导测试视频号","fans_count":6543,"head_url":"https://wx.qlogo.cn/mmhead/wizard"}}"#
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        wizard.lookupTapped()
        guard waitUntil({ !wizard.isLookingUp && (wizard.selectedCandidate?.followers == 6543) }) else {
            wizard.cancelTasks()
            return "M1 sheet: lookup + enrichment did not populate preview candidate"
        }
        var createdFromWizard: AccountRecord?
        wizard.onConnected = { createdFromWizard = $0 }
        wizard.confirmTapped()
        guard let createdFromWizard,
              createdFromWizard.brand == "向导新品牌",
              createdFromWizard.platform == "视频号",
              createdFromWizard.displayName == "向导测试视频号",
              FollowerRefreshCoordinator.binding(for: createdFromWizard, in: store) == finderID else {
            return "M1 sheet: confirmTapped did not create and bind account"
        }

        // Regression (Finding 2a): .create(nil) selects first unused platform when existingBrands[0] already has "B站".
        let usedFirstStore = WorkspaceStore(rootOverride: root.appendingPathComponent("used-first"))
        usedFirstStore.load()
        let initSheet = AccountConnectSheet(store: usedFirstStore, mode: .create(preselectedBrand: nil))
        guard initSheet.selectedPlatform != "B站",
              initSheet.tileButtons[initSheet.selectedPlatform]?.isEnabledTile == true else {
            return "M1 sheet regression: .create(nil) picked already-used platform \(initSheet.selectedPlatform)"
        }

        // Regression (Finding 2a full brand): advance to next brand with free platforms, or "＋ 新建品牌…" when all are full.
        let fullBrandStore = WorkspaceStore(rootOverride: root.appendingPathComponent("full-brand"))
        fullBrandStore.load()
        for existing in fullBrandStore.accounts { _ = fullBrandStore.deleteAccount(id: existing.id) }
        for plat in AccountRecord.supportedPlatforms {
            _ = fullBrandStore.createAccount(brand: "满配品牌", platform: plat, displayName: plat)
        }
        _ = fullBrandStore.createAccount(brand: "余位品牌", platform: "B站", displayName: "余位B站")
        let nextBrandSheet = AccountConnectSheet(store: fullBrandStore, mode: .create(preselectedBrand: nil))
        guard !nextBrandSheet.creatingNewBrand,
              nextBrandSheet.currentBrandName == "余位品牌",
              nextBrandSheet.selectedPlatform == "小红书" else {
            return "M1 sheet regression: full first brand did not advance to 余位品牌/小红书"
        }
        for plat in AccountRecord.supportedPlatforms where plat != "B站" {
            _ = fullBrandStore.createAccount(brand: "余位品牌", platform: plat, displayName: plat)
        }
        let fullSheet = AccountConnectSheet(store: fullBrandStore, mode: .create(preselectedBrand: nil))
        guard fullSheet.creatingNewBrand,
              (fullSheet.brandPopup.selectedItem?.representedObject as? String) == "__new__" else {
            return "M1 sheet regression: full brands did not fall back to creatingNewBrand"
        }

        // Regression (Finding 2b): browser-only Sidecar tap reads inputField in .create mode.
        let sidecarOverride = root.appendingPathComponent("sheet-sidecar")
        try? FileManager.default.createDirectory(at: sidecarOverride, withIntermediateDirectories: true)
        try? Data(#"{"profiles":{"墨点实验室":{"key":"modian","chromePort":9333}}}"#.utf8)
            .write(to: sidecarOverride.appendingPathComponent("config.example.json"))
        let xWizard = AccountConnectSheet(store: usedFirstStore, mode: .create(preselectedBrand: "X测试品牌"))
        xWizard.sidecarDirectoryOverride = sidecarOverride
        xWizard.selectPlatform("X")
        xWizard.inputField.stringValue = "@inchwise_x"
        var sidecarAccount: AccountRecord?
        xWizard.onOpenSidecarLogin = { sidecarAccount = $0 }
        xWizard.sidecarTapped()
        guard let sidecarAccount,
              sidecarAccount.displayName == "@inchwise_x",
              sidecarAccount.url == "https://x.com/inchwise_x" else {
            return "M1 sheet regression: sidecarTapped failed to read inputField handle"
        }

        // Regression (Challenger 1A & 1B): brandPopupChanged and selectPlatform cancel in-flight lookup and clear candidates.
        let raceWizard = AccountConnectSheet(store: usedFirstStore, mode: .create(preselectedBrand: "竞态品牌"))
        raceWizard.tikHubKeyOverride = "fixture-key"
        raceWizard.selectPlatform("B站")
        raceWizard.inputField.stringValue = "https://www.bilibili.com/video/BV1race"
        var transportReturned = false
        raceWizard.lookupTransport = { req in
            let body = #"{"code":200,"data":{"data":{"View":{"bvid":"BV1race","title":"B站竞态","owner":{"mid":999,"name":"竞态UP"}}}}}"#
            return await withCheckedContinuation { cont in
                DispatchQueue.global().async {
                    Thread.sleep(forTimeInterval: 0.08)
                    transportReturned = true
                    cont.resume(returning: (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!))
                }
            }
        }
        raceWizard.lookupTapped()
        raceWizard.selectPlatform("小红书")
        guard !raceWizard.isLookingUp, raceWizard.candidates.isEmpty, raceWizard.selectedPlatform == "小红书" else {
            raceWizard.cancelTasks()
            return "M1 sheet regression: selectPlatform did not cancel lookup immediately"
        }
        _ = waitUntil { transportReturned }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        guard raceWizard.candidates.isEmpty, raceWizard.selectedPlatform == "小红书" else {
            raceWizard.cancelTasks()
            return "M1 sheet regression: stale in-flight lookup polluted 小红书 candidates"
        }

        // brandPopupChanged clears populated candidates.
        let switchWizard = AccountConnectSheet(store: usedFirstStore, mode: .create(preselectedBrand: nil))
        switchWizard.tikHubKeyOverride = "fixture-key"
        switchWizard.selectPlatform("视频号")
        switchWizard.inputField.stringValue = "https://weixin.qq.com/sph/switch1"
        switchWizard.lookupTransport = { req in
            let body = #"{"code":200,"data":{"id":"w9","username":"\#(finderID)","nickname":"切换测试","fans_count":10,"title":"t"}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        switchWizard.lookupTapped()
        guard waitUntil({ !switchWizard.isLookingUp && !switchWizard.candidates.isEmpty }) else {
            switchWizard.cancelTasks()
            return "M1 sheet regression: failed to populate candidates before brand switch"
        }
        if let newIdx = switchWizard.brandPopup.indexOfItem(withRepresentedObject: "__new__") as Int?, newIdx >= 0 {
            switchWizard.brandPopup.selectItem(at: newIdx)
            switchWizard.brandPopupChanged()
        }
        guard switchWizard.candidates.isEmpty, switchWizard.selectedCandidateIndex == 0 else {
            return "M1 sheet regression: brandPopupChanged did not clear candidates"
        }

        // Regression (.edit rebind toggle off): clears candidates and reverts confirmButton to "保存修改".
        let editWizard = AccountConnectSheet(store: store, mode: .edit(bound))
        editWizard.tikHubKeyOverride = "fixture-key"
        editWizard.toggleRebindTapped()
        editWizard.inputField.stringValue = "https://weixin.qq.com/sph/rebind1"
        editWizard.lookupTransport = switchWizard.lookupTransport
        editWizard.lookupTapped()
        guard waitUntil({ !editWizard.isLookingUp && editWizard.selectedCandidate != nil }) else {
            editWizard.cancelTasks()
            return "M1 sheet regression: edit rebind lookup did not populate candidate"
        }
        guard editWizard.confirmButton.title == "保存并更换绑定" else {
            return "M1 sheet regression: expected 保存并更换绑定 before collapse"
        }
        editWizard.toggleRebindTapped()
        guard !editWizard.rebindExpanded,
              editWizard.candidates.isEmpty,
              editWizard.selectedCandidate == nil,
              editWizard.selectedCandidateIndex == 0,
              editWizard.confirmButton.title == "保存修改" else {
            return "M1 sheet regression: collapsing rebind did not clear candidate or revert confirmButton"
        }

        // Regression (Challenger 2 High): standalone present(in: nil) + cancelTapped() must not double-release sheetWindow.
        autoreleasepool {
            let standalone = AccountConnectSheet(store: usedFirstStore, mode: .create(preselectedBrand: "独立弹窗品牌"))
            standalone.present(in: nil)
            standalone.cancelTapped()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        // Regression (Challenger 2 Low): switching brandPopup to (or preselecting) an all-7-platforms brand blocks duplicates.
        let dupBrandStore = WorkspaceStore(rootOverride: root.appendingPathComponent("dup-brand-guard"))
        dupBrandStore.load()
        for existing in dupBrandStore.accounts { _ = dupBrandStore.deleteAccount(id: existing.id) }
        for plat in AccountRecord.supportedPlatforms {
            _ = dupBrandStore.createAccount(brand: "满配切换品牌", platform: plat, displayName: plat)
        }
        _ = dupBrandStore.createAccount(brand: "余位切换品牌", platform: "B站", displayName: "余位B站")
        let preselectFull = AccountConnectSheet(store: dupBrandStore, mode: .create(preselectedBrand: "满配切换品牌"))
        let preselectCountBefore = dupBrandStore.accounts.count
        preselectFull.confirmTapped()
        guard !preselectFull.confirmButton.isEnabled,
              preselectFull.statusLabel.stringValue.contains("该品牌已添加所有平台"),
              dupBrandStore.accounts.count == preselectCountBefore else {
            return "M1 sheet regression: preselected full brand did not disable confirm or prevent duplicate"
        }
        let dupSwitchSheet = AccountConnectSheet(store: dupBrandStore, mode: .create(preselectedBrand: "余位切换品牌"))
        if let fullIdx = dupSwitchSheet.brandPopup.indexOfItem(withRepresentedObject: "满配切换品牌") as Int?, fullIdx >= 0 {
            dupSwitchSheet.brandPopup.selectItem(at: fullIdx)
            dupSwitchSheet.brandPopupChanged()
        }
        let countBeforeConfirm = dupBrandStore.accounts.count
        dupSwitchSheet.confirmTapped()
        dupSwitchSheet.sidecarTapped()
        guard !dupSwitchSheet.confirmButton.isEnabled,
              !dupSwitchSheet.sidecarButton.isEnabled,
              dupSwitchSheet.statusLabel.stringValue.contains("该品牌已添加所有平台"),
              dupBrandStore.accounts.count == countBeforeConfirm else {
            return "M1 sheet regression: switching brandPopup to full brand allowed duplicate or kept confirmButton enabled"
        }
        if let newIdx = dupSwitchSheet.brandPopup.indexOfItem(withRepresentedObject: "__new__") as Int?, newIdx >= 0 {
            dupSwitchSheet.brandPopup.selectItem(at: newIdx)
            dupSwitchSheet.brandPopupChanged()
        }
        guard dupSwitchSheet.confirmButton.isEnabled, dupSwitchSheet.statusLabel.isHidden else {
            return "M1 sheet regression: switching from full brand to __new__ did not re-enable confirmButton"
        }
        return nil
    }

    @MainActor
    private static func verifyM1SidecarAutoProvision(root: URL) -> String? {
        let keyRegex = #"^[a-z0-9-]{1,40}$"#
        let chineseKey = SidecarBridgeService.brandProfileKey(for: "星云测试品牌")
        guard chineseKey.range(of: keyRegex, options: .regularExpression) != nil,
              chineseKey.hasPrefix("brand-") else {
            return "M1 sidecar: invalid chinese key \(chineseKey)"
        }
        let asciiKey = SidecarBridgeService.brandProfileKey(for: "Studio Alpha")
        guard asciiKey == "studio-alpha" else {
            return "M1 sidecar: invalid ascii key \(asciiKey)"
        }

        // Bind a temporary localhost socket on 9335 (if free) and verify allocateFreeChromePort skips it.
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var boundPort: Int = -1
        if fd >= 0 {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(9335).bigEndian)
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let ok = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 && Darwin.listen(fd, 1) == 0
                }
            }
            if ok { boundPort = 9335 }
        }
        defer { if fd >= 0 { Darwin.close(fd) } }

        let allocated = SidecarBridgeService.allocateFreeChromePort(usedPorts: [9336])
        guard allocated >= 9335, allocated != 9333, allocated != 9334, allocated != 9336, allocated != boundPort else {
            return "M1 sidecar: invalid allocated port \(allocated)"
        }

        let sidecarDir = root.appendingPathComponent("sidecar-dir", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: sidecarDir, withIntermediateDirectories: true)
            let example = #"{"profiles":{"墨点实验室":{"key":"modian","chromePort":9333}},"web":{"port":8787,"widgetToken":"REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN"}}"#
            try Data(example.utf8).write(to: sidecarDir.appendingPathComponent("config.example.json"))
        } catch {
            return "M1 sidecar: fixture setup failed: \(error.localizedDescription)"
        }

        let provisioned = SidecarBridgeService.shared.ensureBrandProfile(brand: "自动开通测试品牌", in: sidecarDir)
        guard provisioned == "自动开通测试品牌" else {
            return "M1 sidecar: ensureBrandProfile returned \(provisioned ?? "nil")"
        }
        let cfgURL = sidecarDir.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: cfgURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profiles = json["profiles"] as? [String: [String: Any]],
              let entry = profiles["自动开通测试品牌"],
              let entryKey = entry["key"] as? String,
              entryKey.range(of: keyRegex, options: .regularExpression) != nil,
              let port = (entry["chromePort"] as? NSNumber)?.intValue, port >= 9335,
              let userDataDir = entry["userDataDir"] as? String, userDataDir.contains("Inchwise/sidecar/profiles/\(entryKey)"),
              let perms = (try? FileManager.default.attributesOfItem(atPath: cfgURL.path)[.posixPermissions] as? NSNumber)?.intValue,
              (perms & 0o777) == 0o600 else {
            return "M1 sidecar: provisioned config.json invalid"
        }

        // Regression (Challenger Failure 2): exact brand matching isolates "莫扬工作室" vs "莫扬" and "品牌测试" vs "品牌测试A".
        let subDir = root.appendingPathComponent("sidecar-exact", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
            let example = #"{"profiles":{"墨点实验室":{"key":"modian","chromePort":9333},"莫扬":{"key":"moyang","chromePort":9334},"品牌测试A":{"key":"brand-test-a","chromePort":9335}},"web":{"port":8787,"widgetToken":"REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN"}}"#
            try Data(example.utf8).write(to: subDir.appendingPathComponent("config.example.json"))
        } catch {
            return "M1 sidecar regression setup failed: \(error.localizedDescription)"
        }
        let studioProv = SidecarBridgeService.shared.ensureBrandProfile(brand: "莫扬工作室", in: subDir)
        let subProv = SidecarBridgeService.shared.ensureBrandProfile(brand: "品牌测试", in: subDir)
        guard studioProv == "莫扬工作室", subProv == "品牌测试" else {
            return "M1 sidecar regression: expected exact brand provisioning, got \(studioProv ?? "nil") / \(subProv ?? "nil")"
        }
        if let subData = try? Data(contentsOf: subDir.appendingPathComponent("config.json")),
           let subJSON = (try? JSONSerialization.jsonObject(with: subData)) as? [String: Any],
           let subProfiles = subJSON["profiles"] as? [String: [String: Any]] {
            let studioEntry = subProfiles["莫扬工作室"]
            let testEntry = subProfiles["品牌测试"]
            guard studioEntry != nil,
                  (studioEntry?["key"] as? String) != "moyang",
                  ((studioEntry?["chromePort"] as? NSNumber)?.intValue ?? 0) >= 9335,
                  testEntry != nil,
                  (testEntry?["key"] as? String) != "brand-test-a",
                  SidecarBridgeService.profile(for: "莫扬工作室", in: Array(subProfiles.keys)) == "莫扬工作室",
                  SidecarBridgeService.profile(for: "品牌测试", in: Array(subProfiles.keys)) == "品牌测试" else {
                return "M1 sidecar regression: substring brand isolation failed"
            }
        } else {
            return "M1 sidecar regression: failed to read provisioned config.json"
        }
        return nil
    }
}
