import AppKit
import Foundation

private struct M3Failure: LocalizedError {
    let message: String
    var errorDescription: String? { "m3-features: \(message)" }
}

extension AppDelegate {
    @MainActor
    static func verifyM3Features(root: URL) -> String? {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                try await runM3Checks(root: root)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            return "m3-features: 离线自测超时"
        }
        do {
            try result.get()
            print("m3-features: PASS (F10 Schedule CRUD/Benchmark, F11 Review Search/AI, F12 Settings/Env)")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @MainActor
    private static func runM3Checks(root: URL) async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try verifyM3ScheduleF10(root: root.appendingPathComponent("f10"))
        try await verifyM3WorkReviewF11(root: root.appendingPathComponent("f11"))
        try await verifyM3SettingsF12(root: root.appendingPathComponent("f12"))
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw M3Failure(message: message) }
    }

    @MainActor
    private static func verifyM3ScheduleF10(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let bili) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点 B站"),
              case .success = store.createAccount(brand: "墨点实验室", platform: "抖音", displayName: "墨点抖音") else {
            throw M3Failure(message: "F10 account setup failed")
        }

        // Validation guards
        do {
            _ = try store.createPublishSchedule(title: "  ", brand: "墨点实验室", platforms: ["B站"], scheduledDay: "2026-11-28")
            throw M3Failure(message: "Empty schedule title should fail")
        } catch is M3Failure { throw M3Failure(message: "Empty schedule title should fail") } catch {}
        do {
            _ = try store.createPublishSchedule(title: "无效日期", brand: "墨点实验室", platforms: ["B站"], scheduledDay: "2026-02-31")
            throw M3Failure(message: "Invalid civilDay should fail")
        } catch is M3Failure { throw M3Failure(message: "Invalid civilDay should fail") } catch {}

        // CRUD + persistence across reload + multi-platform expansion
        let s1 = try store.createPublishSchedule(
            title: "周末测评脚本",
            brand: "墨点实验室",
            platforms: ["B站", "抖音"],
            scheduledDay: "2026-11-28",
            status: PublishScheduleStatus.drafting.rawValue,
            notes: "重点讲结构"
        )
        let s2 = try store.createPublishSchedule(
            title: "同日第二条选题",
            brand: "墨点实验室",
            platforms: ["B站"],
            scheduledDay: "2026-11-28",
            status: PublishScheduleStatus.scheduled.rawValue
        )
        try expect(s1.id.hasPrefix("sched_"), "Schedule ID prefix must be sched_")
        let reloaded = WorkspaceStore(rootOverride: root)
        try expect(reloaded.publishSchedules().count == 2, "Schedules must persist across reload")

        let entriesBefore = reloaded.calendarEntries(fromDay: "2026-11-28", toDay: "2026-11-28")
            .filter { $0.state == .scheduled }
        try expect(entriesBefore.count == 3, "Expected 3 expanded scheduled entries (2 + 1), got \(entriesBefore.count)")

        // Auto-reconciliation consumes matching published work at most once (preferring title/day match)
        let dayDate = ReleaseEvidence.civilDay("2026-11-28")!
        try reloaded.recordFollowerWorks(accountID: bili.id, platform: "B站", works: [
            FollowerWork(id: "BVsched1", title: "周末测评脚本", url: nil, publishedAt: dayDate, views: 1_200, likes: 50, comments: 4),
        ], observedAt: dayDate)
        let entriesAfter = reloaded.calendarEntries(fromDay: "2026-11-28", toDay: "2026-11-28")
        let remainingScheduled = entriesAfter.filter { $0.state == .scheduled }
        try expect(remainingScheduled.count == 2, "Single B站 upload must reconcile only s1/B站, keeping s1/抖音 and s2/B站 (got \(remainingScheduled.count))")
        try expect(remainingScheduled.contains(where: { $0.scheduleID == s1.id && $0.platform == "抖音" }), "s1 抖音 must stay scheduled")
        try expect(remainingScheduled.contains(where: { $0.scheduleID == s2.id && $0.platform == "B站" }), "s2 B站 must stay scheduled")
        try expect(reloaded.reconciledWorks(for: s1)["B站"]?.workID == "BVsched1", "reconciledWorks helper must map s1 B站")

        // Calendar legend visibility & day panel ScheduledEntryRow
        let defaults = UserDefaults(suiteName: SelfTestDefaults.suiteName("m3-f10-cal"))!
        defer { defaults.removePersistentDomain(forName: SelfTestDefaults.suiteName("m3-f10-cal")) }
        let calendar = PublishCalendarView(store: reloaded, defaults: defaults)
        calendar.goTo(day: "2026-11-28")
        calendar.reload()
        try expect(calendar.legendView?.isHidden == false, "Calendar legend must show when scheduled entries exist")
        try expect(calendar.dayRows.contains(where: { $0 is ScheduledEntryRow }), "Day panel must render ScheduledEntryRow")

        // Interactive PublishCalendarGridView cell hover + hit-test & ScheduledEntryRow edit/delete callbacks
        let calWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 720),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        calWindow.isReleasedWhenClosed = false
        calendar.frame = NSRect(x: 0, y: 0, width: 1200, height: 720)
        calWindow.contentView = calendar
        calWindow.orderBack(nil)
        defer { calWindow.close() }
        calWindow.layoutIfNeeded()
        calendar.layoutSubtreeIfNeeded()
        if let addRect = calendar.grid.addRectForTest(day: "2026-11-28") {
            var hoveredCreateDay: String?
            calendar.onCreateSchedule = { hoveredCreateDay = $0 }
            let winPoint = calendar.grid.convert(NSPoint(x: addRect.midX, y: addRect.midY), to: nil)
            if let moveEvent = NSEvent.mouseEvent(
                with: .mouseMoved, location: winPoint, modifierFlags: [], timestamp: 0,
                windowNumber: calWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ),
               let downEvent = NSEvent.mouseEvent(
                with: .leftMouseDown, location: winPoint, modifierFlags: [], timestamp: 0.01,
                windowNumber: calWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
               ) {
                calendar.grid.mouseMoved(with: moveEvent)
                calendar.grid.mouseDown(with: downEvent)
            }
            try expect(hoveredCreateDay == "2026-11-28", "Calendar cell hover + hit-test must invoke onCreateSchedule(2026-11-28)")
        } else {
            throw M3Failure(message: "Expected addRect on 2026-11-28 calendar cell")
        }
        var editedScheduleID: String?
        var deletedScheduleID: String?
        calendar.onEditSchedule = { editedScheduleID = $0 }
        calendar.onDeleteSchedule = { deletedScheduleID = $0 }
        if let row = calendar.dayRows.first(where: { $0 is ScheduledEntryRow }) {
            var buttons: [NSButton] = []
            func collectButtons(_ v: NSView) {
                if let btn = v as? NSButton { buttons.append(btn) }
                v.subviews.forEach(collectButtons)
            }
            collectButtons(row)
            guard let editBtn = buttons.first(where: { $0.title == "编辑" }),
                  let deleteBtn = buttons.first(where: { $0.title == "删除" }) else {
                throw M3Failure(message: "ScheduledEntryRow must expose 编辑 and 删除 buttons")
            }
            editBtn.performClick(nil)
            deleteBtn.performClick(nil)
            try expect(editedScheduleID == s1.id || editedScheduleID == s2.id, "ScheduledEntryRow edit action must fire")
            try expect(deletedScheduleID == s1.id || deletedScheduleID == s2.id, "ScheduledEntryRow delete action must fire")
        } else {
            throw M3Failure(message: "Expected ScheduledEntryRow for interactive action test")
        }

        // Single-account attribution vs multi-account same-brand/same-platform neutral attribution (accountID == nil)
        guard case .success(let singleBili) = reloaded.createAccount(brand: "单号品牌", platform: "B站", displayName: "单号 B站") else {
            throw M3Failure(message: "Failed to create single-account brand")
        }
        let sSingle = try reloaded.createPublishSchedule(
            title: "单号归因校验",
            brand: "单号品牌",
            platforms: ["B站"],
            scheduledDay: "2026-11-28"
        )
        let singleEntries = reloaded.calendarEntries(fromDay: "2026-11-28", toDay: "2026-11-28").filter { $0.state == .scheduled }
        try expect(singleEntries.first(where: { $0.scheduleID == sSingle.id && $0.platform == "B站" })?.accountID == singleBili.id,
                   "Single account on brand+platform must attribute accountID")

        guard case .success = reloaded.createAccount(brand: "单号品牌", platform: "B站", displayName: "单号 B站小号") else {
            throw M3Failure(message: "Failed to create second B站 account")
        }
        let multiEntries = reloaded.calendarEntries(fromDay: "2026-11-28", toDay: "2026-11-28").filter { $0.state == .scheduled }
        try expect(multiEntries.first(where: { $0.scheduleID == sSingle.id && $0.platform == "B站" })?.accountID == nil,
                   "Multi-account same-brand/same-platform scheduled entry must use nil accountID")
        try reloaded.deletePublishSchedule(id: sSingle.id)

        // PublishScheduleSheet create, edit, delete + Benchmark-to-Schedule prefill + Light/Dark VisualLanguage
        let addedBenchmark = try reloaded.addBenchmarkVideo(
            platform: "TikTok",
            sourceURL: "https://www.tiktok.com/@creator/video/7300000000000000009",
            canonicalID: "7300000000000000009",
            author: "Creator",
            title: "TikTok 节奏拆解参考"
        )
        let benchmark = try reloaded.updateBenchmarkVideo(id: addedBenchmark.id) { item in
            item.notes = "前 3 秒钩子很强"
            item.aiBreakdown = "1. 钩子\n2. 反转"
        }
        let prefill = BenchmarkWorkspaceView.schedulePrefill(for: benchmark)
        try expect(prefill.benchmarkVideoID == benchmark.id && prefill.platforms == ["TikTok"], "Benchmark prefill mismatch")
        try expect(prefill.notes.contains("https://www.tiktok.com/@creator/video/7300000000000000009"), "Benchmark prefill missing sourceURL")

        let sheet = PublishScheduleSheet(store: reloaded, mode: .create(defaultDay: "2026-11-29", defaultBrand: "墨点实验室", prefill: prefill))
        sheet.selectPlatforms(["TikTok", "视频号"])
        if let content = sheet.sheetWindow.contentView {
            content.frame = NSRect(x: 0, y: 0, width: 560, height: 550)
            for (modeName, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
                sheet.sheetWindow.appearance = appearance
                content.layoutSubtreeIfNeeded()
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m3-schedule-sheet-\(modeName)", issues: &issues)
                try expect(issues.isEmpty, "PublishScheduleSheet VisualLanguage failed (\(modeName)): \(issues)")
            }
        }
        sheet.confirmTapped()
        let createdFromBench = reloaded.publishSchedules().first { $0.benchmarkVideoID == benchmark.id }
        try expect(createdFromBench?.platforms == ["视频号", "TikTok"] || createdFromBench?.platforms == ["TikTok", "视频号"],
                   "Sheet must save selected multi-platforms")

        if let target = createdFromBench {
            let editSheet = PublishScheduleSheet(store: reloaded, mode: .edit(target))
            editSheet.titleField.stringValue = "更新后的排期选题"
            editSheet.confirmTapped()
            try expect(reloaded.publishSchedule(id: target.id)?.title == "更新后的排期选题", "Sheet edit must update title")

            let deleteSheet = PublishScheduleSheet(store: reloaded, mode: .edit(reloaded.publishSchedule(id: target.id)!))
            deleteSheet.deleteTapped()
            try expect(reloaded.publishSchedule(id: target.id) == nil, "Sheet delete must remove record")
        }

        try reloaded.deletePublishSchedule(id: s1.id)
        try reloaded.deletePublishSchedule(id: s2.id)
        calendar.reload()
        try expect(calendar.legendView?.isHidden == true, "Calendar legend must hide again after schedules deleted")
    }

    @MainActor
    private static func verifyM3WorkReviewF11(root: URL) async throws {
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        guard case .success(let bili) = store.createAccount(brand: "墨点实验室", platform: "B站", displayName: "墨点作者B站"),
              case .success(let tk) = store.createAccount(brand: "莫扬", platform: "TikTok", displayName: "MoyangCreator"),
              case .success(let wc) = store.createAccount(brand: "莫扬", platform: "视频号", displayName: "莫扬视频号") else {
            throw M3Failure(message: "F11 account setup failed")
        }
        let now = Date()
        // Seed 4 B站 videos so ReviewPace has >= 3 peers (median ~1,000; 5,000 is ↑, 200 is ↓)
        try store.recordFollowerWorks(accountID: bili.id, platform: "B站", works: [
            FollowerWork(id: "BV1", title: "爆款开箱解析", url: nil, publishedAt: now.addingTimeInterval(-3_600), views: 5_000, likes: 300, comments: 20),
            FollowerWork(id: "BV2", title: "常规评测一", url: nil, publishedAt: now.addingTimeInterval(-7_200), views: 1_000, likes: 50, comments: 5),
            FollowerWork(id: "BV3", title: "常规评测二", url: nil, publishedAt: now.addingTimeInterval(-10_800), views: 1_000, likes: 45, comments: 4),
            FollowerWork(id: "BV4", title: "低迷长视频", url: nil, publishedAt: now.addingTimeInterval(-14_400), views: 200, likes: 8, comments: 1),
        ], observedAt: now)
        try store.recordFollowerWorks(accountID: tk.id, platform: "TikTok", works: [
            FollowerWork(id: "730001", title: "Redstone Build\nHidden secret caption", url: nil, publishedAt: now.addingTimeInterval(-1_800), views: 8_000, likes: 500, comments: 10),
        ], observedAt: now)
        try store.recordFollowerWorks(accountID: wc.id, platform: "视频号", works: [
            FollowerWork(id: "wc_1", title: "视频号日常", url: nil, publishedAt: now.addingTimeInterval(-2_400), views: nil, likes: 120, comments: 6),
        ], observedAt: now)

        let suite = SelfTestDefaults.suiteName("m3-f11-review")
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = WorkReviewView(store: store, defaults: defaults)
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = view
        hostWindow.orderBack(nil)
        defer { hostWindow.close() }
        view.reload()

        // Platform filter includes TikTok & 视频号
        let platformTitles = view.platformPopup.itemTitles
        try expect(platformTitles.contains("TikTok") && platformTitles.contains("视频号"), "Platform popup missing TikTok/视频号: \(platformTitles)")
        view.platformPopup.selectItem(withTitle: "TikTok")
        view.filterChanged()
        try expect(view.works.map(\.workID) == ["730001"], "TikTok platform filter failed")
        view.platformPopup.selectItem(at: 0)
        view.filterChanged()

        // Search by author displayName & caption
        view.searchField.stringValue = "MoyangCreator"
        view.filterChanged()
        try expect(view.works.map(\.workID) == ["730001"], "Author search failed")
        view.searchField.stringValue = "墨点作者B站"
        view.filterChanged()
        try expect(view.works.count == 4, "B站 author search failed")
        view.searchField.stringValue = ""
        view.filterChanged()

        // Performance filter (medians computed across ALL works before filtering)
        view.performancePopup.selectItem(at: 1) // 跑赢平常 ↑
        view.filterChanged()
        try expect(view.works.map(\.workID) == ["BV1"], "Outperforming filter failed: \(view.works.map(\.workID))")
        view.performancePopup.selectItem(at: 2) // 低迷待诊 ↓
        view.filterChanged()
        try expect(view.works.map(\.workID) == ["BV4"], "Underperforming filter failed: \(view.works.map(\.workID))")
        view.performancePopup.selectItem(at: 0)
        view.filterChanged()

        // Unsaved-note rollback when commitNotes fails during filter change
        view.select(workID: "B站:BV1")
        view.shortcomingsEditor.text = "未保存的复盘草稿"
        view.notesChanged()
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            view.platformPopup.selectItem(withTitle: "TikTok")
            view.filterChanged()
            try expect(view.selectedWorkID == "B站:BV1" && view.platformPopup.indexOfSelectedItem == 0,
                       "Filter change must roll back when unsaved notes fail to commit")
        }
        _ = view.commitNotes()

        // select(workID:) clears active search/platform filters and syncs shownFilter for subsequent rollback
        view.platformPopup.selectItem(withTitle: "B站")
        view.searchField.stringValue = "爆款"
        view.filterChanged()
        view.select(workID: "TikTok:730001")
        try expect(view.selectedWorkID == "TikTok:730001" && view.platformPopup.indexOfSelectedItem == 0 && view.searchField.stringValue.isEmpty,
                   "select(workID:) must clear hidden filters")
        view.shortcomingsEditor.text = "跳转后未保存的笔记"
        view.notesChanged()
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            view.platformPopup.selectItem(withTitle: "视频号")
            view.filterChanged()
            try expect(view.selectedWorkID == "TikTok:730001"
                       && view.platformPopup.indexOfSelectedItem == 0
                       && view.searchField.stringValue.isEmpty
                       && view.works.contains(where: { $0.id == "TikTok:730001" }),
                       "Rollback after select(workID:) must stay synced on cleared filters")
        }
        _ = view.commitNotes()

        // Single-line fenced JSON parsing in CommentInsightAIService
        let singleLineFenced = #"```json {"praisePoints":["赞"],"painPoints":[],"topicIdeas":[],"nextImprovement":"改"}```"#
        let singleLineParsed = try CommentInsightAIService.parseResponse(singleLineFenced, analyzedCount: 1)
        try expect(singleLineParsed.praisePoints == ["赞"] && singleLineParsed.nextImprovement == "改",
                   "parseResponse must parse single-line fenced JSON")

        // DeepSeek AI Comment Insights + privacy stripping + one-click fill
        let commentsJSON = """
        {"schemaVersion":"inchwise-comments.v1","platform":"B站","accountId":"\(bili.id)","workId":"BV1","title":"爆款开箱解析",
         "fetchedAt":"2026-11-21T05:00:00.000Z","total":2,"truncated":false,"closed":false,"comments":[
          {"id":"c1","author":"隐私作者A","authorId":"u1","text":"对比画面太清楚了，学到了很多","time":"2026-11-20T08:00:00Z","likes":25,"ip":"北京","replyTotal":0,"replies":[]},
          {"id":"c2","author":"隐私作者B","authorId":"u2","text":"请问下次能不能出一期参数设置教程？前面节奏有点快","time":"2026-11-20T09:00:00Z","likes":12,"ip":"上海","replyTotal":0,"replies":[]}
         ]}
        """
        let commentURL = WorkComments.fileURL(root: root, accountID: bili.id, workID: "BV1")
        try FileManager.default.createDirectory(at: commentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(commentsJSON.utf8).write(to: commentURL)

        view.deepSeekKeyOverrideForTest = "not-a-real-deepseek-key"
        view.deepSeekTransportForTest = { request in
            let bodyText = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            try expect(!bodyText.contains("隐私作者A") && !bodyText.contains("隐私作者B") && !bodyText.contains("北京"),
                       "CommentInsightAIService must strip author & ip before sending to DeepSeek")
            let payload = #"{"choices":[{"finish_reason":"stop","message":{"content":"{\"praisePoints\":[\"对比画面清楚\"],\"painPoints\":[\"前半段节奏偏快\"],\"topicIdeas\":[\"参数设置实操教程\"],\"nextImprovement\":\"前 10 秒放慢语速并补充参数卡片\"}"}}]}"#
            return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
        }

        view.select(workID: "B站:BV1")
        let stamped = WorkComments.loadStamped(root: root, accountID: bili.id, workID: "BV1")!
        await view.runAICommentSummary(for: view.selectedWork!, comments: stamped.file.comments, stamp: stamped.stamp)
        try expect(view.aiInsightByWorkID["B站:BV1"]?.insight.praisePoints == ["对比画面清楚"], "AI insight must populate view cache")

        view.fillAIInsightIntoImprovementsTapped()
        try expect(view.improvementsEditor.text.contains("前 10 秒放慢语速并补充参数卡片"), "Fill button must populate improvementsEditor")
        try expect(store.workReview(workID: "B站:BV1").improvements.contains("前 10 秒放慢语速并补充参数卡片"),
                   "Fill button must persist review notes to store")
    }

    @MainActor
    private static func verifyM3SettingsF12(root: URL) async throws {
        // 1. LocalEnvironmentCheck probes (ready, Node tooOld, missing, custom chromeBin + Info.plist)
        let readyReport = await LocalEnvironmentCheck.run(probes: .init(
            node: { .found(URL(fileURLWithPath: "/opt/homebrew/bin/node"), version: "v22.12.0") },
            ytDLP: { URL(fileURLWithPath: "/opt/homebrew/bin/yt-dlp") },
            ffmpeg: { URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg") },
            chrome: { URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome") },
            cliVersion: { url, _ in url.lastPathComponent == "yt-dlp" ? "2025.01.12" : "ffmpeg version 7.1" },
            chromeVersion: { _ in "131.0.6778.86" }
        ))
        try expect(readyReport.readyCount == 4, "Expected 4/4 tools ready")

        let degradedReport = await LocalEnvironmentCheck.run(probes: .init(
            node: { .tooOld(URL(fileURLWithPath: "/usr/local/bin/node"), version: "v20.11.0") },
            ytDLP: { nil },
            ffmpeg: { nil },
            chrome: { nil },
            cliVersion: { _, _ in nil },
            chromeVersion: { _ in nil }
        ))
        try expect(degradedReport.readyCount == 0, "Degraded report should have 0 ready")
        try expect(degradedReport.tools.contains(where: {
            if $0.id == "node", case .outdated(_, let v, _) = $0.status { return v == "v20.11.0" }
            return false
        }), "Node tooOld status expected")

        let mockApp = root.appendingPathComponent("MockChrome.app/Contents", isDirectory: true)
        let macOSDir = mockApp.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let chromeBin = macOSDir.appendingPathComponent("Google Chrome")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: chromeBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chromeBin.path)
        let plistData = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "132.0.1"], format: .xml, options: 0)
        try plistData.write(to: mockApp.appendingPathComponent("Info.plist"))
        let cfgURL = root.appendingPathComponent("sidecar-config.json")
        try JSONSerialization.data(withJSONObject: ["chromeBin": chromeBin.path]).write(to: cfgURL)
        let resolvedChrome = LocalEnvironmentCheck.resolveChromeExecutable(sidecarConfigURL: cfgURL)
        try expect(resolvedChrome?.path == chromeBin.path, "resolveChromeExecutable must honor chromeBin")
        try expect(LocalEnvironmentCheck.readChromeBundleVersion(at: chromeBin) == "132.0.1", "readChromeBundleVersion must parse Info.plist")

        // .app directory lacking an executable regular binary must be rejected (never return directory path)
        let fakeApp = root.appendingPathComponent("FakeChrome.app", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)
        let fakeCfgURL = root.appendingPathComponent("fake-chrome-config.json")
        try JSONSerialization.data(withJSONObject: ["chromeBin": fakeApp.path]).write(to: fakeCfgURL)
        let missingDefault = root.appendingPathComponent("NoSuchChrome").path
        try expect(LocalEnvironmentCheck.resolveChromeExecutable(sidecarConfigURL: fakeCfgURL, defaultPath: missingDefault) == nil,
                   "resolveChromeExecutable must reject .app directory without executable binary")
        try expect(LocalEnvironmentCheck.resolveChromeExecutable(sidecarConfigURL: fakeCfgURL)?.path != fakeApp.path,
                   "resolveChromeExecutable must never return FakeChrome.app directory")
        let validAppBundleCfg = root.appendingPathComponent("valid-bundle-chrome-config.json")
        let mockAppBundle = root.appendingPathComponent("MockChrome.app", isDirectory: true)
        try JSONSerialization.data(withJSONObject: ["chromeBin": mockAppBundle.path]).write(to: validAppBundleCfg)
        try expect(LocalEnvironmentCheck.resolveChromeExecutable(sidecarConfigURL: validAppBundleCfg, defaultPath: missingDefault)?.path == chromeBin.path,
                   "resolveChromeExecutable must resolve Contents/MacOS/Google Chrome inside valid .app bundle")

        // 2. SettingsWindowController connections tab (quota 142/5,000, mock 200 & 401 tests, Light/Dark VisualLanguage)
        let store = WorkspaceStore(rootOverride: root.appendingPathComponent("store"))
        store.load()
        let support = root.appendingPathComponent("support", isDirectory: true)
        let budgetDir = support.appendingPathComponent("Inchwise/budget", isDirectory: true)
        try FileManager.default.createDirectory(at: budgetDir, withIntermediateDirectories: true)
        let monthFile = budgetDir.appendingPathComponent(String(FollowerAPI.day().prefix(7)) + ".json")
        try JSONEncoder().encode(142).write(to: monthFile)

        let fixtureSecret = "not-a-real-secret-token"
        let tikHub200: IntegrationHTTP.Transport = { req in
            let body = #"{"code":200,"user_data":{"balance":12.5,"account_disabled":false}}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let deepSeek200: IntegrationHTTP.Transport = { req in
            let body = #"{"data":[{"id":"deepseek-chat"},{"id":"deepseek-reasoner"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let hooks = SettingsWindowController.Hooks(
            store: store,
            isMenuBarFollowersOn: { false },
            setMenuBarFollowers: { _ in },
            trendColorsChanged: {},
            openAccounts: {},
            backup: {},
            restore: {},
            budgetSupportDirectory: support,
            tikHubTransport: tikHub200,
            deepSeekTransport: deepSeek200,
            environmentChecker: { readyReport },
            credentialOverride: { _ in fixtureSecret }
        )
        let settings = SettingsWindowController(hooks: hooks)
        settings.showTab(SettingsWindowController.connectionsTab)
        await settings.runEnvironmentCheckNow()
        await settings.runConnectionTest(for: .tikHub)
        await settings.runConnectionTest(for: .deepSeek)

        let titles = settings.controlTitlesForTest(tab: SettingsWindowController.connectionsTab)
        try expect(titles.contains("本月已用 142 / 5,000 次 · 约 $1.42"), "Quota label missing: \(titles)")
        try expect(titles.contains("测试连接") && titles.contains("重新检测"), "Diagnostic buttons missing: \(titles)")
        try expect(titles.contains(where: { $0.contains("yt-dlp") }) && titles.contains(where: { $0.contains("ffmpeg") })
                   && titles.contains(where: { $0.contains("Node.js") }) && titles.contains(where: { $0.contains("Chrome") }),
                   "Environment rows missing: \(titles)")
        try expect(titles.contains(where: { $0.contains("余额 $12.50") }), "TikHub test result missing: \(titles)")
        try expect(titles.contains(where: { $0.contains("可用模型 2 个") }), "DeepSeek test result missing: \(titles)")
        try expect(!titles.joined(separator: " ").contains(fixtureSecret), "API key leaked into Settings UI")

        if let win = settings.window, let content = win.contentView {
            for (modeName, appearance) in [("light", NSAppearance(named: .aqua)), ("dark", NSAppearance(named: .darkAqua))] {
                win.appearance = appearance
                content.layoutSubtreeIfNeeded()
                var issues: [NativeVerification.UIIssue] = []
                _ = NativeVerification.auditVisualLanguage(content, mode: "m3-settings-\(modeName)", issues: &issues)
                try expect(issues.isEmpty, "Settings connections VisualLanguage failed (\(modeName)): \(issues)")
            }
        }

        // Verify 401 failure path without leaking key
        var hooks401 = hooks
        hooks401.tikHubTransport = { req in
            (Data(fixtureSecret.utf8), HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }
        let settings401 = SettingsWindowController(hooks: hooks401)
        await settings401.runConnectionTest(for: .tikHub)
        if case .failure(let msg) = settings401.connectionTestResults[.tikHub] {
            try expect(msg.contains("401") && !msg.contains(fixtureSecret), "401 message invalid or leaked key: \(msg)")
        } else {
            throw M3Failure(message: "Expected 401 failure feedback")
        }
        settings.close()
        settings401.close()

        // Close-and-reopen race during LocalEnvironmentCheck must not stick in "正在检测…"
        actor EnvCheckGate {
            private var callCount = 0
            private var firstStarted = false
            private var secondStarted = false
            private var firstWaiter: CheckedContinuation<Void, Never>?
            private var secondWaiter: CheckedContinuation<Void, Never>?
            private var firstRelease: CheckedContinuation<Void, Never>?
            private var secondRelease: CheckedContinuation<Void, Never>?

            func run(report: LocalEnvironmentCheck.Report) async -> LocalEnvironmentCheck.Report {
                callCount += 1
                if callCount == 1 {
                    firstStarted = true
                    firstWaiter?.resume()
                    firstWaiter = nil
                    await withCheckedContinuation { firstRelease = $0 }
                } else if callCount == 2 {
                    secondStarted = true
                    secondWaiter?.resume()
                    secondWaiter = nil
                    await withCheckedContinuation { secondRelease = $0 }
                }
                return report
            }

            func waitForFirstStart() async {
                if !firstStarted { await withCheckedContinuation { firstWaiter = $0 } }
            }

            func waitForSecondStart() async {
                if !secondStarted { await withCheckedContinuation { secondWaiter = $0 } }
            }

            func releaseFirst() { firstRelease?.resume(); firstRelease = nil }
            func releaseSecond() { secondRelease?.resume(); secondRelease = nil }
        }

        let gate = EnvCheckGate()
        var raceHooks = hooks
        raceHooks.environmentChecker = { await gate.run(report: readyReport) }
        let raceSettings = SettingsWindowController(hooks: raceHooks)
        raceSettings.showTab(SettingsWindowController.connectionsTab)
        await gate.waitForFirstStart()
        try expect(raceSettings.isCheckingEnvironment, "Expected isCheckingEnvironment == true during Run 1")

        raceSettings.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        try expect(!raceSettings.isCheckingEnvironment, "windowWillClose must reset isCheckingEnvironment")

        raceSettings.refresh() // Simulates windowDidBecomeKey on reopen
        await gate.waitForSecondStart()
        try expect(raceSettings.isCheckingEnvironment, "Reopen must start Run 2 environment check")

        await gate.releaseFirst()
        try await Task.sleep(nanoseconds: 20_000_000)
        try expect(raceSettings.isCheckingEnvironment && raceSettings.environmentReport == nil,
                   "Cancelled Run 1 must not clobber active Run 2 isCheckingEnvironment")

        await gate.releaseSecond()
        for _ in 0..<100 where raceSettings.isCheckingEnvironment || raceSettings.environmentReport == nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let raceTitles = raceSettings.controlTitlesForTest(tab: SettingsWindowController.connectionsTab)
        try expect(!raceSettings.isCheckingEnvironment && raceSettings.environmentReport == readyReport
                   && !raceTitles.contains("正在检测…") && raceTitles.contains("4 / 4 项已就绪"),
                   "Reopened Settings must complete environment check without sticking in 正在检测…: \(raceTitles)")
        raceSettings.close()
    }
}
