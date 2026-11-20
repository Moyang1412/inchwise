import AppKit
import Foundation

extension AppDelegate {
    /// The pieces 复盘 and 今天 were rebuilt from: the list's pace numbers, the verdict card's words, the note starters,
    /// the three steps and the follower milestone line.
    @MainActor
    static func checkReviewRedesign() -> String? {
        if let failure = checkReviewPaceAndVerdict() { return failure }
        if let failure = checkFollowerMilestone() { return failure }

        // A starter becomes the note's next line, cursor after it; blank lines at the end don't pile up.
        let editor = WorkNoteEditor(title: "哪里不足", placeholder: "…", starters: ["开头慢", "节奏拖"])
        var changes = 0
        editor.onChange = { changes += 1 }
        editor.insertStarter("开头慢")
        editor.text = editor.text + "8 秒才进主题\n\n"
        editor.insertStarter("节奏拖")
        guard editor.text == "· 开头慢：8 秒才进主题\n· 节奏拖：", changes == 2, editor.starterTitles == ["开头慢", "节奏拖"],
              editor.textView.selectedRange().location == (editor.text as NSString).length else {
            return "review-redesign: starter insert (got \(editor.text.debugDescription))"
        }

        // Steps: 对照数据 always done; video and notes tick off as they're done.
        let steps = ReviewStepsView()
        guard steps.states == [.done, .todo, .todo] else { return "review-redesign: steps start state \(steps.states)" }
        steps.update(videoLinked: false, notesFilled: 1)
        let half = steps.states
        steps.update(videoLinked: true, notesFilled: 2)
        guard half == [.done, .todo, .partial], steps.states == [.done, .done, .done] else {
            return "review-redesign: steps update (\(half) → \(steps.states))"
        }
        print("review-redesign: PASS (pace, verdict, milestone, starters, steps)")
        return nil
    }

    private static func reviewWork(_ id: String, account: String = "a", views: Int?) -> PublishedWork {
        PublishedWork(accountID: account, brand: "b", platform: "B站", workID: id, title: id, url: nil, publishedAt: nil,
                      coverFileURL: nil, views: views, likes: nil, comments: nil, shares: nil, collects: nil, viewsDelta: nil,
                      fetchedAt: nil, linkedItemID: nil, hasReview: false)
    }

