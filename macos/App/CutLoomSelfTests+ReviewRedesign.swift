import AppKit
import Foundation

extension AppDelegate {
    /// The pieces 复盘 and 今天 were rebuilt from: the list's pace numbers, the verdict card's words, the note starters,
    /// the three steps and the follower milestone line.
    @MainActor
    static func checkReviewRedesign() -> String? {
        if let failure = checkReviewPaceAndVerdict() { return failure }
        if let failure = checkFollowerMilestone() { return failure }
        if let failure = checkWorkTitles() { return failure }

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

        // The starters are unfilled words (the verdict badge is the page's one filled group), and still buttons.
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let chips = descendants(editor).compactMap { $0 as? PillBadgeView }
        guard chips.count == 2, chips.allSatisfy({ !$0.isFilled && $0.isAccessibilityElement() && $0.accessibilityRole() == .button }),
              chips.first?.accessibilityPerformPress() == true, editor.text.hasSuffix("· 开头慢："),
              (chips.first?.superview as? NSStackView)?.spacing == 14 else {
            return "review-redesign: starters must be unfilled, spaced buttons VoiceOver can press"
        }

        // The visual-language audit counts bold text set inside attributed strings, and lets monospaced numbers be.
        let probe = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let sentence = NSTextField(labelWithString: "")
        let emphasis = NSMutableAttributedString(string: "涨得最多：", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        emphasis.append(NSAttributedString(string: "小红书", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]))
        sentence.attributedStringValue = emphasis
        let number = NSTextField(labelWithString: "+1,253")
        number.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        for (index, field) in [sentence, number].enumerated() {
            field.frame = NSRect(x: 10, y: 10 + index * 40, width: 300, height: 24)
            probe.addSubview(field)
        }
        var probeIssues: [NativeVerification.UIIssue] = []
        guard NativeVerification.auditVisualLanguage(probe, mode: "probe", issues: &probeIssues).boldLabels == 1 else {
            return "review-redesign: the bold-label audit must count attributed bold text and skip monospaced numbers"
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
        guard ReviewPace.make(value: 1_500, median: 2_000) == ReviewPace(text: "↓25%", tone: -1),
              ReviewPace.make(value: 3_000, median: 2_000) == ReviewPace(text: "↑50%", tone: 1),
              ReviewPace.make(value: 5_000, median: 2_000)?.text == "↑2.5倍",
              ReviewPace.make(value: 2_050, median: 2_000) == nil,
              ReviewPace.make(value: nil, median: 2_000) == nil, ReviewPace.make(value: 10, median: 0) == nil else {
            return "review-redesign: pace (\(String(describing: ReviewPace.make(value: 1_500, median: 2_000))))"
        }
        // The list's 平常 is the detail's: the median of the account's *other* videos, at least 3 of them.
        let few = [reviewWork("x1", account: "x", views: 10), reviewWork("x2", account: "x", views: 20), reviewWork("x3", account: "x", views: 30)]
        let enough = [1_000, 2_000, 4_000, 3_000].enumerated().map { reviewWork("a\($0.offset)", views: $0.element) }
        let medians = ReviewPace.medians(few + enough + [reviewWork("a-none", views: nil)])
        let wanted = Dictionary(uniqueKeysWithValues: zip(enough.map(\.id), [3_000.0, 3_000, 2_000, 2_000]))
        guard medians == wanted else { return "review-redesign: list medians should leave the video itself out (\(medians))" }
        for work in enough {
            let detail = WorkComparison.make(for: work, among: enough).medianCount
            guard detail == medians[work.id] else { return "review-redesign: list and detail disagree on 平常 for \(work.id)" }
        }
        // Kept unrounded: 1.5 is not 2, so 2 plays is 「高 33%」, not level.
        let tiny = [1, 2, 1, 2].enumerated().map { reviewWork("s\($0.offset)", views: $0.element) } + [reviewWork("s-t", views: 2)]
        guard WorkComparison.make(for: tiny[4], among: tiny).medianCount == 1.5,
              ReviewPace.make(value: 2, median: ReviewPace.medians(tiny)[tiny[4].id])?.text == "↑33%" else {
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
        guard WorkVerdict.make(for: unknown, comparison: WorkComparison.make(for: unknown, among: [unknown] + peers)).badge == "还没有数据" else {
            return "review-redesign: a video without plays should say so"
        }
        // 抖音 keeps plays private: compare by 赞, say why, and the list shows 「赞」 instead of a column of zeros.
        func liked(_ id: String, _ likes: Int) -> PublishedWork {
            PublishedWork(accountID: "dy", brand: "b", platform: "抖音", workID: id, title: id, url: nil, publishedAt: nil,
                          coverFileURL: nil, views: nil, likes: likes, comments: nil, shares: nil, collects: nil, viewsDelta: nil,
                          fetchedAt: nil, linkedItemID: nil, hasReview: false)
        }
        let douyin = [liked("d0", 10), liked("d1", 20), liked("d2", 40), liked("d3", 30)]
        let byLikes = WorkComparison.make(for: douyin[0], among: douyin)
        let likesVerdict = WorkVerdict.make(for: douyin[0], comparison: byLikes)
        guard byLikes.basis == "赞", byLikes.medianCount == 30, likesVerdict.headline == "赞比平常低 67%，4 条里最低",
              likesVerdict.advice.hasPrefix("抖音不公开播放数，这里按赞来比。平常 30 个赞。"),
              ReviewPace.medians(douyin)[douyin[0].id] == 30,
              ReviewListRow(work: douyin[0], median: 30, rowWidth: 300).accessibilityLabel()?.contains("赞 10") == true else {
            return "review-redesign: 抖音 by 赞 (\(likesVerdict.headline) / \(likesVerdict.advice))"
        }
        // YouTube's 「20261120」 is a day in 2026, not 20 million seconds after 1970.
        guard let day = FollowerAPI.workDate("20261120", allowEpoch: true), Calendar.current.component(.year, from: day) == 2026,
              Calendar.current.component(.month, from: day) == 11, Calendar.current.component(.day, from: day) == 20,
              FollowerAPI.workDate("20261320", allowEpoch: true) == nil,
              FollowerAPI.workDate("1763600000", allowEpoch: true).map({ Calendar.current.component(.year, from: $0) }) == 2025 else {
            return "review-redesign: an 8-digit upload date should parse as yyyyMMdd"
        }
        return nil
    }

    /// 抖音 sends the whole post as the title; the list and 复盘 show only the title part.
    private static func checkWorkTitles() -> String? {
        let cases: [(String, String, String?)] = [
            ("排队为什么越排越长 前两个人一致后，后来的人只看队。\n你排过最长的队吗？\n#排队 #心理学", "排队为什么越排越长",
             "前两个人一致后，后来的人只看队。\n你排过最长的队吗？\n#排队 #心理学"),
            ("第一个进舞池的人，为什么救不了冷场？ 街头实验：1 人抬头", "第一个进舞池的人，为什么救不了冷场？", "街头实验：1 人抬头"),
            ("恭喜 BLG 拿下 S16 世界冠军！ LPL 等了 5 年。", "恭喜 BLG 拿下 S16 世界冠军！", "LPL 等了 5 年。"),
            ("29人里22个答错：越验证越觉得自己对 2、4、6 是什么规则？", "29人里22个答错：越验证越觉得自己对", "2、4、6 是什么规则？"),
            ("想停却停不下来？没人给你一个停下的点 想停却停不下来？没人给你一个停下的点", "想停却停不下来？没人给你一个停下的点", nil),
            ("打沙袋真的能消气吗？", "打沙袋真的能消气吗？", nil),
            ("短标题 #话题", "短标题", "#话题"),
            ("#摄影 #夜景", "#摄影 #夜景", nil),
            ("#摄影＃夜景\n城市晚上的样子", "城市晚上的样子", nil),
        ]
        for (raw, title, caption) in cases {
            let got = WorkTitle.split(raw, platform: "抖音")
            guard got.title == title, got.caption == caption else {
                return "review-redesign: 抖音 title of 「\(raw.prefix(20))…」 → 「\(got.title)」 / \(got.caption ?? "nil")"
            }
        }
        let long = String(repeating: "很长的一段话没有任何停顿", count: 6)
        guard WorkTitle.split(long, platform: "抖音").title.count == WorkTitle.longest - 9,
              WorkTitle.split(long, platform: "抖音").title.hasSuffix("…"),
              WorkTitle.split("一桶水 一个草方块 如何生存？", platform: "B站") == ("一桶水 一个草方块 如何生存？", nil) else {
            return "review-redesign: long 抖音 text is cut; other platforms keep their title"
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
