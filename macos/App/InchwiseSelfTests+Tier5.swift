import AppKit
import Foundation

private struct Tier5Failure: LocalizedError {
    let message: String
    var errorDescription: String? { "tier5-regressions: \(message)" }
}

private actor Tier5AIRaceGate {
    private var calls = 0
    private var started1 = false
    private var wait1: CheckedContinuation<Void, Never>?
    private var release1: CheckedContinuation<Void, Never>?

    func run(request: URLRequest) async throws -> (Data, URLResponse) {
        calls += 1
        let idx = calls
        if idx == 1 {
            started1 = true
            wait1?.resume()
            wait1 = nil
            await withCheckedContinuation { release1 = $0 }
            // Even if transport ignores cancellation and errors out, generation guard must ignore it.
            return (Data("stale server error".utf8), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
        }
        let payload = #"{"choices":[{"finish_reason":"stop","message":{"content":"{\"praisePoints\":[\"替换总结夸点\"],\"painPoints\":[],\"topicIdeas\":[\"替换选题\"],\"nextImprovement\":\"替换总结\"}"}}]}"#
        return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func waitForFirstCall() async {
        if !started1 {
            await withCheckedContinuation { wait1 = $0 }
        }
    }

    func releaseFirstCall() {
        release1?.resume()
        release1 = nil
    }

    func callCount() -> Int { calls }
}

extension AppDelegate {
    @MainActor
    static func verifyTier5Features(root: URL) -> String? {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                try await runTier5Checks(root: root)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            return "tier5-regressions: 离线自测超时"
        }
        do {
            try result.get()
            print("tier5-regressions: PASS (Profile Key Lookup, Brand-Switch Platform Popup, AI Insight Supersede)")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @MainActor
    private static func runTier5Checks(root: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try verifySidecarEnsureBrandProfileKeyLookup(root: root.appendingPathComponent("gap1-profile-key"))
        try verifyWorkReviewBrandSwitchUpdatesPlatforms(root: root.appendingPathComponent("gap3-platform-popup"))
        try await verifyWorkReviewAISupersedeInFlight(root: root.appendingPathComponent("gap4-ai-supersede"))
    }

    private static func expectTier5(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw Tier5Failure(message: message) }
    }

    @MainActor
    private static func verifySidecarEnsureBrandProfileKeyLookup(root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let configText = """
        {
          "profiles": {
            "墨点实验室": { "key": "modian", "chromePort": 9333 },
            "莫扬Moyang": { "key": "moyang", "chromePort": 9334 },
            "Studio A": { "key": "studio-a", "chromePort": 9335 }
          },
          "web": { "port": 8787, "widgetToken": "0123456789abcdef0123456789abcdef" }
        }
        """
        let configURL = root.appendingPathComponent("config.json")
        try Data(configText.utf8).write(to: configURL)

        let resolvedMoyang = SidecarBridgeService.shared.ensureBrandProfile(brand: "moyang", in: root)
        let resolvedModian = SidecarBridgeService.shared.ensureBrandProfile(brand: "MODIAN", in: root)
        try expectTier5(resolvedMoyang == "莫扬Moyang",
                        "ensureBrandProfile(\"moyang\") must resolve \"莫扬Moyang\", got \(resolvedMoyang ?? "nil")")
        try expectTier5(resolvedModian == "墨点实验室",
                        "ensureBrandProfile(\"MODIAN\") must resolve \"墨点实验室\", got \(resolvedModian ?? "nil")")

        // Space-normalization parity with config.mjs: "StudioA" must not match "Studio A".
        try expectTier5(SidecarBridgeService.exactProfile(for: "StudioA", in: ["Studio A"]) == nil,
                        "exactProfile must not strip internal spaces")

        // Distinct brand containing substring must still provision separately.
        let studioProv = SidecarBridgeService.shared.ensureBrandProfile(brand: "莫扬工作室", in: root)
        try expectTier5(studioProv == "莫扬工作室", "Distinct brand \"莫扬工作室\" failed: \(studioProv ?? "nil")")

        let savedData = try Data(contentsOf: configURL)
        let savedJSON = try JSONSerialization.jsonObject(with: savedData) as? [String: Any]
        let savedProfiles = savedJSON?["profiles"] as? [String: [String: Any]] ?? [:]
        try expectTier5(savedProfiles["moyang"] == nil && savedProfiles["MODIAN"] == nil,
                        "Key lookup must not duplicate profile keys in config.json: \(Array(savedProfiles.keys))")
        try expectTier5(Set(savedProfiles.keys) == ["墨点实验室", "莫扬Moyang", "Studio A", "莫扬工作室"],
                        "Unexpected profiles after key lookup: \(Array(savedProfiles.keys))")
    }

    @MainActor
    private static func verifyWorkReviewBrandSwitchUpdatesPlatforms(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let accA) = store.createAccount(brand: "品牌甲", platform: "B站", displayName: "甲作者"),
              case .success(let accB) = store.createAccount(brand: "品牌乙", platform: "抖音", displayName: "乙作者") else {
            throw Tier5Failure(message: "Gap 3 account setup failed")
        }
        let now = Date()
        try store.recordFollowerWorks(accountID: accA.id, platform: "B站", works: [
            FollowerWork(id: "BV_A1", title: "甲品牌B站视频", url: nil, publishedAt: now, views: 500, likes: 20, comments: 1),
        ], observedAt: now)
        try store.recordFollowerWorks(accountID: accB.id, platform: "抖音", works: [
            FollowerWork(id: "DY_B1", title: "乙品牌抖音视频", url: nil, publishedAt: now.addingTimeInterval(-60), views: 800, likes: 40, comments: 2),
        ], observedAt: now)

        let suite = SelfTestDefaults.suiteName("tier5-gap3-review")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = WorkReviewView(store: store, defaults: defaults)
        view.reload()
        try expectTier5(view.platformPopup.itemTitles == ["全部平台", "B站", "抖音"],
                        "Initial all-brands platformPopup mismatch: \(view.platformPopup.itemTitles)")

        view.brandPopup.selectItem(withTitle: "品牌甲")
        view.filterChanged()
        try expectTier5(view.platformPopup.itemTitles == ["全部平台", "B站"],
                        "Brand A platformPopup mismatch: \(view.platformPopup.itemTitles)")
        view.platformPopup.selectItem(withTitle: "B站")
        view.filterChanged()
        try expectTier5(view.selectedPlatformFilter == "B站" && view.works.map(\.workID) == ["BV_A1"],
                        "Brand A filtered to B站 mismatch")

        view.brandPopup.selectItem(withTitle: "品牌乙")
        view.filterChanged()
        try expectTier5(view.platformPopup.itemTitles == ["全部平台", "抖音"],
                        "Brand B platformPopup must update to [全部平台, 抖音], got \(view.platformPopup.itemTitles)")
        try expectTier5(view.platformPopup.indexOfSelectedItem == 0 && view.selectedPlatformFilter == nil,
                        "Stale B站 selection must reset to 全部平台 on Brand B")
        try expectTier5(view.works.map(\.workID) == ["DY_B1"],
                        "Brand B works mismatch after brand switch: \(view.works.map(\.workID))")

        // Verify unsaved-note rollback restores Brand B's platformPopup items and selection cleanly.
        view.select(workID: "抖音:DY_B1")
        view.shortcomingsEditor.text = "未保存的草稿"
        view.notesChanged()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        view.brandPopup.selectItem(withTitle: "品牌甲")
        view.filterChanged()
        try expectTier5(view.brandPopup.titleOfSelectedItem == "品牌乙"
                        && view.platformPopup.itemTitles == ["全部平台", "抖音"]
                        && view.selectedWorkID == "抖音:DY_B1",
                        "Rollback must restore Brand B and its platformPopup items")
    }

    @MainActor
    private static func verifyWorkReviewAISupersedeInFlight(root: URL) async throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let acc) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点 B站") else {
            throw Tier5Failure(message: "Gap 4 account setup failed")
        }
        try store.recordFollowerWorks(accountID: acc.id, platform: "B站", works: [
            FollowerWork(id: "BV_AI", title: "测试AI替换", url: nil, publishedAt: Date(), views: 1000, likes: 50, comments: 2),
        ], observedAt: Date())
        let commentsJSON = """
        {"schemaVersion":"inchwise-comments.v1","platform":"B站","accountId":"\(acc.id)","workId":"BV_AI","title":"测试AI替换",
         "fetchedAt":"2026-11-21T05:00:00.000Z","total":2,"truncated":false,"closed":false,"comments":[
          {"id":"c1","author":"匿名A","authorId":"u1","text":"好","time":"2026-11-20T08:00:00Z","likes":10,"ip":"北京","replyTotal":0,"replies":[]}
         ]}
        """
        let commentURL = WorkComments.fileURL(root: root, accountID: acc.id, workID: "BV_AI")
        try FileManager.default.createDirectory(at: commentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(commentsJSON.utf8).write(to: commentURL)

        let suite = SelfTestDefaults.suiteName("tier5-gap4-ai")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reviewView = WorkReviewView(store: store, defaults: defaults)
        reviewView.reload()
        reviewView.select(workID: "B站:BV_AI")
        reviewView.deepSeekKeyOverrideForTest = "test-deepseek-key"

        let gate = Tier5AIRaceGate()
        reviewView.deepSeekTransportForTest = { req in try await gate.run(request: req) }

        reviewView.summarizeCommentsWithAITapped()
        await gate.waitForFirstCall()
        reviewView.summarizeCommentsWithAITapped()

        for _ in 0..<200 where reviewView.aiInsightByWorkID["B站:BV_AI"] == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try expectTier5(reviewView.aiInsightByWorkID["B站:BV_AI"]?.insight.nextImprovement == "替换总结",
                        "Replacement AI task did not populate aiInsightByWorkID")

        await gate.releaseFirstCall()
        try await Task.sleep(for: .milliseconds(30))
        let totalCalls = await gate.callCount()
        try expectTier5(totalCalls == 2, "Expected 2 transport calls, got \(totalCalls)")
        try expectTier5(reviewView.aiInsightByWorkID["B站:BV_AI"]?.insight.nextImprovement == "替换总结",
                        "Stale Task 1 clobbered replacement insight")
        try expectTier5(reviewView.aiInsightErrorByWorkID["B站:BV_AI"] == nil,
                        "Stale Task 1 error leaked into aiInsightErrorByWorkID")
        try expectTier5(!reviewView.aiInsightLoadingWorkIDs.contains("B站:BV_AI") && reviewView.aiInsightTasks["B站:BV_AI"] == nil,
                        "Loading state or task handle left dirty after supersede")
    }
}
