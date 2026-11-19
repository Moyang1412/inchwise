import AppKit
import Darwin
import Foundation

extension AppDelegate {
    @MainActor
    static func verifyP0_7(store: WorkspaceStore, tmp: URL) -> String? {
        store.createItem(title: "P0-7 排期与门禁测试", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let target = store.selectedItem else { return "P0-7 createItem failed" }

        let cal = Calendar.current
        // 2026-08 starts on Saturday with 31 days -> 6 calendar rows
        guard let aug15 = cal.date(from: DateComponents(year: 2026, month: 8, day: 15, hour: 10, minute: 35)),
              let aug16 = cal.date(from: DateComponents(year: 2026, month: 8, day: 16, hour: 21, minute: 45)),
              let sep10 = cal.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 9, minute: 15)) else {
            return "P0-7 failed to construct calendar test dates"
        }

        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.frame = NSRect(x: 0, y: 0, width: 720, height: 680)
        schedule.reload()

        schedule.selectPlatformForTest("小红书")
        schedule.setMonthAndSelectionForTest(displayedMonth: aug15, selectedDate: aug15, time: aug15)
        schedule.triggerScheduleForTest()

        schedule.selectPlatformForTest("B站")
        schedule.setMonthAndSelectionForTest(displayedMonth: aug15, selectedDate: aug16, time: aug16)
        schedule.triggerScheduleForTest()

        let xhsSched = store.scheduledRelease(for: target.id, platform: "小红书")?["scheduledAt"] as? String ?? ""
        let biliSched = store.scheduledRelease(for: target.id, platform: "B站")?["scheduledAt"] as? String ?? ""
        guard !xhsSched.isEmpty, !biliSched.isEmpty, xhsSched != biliSched else {
            return "P0-7 multi-platform schedules overwrote each other: xhs=\(xhsSched) bili=\(biliSched)"
        }
        guard CalendarMonthView.formatMinute(xhsSched) == "10:35",
              CalendarMonthView.formatMinute(biliSched) == "21:45" else {
            return "P0-7 minute precision lost: xhs=\(xhsSched) bili=\(biliSched)"
        }

        // Saving a third platform variant must not inherit another platform's scheduledAt
        _ = store.upsertPlatformVariant(itemID: target.id, platform: "抖音", title: "抖音变体", body: "抖音正文", tags: ["剪辑"])
        let dySchedBefore = store.scheduledRelease(for: target.id, platform: "抖音")?["scheduledAt"] as? String ?? ""
        guard dySchedBefore.isEmpty else {
            return "P0-7 unscheduled variant inherited schedule: \(dySchedBefore)"
        }

        // Cancelling 小红书 must leave B站 intact
        schedule.selectPlatformForTest("小红书")
        schedule.triggerClearScheduleForTest()
        let xhsAfterClear = store.scheduledRelease(for: target.id, platform: "小红书")?["scheduledAt"] as? String ?? ""
        let biliAfterClear = store.scheduledRelease(for: target.id, platform: "B站")?["scheduledAt"] as? String ?? ""
        guard xhsAfterClear.isEmpty, CalendarMonthView.formatMinute(biliAfterClear) == "21:45" else {
            return "P0-7 single-platform clear mutated sibling platform: xhs=\(xhsAfterClear) bili=\(biliAfterClear)"
        }

        // Render both 6-row (Aug 2026) and 5-row (Sep 2026) calendar months and verify pills are visible
        _ = store.scheduleRelease(itemID: target.id, platform: "抖音", scheduledAt: ISO8601DateFormatter().string(from: sep10))
        for (monthDate, expectedRows) in [(aug15, 6), (sep10, 5)] {
            let layoutCheck = CalendarMonthView.pillSlotLayout(forBoundsHeight: 322, rows: expectedRows)
            guard layoutCheck.maxVisible >= 1 else {
                return "P0-7 calendar height budget yielded 0 visible pills for \(expectedRows)-row month"
            }
            schedule.setMonthAndSelectionForTest(displayedMonth: monthDate, selectedDate: monthDate)
            let calView = schedule.currentCalendarView
            calView.frame = NSRect(x: 0, y: 0, width: 680, height: 322)
            guard let rep = calView.bitmapImageRepForCachingDisplay(in: calView.bounds) else {
                return "P0-7 failed bitmap allocation for calendar"
            }
            calView.cacheDisplay(in: calView.bounds, to: rep)
            guard calView.lastRenderedPillCount >= 1 else {
                return "P0-7 rendered 0 schedule pills for \(expectedRows)-row month"
            }
        }

