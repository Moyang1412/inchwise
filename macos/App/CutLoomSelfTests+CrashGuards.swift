import AppKit
import Foundation

extension AppDelegate {
    /// The crash and hang paths an outside review found: each input below used to trap (or wait forever) and must
    /// now come back as an ordinary value.
    @MainActor
    static func checkCrashGuards() -> String? {
        // 审片批注: 「1e20」 was saved and `Int(…)` trapped on every open; non-finite values from a file likewise.
        let parse = TimecodedReviewNote.parse
        guard parse("") == 0, parse("90") == 90, parse("1:30") == 90, parse("1:02:03") == 3723,
              parse("1e20") == nil, parse("inf") == nil, parse("nan") == nil, parse("-5") == nil, parse("1:2:3:4") == nil,
              parse("abc") == nil, parse("100:00:00") == nil else {
            return "crash-guards: timecode parsing accepts something it can't show"
        }
        let huge = TimecodedReviewNote(raw: ["timecodeSeconds": NSNumber(value: 1e20), "note": "x"])
        let notANumber = TimecodedReviewNote(timecodeSeconds: .nan, category: "画面", note: "x")
        guard huge.formattedTimecode == "5999:59", notANumber.formattedTimecode == "00:00",
              TimecodedReviewNote.clock(-.infinity) == "00:00" else {
            return "crash-guards: stored timecodes out of range (\(huge.formattedTimecode), \(notANumber.formattedTimecode))"
        }

        // 撤销分镜提案 with two shots sharing an id: Dictionary(uniqueKeysWithValues:) trapped.
        let before: [String: Any] = ["storyboardShots": [] as [[String: Any]]]
        let after: [String: Any] = ["storyboardShots": [["id": "s1", "text": "a"], ["id": "s1", "text": "b"]]]
        let current: [String: Any] = ["storyboardShots": [["id": "s1", "text": "a"], ["id": "s1", "text": "b"], ["id": "s2", "text": "c"]]]
        let reverted = ThreeWayMerge.revert(before: before, after: after, current: current) as? [String: Any]
        guard (reverted?["storyboardShots"] as? [[String: Any]])?.count == 3,
              ThreeWayMerge.hasUniqueIDs([["id": "a"], ["id": "b"]]), !ThreeWayMerge.hasUniqueIDs([["id": "a"], ["id": "a"]]) else {
            return "crash-guards: undo with duplicate shot ids did not keep the current shots"
        }

        // 粉丝数: every count is held to a trillion, so totals of many accounts can't overflow `Int`.
        let giant = AccountSnapshotRecord(dict: ["accountId": "a", "date": "2026-11-20", "followers": NSNumber(value: 4_000_000_000_000_000_000),
                                                 "views": NSNumber(value: 1e30), "likes": NSNumber(value: -3)])
        guard giant?.followers == MetricCeiling.value, giant?.views == MetricCeiling.value, giant?.likes == 0,
              MetricCeiling.clamp(NSNumber(value: Double.infinity)) == MetricCeiling.value,
              case .failure = ChineseNumberParser.parseInt("4000000000000000000"),
              case .success(12_000) = ChineseNumberParser.parseInt("1.2万"),
              FollowerWork(id: "w", title: "t", url: nil, publishedAt: nil, views: .max, likes: nil, comments: nil).views == MetricCeiling.value else {
            return "crash-guards: counts are not held to the ceiling"
        }
        let sum = Array(repeating: MetricCeiling.value, count: 1_000).reduce(0, +)
        guard sum == MetricCeiling.value * 1_000 else { return "crash-guards: ceiling sum" }

        // 导出发布包: a bounded run comes back even when the process doesn't.
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        let started = Date()
        guard !CoverService.runBounded(sleeper, timeout: 0.3), Date().timeIntervalSince(started) < 5, !sleeper.isRunning else {
            return "crash-guards: a bounded process run did not stop a stuck process"
        }
        print("crash-guards: PASS (timecodes, duplicate shot ids, count ceiling, bounded ffmpeg)")
        return nil
    }
}