    @MainActor
    private static func checkReviewPaceAndVerdict() -> String? {
        guard ReviewPace.make(views: 1_500, median: 2_000) == ReviewPace(text: "↓25%", tone: -1),
              ReviewPace.make(views: 3_000, median: 2_000) == ReviewPace(text: "↑50%", tone: 1),
              ReviewPace.make(views: 5_000, median: 2_000)?.text == "↑2.5倍",
              ReviewPace.make(views: 2_050, median: 2_000) == nil,
              ReviewPace.make(views: nil, median: 2_000) == nil, ReviewPace.make(views: 10, median: 0) == nil else {
            return "review-redesign: pace (\(String(describing: ReviewPace.make(views: 1_500, median: 2_000))))"
        }
        // The list's 平常 is the detail's: the median of the account's *other* videos, at least 3 of them.
        let few = [reviewWork("x1", account: "x", views: 10), reviewWork("x2", account: "x", views: 20), reviewWork("x3", account: "x", views: 30)]
        let enough = [1_000, 2_000, 4_000, 3_000].enumerated().map { reviewWork("a\($0.offset)", views: $0.element) }
        let medians = ReviewPace.medians(few + enough + [reviewWork("a-none", views: nil)])
        let wanted = Dictionary(uniqueKeysWithValues: zip(enough.map(\.id), [3_000.0, 3_000, 2_000, 2_000]))
        guard medians == wanted else { return "review-redesign: list medians should leave the video itself out (\(medians))" }
        for work in enough {
            let detail = WorkComparison.make(for: work, among: enough).medianViews
            guard detail == medians[work.id] else { return "review-redesign: list and detail disagree on 平常 for \(work.id)" }
        }
        // Kept unrounded: 1.5 is not 2, so 2 plays is 「高 33%」, not level.
        let tiny = [1, 2, 1, 2].enumerated().map { reviewWork("s\($0.offset)", views: $0.element) } + [reviewWork("s-t", views: 2)]
        guard WorkComparison.make(for: tiny[4], among: tiny).medianViews == 1.5,
              ReviewPace.make(views: 2, median: ReviewPace.medians(tiny)[tiny[4].id])?.text == "↑33%" else {
            return "review-redesign: the median must not be rounded before comparing"
        }
        // A wild rate (a million likes on one play) is a huge ratio, not a crash.
        guard WorkComparison.versus(1e20, 1).text == "999+ 倍", WorkComparison.versus(1_000_000, 1e-12).tone == 1,
              WorkComparison.versus(.infinity, 1).text.isEmpty, WorkComparison.versus(2, 1).text == "2.0 倍",
              WorkComparison.versus(0, 100).text == "低 100%" else {
            return "review-redesign: versus at the extremes"
        }

        let peers = [reviewWork("p1", views: 1_000), reviewWork("p2", views: 2_000), reviewWork("p3", views: 4_000)]
        func verdict(_ views: Int, among others: [PublishedWork] = peers) -> WorkVerdict {
            let target = reviewWork("t", views: views)
            return WorkVerdict.make(for: target, comparison: WorkComparison.make(for: target, among: [target] + others))
        }
        let cases: [(WorkVerdict, Int?, String, String)] = [
            (verdict(3_000), 1, "跑赢平常", "播放比平常高 50%，4 条里第 2"),
            (verdict(6_000), 1, "跑赢平常", "播放是平常的 3.0 倍，4 条里最高"),
            (verdict(500), -1, "低于平常", "播放比平常低 75%，4 条里最低"),
            (verdict(1_800), 0, "略低于平常", "播放比平常低 10%，4 条里第 3"),
            (verdict(2_300), 0, "略高于平常", "播放比平常高 15%，4 条里第 2"),
            (verdict(2_050), 0, "正常发挥", "播放和平常持平，4 条里第 2"),
            (verdict(3_000, among: Array(peers.prefix(2))), nil, "样本还少", ""),
            (verdict(0), -1, "低于平常", "播放比平常低 100%，4 条里最低"),
        ]
        for (got, tone, badge, headline) in cases where got.tone != tone || got.badge != badge || (!headline.isEmpty && got.headline != headline) {
            return "review-redesign: verdict wanted \(badge)「\(headline)」, got \(got.badge)「\(got.headline)」"
        }
        guard verdict(500).advice.hasPrefix("平常 2,000。"), verdict(3_000).advice.contains("做对了什么") else {
            return "review-redesign: verdict advice (\(verdict(500).advice))"
        }
        // No play count is its own case, not 「too few videos」 when the account has plenty.
        let unknown = reviewWork("t", views: nil)
        guard WorkVerdict.make(for: unknown, comparison: WorkComparison.make(for: unknown, among: [unknown] + peers)).badge == "还没有播放数" else {
            return "review-redesign: a video without plays should say so"
        }
        // YouTube's 「20261120」 is a day in 2026, not 20 million seconds after 1970.
        guard let day = FollowerAPI.workDate("20261120", allowEpoch: true), Calendar.current.component(.year, from: day) == 2026,
              FollowerAPI.workDate("1763600000", allowEpoch: true).map({ Calendar.current.component(.year, from: $0) }) == 2025 else {
            return "review-redesign: an 8-digit upload date should parse as yyyyMMdd"
        }
        return nil
    }