        // Cover image path recognition & aligned Gate vs stageRelease behavior
        let coverFile = tmp.appendingPathComponent("p07-cover.png")
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 16, height: 16).fill()
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            return "P0-7 failed to encode dummy PNG cover"
        }
        try? pngData.write(to: coverFile)
        let coverRes = store.setCoverImage(itemID: target.id, from: coverFile)
        let updatedCoverPath = store.items.first(where: { $0.id == target.id })?.coverImagePath
        let checkWithCover = store.validatePlatformSpec(itemID: target.id, platform: "抖音")
        guard !checkWithCover.warnings.contains(where: { $0.contains("尚未配置封面") }) else {
            return "P0-7 validatePlatformSpec ignored item.coverImagePath (coverRes=\(coverRes), coverPath=\(updatedCoverPath ?? "nil"), warnings=\(checkWithCover.warnings))"
        }

        // Unresolved review note must block both gate UI check and stageRelease
        store.addReviewNote(itemID: target.id, timecodeSeconds: 5, category: "声音", note: "需要修音")
        guard let withNote = store.items.first(where: { $0.id == target.id }),
              let noteID = withNote.reviewNotes.first?.id else {
            return "P0-7 failed to add review note"
        }
        let blockedGate = store.validatePlatformSpec(itemID: target.id, platform: "抖音")
        let blockedMsg = store.stageRelease(itemID: target.id, platform: "抖音")
        guard !blockedGate.isValid, !blockedMsg.hasPrefix("已准备"), blockedGate.blockers.first == blockedMsg else {
            return "P0-7 gate/stageRelease mismatch for unresolved review note: gate=\(blockedGate.blockers) msg=\(blockedMsg)"
        }

        // Resolve note -> empty body keeps warning only, draft-level staging succeeds and returns exports/releases path
        store.toggleReviewNoteResolved(itemID: target.id, noteID: noteID)
        _ = store.upsertPlatformVariant(itemID: target.id, platform: "小红书", title: "草稿标题", body: "", tags: [])
        let warnOnlyGate = store.validatePlatformSpec(itemID: target.id, platform: "小红书")
        guard warnOnlyGate.isValid, !warnOnlyGate.warnings.isEmpty else {
            return "P0-7 expected warnings without blockers for empty body draft staging"
        }
        schedule.selectPlatformForTest("小红书")
        schedule.reload()
        schedule.triggerStageForTest()
        guard let feedback = schedule.currentStagingFeedback,
              feedback.hasPrefix("已准备"),
              feedback.contains("exports/releases/") else {
            return "P0-7 draft-level staging did not surface generated exports/releases path: \(schedule.currentStagingFeedback ?? "nil")"
        }

        // Ordinary item with changes_requested review must block both validatePlatformSpec and stageRelease
        _ = store.recordContentReview(contentID: target.id, state: "changes_requested", evidence: "需修改开头")
        let rejectedGate = store.validatePlatformSpec(itemID: target.id, platform: "抖音")
        let rejectedStage = store.stageRelease(itemID: target.id, platform: "抖音")
        guard !rejectedGate.isValid, !rejectedStage.hasPrefix("已准备"), rejectedGate.blockers.first == rejectedStage else {
            return "P0-7 ordinary item changes_requested did not align gate and stageRelease"
        }

        return nil
    }

    @MainActor
    static func verifyP0_8(store: WorkspaceStore, tmp: URL) -> String? {
        // 1. Dead-PID lock reclaim must succeed immediately without 15s wait
        let lockPath = store.appRoot.appendingPathComponent("state.lock").path
        try? "pid=999999\n".write(toFile: lockPath, atomically: true, encoding: .utf8)
        let lockStart = Date()
        do {
            try store.acquireLock()
            store.releaseLock()
        } catch {
            return "P0-8 acquireLock failed to reclaim dead PID lock: \(error.localizedDescription)"
        }
        let lockElapsed = Date().timeIntervalSince(lockStart)
        guard lockElapsed < 0.5 else {
            return "P0-8 acquireLock took too long on dead PID lock: \(lockElapsed)s"
        }

        // 2. Async import & video frame writeback must guard against item switching
        store.createItem(title: "P0-8 条目A", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let itemA = store.selectedItem else { return "P0-8 failed creating itemA" }
        store.createItem(title: "P0-8 条目B", body: "", kind: "video", audienceMyth: "", coreHook: "")
        guard let itemB = store.selectedItem else { return "P0-8 failed creating itemB" }

        store.selectedID = itemA.id
        let dummyVideo = tmp.appendingPathComponent("p08-missing-video.mp4")
        FileManager.default.createFile(atPath: dummyVideo.path, contents: Data("not-a-valid-mp4".utf8))
        var frameMsg: String?
        store.extractVideoFrameAsCoverAsync(itemID: itemA.id, assetURL: dummyVideo, at: 0.5, requireSameSelection: true, completion: { msg in
            frameMsg = msg
        })
        // Switch immediately before async completes
        store.selectedID = itemB.id
        let deadlineFrame = Date().addingTimeInterval(3.0)
        while frameMsg == nil && Date() < deadlineFrame {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard frameMsg?.contains("已切换条目") == true else {
            return "P0-8 async frame extraction ignored item switch guard: \(frameMsg ?? "nil")"
        }
        guard (store.items.first(where: { $0.id == itemB.id })?.coverImagePath ?? "").isEmpty else {
            return "P0-8 async frame leaked onto newly selected itemB"
        }

        store.selectedID = itemA.id
        let dummyAsset = tmp.appendingPathComponent("p08-asset.txt")
        try? "large asset test\n".write(to: dummyAsset, atomically: true, encoding: .utf8)
        var importMsg: String?
        store.importAssetAsync(at: dummyAsset, forItemID: itemA.id) { msg in
            importMsg = msg
        }
        store.selectedID = itemB.id
        let deadlineImport = Date().addingTimeInterval(3.0)
        while importMsg == nil && Date() < deadlineImport {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard importMsg?.contains("已切换条目") == true,
              store.linkedAssets(for: itemA.id).isEmpty,
              store.linkedAssets(for: itemB.id).isEmpty else {
            return "P0-8 importAssetAsync leaked asset across item switch: msg=\(importMsg ?? "nil")"
        }

        // 3. Reject mkv/webm in CoverService.saveCoverImageFile per Decision 6
        do {
            _ = try CoverService.shared.saveCoverImageFile(itemID: itemA.id, sourceURL: tmp.appendingPathComponent("skip.mkv"), appRoot: store.appRoot)
            return "P0-8 expected saveCoverImageFile to reject .mkv"
        } catch {
            if !error.localizedDescription.contains("mkv") {
                return "P0-8 unexpected error for .mkv cover: \(error.localizedDescription)"
            }
        }

        // 4. Remote cover downloadBytes must report explicit timeout / HTTP status (not "空响应")
        guard let timeoutCheck = verifyLocalHTTPFailure(
            mode: .hang,
            expectSubstring: "超时",
            forbidExact: "空响应"
        ) else {
            guard let http504Check = verifyLocalHTTPFailure(
                mode: .status504,
                expectSubstring: "504",
                forbidExact: "空响应"
            ) else {
                store.selectedID = itemB.id
                return nil
            }
            return http504Check
        }
        return timeoutCheck
    }

    private enum LocalHTTPStubMode { case hang, status504 }

    @MainActor
    private static func verifyLocalHTTPFailure(mode: LocalHTTPStubMode, expectSubstring: String, forbidExact: String) -> String? {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else { return "P0-8 failed creating local test socket" }
        var yes: Int32 = 1
        Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(listenFD, 4) == 0 else {
            Darwin.close(listenFD)
            return "P0-8 failed binding/listening local HTTP stub socket"
        }

        var sinLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        var boundAddr = sockaddr_in()
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(listenFD, $0, &sinLen)
            }
        }
        let port = UInt16(bigEndian: boundAddr.sin_port)

        DispatchQueue.global(qos: .userInitiated).async {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD >= 0 {
                switch mode {
                case .hang:
                    var buf = [UInt8](repeating: 0, count: 512)
                    _ = Darwin.recv(clientFD, &buf, buf.count, 0)
                    usleep(600_000)
                case .status504:
                    var buf = [UInt8](repeating: 0, count: 512)
                    _ = Darwin.recv(clientFD, &buf, buf.count, 0)
                    let resp = "HTTP/1.1 504 Gateway Timeout\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    _ = resp.withCString { ptr in
                        Darwin.send(clientFD, ptr, strlen(ptr), 0)
                    }
                }
                Darwin.close(clientFD)
            }
            Darwin.close(listenFD)
        }

        guard let url = URL(string: "http://127.0.0.1:\(port)/cover.jpg") else { return "P0-8 invalid stub URL" }
        var capturedError: String?
        var completed = false
        Task {
            do {
                _ = try await CoverService.shared.downloadBytes(url: url, timeoutSeconds: 0.25)
            } catch {
                capturedError = error.localizedDescription
            }
            completed = true
        }
        let deadline = Date().addingTimeInterval(3.0)
        while !completed && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard completed, let errText = capturedError else {
            return "P0-8 remote cover download test did not fail as expected (\(mode))"
        }
        guard errText != forbidExact, errText.contains(expectSubstring) else {
            return "P0-8 remote cover error reported '\(errText)', expected '\(expectSubstring)' and not '\(forbidExact)'"
        }
        return nil
    }
}
