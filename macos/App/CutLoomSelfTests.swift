import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func runSelfTests() -> Int32 {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mw-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        func fail(_ msg: String) -> Int32 {
            fputs("SELF-TEST FAIL: \(msg)\n", stderr)
            return 1
        }
        // The long-standing suites exercise 创作台 / 审片 and the item-based 排期 / 复盘; the simplified pages have
        // their own checks (verifySimplifiedPages) which pin the default themselves. Never touches real defaults.
        AppFeatures.legacyOverride = true
        defer { AppFeatures.legacyOverride = nil }

        if let failure = verifyContentPipeline(root: tmp.appendingPathComponent("content-pipeline")) { return fail(failure) }
        if let failure = verifyPipelineBar(root: tmp.appendingPathComponent("pipeline-bar")) { return fail(failure) }
        if let failure = verifyPipelineNavigation(root: tmp.appendingPathComponent("pipeline-navigation")) { return fail(failure) }
        if let failure = verifyPipelineWriting(root: tmp.appendingPathComponent("pipeline-writing")) { return fail(failure) }
        if let failure = verifyPipelineToday(root: tmp.appendingPathComponent("pipeline-today")) { return fail(failure) }
        if let failure = checkPostReviewWorkflow(root: tmp.appendingPathComponent("post-review")) { return fail(failure) }
        if let failure = checkFollowerWorks(root: tmp.appendingPathComponent("follower-works")) { return fail(failure) }
        if let failure = checkFollowerTrends(root: tmp.appendingPathComponent("follower-trends")) { return fail(failure) }
        do { try checkRound3(root: tmp.appendingPathComponent("round3")) }
        catch { return fail("round3: \(error.localizedDescription)") }
        do { try checkRound4(root: tmp.appendingPathComponent("round4")) }
        catch { return fail("round4: \(error.localizedDescription)") }
        do { try checkRound6(root: tmp.appendingPathComponent("round6")) } catch { return fail("round6: \(error.localizedDescription)") }
        do { try checkRound7(root: tmp.appendingPathComponent("round7")) } catch { return fail("round7: \(error.localizedDescription)") }
        do { try checkRound2QuickLook(root: tmp.appendingPathComponent("round2-quick-look")) }
        catch { return fail("round2-quick-look: \(error.localizedDescription)") }
        if let failure = checkRound2AccountsPerformance(root: tmp.appendingPathComponent("round2-accounts-perf")) { return fail(failure) }
        do { try checkCanonicalHashMigration(root: tmp.appendingPathComponent("canonical-hash-migration")) }
        catch { return fail("canonical-hash-migration: \(error.localizedDescription)") }
        do { try checkLockOwnerIdentity(root: tmp.appendingPathComponent("lock-owner-identity")) }
        catch { return fail("lock-pid-start-reuse: \(error.localizedDescription)") }
        do { try checkNoLostWork(root: tmp.appendingPathComponent("no-lost-work")) }
        catch { return fail("no-lost-work: \(error.localizedDescription)") }
        do { try checkNoLostWorkUI(root: tmp.appendingPathComponent("no-lost-work-ui")) }
        catch { return fail("no-lost-work-ui: \(error.localizedDescription)") }
        do {
            let sample = try DelimitedTable.parse("\u{FEFF}日期,粉丝数,备注\r\n\r\n周一,20,\"两行\r\n带\"\"引号\"\"\"\r\n周二,0,")
            guard sample.headers == ["日期", "粉丝数", "备注"], sample.rows.map(\.lineNumber) == [3, 5], sample.rows.first?.fields.last == "两行\n带\"引号\"", sample.rows.last?.fields.last == "",
                  (try? DelimitedTable.parse("date,followers\n\"bad,3")) == nil, VideoDataIngestEngine.parseCleanInt("1e100") == nil else { return fail("CSV quoting, row provenance or numeric overflow") }
        } catch { return fail(error.localizedDescription) }

        // P0-1 regression test: CoverThumbnailView must safely render Chinese + emoji titles/issue chips without monospacedSystemFont crash
        for compact in [true, false] {
            let thumb = CoverThumbnailView()
            thumb.compactMode = compact
            thumb.frame = NSRect(x: 0, y: 0, width: compact ? 84 : 180, height: compact ? 52 : 240)
            thumb.coverImage = nil
            thumb.titleText = "🔥 织帧中文封面测试：为什么90%的人剪错节奏🎬"
            thumb.issueCode = "第09期🔥"
            thumb.platformName = "小红书"
            thumb.accentColor = ThemeTokens.brandBlue
            guard let rep = thumb.bitmapImageRepForCachingDisplay(in: thumb.bounds) else {
                return fail("CoverThumbnailView bitmapImageRepForCachingDisplay returned nil (compact=\(compact))")
            }
            thumb.cacheDisplay(in: thumb.bounds, to: rep)
            guard rep.pixelsWide > 0 && rep.pixelsHigh > 0 else {
                return fail("CoverThumbnailView rendered empty bitmap (compact=\(compact))")
            }
        }

        let store = WorkspaceStore(rootOverride: tmp)
        store.load()
        store.createItem(title: "测试视频脚本", body: "前5秒反常识开场\n正文案例拆解", kind: "video", audienceMyth: "误区", coreHook: "钩子")
        guard let item = store.selectedItem else { return fail("createItem failed") }

        store.addPackagingOption(itemID: item.id, label: "A", title: "测试短标题", coverText: "3步翻倍", hookText: "别再瞎剪", ratio: "3:4")
        store.generateStoryboardFromScript(itemID: item.id)
        store.addReviewNote(itemID: item.id, timecodeSeconds: 12, category: "节奏", note: "这里停顿太长")
        _ = store.recordVideoMetric(itemID: item.id, platform: "B站", intValues: ["views": 1200], doubleValues: ["ctr": 6.4, "twoSecExitRate": 21.0, "fiveSecCompletion": 68.5, "completionRate": 42.0], variantID: nil, retentionNotes: "5秒钩子有效")
        guard let reloadedItem = store.selectedItem,
              reloadedItem.packagingOptions.count == 1,
              !reloadedItem.storyboardShots.isEmpty,
              reloadedItem.reviewNotes.count == 1 else {
            return fail("video entities did not persist")
        }

        let specBeforeResolve = store.validatePlatformSpec(itemID: item.id, platform: "小红书")
        guard !specBeforeResolve.isValid else { return fail("expected unresolved review note blocker") }
        store.toggleReviewNoteResolved(itemID: item.id, noteID: reloadedItem.reviewNotes[0].id)
        let specAfterResolve = store.validatePlatformSpec(itemID: item.id, platform: "小红书")
        guard specAfterResolve.isValid else { return fail("expected valid spec after resolving review note") }

        try? FileManager.default.createDirectory(at: store.inboxDirectory, withIntermediateDirectories: true)
        let baseRev = store.snapshot.revision
        let baseHash = store.snapshot.hash
        let baseObjRev = store.selectedItem?.objectRevision ?? 0
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let prop1: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-concurrent-1", "createdAt": nowISO,
            "correlationId": "corr-selftest-1", "actor": ["id": "packager-agent", "kind": "subagent"], "action": "propose_packaging",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["packagingOptions"]],
            "ops": [["op": "propose_packaging", "label": "B版", "title": "新对比标题", "coverText": "真伪对比", "hookText": "看第5秒", "platformRatio": "9:16"]],
            "idempotencyKey": "k-1",
        ]
        let prop2: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-concurrent-2", "createdAt": nowISO,
            "correlationId": "corr-selftest-2", "actor": ["id": "storyboard-agent", "kind": "subagent"], "action": "propose_storyboard",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["storyboardShots"]],
            "ops": [["op": "propose_storyboard", "shots": [["shotType": "特写钩子", "visual": "首帧结果", "voice": "直接上效果", "seconds": 4]]]],
            "idempotencyKey": "k-2",
        ]
        let prop1URL = store.inboxDirectory.appendingPathComponent("p1.json")
        let prop2URL = store.inboxDirectory.appendingPathComponent("p2.json")
        try? JSONSerialization.data(withJSONObject: prop1, options: .prettyPrinted).write(to: prop1URL)
        try? JSONSerialization.data(withJSONObject: prop2, options: .prettyPrinted).write(to: prop2URL)
        let r1 = store.acceptProposal(at: prop1URL)
        let r2 = store.acceptProposal(at: prop2URL)
        guard r1.hasPrefix("proposal 已批准"), r2.hasPrefix("proposal 已批准") else {
            return fail("disjoint field-level concurrent proposals should merge: \(r1) / \(r2)")
        }

        let prop3: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-conflict-3", "createdAt": nowISO,
            "correlationId": "corr-selftest-3", "actor": ["id": "other-agent", "kind": "subagent"], "action": "propose_packaging",
            "base": ["stateId": store.snapshot.stateID, "objectId": item.id, "revision": baseRev, "hash": baseHash, "objectRevision": baseObjRev, "touchedFields": ["packagingOptions"]],
            "ops": [["op": "propose_packaging", "label": "C", "title": "冲突标题", "coverText": "X", "hookText": "Y", "platformRatio": "3:4"]],
            "idempotencyKey": "k-3",
        ]
        let prop3URL = store.inboxDirectory.appendingPathComponent("p3.json")
        try? JSONSerialization.data(withJSONObject: prop3, options: .prettyPrinted).write(to: prop3URL)
        let r3 = store.acceptProposal(at: prop3URL)
        guard r3.contains("冲突") else { return fail("expected same-field conflict, got \(r3)") }

        _ = store.rejectProposal(at: prop3URL, reason: "Conflict on packaging")
        let outboxFiles = (try? FileManager.default.contentsOfDirectory(atPath: store.outboxDirectory.path)) ?? []
        guard !outboxFiles.isEmpty else { return fail("outbox feedback file not written") }

        guard let undoRes = ThreeWayMerge.revert(
            before: ["title": "原题", "body": "旧正文"],
            after: ["title": "Agent改标题", "body": "Agent改正文"],
            current: ["title": "Agent改标题", "body": "人工精修正文"]
        ) as? [String: Any],
              (undoRes["title"] as? String) == "原题",
              (undoRes["body"] as? String) == "人工精修正文" else {
            return fail("ThreeWayMerge partial undo mismatch")
        }

        let stateFile = tmp.appendingPathComponent("state.json")
        let receiptsFile = tmp.appendingPathComponent("handoff/receipts.ndjson")
        let pendingFile = tmp.appendingPathComponent("pending-commit.json")
        if let stateData = try? Data(contentsOf: stateFile),
           let stateObj = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
           let coreMeta = stateObj["coreMeta"] as? [String: Any] {
            let syntheticPending: [String: Any] = [
                "revision": coreMeta["revision"] ?? 1,
                "afterHash": coreMeta["stateHash"] ?? "",
                "event": ["id": "evt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery"],
                "receipt": ["id": "rcpt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery", "stateHash": coreMeta["stateHash"] ?? ""],
            ]
            try? JSONSerialization.data(withJSONObject: syntheticPending, options: .prettyPrinted).write(to: pendingFile)
            let store2 = WorkspaceStore(rootOverride: tmp)
            store2.load()
            let receiptsRaw = (try? String(contentsOf: receiptsFile, encoding: .utf8)) ?? ""
            guard !FileManager.default.fileExists(atPath: pendingFile.path),
                  receiptsRaw.contains("rcpt-recover") else {
                return fail("pending-commit recovery failed")
            }
        }

        let bindMsg = store.bindPublishedRelease(itemID: item.id, platform: "TikTok", platformPostId: "770999888777", url: "https://www.tiktok.com/@creator/video/770999888777", publishedAt: nowISO)
        guard bindMsg.hasPrefix("已绑定") else { return fail("bindPublishedRelease failed: \(bindMsg)") }

        let csvFile = tmp.appendingPathComponent("tiktok-analytics.csv")
        let csvBody = """
        作品ID,发布平台,播放量,点赞,评论,转发,收藏,点击率,5s完播率,完播率,平均播放时长
        770999888777,TikTok,"12,450",680,45,32,210,7.2%,65.5%,31.2%,28.4
        """
        try? csvBody.write(to: csvFile, atomically: true, encoding: .utf8)
        let csvReport1 = store.importVideoDataFile(at: csvFile)
        guard csvReport1.matchedCount == 1, csvReport1.snapshotsAdded == 1, csvReport1.errors.isEmpty else {
            return fail("CSV ingest failed: \(csvReport1.summaryText) \(csvReport1.errors)")
        }
        let csvReport2 = store.importVideoDataFile(at: csvFile)
        guard csvReport2.snapshotsAdded == 0, csvReport2.snapshotsDeduplicated == 1 else {
            return fail("CSV duplicate import was not deduplicated: \(csvReport2.summaryText)")
        }

        store.addHypothesis(itemID: item.id, variable: "前5秒对比开场", prediction: "5秒完播率 > 60%")
        let bundleFile = tmp.appendingPathComponent("video-bundle.json")
        let bundleObj: [String: Any] = [
            "schemaVersion": "video-data-bundle.v1",
            "source": "selftest-scraper",
            "records": [
                [
                    "match": ["url": "https://www.tiktok.com/@creator/video/770999888777/", "platform": "TikTok"],
                    "metrics": [[
                        "observedAt": nowISO,
                        "values": ["views": 15800, "likes": 890, "comments": 61, "fiveSecCompletion": 69.0, "completionRate": 34.0],
                        "retentionCurve": [["second": 0, "ratio": 100], ["second": 5, "ratio": 69.0], ["second": 30, "ratio": 42.5]],
                        "trafficSources": ["recommended": 0.72, "search": 0.18],
                        "retentionNotes": "自然流量推荐占比提升"
                    ]],
                    "comments": [["text": "第5秒对比很直观，想知道具体参数？", "author": "@tester", "likes": 14]],
                    "hypothesisOutcomes": [["variable": "前5秒对比开场", "outcome": "5秒完播达69%", "verdict": "confirmed"]],
                ]
            ],
        ]
        try? JSONSerialization.data(withJSONObject: bundleObj, options: .prettyPrinted).write(to: bundleFile)
        let jsonReport = store.importVideoDataFile(at: bundleFile)
        guard jsonReport.matchedCount == 1, jsonReport.snapshotsAdded == 1, jsonReport.commentsAdded == 1, jsonReport.hypothesesUpdated == 1 else {
            return fail("JSON bundle ingest failed: \(jsonReport.summaryText)")
        }

        let propIngest: [String: Any] = [
            "schemaVersion": "handoff.v2", "kind": "proposal", "id": "p-ingest-4", "createdAt": nowISO,
            "correlationId": "corr-selftest-4", "actor": ["id": "analytics-agent", "kind": "subagent"], "action": "ingest_video_data",
            "base": ["stateId": store.snapshot.stateID, "objectId": "batch", "revision": store.snapshot.revision, "hash": store.snapshot.hash],
            "ops": [[
                "op": "ingest_video_data",
                "match": ["platformPostId": "770999888777", "platform": "TikTok"],
                "metrics": [["observedAt": "2026-11-13T18:00:00Z", "values": ["views": 18200, "likes": 1020]]],
            ]],
            "idempotencyKey": "k-ingest-4",
        ]
        let propIngestURL = store.inboxDirectory.appendingPathComponent("p4-ingest.json")
        try? JSONSerialization.data(withJSONObject: propIngest, options: .prettyPrinted).write(to: propIngestURL)
        let rIngest = store.acceptProposal(at: propIngestURL)
        guard rIngest.hasPrefix("proposal 已批准") else {
            return fail("handoff.v2 ingest_video_data failed: \(rIngest)")
        }

        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 90, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let coverTmp = tmp.appendingPathComponent("test-cover.png")
            try? pngData.write(to: coverTmp)
            let covMsg = store.setCoverImage(itemID: item.id, from: coverTmp)
            guard covMsg.hasPrefix("已更新封面"), let itemWithCover = store.items.first(where: { $0.id == item.id }), store.coverImage(for: itemWithCover) != nil else {
                return fail("setCoverImage failed: \(covMsg)")
            }
        }

        store.selectedID = item.id
        store.generateHookVariant(preferRemote: false)
        guard let hookUpdated = store.items.first(where: { $0.id == item.id }),
              !hookUpdated.coreHook.isEmpty,
              hookUpdated.body.contains("正文案例拆解") else {
            return fail("hook_5s partial update overwrote body or failed to update coreHook")
        }
        let qa = NativeVerification.evaluateCreatorItem(item: hookUpdated, store: store)
        guard qa.ok else {
            return fail("expected creator QA to pass after review notes resolved: \(qa.errors)")
        }

        let countBeforeDup = store.items.count
        guard let dupID = store.duplicateItem(id: item.id),
              store.items.count == countBeforeDup + 1 else {
            return fail("duplicateItem failed")
        }
        guard store.deleteItem(id: dupID),
              store.items.count == countBeforeDup,
              !store.items.contains(where: { $0.id == dupID }) else {
            return fail("deleteItem failed")
        }
        if let err = NativeVerification.verifyPatternAndTimeline(store: store, itemID: item.id, tempDir: tmp) {
            return fail(err)
        }
        if let err = verifyP0_2(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_3(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_4(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_5(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_6(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_7(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyP0_8(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyAccountFeatures(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyUIPolishFeatures(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyMaitianIntegration(store: store, tmp: tmp) {
            return fail(err)
        }

        if let failure = checkFollowerHome(root: tmp.appendingPathComponent("follower-home")) { return fail(failure) }
        if let failure = verifyMotionDetails() { return fail(failure) }
        if let failure = verifyMotionArt() { return fail(failure) }
        if let failure = verifyWorksPaging(root: tmp.appendingPathComponent("works-paging")) { return fail(failure) }
        if let failure = verifyWorksOwnership(root: tmp.appendingPathComponent("works-ownership")) { return fail(failure) }
        // Last: it opens a window and a player whose background work would skew the timing checks above.
        if let failure = verifySimplifiedPages(root: tmp.appendingPathComponent("simplified-pages")) { return fail(failure) }
        print("Self-test passed: canonicalHash=\(store.snapshot.hash) rev=r\(store.snapshot.revision)")
        return 0
    }

    @MainActor
    private static func verifyP0_2(store: WorkspaceStore, tmp: URL) -> String? {
        store.createItem(title: "P0-2防丢稿条目", body: "初始脚本", kind: "video")
        guard let item = store.selectedItem else { return "P0-2 createItem failed" }

        // 1. Quiet throttled write must persist atomically to disk
        var updated = item
        updated.body = "静默落盘验证正文"
        store.update(item: updated, notifyObservers: false)
        let freshStore = WorkspaceStore(rootOverride: tmp)
        freshStore.load()
        guard freshStore.items.first(where: { $0.id == item.id })?.body == "静默落盘验证正文" else {
            return "P0-2 quiet update did not persist atomically to state.json"
        }

        // 2. Studio commitAllEdits must save script + unsaved storyboard shot before tab/item switch
        let studio = StudioWorkspaceView(store: store)
        studio.reload()
        studio.scriptTextView.string = "切换前提交的新脚本"
        studio.shotVisualField.stringValue = "未点按钮的待保存画面"
        studio.shotVoiceField.stringValue = "未点按钮的待保存口播"
        studio.commitAllEdits()
        guard let afterStudio = store.items.first(where: { $0.id == item.id }),
              afterStudio.body == "切换前提交的新脚本",
              afterStudio.storyboardShots.contains(where: { $0.visual == "未点按钮的待保存画面" }) else {
            return "P0-2 Studio commitAllEdits dropped script or storyboard shot"
        }

        // 3. Inspector commitPendingEdits must save title without writing scheduledAt
        let inspector = InspectorPanelView(store: store)
        inspector.reload()
        inspector.commitPendingEdits()
        if store.items.first(where: { $0.id == item.id })?.scheduledAt != nil {
            return "P0-2 Inspector commitPendingEdits unexpectedly wrote scheduledAt"
        }

        // 4. SchedulePublishWorkspaceView commitPendingEdits
        let sched = SchedulePublishWorkspaceView(store: store)
        sched.reload()
        sched.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        sched.commitPendingEdits()
        return nil
    }

    @MainActor
    private static func verifyP0_3(store: WorkspaceStore, tmp: URL) -> String? {
        store.createItem(title: "P0-3审片资产测试A", body: "口播正文", kind: "video")
        guard let itemA = store.selectedItem else { return "P0-3 createItem A failed" }

        let sampleAsset = tmp.appendingPathComponent("口播样片-测试.txt")
        try? "dummy clip".write(to: sampleAsset, atomically: true, encoding: .utf8)
        _ = store.importAsset(at: sampleAsset)
        let resolvedA = store.resolvedAssets(for: itemA.id)
        guard let firstA = resolvedA.first,
              firstA.displayName == "口播样片-测试.txt",
              FileManager.default.fileExists(atPath: firstA.resolvedPath) else {
            return "P0-3 resolvedAssets failed to resolve displayName or resolvedPath: \(resolvedA)"
        }

        store.createItem(title: "P0-3审片资产测试B", body: "口播正文B", kind: "video")
        guard let itemB = store.selectedItem else { return "P0-3 createItem B failed" }
        _ = store.importAsset(at: sampleAsset)
        let resolvedB = store.resolvedAssets(for: itemB.id)
        guard resolvedB.count == 1 && FileManager.default.fileExists(atPath: resolvedB[0].resolvedPath) else {
            return "P0-3 importing duplicate digest asset for second item failed"
        }

        let reviewView = MediaReviewWorkspaceView(store: store)
        reviewView.reload()

        store.addReviewNote(itemID: itemB.id, timecodeSeconds: 5, category: "画面", note: "需要修")
        let blockedPass = store.completeContentReview(contentID: itemB.id, evidence: "test")
        guard blockedPass.contains("未解决") else {
            return "P0-3 expected unresolved note to block review pass, got \(blockedPass)"
        }
        if let noteID = store.items.first(where: { $0.id == itemB.id })?.reviewNotes.first?.id {
            store.toggleReviewNoteResolved(itemID: itemB.id, noteID: noteID)
        }
        let okPass = store.completeContentReview(contentID: itemB.id, evidence: "test")
        guard okPass.contains("已通过"),
              store.contentWorkflow(for: itemB.id).review == "passed" else {
            return "P0-3 ordinary item review pass failed: \(okPass)"
        }
        return nil
    }

    @MainActor
    private static func verifyP0_4(store: WorkspaceStore, tmp: URL) -> String? {
        store.saveStyleCard(name: "P0-4测试卡", summary: "硬核干货", tone: "克制", opening: "前3秒直接给结论", avoidCSV: "绝对化用语，感叹号轰炸, 制造焦虑")
        guard let card = store.styleCards().last,
              (card["opening"] as? String) == "前3秒直接给结论",
              let avoid = card["avoid"] as? [String], avoid.count == 3,
              card["openingPreference"] == nil, card["forbiddenPhrases"] == nil else {
            return "P0-4 saveStyleCard failed to normalize opening/avoid with Chinese comma"
        }

        let insights = InsightsRulesWorkspaceView(store: store)
        insights.reload()
        guard insights.styleOpenField.stringValue == "前3秒直接给结论",
              insights.styleAvoidField.stringValue == "绝对化用语, 感叹号轰炸, 制造焦虑" else {
            return "P0-4 InsightsRulesWorkspaceView did not echo opening/avoid"
        }

        store.createItem(title: "P0-4复盘指标测试", body: "脚本正文", kind: "video")
        guard let item = store.selectedItem else { return "P0-4 createItem failed" }

        let beforeCount = store.metricsRows(for: item.id).count
        let emptyResult = store.recordVideoMetric(itemID: item.id, platform: "B站", intValues: [:], doubleValues: [:], retentionNotes: "  ")
        guard emptyResult.contains("至少填写"),
              store.metricsRows(for: item.id).count == beforeCount else {
            return "P0-4 empty metric form was not rejected"
        }

        insights.reload()
        insights.ctrField.stringValue = "8.5%"
        insights.ret30sField.stringValue = "46.2%"
        insights.dropSecField.stringValue = "34s"
        insights.recordVideoMetricTapped()
        let afterRows = store.metricsRows(for: item.id)
        guard let lastVals = afterRows.last?["values"] as? [String: Any],
              let r30 = (lastVals["retention30s"] as? NSNumber)?.doubleValue, abs(r30 - 46.2) < 0.01,
              (lastVals["dropOffTimeSec"] as? NSNumber)?.intValue == 34,
              let ctr = (lastVals["ctr"] as? NSNumber)?.doubleValue, abs(ctr - 8.5) < 0.01 else {
            return "P0-4 retention30s/dropOffTimeSec/% parsing failed: \(afterRows)"
        }
        return nil
    }

    @MainActor
    private static func verifyP0_5(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Empty body -> generateLocalDraft & finishRemoteGeneration write directly to body
        store.createItem(title: "P0-5空正文AI生成", body: "", kind: "video")
        guard let emptyItem = store.selectedItem else { return "P0-5 emptyItem failed" }
        let simResult = GenerationResult(text: "AI首次生成正文内容", shots: [], provider: "test", model: "gpt-test", promptVersion: "v1", inputHash: "h1", promptHash: "p1")
        store.finishRemoteGeneration(result: simResult, runID: "generation:test-empty", episodeID: emptyItem.id)
        guard store.items.first(where: { $0.id == emptyItem.id })?.body == "AI首次生成正文内容" else {
            return "P0-5 expected empty body to receive AI output directly"
        }

        // 2. Non-empty body -> AI output goes only to draftVersions, body untouched
        var edited = store.items.first(where: { $0.id == emptyItem.id })!
        edited.body = "用户手写核心口播稿"
        store.update(item: edited)
        let simResult2 = GenerationResult(text: "AI改写候选题纲v2", shots: [], provider: "test", model: "gpt-test", promptVersion: "v1", inputHash: "h2", promptHash: "p2")
        store.finishRemoteGeneration(result: simResult2, runID: "generation:test-nonempty", episodeID: emptyItem.id)
        guard store.items.first(where: { $0.id == emptyItem.id })?.body == "用户手写核心口播稿" else {
            return "P0-5 AI generation overwrote non-empty user body!"
        }
        let studio = StudioWorkspaceView(store: store)
        studio.reload()
        guard studio.cachedVersions.contains(where: { $0.text == "AI改写候选题纲v2" }) else {
            return "P0-5 AI generation missing from Version Diff"
        }

        // 3. Adding packaging option auto-selects it and updates previewCanvas; WPM survives tab switch
        studio.pkgLabelField.stringValue = "方案A"
        studio.pkgTitleField.stringValue = "旧包装"
        studio.pkgCoverField.stringValue = "旧大字"
        studio.addPackagingTapped()
        studio.pkgLabelField.stringValue = "方案B"
        studio.pkgTitleField.stringValue = "新对比标题"
        studio.pkgCoverField.stringValue = "新视觉大字"
        studio.addPackagingTapped()
        guard let afterPkg = store.items.first(where: { $0.id == emptyItem.id }),
              afterPkg.packagingOptions.count == 2,
              afterPkg.packagingOptions[1].isSelected,
              !afterPkg.packagingOptions[0].isSelected,
              studio.previewCanvas.coverText == "新视觉大字" else {
            return "P0-5 adding second packaging option did not select it or refresh previewCanvas"
        }

        studio.wpmSlider.integerValue = 285
        studio.wpmChanged()
        studio.seg.selectedSegment = 1
        studio.tabChanged()
        guard store.items.first(where: { $0.id == emptyItem.id })?.wordsPerMinute == 285 else {
            return "P0-5 WPM slider change lost on tab switch"
        }
        return nil
    }

    @MainActor
    private static func verifyP0_6(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Inspector: editing title alone never sets scheduledAt unless enableScheduleCheck is on
        store.createItem(title: "P0-6未排期标题测试", body: "脚本正文", kind: "video")
        guard let item = store.selectedItem else { return "P0-6 createItem failed" }
        let inspector = InspectorPanelView(store: store)
        inspector.reload()
        guard inspector.enableScheduleCheck.state == .off, !inspector.schedulePicker.isEnabled else {
            return "P0-6 inspector should uncheck and disable schedulePicker when item is unscheduled"
        }
        inspector.titleField.stringValue = "仅修改标题不触发排期"
        inspector.commitPendingEdits()
        guard let edited = store.items.first(where: { $0.id == item.id }),
              edited.title == "仅修改标题不触发排期",
              edited.scheduledAt == nil else {
            return "P0-6 inspector title edit accidentally wrote scheduledAt"
        }
        inspector.enableScheduleCheck.state = .on
        inspector.saveMetaTapped()
        guard store.items.first(where: { $0.id == item.id })?.scheduledAt != nil else {
            return "P0-6 checking enableScheduleCheck and saving did not set scheduledAt"
        }

        // 2. Decision 1: Inbox folds Agent panels when proposals empty, and excludes published items from queue
        var pubItem = edited
        pubItem.status = "published"
        store.update(item: pubItem)
        let inbox = InboxDashboardView(store: store)
        inbox.reload()
        guard inbox.isAgentPanelsHidden else {
            return "P0-6 Inbox should hide Agent Handoff & 3-Way panels when proposals are empty"
        }
        guard !inbox.visibleQueueItemIDs.contains(pubItem.id) else {
            return "P0-6 Inbox Today queue must exclude published items"
        }

        // 3. Decision 6: New item with 0 metrics must NOT fall back to workspace metrics
        store.createItem(title: "P0-6全新无数据视频", body: "", kind: "video")
        guard store.selectedItem != nil else { return "P0-6 zeroMetricItem failed" }
        let insights = InsightsRulesWorkspaceView(store: store)
        insights.reload()
        guard insights.chartView.bars.isEmpty,
              insights.chartView.curvePoints.isEmpty,
              insights.chartView.chartTitle.contains("暂无") else {
            return "P0-6 Insights fell back to workspace metrics instead of empty guide"
        }

        // 4. Switching away / leaving Review stops AVPlayer; selectedItem == nil clears & disables workspaces
        store.selectedID = item.id
        let dummyAudio = tmp.appendingPathComponent("clip.m4a")
        FileManager.default.createFile(atPath: dummyAudio.path, contents: Data("ftypM4A ".utf8))
        _ = store.importAsset(at: dummyAudio)
        let detail = WorkspaceDetailController(store: store)
        _ = detail.view
        detail.reload(mode: .review)
        guard detail.isReviewPlayerActive else { return "P0-6 expected detail review mode to mount AVPlayer" }
        detail.reload(mode: .studio)
        guard !detail.isReviewPlayerActive else { return "P0-6 leaving review mode must stop AVPlayer immediately" }

        let review = MediaReviewWorkspaceView(store: store)
        review.reload()
        guard review.hasActivePlayer else { return "P0-6 expected AVPlayer to mount for mp4 asset" }
        store.selectedID = nil
        review.reload()
        guard !review.hasActivePlayer, !review.isItemActionEnabled else {
            return "P0-6 Review did not stop player or disable controls when selectedItem == nil"
        }

        let studio = StudioWorkspaceView(store: store)
        studio.reload()
        guard studio.scriptTextView.string.isEmpty, !studio.scriptTextView.isEditable, studio.cachedVersions.isEmpty else {
            return "P0-6 Studio did not clear or lock controls when selectedItem == nil"
        }

        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.reload()
        guard !schedule.isItemActionEnabled else {
            return "P0-6 Schedule did not disable item actions when selectedItem == nil"
        }

        inspector.reload()
        guard !inspector.isItemActionEnabled else {
            return "P0-6 Inspector did not disable item actions when selectedItem == nil"
        }

        insights.reload()
        guard !insights.itemControls.allSatisfy(\.isEnabled) else {
            return "P0-6 Insights did not disable item controls when selectedItem == nil"
        }

        store.selectedID = item.id
        return nil
    }
}
