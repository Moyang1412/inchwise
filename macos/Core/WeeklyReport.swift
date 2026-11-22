import Foundation

/// 周报: one week (Monday to Sunday, local time) — followers gained per account and against the week before, the
/// videos that went out and how each did against its account's usual, what was reviewed, and the 「下次怎么改」 lines
/// written that week as next week's to-do. Built from what's already stored; no network.
struct WeeklyReport: Equatable {
    struct AccountLine: Equatable {
        let name: String
        let platform: String
        let followers: Int?
        let delta: Int?
        let previousDelta: Int?
    }

    struct WorkLine: Equatable {
        let id: String
        let title: String
        let platform: String
        let accountName: String
        let publishedAt: Date
        let basis: String
        let value: Int?
        /// 「高 32%」「低 18%」「持平」, or nil when the account has too few videos to compare.
        let versus: String?
        let tone: Int
        let ratio: Double?
        let reviewed: Bool
    }

    let interval: DateInterval
    let accounts: [AccountLine]
    let works: [WorkLine]
    let reviewedThisWeek: Int
    /// 「下次怎么改」 lines from notes saved this week, newest first.
    let nextSteps: [String]
    /// The note starters (开头慢, 节奏拖…) written this week, most frequent first.
    let problems: [(String, Int)]

    static func == (a: WeeklyReport, b: WeeklyReport) -> Bool {
        a.interval == b.interval && a.accounts == b.accounts && a.works == b.works && a.reviewedThisWeek == b.reviewedThisWeek
            && a.nextSteps == b.nextSteps && a.problems.map(\.0) == b.problems.map(\.0) && a.problems.map(\.1) == b.problems.map(\.1)
    }

    var totalDelta: Int? { Self.sum(accounts.map(\.delta)) }
    var previousTotalDelta: Int? { Self.sum(accounts.map(\.previousDelta)) }