    private static func checkFollowerMilestone() -> String? {
        guard FollowerMilestone.step(for: 999) == 100, FollowerMilestone.step(for: 5_000) == 1_000,
              FollowerMilestone.step(for: 173_848) == 10_000, FollowerMilestone.step(for: 2_300_000) == 100_000,
              FollowerMilestone.round(1_200_000) == "120 万", FollowerMilestone.round(15_000) == "1.5 万",
              FollowerMilestone.round(9_000) == "9,000", FollowerMilestone.make(current: nil, points: [], dailyDeltas: []) == nil,
              FollowerMilestone.make(current: 0, points: [], dailyDeltas: []) == nil else {
            return "review-redesign: milestone steps and round numbers"
        }
        // One count per calendar day from 2025-03-01, as FollowerTrend gives them; each delta needs both days.
        func series(_ counts: [Int?]) -> (points: [FollowerTrendPoint], deltas: [Int?]) {
            let points = counts.enumerated().map { index, count in
                FollowerTrendPoint(date: String(format: "2025-03-%02d", index + 1), followers: count, missingAccountNames: [])
            }
            let deltas = counts.indices.map { i -> Int? in
                guard i > 0, let now = counts[i], let before = counts[i - 1] else { return nil }
                return now - before
            }
            return (points, deltas)
        }
        func milestone(_ current: Int, _ counts: [Int?]) -> FollowerMilestone? {
            let s = series(counts)
            return FollowerMilestone.make(current: current, points: s.points, dailyDeltas: s.deltas)
        }
        let rising: [Int?] = (0...7).map { 171_888 + 280 * $0 }
        let growing = milestone(173_848, rising)
        guard let growing, growing.previous == 170_000, growing.target == 180_000, growing.remaining == 6_152,
              growing.etaDays == 22, growing.streak == 7, growing.crossedOn == nil,
              growing.text == "离 18 万 还差 6,152 · 照近 7 天的速度约 22 天 · 已连续 7 天涨粉" else {
            return "review-redesign: growing milestone (\(growing?.text ?? "nil"))"
        }
        // Today not fetched yet: the run so far still counts.
        guard milestone(173_848, rising + [nil])?.streak == 7 else { return "review-redesign: an unfetched today ended the streak" }
        // A missing day in between ends it: nobody knows whether that day grew.
        guard milestone(173_848, [173_000, 173_100, 173_200, nil, 173_848])?.streak == 0 else {
            return "review-redesign: a streak should not bridge a missing day"
        }
        // 「近 7 天」 means the last seven days: a week without data gives no ETA, however fast the month before was.
        let stale = milestone(173_760, (0..<20).map { 173_000 + 40 * $0 } + Array(repeating: nil, count: 7))
        guard stale?.etaDays == nil else { return "review-redesign: ETA from data older than 7 days (\(stale?.etaDays ?? -1))" }
        let shrinking = milestone(173_848, [174_000, 173_900, 173_848])
        guard shrinking?.etaDays == nil, shrinking?.streak == 0, shrinking?.text == "离 18 万 还差 6,152" else {
            return "review-redesign: shrinking milestone (\(shrinking?.text ?? "nil"))"
        }
        let crossed = milestone(170_300, [169_800, 169_900, 170_100, 170_300])
        guard crossed?.crossedOn == "2025-03-03", crossed?.text == "🎉 3月3日 跨过 17 万 · 下一站 18 万 · 已连续 3 天涨粉" else {
            return "review-redesign: crossed milestone (\(crossed?.text ?? "nil"))"
        }
        // A gap around the crossing: the day can't be named, so no celebration; an old crossing isn't celebrated either.
        guard milestone(170_300, [169_900, nil, 170_300])?.crossedOn == nil,
              milestone(170_300, [169_900] + (2...5).map { 170_007 - $0 })?.text == "离 18 万 还差 9,700",
              milestone(170_000, [169_000, 170_000])?.progress == 0 else {
            return "review-redesign: crossing across a gap, an old crossing, or exactly on a round number"
        }
        return nil
    }
}
