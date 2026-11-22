import AppKit
import Foundation

extension AppDelegate {
    /// The crash and hang paths an outside review found: each input below used to trap (or wait forever) and must
    /// now come back as an ordinary value.
    @MainActor
    static func checkCrashGuards() -> String? {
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

        print("crash-guards: PASS (count ceiling)")
        return nil
    }
}
