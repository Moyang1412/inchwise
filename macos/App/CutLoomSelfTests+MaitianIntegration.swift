import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyMaitianIntegration(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyMP4FaststartChecks(tmp: tmp) { return err }
        if let err = verifyPublishGatesAndHelpers() { return err }
        if let err = verifyBlurPadCoverGeneration(tmp: tmp) { return err }
        if let err = verifyVKImportAndPublishBundle(store: store, tmp: tmp) { return err }
        if let err = verifyCohortAndWidgetExport(store: store, tmp: tmp) { return err }
        if let err = verifySidecarBridgeConfigGeneration(tmp: tmp) { return err }
        return nil
    }

    @MainActor
    private static func verifySidecarBridgeConfigGeneration(tmp: URL) -> String? {
        let stubSidecar = tmp.appendingPathComponent("sidecar-bridge-test", isDirectory: true)
        let srcDir = stubSidecar.appendingPathComponent("src", isDirectory: true)
        try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let hubFile = srcDir.appendingPathComponent("hub.mjs")
        let exampleFile = stubSidecar.appendingPathComponent("config.example.json")
        do {
            try "export const ok = true;\n".write(to: hubFile, atomically: true, encoding: .utf8)
            let sampleCfg = #"{"web":{"port":8787,"widgetToken":"REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN"},"cutloomBin":""}"#
            try sampleCfg.write(to: exampleFile, atomically: true, encoding: .utf8)
        } catch {
            return "M4 bridge fixture write failed: \(error)"
        }

        guard let resolved = SidecarBridgeService.shared.resolveSidecarDirectory(explicitHint: stubSidecar),
              resolved.standardizedFileURL == stubSidecar.standardizedFileURL else {
            return "M4 resolveSidecarDirectory failed"
        }
        guard let cfgURL = SidecarBridgeService.shared.ensureConfigFile(in: stubSidecar, cutloomExecutablePath: "/bin/ls"),
              let data = try? Data(contentsOf: cfgURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = obj["web"] as? [String: Any],
              let token = web["widgetToken"] as? String,
              token.count == 64, token.allSatisfy(\.isHexDigit),
              token != "REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN",
              (obj["cutloomBin"] as? String) == "/bin/ls" else {
            return "M4 ensureConfigFile did not generate valid config.json"
        }
        return nil
    }

    private static func makeSyntheticMP4(at url: URL, moovFirst: Bool, use64BitHeader: Bool = false) throws {
        func atom(_ type: String, payload: Data, force64: Bool = false) -> Data {
            var d = Data()
            if force64 {
                var s32 = UInt32(1).bigEndian
                d.append(Data(bytes: &s32, count: 4))
                d.append(contentsOf: type.utf8.prefix(4))
                var s64 = UInt64(16 + payload.count).bigEndian
                d.append(Data(bytes: &s64, count: 8))
            } else {
                var s32 = UInt32(8 + payload.count).bigEndian
                d.append(Data(bytes: &s32, count: 4))
                d.append(contentsOf: type.utf8.prefix(4))
            }
            d.append(payload)
            return d
        }
        var data = Data()
        data.append(atom("ftyp", payload: Data("isom\0\0\u{02}\0isom".utf8), force64: use64BitHeader))
        let moov = atom("moov", payload: Data(repeating: 0xAA, count: 24))
        let mdat = atom("mdat", payload: Data(repeating: 0x55, count: 64), force64: use64BitHeader)
        if moovFirst {
            data.append(moov)
            data.append(mdat)
        } else {
            data.append(mdat)
            data.append(moov)
        }
        try data.write(to: url)
    }

    private static func verifyMP4FaststartChecks(tmp: URL) -> String? {
        let dir = tmp.appendingPathComponent("faststart-fixtures", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let goodURL = dir.appendingPathComponent("good-32.mp4")
        let good64URL = dir.appendingPathComponent("good-64.mp4")
        let badURL = dir.appendingPathComponent("bad-mdat-first.mp4")

        do {
            try makeSyntheticMP4(at: goodURL, moovFirst: true, use64BitHeader: false)
            try makeSyntheticMP4(at: good64URL, moovFirst: true, use64BitHeader: true)
            try makeSyntheticMP4(at: badURL, moovFirst: false, use64BitHeader: false)
        } catch {
            return "M1 failed creating synthetic MP4: \(error.localizedDescription)"
        }

        let rGood = VideoContainerChecks.inspectMP4Faststart(at: goodURL)
        let rGood64 = VideoContainerChecks.inspectMP4Faststart(at: good64URL)
        let rBad = VideoContainerChecks.inspectMP4Faststart(at: badURL)
        guard rGood.isMP4 && rGood.isFaststart else { return "M1 faststart good-32 failed: \(rGood)" }
        guard rGood64.isMP4 && rGood64.isFaststart else { return "M1 faststart good-64 failed: \(rGood64)" }
        guard rBad.isMP4 && !rBad.isFaststart && (rBad.fixCommand?.contains("+faststart") == true) else {
            return "M1 faststart mdat-first not detected: \(rBad)"
        }
        return nil
    }

    private static func verifyPublishGatesAndHelpers() -> String? {
        if PublishGateRules.xWeight("abc") != 3 { return "M1 xWeight ASCII failed" }
        if PublishGateRules.xWeight("中文a") != 5 { return "M1 xWeight CJK+ASCII failed" }
        if PublishGateRules.xWeight("看 https://example.com/a/b?x=1") != 26 {
            return "M1 xWeight URL=23 failed: got \(PublishGateRules.xWeight("看 https://example.com/a/b?x=1"))"
        }

        let utmB = PublishGateRules.normalizeUTMCampaignURLs(in: "链接 https://modian.example.com/ep#top", issueCode: "62", platform: "B站")
        guard utmB == "链接 https://modian.example.com/ep?utm_campaign=62#top" else {
            return "M1 UTM B站 normalization failed: \(utmB)"
        }
        let utmXHS = PublishGateRules.normalizeUTMCampaignURLs(in: "链接 https://modian.example.com/ep", issueCode: "62", platform: "小红书")
        guard utmXHS == "链接 https://modian.example.com/ep" else {
            return "M1 UTM should not modify 小红书"
        }

        let dummy = ContentItem(raw: ["id": "it_gate", "title": "GateTest", "body": String(repeating: "话", count: 100)])
        let chBad = PublishGateRules.evaluatePlatformGate(
            item: dummy, platform: "视频号", title: String(repeating: "字", count: 17), body: "正常简介",
            tags: [], durationSec: 90, videoSizeBytes: 1000, faststart: nil, hasCover: true, hasVideo: true,
            strictForPublishBundle: true, enableModelWarning: false, enableCrossPlatformWarning: false
        )
        guard chBad.contains(where: { $0.code == "channels_short_title" && $0.severity == .blocker }) else {
            return "M1 视频号 >16 blocker failed: \(chBad)"
        }

        let chOk = PublishGateRules.evaluatePlatformGate(
            item: dummy, platform: "视频号", title: "把4501人连成网", body: "正常简介",
            tags: [], durationSec: 90, videoSizeBytes: 1000, faststart: nil, hasCover: true, hasVideo: true,
            strictForPublishBundle: true, enableModelWarning: false, enableCrossPlatformWarning: false
        )
        guard chOk.isEmpty else { return "M1 视频号 9-char should pass: \(chOk)" }

        let xhsBad = PublishGateRules.evaluatePlatformGate(
            item: dummy, platform: "小红书", title: "正常标题", body: "加vx: hello，看课程站 https://x.com/test",
            tags: [], durationSec: 90, videoSizeBytes: 1000, faststart: nil, hasCover: true, hasVideo: true,
            strictForPublishBundle: true, enableModelWarning: true, enableCrossPlatformWarning: true
        )
        guard xhsBad.contains(where: { $0.code == "domestic_wechat" && $0.severity == .blocker }),
              xhsBad.contains(where: { $0.code == "domestic_url" && $0.severity == .blocker }),
              xhsBad.contains(where: { $0.code == "domestic_lead" && $0.severity == .blocker }) else {
            return "M1 小红书 domestic promo blocker failed: \(xhsBad)"
        }

        let warnOn = PublishGateRules.evaluatePlatformGate(
            item: dummy, platform: "B站", title: "测试Claude", body: "在抖音看过这个实验",
            tags: [], durationSec: 90, videoSizeBytes: 1000, faststart: nil, hasCover: true, hasVideo: true,
            strictForPublishBundle: false, enableModelWarning: true, enableCrossPlatformWarning: true
        )
        guard warnOn.contains(where: { $0.code == "ai_model_keywords" && $0.severity == .warning }),
              warnOn.contains(where: { $0.code == "cross_platform_name" && $0.severity == .warning }) else {
            return "M1 toggle ON warnings failed: \(warnOn)"
        }
        let warnOff = PublishGateRules.evaluatePlatformGate(
            item: dummy, platform: "B站", title: "测试Claude", body: "在抖音看过这个实验",
            tags: [], durationSec: 90, videoSizeBytes: 1000, faststart: nil, hasCover: true, hasVideo: true,
            strictForPublishBundle: false, enableModelWarning: false, enableCrossPlatformWarning: false
        )
        guard warnOff.isEmpty else { return "M1 toggle OFF leaked warnings: \(warnOff)" }
        return nil
    }

    private static func verifyBlurPadCoverGeneration(tmp: URL) -> String? {
        let dir = tmp.appendingPathComponent("cover-pad", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let srcURL = dir.appendingPathComponent("cover-4x3.png")
        let dstURL = dir.appendingPathComponent("cover-16x9.png")

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 1080,
            bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )
        guard let rep else { return "M1 failed creating bitmap" }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor.systemTeal.setFill()
            NSRect(x: 0, y: 0, width: 1440, height: 1080).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return "M1 png encode failed" }
        do { try png.write(to: srcURL) } catch { return "M1 write 4x3 cover failed: \(error)" }

        guard CoverService.shared.deriveBlurred16x9Cover(from4x3URL: srcURL, to: dstURL),
              let outImg = NSImage(contentsOf: dstURL),
              let outRep = outImg.representations.first else {
            return "M1 deriveBlurred16x9Cover failed"
        }
        guard outRep.pixelsWide == 1920 && outRep.pixelsHigh == 1080 else {
            return "M1 blurred 16x9 wrong dimensions: \(outRep.pixelsWide)x\(outRep.pixelsHigh)"
        }
        return nil
    }

    @MainActor
    private static func verifyVKImportAndPublishBundle(store: WorkspaceStore, tmp: URL) -> String? {
        let seeded = store.seedExtendedPresetAccounts()
        guard seeded == 6, store.accounts.count == 14 else {
            return "M1 seedExtendedPresetAccounts expected +6 (total 14), got seeded=\(seeded) total=\(store.accounts.count)"
        }
        guard store.seedExtendedPresetAccounts() == 0 else { return "M1 seedExtendedPresetAccounts not idempotent" }

        let epDir = tmp.appendingPathComponent("vk/62_测试网络", isDirectory: true)
        let outDir = epDir.appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let readme = """
        # 62《测试网络》出片说明

        ## 成片与封面
        - 带 BGM：`out/测试成片.mp4`
        - CC 字幕：`out/测试字幕.srt`

        ## 这一期在干什么
        把评论区名字按回复连成网的科学可视化实验。

        ## 发布文案

        **B站**
        - 标题：`你在评论区说的话，连着谁？我们把 4501 个名字连成了网`
        - 简介：
          > 完整数据集见 https://modian.example.com/net62 ，欢迎探讨。
        - 话题标签：#评论区 #网络科学 #墨点实验室

        **抖音 / 视频号**
        - 标题：`把 4501 个评论区名字连成网，拿掉 34 个人会怎样？`
        - 简介：`五个平台评论连成网，拿掉 34 人还剩 738。`

        **小红书**
        - 标题：`一个评论区提问，第二天变成了一期视频`
        - 正文：`评论区提问第二天变成了视频。`

        **文案红线**：**不出现任何平台名**
        """
        do {
            try readme.write(to: epDir.appendingPathComponent("说明.md"), atomically: true, encoding: .utf8)
            try "1\n00:00:00,000 --> 00:00:02,000\nhello\n".write(to: outDir.appendingPathComponent("测试字幕.srt"), atomically: true, encoding: .utf8)
            try makeSyntheticMP4(at: outDir.appendingPathComponent("测试成片.mp4"), moovFirst: false)
            // Reuse synthetic cover from cover-pad step
            let coverSrc = tmp.appendingPathComponent("cover-pad/cover-16x9.png")
            try FileManager.default.copyItem(at: coverSrc, to: outDir.appendingPathComponent("封面_横版_16x9.png"))
        } catch {
            return "M1 vk fixture write failed: \(error)"
        }

        let res1 = store.importVibeKnowledgeEpisode(at: epDir, brand: "墨点实验室")
        guard res1.ok, !res1.isUpdate, res1.issueCode == "62" else {
            return "M1 importVibeKnowledgeEpisode first failed: \(res1.summary)"
        }
        let countAfterFirst = store.items.count
        let res2 = store.importVibeKnowledgeEpisode(at: epDir, brand: "墨点实验室")
        guard res2.ok, res2.isUpdate, store.items.count == countAfterFirst, res2.itemID == res1.itemID else {
            return "M1 importVibeKnowledgeEpisode idempotency failed"
        }

        // First export must block on both mdat-first MP4 and 29-char 视频号 title
        let blockedExport = store.exportPublishBundle(itemID: res1.itemID, brandOverride: "墨点实验室")
        guard !blockedExport.ok,
              blockedExport.blockers.contains(where: { $0.code == "mp4_not_faststart" }),
              blockedExport.blockers.contains(where: { $0.code == "channels_short_title" }) else {
            return "M1 strict publish export did not block mdat-first & 视频号 29-char: \(blockedExport.blockers)"
        }

        // Fix MP4 to faststart and fix 视频号 title to 10 chars
        do {
            try FileManager.default.removeItem(at: outDir.appendingPathComponent("测试成片.mp4"))
            try makeSyntheticMP4(at: outDir.appendingPathComponent("测试成片.mp4"), moovFirst: true)
        } catch {
            return "M1 replace faststart MP4 failed"
        }
        _ = store.upsertPlatformVariant(itemID: res1.itemID, platform: "视频号", title: "把四千名字连成一张网", body: "评论连成网，拿掉核心节点碎成小岛。", tags: ["科普"])
        _ = store.scheduleRelease(itemID: res1.itemID, platform: "视频号", scheduledAt: "2026-11-20T18:00:00+08:00")

        let okExport = store.exportPublishBundle(itemID: res1.itemID, brandOverride: "墨点实验室")
        guard okExport.ok,
              let jsonData = try? Data(contentsOf: okExport.publishJSONURL),
              let bundle = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let platforms = bundle["platforms"] as? [String: Any],
              let bilibili = platforms["bilibili"] as? [String: Any],
              let bDesc = bilibili["desc"] as? String,
              bDesc.contains("https://modian.example.com/net62?utm_campaign=62"),
              let channels = platforms["channels"] as? [String: Any],
              (channels["shortTitle"] as? String) == "把四千名字连成一张网",
              let xCut = bundle["x_cutloom"] as? [String: Any],
              let acctIds = xCut["accountIds"] as? [String: String],
              acctIds["视频号"] == "acct_modian_channels" else {
            return "M1 publish.json export verification failed: \(okExport.summary)"
        }

        // Binding published B站 URL causes next export to mark bilibili skip
        _ = store.bindPublishedRelease(itemID: res1.itemID, platform: "B站", platformPostId: "BV1xx411c7mD", url: "https://www.bilibili.com/video/BV1xx411c7mD")
        let skipExport = store.exportPublishBundle(itemID: res1.itemID, brandOverride: "墨点实验室")
        guard skipExport.ok,
              let jsonData2 = try? Data(contentsOf: skipExport.publishJSONURL),
              let bundle2 = try? JSONSerialization.jsonObject(with: jsonData2) as? [String: Any],
              let plats2 = bundle2["platforms"] as? [String: Any],
              let b2 = plats2["bilibili"] as? [String: Any],
              let skipReason = b2["skip"] as? String, !skipReason.isEmpty else {
            return "M1 skip-published-platform check failed"
        }
        return nil
    }

    @MainActor
    private static func verifyCohortAndWidgetExport(store: WorkspaceStore, tmp: URL) -> String? {
        store.createItem(title: "上期对照视频", body: "正文", kind: "video", platform: "B站")
        guard let peerID = store.selectedID else { return "M1 peer create failed" }
        _ = store.scheduleRelease(itemID: peerID, platform: "B站", scheduledAt: "2026-11-01T10:00:00Z")
        store.createItem(title: "本期测试视频", body: "正文", kind: "video", platform: "B站")
        guard let curID = store.selectedID else { return "M1 cur create failed" }
        _ = store.scheduleRelease(itemID: curID, platform: "B站", scheduledAt: "2026-11-10T10:00:00Z")

        // Ensure same brand for cohort lookup
        if var rows = store.rawState["items"] as? [[String: Any]] {
            for i in rows.indices where [peerID, curID].contains(rows[i]["id"] as? String) {
                rows[i]["brand"] = "墨点实验室"
            }
            store.rawState["items"] = rows
        }
        var snaps = store.rawState["metricSnapshots"] as? [[String: Any]] ?? []
        snaps.append(contentsOf: [
            ["id": "m_peer_d1", "episodeId": peerID, "platform": "B站", "metricKind": "cumulative", "observedAt": "2026-11-02T10:00:00Z", "values": ["views": 1000, "likes": 100]],
            ["id": "m_cur_12h", "episodeId": curID, "platform": "B站", "metricKind": "cumulative", "observedAt": "2026-11-10T22:00:00Z", "values": ["views": 1200, "likes": 80]],
            ["id": "m_cur_24h", "episodeId": curID, "platform": "B站", "metricKind": "cumulative", "observedAt": "2026-11-11T10:00:00Z", "values": ["views": 2000, "likes": 200]],
            ["id": "m_cur_72h", "episodeId": curID, "platform": "B站", "metricKind": "cumulative", "observedAt": "2026-11-13T10:00:00Z", "values": ["views": 4500, "likes": 450]],
        ])
        store.rawState["metricSnapshots"] = snaps
        try? store.persist(reason: "m1_cohort_fixture")
        store.rebuildItems()

        let deduped = store.deduplicatedCumulativeRows(for: curID, latestPerPlatform: true)
        let sumViews = deduped.compactMap { (($0["values"] as? [String: Any])?["views"] as? NSNumber)?.intValue }.reduce(0, +)
        guard sumViews == 4500 else {
            return "M1 cumulative sample deduplication failed: expected 4500, got \(sumViews)"
        }
        guard let review = store.computeCohortReview(for: curID),
              let d1 = review.buckets.first(where: { $0.bucketLabel == "D+1" }),
              let ratio = d1.viewsRatio, abs(ratio - 2.0) < 0.05 else {
            return "M1 cohort D+1 ratio expected ~2.0, got \(String(describing: store.computeCohortReview(for: curID)))"
        }

        // Pending account snapshot & pending handoff proposal must NOT leak into widget-summary!
        _ = store.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-15", followers: 5000, source: "manual")
        _ = store.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-16", followers: 99999, source: "agent:maitian-chrome")

        let widgetBeforeStr = store.exportWidgetSummaryJSON()
        guard let widgetBeforeData = widgetBeforeStr.data(using: .utf8),
              let widgetBefore = try? JSONSerialization.jsonObject(with: widgetBeforeData) as? [String: Any],
              (widgetBefore["totalFollowers"] as? Int ?? -1) < 90000,
              widgetBefore["activeOnly"] as? Bool == true else {
            return "M1 widget-summary leaked pending account snapshot! \(widgetBeforeStr)"
        }
        guard let bData = widgetBefore["brands"] as? [[String: Any]],
              let modian = bData.first(where: { ($0["brand"] as? String) == "墨点实验室" }),
              let plats = modian["platforms"] as? [[String: Any]],
              let bPlat = plats.first(where: { ($0["platform"] as? String) == "B站" }),
              (bPlat["followers"] as? Int) == 5000 else {
            return "M1 widget-summary expected active B站=5000, got: \(widgetBeforeStr)"
        }

        // Submit an unapproved handoff.v2 ingest_video_data proposal with 88888 views;
        // widget-summary MUST exclude it before acceptProposal, and include it after acceptProposal.
        let latestEpID = (widgetBefore["latestEpisode"] as? [String: Any])?["itemId"] as? String ?? curID
        let rowObj = (store.rawState["items"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == latestEpID })
        let objRev = (rowObj?["objectRevision"] as? NSNumber)?.intValue ?? 0
        let propURL = store.inboxDirectory.appendingPathComponent("test-maitian-widget-gate.json")
        let proposal: [String: Any] = [
            "schemaVersion": "handoff.v2",
            "kind": "proposal",
            "action": "ingest_video_data",
            "id": "prop_m1_widget_\(UUID().uuidString.lowercased())",
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "correlationId": "corr-m1-widget",
            "idempotencyKey": "maitian:m1:widget:\(latestEpID):88888",
            "actor": ["id": "maitian-chrome", "kind": "agent"],
            "base": [
                "stateId": store.snapshot.stateID,
                "objectId": latestEpID,
                "revision": store.snapshot.revision,
                "hash": store.snapshot.hash,
                "objectRevision": objRev,
                "touchedFields": ["metrics", "releases"],
            ],
            "ops": [[
                "op": "ingest_video_data",
                "records": [[
                    "match": ["episodeId": latestEpID],
                    "binding": [
                        "platform": "抖音",
                        "platformPostId": "dy_m1_test",
                        "url": "https://www.douyin.com/video/7400000001",
                        "publishedAt": "2026-11-16T10:00:00Z",
                    ],
                    "metrics": [[
                        "observedAt": "2026-11-16T16:00:00Z",
                        "metricKind": "cumulative",
                        "values": ["views": 88888, "likes": 1234],
                    ]],
                ]],
            ]],
        ]
        do {
            let pData = try JSONSerialization.data(withJSONObject: proposal, options: [.prettyPrinted])
            try pData.write(to: propURL)
        } catch {
            return "M1 write inbox proposal failed: \(error)"
        }

        let validateMsg = store.validateProposal(at: propURL)
        guard validateMsg.hasPrefix("proposal 可预演") else {
            return "M1 handoff.v2 ingest_video_data validation failed: \(validateMsg)"
        }
        let inspected = store.inspectProposal(raw: proposal, url: propURL)
        guard inspected.summary.contains("1 条记录") else {
            return "M1 inspectProposal summary mismatch: \(inspected.summary)"
        }

        let beforeApproveStr = store.exportWidgetSummaryJSON()
        guard !beforeApproveStr.contains("88888") else {
            return "M1 widget-summary leaked UNAPPROVED inbox views! \(beforeApproveStr)"
        }

        let acceptMsg = store.acceptProposal(at: propURL)
        guard acceptMsg.contains("已批准") || acceptMsg.contains("应用") || acceptMsg.contains("已合并") else {
            // Check state directly regardless of exact phrasing
            let checkStr = store.exportWidgetSummaryJSON()
            if !checkStr.contains("88888") {
                return "M1 acceptProposal failed (\(acceptMsg)) or widget-summary missing approved views"
            }
            return nil
        }
        let afterApproveStr = store.exportWidgetSummaryJSON()
        guard afterApproveStr.contains("88888") else {
            return "M1 widget-summary did not reflect APPROVED views after acceptProposal (\(acceptMsg)): \(afterApproveStr)"
        }
        return nil
    }
}
