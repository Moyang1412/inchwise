import Foundation

struct FollowerInsight: Equatable {
    enum Kind: String { case gain, publishDay, views, engagement }

    let kind: Kind
    let tag: String
    let text: String
    let emphasis: [String]
}

extension WorkspaceStore {
    func followerInsights(days: Int = 7, endingOn day: String) -> [FollowerInsight] {
        guard days > 0, let end = ReleaseEvidence.civilDay(day),
              let start = Self.shiftDateString(day, byDays: -days), start < day,
              let cutoff = ReleaseEvidence.cutoff(after: end) else { return [] }

        let history = publishedWorkHistory(before: cutoff)
        let latestPublication = history.latestRelease
        let publicationDay = latestPublication.map { ReleaseEvidence.day($0.date) }
        let priorDay = publicationDay.flatMap { Self.shiftDateString($0, byDays: -1) }
        let priorWeek = publicationDay.flatMap { Self.shiftDateString($0, byDays: -8) }
        let dates = Set([start, day] + [publicationDay, priorDay, priorWeek].compactMap { $0 })
        let totals = FollowerInsightData.followerTotals(accounts: accounts, snapshots: accountSnapshots, dates: dates)
        let gain = FollowerInsightData.gain(days: days, from: totals[start], to: totals[day])

        let publishDay: FollowerInsight?
        if let latestPublication, let item = items.first(where: { $0.id == latestPublication.itemID }),
           let publicationDay, let priorDay, let priorWeek {
            publishDay = FollowerInsightData.publishDay(title: item.title, on: totals[publicationDay],
                                                       priorDay: totals[priorDay], priorWeek: totals[priorWeek])
        } else {
            publishDay = nil
        }

        var views: FollowerInsight?
        var engagement: FollowerInsight?
        if let work = history.latestWork, let item = items.first(where: { $0.id == work.itemID }) {
            let metrics = latestReleaseMetrics(itemID: work.itemID, publishedReleases: history.releasesByItem[work.itemID, default: []],
                                               through: day, requiring: "views")
            views = FollowerInsightData.views(title: item.title, metrics: metrics)
            engagement = FollowerInsightData.engagement(title: item.title, metrics: metrics)
        }
        return [gain, publishDay, views, engagement].compactMap { $0 }
    }
}

enum FollowerInsightData {
    typealias Totals = [String: Int]

    static func followerTotals(accounts: [AccountRecord], snapshots: [AccountSnapshotRecord],
                               dates: Set<String>) -> [String: Totals] {
        let enabled = accounts.filter(\.enabled)
        guard !enabled.isEmpty else { return [:] }
        var snapshotsByDay: [String: [String: AccountSnapshotRecord]] = [:]
        for snapshot in snapshots where snapshot.status == AccountSnapshotStatus.active.rawValue && dates.contains(snapshot.date) {
            if let existing = snapshotsByDay[snapshot.date]?[snapshot.accountId],
               (existing.capturedAt, existing.id) >= (snapshot.capturedAt, snapshot.id) { continue }
            snapshotsByDay[snapshot.date, default: [:]][snapshot.accountId] = snapshot
        }

        var result: [String: Totals] = [:]
        days: for (date, rows) in snapshotsByDay {
            var totals: Totals = [:]
            for account in enabled {
                guard let row = rows[account.id], row.followers >= 0 else { continue days }
                let sum = totals[account.platform, default: 0].addingReportingOverflow(row.followers)
                guard !sum.overflow else { continue days }
                totals[account.platform] = sum.partialValue
            }
            result[date] = totals
        }
        return result
    }

    static func gain(days: Int, from start: Totals?, to end: Totals?) -> FollowerInsight? {
        guard let start, let end, let total = difference(from: start, to: end), total > 0 else { return nil }
        let changes = end.compactMap { platform, count in start[platform].map { (platform, count - $0) } }
        guard let (platform, amount) = changes.sorted(by: ranksBefore).first, amount > 0,
              let share = percent(Double(amount) / Double(total)) else { return nil }
        let window = ChineseNumberParser.format(days)
        let change = "+" + ChineseNumberParser.format(amount)
        let combined = "+" + ChineseNumberParser.format(total)
        return FollowerInsight(kind: .gain, tag: "涨粉",
                               text: "近 \(window) 天涨粉最多的是\(Self.afterHan(platform)) \(change)，占全平台 \(combined) 的 \(share)。",
                               emphasis: [window, platform, change, combined, share])
    }

