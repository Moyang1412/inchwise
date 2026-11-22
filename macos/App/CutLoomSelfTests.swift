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
}
