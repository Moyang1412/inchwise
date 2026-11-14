import AppKit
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
}