    static func publishDay(title: String, on day: Totals?, priorDay: Totals?, priorWeek: Totals?) -> FollowerInsight? {
        guard let change = difference(from: priorDay, to: day),
              let weekChange = difference(from: priorWeek, to: priorDay) else { return nil }
        let average = Double(weekChange) / 7
        guard let roundedAverage = Int(exactly: average.rounded()) else { return nil }
        let count = ChineseNumberParser.format(abs(change))
        let description = change == 0 ? "粉丝净增 \(count)" : "\(change > 0 ? "涨了" : "少了") \(count) 粉"
        let baseline = ChineseNumberParser.format(roundedAverage)
        let difference = Double(change) - average
        let comparison: String
        var emphasis = [count, "7", baseline]
        if difference == 0 {
            comparison = "和前 7 天日均（\(baseline)）持平"
        } else if average == 0 {
            comparison = "前 7 天日均净增为 \(baseline)"
        } else {
            guard let relative = percent(abs(difference / average)) else { return nil }
            comparison = "比前 7 天日均（\(baseline)）\(difference > 0 ? "多" : "少") \(relative)"
            emphasis.append(relative)
        }
        return FollowerInsight(kind: .publishDay, tag: "发布日",
                               text: "『\(title)』发布当天全平台\(description)，\(comparison)。", emphasis: emphasis)
    }

    static func views(title: String, metrics: [String: [String: Any]]) -> FollowerInsight? {
        let counts = metrics.compactMap { platform, values in ReleaseEvidence.count(values["views"]).map { (platform, $0) } }
        guard counts.count >= 2, let (platform, views) = counts.sorted(by: ranksBefore).first, views > 0 else { return nil }
        let total = counts.reduce(0.0) { $0 + Double($1.1) }
        guard let share = percent(Double(views) / total) else { return nil }
        let formatted = ChineseNumberParser.format(views)
        return FollowerInsight(kind: .views, tag: "播放",
                               text: "『\(title)』播放最多的是\(Self.afterHan(platform)) \(formatted) 次，占已记录播放的 \(share)。",
                               emphasis: [platform, formatted, share])
    }

    static func engagement(title: String, metrics: [String: [String: Any]]) -> FollowerInsight? {
        let rates = metrics.compactMap { platform, values -> (String, Double)? in
            let interactions = ["likes", "comments", "shares", "saves"].compactMap { ReleaseEvidence.count(values[$0]) }
            guard let views = ReleaseEvidence.count(values["views"]), views > 0, !interactions.isEmpty else { return nil }
            return (platform, interactions.reduce(0.0) { $0 + Double($1) } / Double(views))
        }.sorted(by: ranksBefore)
        guard rates.count >= 2, let (highest, high) = rates.first, let (lowest, low) = rates.last, low > 0,
              let highPercent = percent(high), let lowPercent = percent(low) else { return nil }
        let multiple = (high / low).formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...1)))
        return FollowerInsight(kind: .engagement, tag: "互动",
                               text: "『\(title)』互动率最高的是\(Self.afterHan(highest))（\(highPercent)），是最低的\(Self.afterHan(lowest))（\(lowPercent)）的 \(multiple) 倍。",
                               emphasis: [highest, highPercent, lowest, lowPercent, multiple])
    }

    static func difference(from start: Totals?, to end: Totals?) -> Int? {
        guard let start, let end else { return nil }
        var total = 0
        for (platform, endCount) in end {
            guard let startCount = start[platform] else { return nil }
            let change = total.addingReportingOverflow(endCount - startCount)
            guard !change.overflow else { return nil }
            total = change.partialValue
        }
        return total == Int.min ? nil : total
    }

    private static func ranksBefore<Value: Comparable>(_ lhs: (String, Value), _ rhs: (String, Value)) -> Bool {
        lhs.1 == rhs.1 ? lhs.0 < rhs.0 : lhs.1 > rhs.1
    }

    /// 「的」 + 「B站」 → 「的 B站」: a space where a Han character meets a Latin letter or digit (visual-language.md).
    private static func afterHan(_ name: String) -> String {
        guard let first = name.unicodeScalars.first, first.isASCII, CharacterSet.alphanumerics.contains(first) else { return name }
        return " " + name
    }

    private static func percent(_ value: Double) -> String? {
        Int(exactly: (value * 100).rounded()).map { ChineseNumberParser.format($0) + "%" }
    }
}
