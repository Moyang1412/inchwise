import AppKit
import Foundation

private final class InsightPathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ value: String) {
        lock.lock(); defer { lock.unlock() }
        values.append(value)
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return values.count
    }
}

extension AppDelegate {
    private struct InsightsFailure: LocalizedError {
        let message: String
        var errorDescription: String? { "insights: \(message)" }
    }

    /// 周报, 复盘规律, 评论洞察 and 对标账号, offline: fixtures through the normal save paths, a mock TikHub.
    @MainActor
    static func checkInsights(root: URL) throws {
        var result: Result<Void, Error>?
        let task = Task { @MainActor in
            do { try await runInsightsChecks(root: root); result = .success(()) } catch { result = .failure(error) }
        }
        guard waitUntil({ result != nil }), let result else {
            task.cancel()
            throw InsightsFailure(message: "offline fixtures did not finish")
        }
        try result.get()
    }

    @MainActor
    private static func runInsightsChecks(root: URL) async throws {
        func expect(_ condition: Bool, _ message: String) throws { if !condition { throw InsightsFailure(message: message) } }
        let day: TimeInterval = 86_400
        let store = WorkspaceStore(rootOverride: root)
        store.load()
        let account = try store.createAccount(brand: "insight", platform: "B站", displayName: "insight fixture").get()
        store.rawState["platformBindings"] = [account.id: ["id": "424242", "platform": "B站"]]

        // 周报: a week of followers, two videos this week, one reviewed with a 下次怎么改 line.
        let calendar = WeeklyReport.calendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 18, hour: 12))!
        let thisWeek = WeeklyReport.week(containing: now, calendar: calendar)
        for (offset, followers) in [(-9, 1_000), (-8, 1_050), (-1, 1_100)] {
            let date = FollowerAPI.day(thisWeek.start.addingTimeInterval(Double(offset) * day + 3_600))
            _ = store.recordAccountSnapshot(accountId: account.id, date: date, followers: followers, source: "self-test")
        }
        let todayDay = FollowerAPI.day(now)
        _ = store.recordAccountSnapshot(accountId: account.id, date: todayDay, followers: 1_180, source: "self-test")
        // A fixed Wednesday midday keeps the fixture independent of the machine's current date.
        let inWeek = thisWeek.start.addingTimeInterval(max(now.timeIntervalSince(thisWeek.start) / 2, 1))
        var works = (0..<6).map { k in
            FollowerWork(id: "BVold\(k)", title: "旧作品 \(k)", url: nil, publishedAt: thisWeek.start.addingTimeInterval(-Double(10 + k) * day),
                         views: 1_000 + k * 100, likes: 50, comments: 5)
        }
        works.append(FollowerWork(id: "BVhit", title: "爆款", url: nil, publishedAt: inWeek, views: 9_000, likes: 300, comments: 40))
        works.append(FollowerWork(id: "BVflop", title: "冷门", url: nil, publishedAt: inWeek, views: 300, likes: 10, comments: 1))
        _ = try store.recordFollowerWorks(accountID: account.id, platform: "B站", works: works, observedAt: now)
        guard let hit = store.allPublishedWorks().first(where: { $0.workID == "BVhit" }) else { throw InsightsFailure(message: "fixture works") }
        store.saveWorkReview(WorkReviewNote(shortcomings: "· 开头慢：8 秒", improvements: "· 先给结论\n· 只讲一件事"), workID: hit.id)
        var reviews = store.rawState["workReviews"] as? [String: [String: String]] ?? [:]
        reviews[hit.id]?["updatedAt"] = WorkspaceStore.workReviewDateFormat.format(now.addingTimeInterval(-3_600))   // inside the week, before `now`
        store.rawState["workReviews"] = reviews
        try store.persist(reason: "insights_fixture_review_date")
        let report = store.weeklyReport(weekOf: now, now: now)
        try expect(report.interval.start == thisWeek.start && calendar.component(.weekday, from: report.interval.start) == 2, "the week starts on Monday")
        try expect(report.works.map(\.title) == ["爆款", "冷门"], "this week's videos, best first (\(report.works.map(\.title)))")
        try expect(report.works.first?.tone == 1 && report.works.last?.tone == -1 && report.best?.title == "爆款" && report.worst?.title == "冷门",
                   "best and worst against usual")
        try expect(report.reviewedThisWeek == 1 && report.nextSteps == ["先给结论", "只讲一件事"] && report.problems.first?.0 == "开头慢",
                   "notes this week (\(report.nextSteps))")
        try expect(report.accounts.first?.followers == 1_180 && report.totalDelta == 80 && report.previousTotalDelta == 50,
                   "followers this week and last (\(String(describing: report.totalDelta)), \(String(describing: report.previousTotalDelta)))")
        let markdown = report.markdown
        try expect(markdown.hasPrefix("# 积微周报") && markdown.contains("## 下周要做") && markdown.contains("- 先给结论")
                   && markdown.contains("+80") && markdown.contains("还没复盘"), "markdown")

        // 复盘规律: groups need three videos each; the evening ones did better here.
        func work(_ id: String, hour: Int, views: Int, title: String = "标题", age: Double = 20) -> PublishedWork {
            let base = calendar.startOfDay(for: now.addingTimeInterval(-age * day))
            return PublishedWork(accountID: "p", brand: "p", platform: "B站", workID: id, title: title, url: nil,
                                 publishedAt: base.addingTimeInterval(Double(hour) * 3_600), coverFileURL: nil, views: views,
                                 likes: nil, comments: nil, shares: nil, collects: nil, viewsDelta: nil, fetchedAt: now,
                                 linkedItemID: nil, hasReview: false)
        }
        let evening = (0..<4).map { work("e\($0)", hour: 20, views: 3_000, title: "为什么第 \($0) 次", age: 10 + Double($0)) }
        let morning = (0..<4).map { work("m\($0)", hour: 8, views: 1_000, age: 15 + Double($0)) }
        let young = work("y", hour: 20, views: 50_000, age: 2)
        let patterns = ReviewPatterns.make(works: evening + morning + [young], notes: ["m0": "开头慢", "m1": "开头慢，节奏拖", "m2": "开头慢"], now: now)
        try expect(patterns.sampleCount == 8, "videos under a week don't count (\(patterns.sampleCount))")
        let time = patterns.dimensions.first { $0.title == "发布时间" }
        try expect(time?.groups.map(\.label) == ["晚上 18–22 点", "上午 6–11 点"] || time?.groups.map(\.label) == ["上午 6–11 点", "晚上 18–22 点"],
                   "time groups (\(String(describing: time?.groups.map(\.label))))")
        try expect(time?.finding?.contains("晚上 18–22 点") == true, "the finding names the better group")
        try expect(patterns.dimensions.first { $0.title == "标题是问句" }?.groups.count == 2, "question titles")
        let problems = patterns.dimensions.first { $0.title == "复盘时写下的问题" }
        try expect(problems == nil, "a problem group needs three videos and a second group to compare")
        try expect(ReviewPatterns.make(works: morning, notes: [:], now: now).dimensions.isEmpty, "too few videos: no patterns")

        // 评论洞察: questions, repeated words, praise and complaints, replies included.
        func comment(_ text: String, likes: Int = 0, replies: [WorkComment]? = nil) -> WorkComment {
            WorkComment(id: UUID().uuidString, author: "a", text: text, time: nil, timeApproximate: nil, timeText: nil, likes: likes,
                        ip: nil, replyTotal: nil, replies: replies)
        }
        let insights = CommentInsights.make([
            comment("骑行路线怎么选？", likes: 30), comment("骑行路线讲得清楚，喜欢"), comment("求一份骑行路线图", likes: 5),
            comment("太长了，有点无聊", replies: [comment("骑行路线那段很好")]), comment("哈哈哈"),
        ])
        try expect(insights.total == 6 && insights.questionCount == 2 && insights.questions.first?.text == "骑行路线怎么选？",
                   "questions (\(insights.questionCount))")
        try expect(insights.praise == 2 && insights.complaints == 1, "praise and complaints (\(insights.praise)/\(insights.complaints))")
        try expect(insights.keywords.first.map { $0.1 >= 3 } == true && insights.keywords.allSatisfy { $0.1 >= 2 },
                   "repeated words (\(insights.keywords.map(\.0)))")

        // 对标账号: links read offline, kept apart from own accounts, refreshed through a mock TikHub.
        try expect(BenchmarkAccount.parse("https://space.bilibili.com/123456?spm=x", platform: "B站") == "123456"
                   && BenchmarkAccount.parse("987", platform: "B站") == "987"
                   && BenchmarkAccount.parse("https://www.douyin.com/user/MS4wLjABAAAA_x-y", platform: "抖音") == "MS4wLjABAAAA_x-y"
                   && BenchmarkAccount.parse("https://v.douyin.com/abc/", platform: "抖音") == nil
                   && BenchmarkAccount.parse("https://www.xiaohongshu.com/user/profile/5f1e2d3c4b5a69788796a5b4", platform: "小红书") == "5f1e2d3c4b5a69788796a5b4"
                   && BenchmarkAccount.parse("https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv", platform: "YouTube") == "UCabcdefghijklmnopqrstuv"
                   && BenchmarkAccount.parse("https://www.youtube.com/@someone", platform: "YouTube") == nil, "link parsing")
        let accountsBefore = store.accounts.count
        let bench = try store.addBenchmark(platform: "B站", binding: "777", name: "", url: "https://space.bilibili.com/777")
        try expect(try store.addBenchmark(platform: "B站", binding: "777", name: "again", url: nil) == bench, "the same account isn't added twice")
        try expect(store.accounts.count == accountsBefore && store.benchmarkAccounts(platform: "B站").count == 1
                   && store.benchmarkAccounts(platform: "抖音").isEmpty, "benchmarks aren't own accounts")
        let paths = InsightPathRecorder()
        let transport: IntegrationHTTP.Transport = { request in
            let path = request.url?.path ?? ""
            paths.append(path)
            let data: [String: Any] = path.contains("relation_stat")
                ? ["follower": 52_000, "name": "对标甲"]
                : ["list": ["vlist": (0..<5).map { k in ["bvid": "BVb\(k)", "title": "对标作品 \(k)", "author": "对标甲",
                                                         "created": Int(now.timeIntervalSince1970) - (k + 2) * 86_400, "play": 10_000 * (k + 1), "comment": 3] }]]
            let body = try JSONSerialization.data(withJSONObject: ["code": 200, "data": data])
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let outcome = await BenchmarkRefresher.refresh(store: store, ids: nil, key: "fixture-key", transport: transport, now: now)
        try expect(outcome.updated == 1 && outcome.failed == 0 && paths.count == BenchmarkRefresher.requestsPerAccount, "two requests")
        let summary = store.benchmarkSummary(store.benchmarkAccounts()[0], now: now)
        try expect(summary.followers == 52_000 && summary.works.count == 5 && summary.medianCount(now: now) == 30_000,
                   "benchmark followers and works (\(String(describing: summary.medianCount(now: now))))")
        try expect(summary.account.name == "对标甲", "the name comes from the fetch (\(summary.account.name))")
        try store.recordBenchmark(id: bench.id, followers: 51_000, name: nil, works: nil, at: now.addingTimeInterval(-8 * day))
        try expect(store.benchmarkSummary(store.benchmarkAccounts()[0], now: now).weekDelta == 1_000, "a week's change")
        try store.removeBenchmark(id: bench.id)
        try expect(store.benchmarkAccounts().isEmpty && (store.rawState["benchmarkWorks"] as? [String: Any])?[bench.id] == nil, "removed")
    }
}
