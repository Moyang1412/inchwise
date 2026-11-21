import Foundation

/// The strip of daily bars under 今天's chart: how much the followers moved each day.
struct FollowerDailyBars: Equatable {
    /// Each day's change from the day before; nil where it isn't known. 0 is a known day without change.
    let values: [Int?]
    /// Per day, the platforms in the sum that have no count for it or the day before — said in the hover box, so a
    /// partial sum doesn't pass for the whole day.
    let missing: [[String]]
    /// The largest change in the range, which the tallest bar stands for.
    let biggest: UInt

    static let none = FollowerDailyBars(values: [], missing: [], biggest: 0)

    /// 总量's 全平台 line: that line's own day-to-day change (every account of the brand, hidden platforms too; nil
    /// unless all of them have both days), so the bar never disagrees with the line above it. Otherwise the picked
    /// platforms' changes added up (the hovered platform's alone, or every shown one).
    static func make(series: [FollowerGrowthChart.Series], picked platform: String?, lineDeltas: [Int?]?, days: Int) -> FollowerDailyBars {
        var values: [Int?] = [], missing: [[String]] = []
        if let lineDeltas {
            values = (0..<days).map { lineDeltas.indices.contains($0) ? lineDeltas[$0] : nil }
            missing = values.map { _ in [] }
        } else {
            let picked = series.filter { platform == nil || $0.platform == platform }
            for day in 0..<days {
                var sum: Int?, absent: [String] = [], overflow = false
                for item in picked {
                    guard item.deltas.indices.contains(day), let delta = item.deltas[day] else { absent.append(item.platform); continue }
                    let next = (sum ?? 0).addingReportingOverflow(delta)
                    if next.overflow { overflow = true } else { sum = next.partialValue }
                }
                values.append(overflow ? nil : sum)
                missing.append(overflow || sum == nil ? [] : absent)
            }
        }
        return FollowerDailyBars(values: values, missing: missing, biggest: values.compactMap { $0?.magnitude }.max() ?? 0)
    }
}