    private static func sum(_ values: [Int?]) -> Int? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = 2   // 周一
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func week(containing date: Date, calendar: Calendar = WeeklyReport.calendar) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
    }

    /// 「11月17日 – 11月23日」
    var title: String {
        let last = interval.end.addingTimeInterval(-1)
        return "\(Self.dayText(interval.start)) – \(Self.dayText(last))"
    }

    static func dayText(_ date: Date) -> String {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日"
    }

    static func signed(_ value: Int) -> String {
        value > 0 ? "+" + PanelUI.formatMetricNumber(value) : value < 0 ? "−" + PanelUI.formatMetricNumber(-value) : "0"
    }

    /// 「比平常高 32%」「和平常持平」
    static func versusPhrase(_ versus: String) -> String { versus == "持平" ? "和平常持平" : "比平常\(versus)" }

    var best: WorkLine? { works.filter { $0.ratio != nil }.max { ($0.ratio ?? 0) < ($1.ratio ?? 0) } }
    var worst: WorkLine? {
        let rated = works.filter { $0.ratio != nil }
        guard rated.count > 1 else { return nil }
        return rated.min { ($0.ratio ?? 0) < ($1.ratio ?? 0) }
    }

    /// The whole report as Markdown, for 复制 and 存为 Markdown.
    var markdown: String {
        var lines = ["# 积微周报 · \(title)", ""]
        lines.append("## 粉丝")
        if let total = totalDelta {
            var line = "本周共 \(Self.signed(total))"
            if let previous = previousTotalDelta { line += "（上周 \(Self.signed(previous))）" }
            lines.append(line)
        } else {
            lines.append("这一周没有记到粉丝数。")
        }
        for account in accounts {
            var line = "- \(account.platform) · \(account.name)："
            line += account.delta.map(Self.signed) ?? "没有记到"
            if let followers = account.followers { line += "，现在 \(PanelUI.formatMetricNumber(followers))" }
            if let previous = account.previousDelta { line += "（上周 \(Self.signed(previous))）" }
            lines.append(line)
        }
        lines += ["", "## 发布的作品"]
        if works.isEmpty { lines.append("这一周没有发布作品。") }
        for work in works {
            var line = "- 「\(work.title)」 \(work.platform) · \(work.accountName) · \(Self.dayText(work.publishedAt))"
            if let value = work.value { line += " · \(work.basis) \(PanelUI.formatMetricNumber(value))" }
            if let versus = work.versus { line += " · " + Self.versusPhrase(versus) }
            if !work.reviewed { line += " · 还没复盘" }
            lines.append(line)
        }
        if let best, worst != nil { lines += ["", "最好的一条：「\(best.title)」\(best.versus.map { "，" + Self.versusPhrase($0) } ?? "")"] }
        if let worst, worst.id != best?.id { lines.append("最弱的一条：「\(worst.title)」\(worst.versus.map { "，" + Self.versusPhrase($0) } ?? "")") }
        lines += ["", "## 复盘"]
        lines.append(reviewedThisWeek == 0 ? "这一周没有写复盘笔记。" : "写了 \(reviewedThisWeek) 条复盘笔记。")
        if !problems.isEmpty {
            lines.append("常写的问题：" + problems.map { "\($0.0)（\($0.1) 次）" }.joined(separator: "、"))
        }
        if !nextSteps.isEmpty {
            lines += ["", "## 下周要做"]
            lines += nextSteps.map { "- " + $0 }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

@MainActor
extension WorkspaceStore {
    /// The week containing `date`. `now` bounds a week still in progress (nothing after it counts).
    func weeklyReport(weekOf date: Date, now: Date = Date()) -> WeeklyReport {
        let calendar = WeeklyReport.calendar
        let interval = WeeklyReport.week(containing: date, calendar: calendar)
        let previous = WeeklyReport.week(containing: interval.start.addingTimeInterval(-86_400), calendar: calendar)
        let end = min(interval.end, max(now, interval.start))

        // Followers: each account's count at the end of the week against the last count before it began.
        func delta(accountID: String, in range: DateInterval, until: Date) -> (Int?, Int?) {
            guard until > range.start else { return (nil, nil) }
            let startDay = FollowerAPI.day(range.start)
            let endDay = FollowerAPI.day(until.addingTimeInterval(-1))
            let snapshots = accountSnapshotIndex.activeByAccount[accountID] ?? []
            guard let last = snapshots.last(where: { $0.date >= startDay && $0.date <= endDay }) else { return (nil, nil) }
            let baseline = snapshots.last(where: { $0.date < startDay })
            let change = baseline.flatMap { previous in
                let result = last.followers.subtractingReportingOverflow(previous.followers)
                return result.overflow ? nil : result.partialValue
            }
            return (last.followers, change)
        }
        let accounts = self.accounts.filter(\.enabled).map { account -> WeeklyReport.AccountLine in
            let (followers, change) = delta(accountID: account.id, in: interval, until: end)
            let (_, before) = delta(accountID: account.id, in: previous, until: previous.end)
            return .init(name: account.displayName, platform: PanelUI.displayPlatformName(account.platform),
                         followers: followers, delta: change, previousDelta: before)
        }.filter { $0.followers != nil || $0.previousDelta != nil }

        let all = allPublishedWorks()
        let reviews = rawState["workReviews"] as? [String: [String: String]] ?? [:]
        let names = Dictionary(self.accounts.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let works = all.compactMap { work -> WeeklyReport.WorkLine? in
            guard let published = work.publishedAt, published >= interval.start, published < end else { return nil }
            let comparison = WorkComparison.make(for: work, among: all)
            let own = work.reviewBasis.value
            var versus: String?, tone = 0, ratio: Double?
            if let own, let median = comparison.medianCount, median > 0 {
                let result = WorkComparison.versus(Double(own), median)
                versus = result.text
                tone = result.tone
                ratio = Double(own) / median
            }
            let note = reviews[work.id]
            let reviewed = !(note?["shortcomings"] ?? "").isEmpty || !(note?["improvements"] ?? "").isEmpty
            return .init(id: work.id, title: work.title, platform: PanelUI.displayPlatformName(work.platform),
                         accountName: names[work.accountID] ?? work.brand, publishedAt: published, basis: work.reviewBasis.label,
                         value: own, versus: versus, tone: tone, ratio: ratio, reviewed: reviewed)
        }.sorted { ($0.ratio ?? -1, $0.publishedAt) > ($1.ratio ?? -1, $1.publishedAt) }

        // Notes saved this week: how many, the starters they used, and their 「下次怎么改」 lines.
        var reviewed = 0
        var steps: [(Date, String)] = []
        var problemCounts: [String: Int] = [:]
        for note in reviews.values {
            guard let stamp = note["updatedAt"].flatMap({ try? Date($0, strategy: Self.workReviewDateFormat) }),
                  stamp >= interval.start, stamp < end else { continue }
            let shortcomings = note["shortcomings"] ?? "", improvements = note["improvements"] ?? ""
            guard !shortcomings.isEmpty || !improvements.isEmpty else { continue }
            reviewed += 1
            for starter in ReviewPatterns.problemStarters where shortcomings.contains(starter) { problemCounts[starter, default: 0] += 1 }
            for line in improvements.split(whereSeparator: \.isNewline) {
                let text = line.trimmingCharacters(in: CharacterSet(charactersIn: "·•-* ").union(.whitespaces))
                if !text.isEmpty { steps.append((stamp, text)) }
            }
        }
        var seen = Set<String>()
        let nextSteps = steps.sorted { $0.0 > $1.0 }.map(\.1).filter { seen.insert($0).inserted }.prefix(8)
        let problems = problemCounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
        return WeeklyReport(interval: interval, accounts: accounts, works: works, reviewedThisWeek: reviewed,
                            nextSteps: Array(nextSteps), problems: problems)
    }
}
