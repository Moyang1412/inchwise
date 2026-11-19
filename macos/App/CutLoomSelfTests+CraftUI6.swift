import AppKit

/// Round 6 · 创作台: title header, brief card, 节奏 rail (beats + checklist), duration target line.
extension AppDelegate {
    @MainActor
    static func verifyCraftRound6UI(store: WorkspaceStore) -> String? {
        // Beats follow paragraphs and reading time.
        let beats = ScriptBeat.beats(in: "第一句话。\n\n第二段一共十个字啊", wordsPerMinute: 240)
        guard beats.count == 2, abs(beats[0].seconds - 1.25) < 0.01, abs(beats[1].start - 1.25) < 0.01 else {
            return "craft-ui6: beats \(beats)"
        }
        guard RhythmCheck.firstSentence(of: "很多人以为，选路线只看距离。但真正决定的是别的。") == "很多人以为，选路线只看距离。" else {
            return "craft-ui6: first sentence"
        }
        let longOpen = "大家好我是小明，今天来聊一个特别特别特别特别特别特别长的开场白到底有没有用。\n" + String(repeating: "长", count: 100)
        let checks = RhythmCheck.evaluate(text: longOpen, wordsPerMinute: 240, targetSeconds: 30,
                                          beats: ScriptBeat.beats(in: longOpen, wordsPerMinute: 240))
        let states = Dictionary(uniqueKeysWithValues: checks.map { ($0.id, $0.state) })
        guard checks.map(\.id) == ["hook", "cliche", "beats", "duration"],
              states["hook"] == .warn, states["cliche"] == .warn, states["beats"] == .warn, states["duration"] == .warn else {
            return "craft-ui6: checks \(checks)"
        }
        let clean = RhythmCheck.evaluate(text: "骑行路线不只看距离。", wordsPerMinute: 240, targetSeconds: nil,
                                         beats: ScriptBeat.beats(in: "骑行路线不只看距离。", wordsPerMinute: 240))
        guard clean.first?.state == .ok, clean[1].state == .ok, clean[3].state == .todo else { return "craft-ui6: clean checks \(clean)" }

        // The target offset lands where reading reaches the target.
        let timing = ScriptTiming(text: String(repeating: "字", count: 200), wordsPerMinute: 240, targetSeconds: 30)
        guard timing.targetOffset == 120 else { return "craft-ui6: target offset \(String(describing: timing.targetOffset))" }

        guard let item = store.items.first(where: { !$0.body.isEmpty }) ?? store.items.first else { return nil }
        let previousSelection = store.selectedID
        defer { store.selectedID = previousSelection }
        store.selectedID = item.id
        let studio = StudioWorkspaceView(store: store)
        studio.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
        studio.reload()
        studio.layoutSubtreeIfNeeded()
        guard studio.titleField.stringValue == item.title, (0..<4).map({ studio.seg.label(forSegment: $0) }) == ["脚本", "包装", "分镜", "版本"] else {
            return "craft-ui6: header title / tabs"
        }
        guard studio.rhythmRail.checks.count == 4, !studio.rhythmRail.isHidden else { return "craft-ui6: rail should show at 1000 pt" }
        if let first = studio.rhythmRail.timeline.beats.indices.last,
           let beat = studio.rhythmRail.timeline.selectForTest(first),
           studio.scriptTextView.selectedRange().location != beat.range.location {
            return "craft-ui6: clicking a beat should move the caret to it"
        }
        studio.frame.size.width = 700
        studio.layoutSubtreeIfNeeded()
        guard studio.rhythmRail.isHidden else { return "craft-ui6: rail should fold away when narrow" }

        // Title edits in place and saves.
        let original = item.title
        studio.titleField.stringValue = original + "（改）"
        studio.commitTitleEdit()
        guard store.items.first(where: { $0.id == item.id })?.title == original + "（改）" else { return "craft-ui6: title commit" }
        studio.titleField.stringValue = original
        studio.commitTitleEdit()
        guard store.items.first(where: { $0.id == item.id })?.title == original else { return "craft-ui6: title restore" }
        return verifyCraftRound6Pages(store: store)
    }

    /// 复盘 works table, 审片 drop stage + timeline, 排期 inspector.
    @MainActor
    static func verifyCraftRound6Pages(store: WorkspaceStore) -> String? {
        func work(_ id: String, _ day: String, views: Int?, rate: Double?, gain: Int?) -> WorksRetrospective.Work {
            .init(itemID: id, title: "作品\(id)", publishedDay: day, coverPath: nil,
                  platforms: [.init(platform: "B站", views: views, likes: nil, comments: nil, shares: nil, saves: nil, url: nil)],
                  totalViews: views, engagements: nil, engagementRate: rate, followerGainOnPublishDay: gain, hasConclusion: id == "a")
        }
        let works = [work("a", "2026-11-10", views: 1_000, rate: 0.05, gain: 10), work("b", "2026-11-12", views: nil, rate: nil, gain: nil),
                     work("c", "2026-11-14", views: 9_000, rate: 0.02, gain: 80), work("d", "2026-11-16", views: 2_000, rate: 0.04, gain: -3)]
        let byViews = WorksReviewView.sorted(works, by: .views, ascending: false).map(\.itemID)
        guard byViews == ["c", "d", "a", "b"] else { return "craft-ui6: sort by views \(byViews)" }
        guard WorksReviewView.sorted(works, by: .published, ascending: false).first?.itemID == "d" else { return "craft-ui6: newest first" }
        guard WorksReviewView.standoutLine(works)?.string.contains("作品c") == true,
              WorksReviewView.standoutLine(Array(works.prefix(2))) == nil else { return "craft-ui6: standout needs 3+ measured works" }
        let period = { (count: Int, views: Int?, rate: Double?) in
            WorksRetrospective.Period(startDay: "2026-10-21", endDay: "2026-11-19", workCount: count, totalViews: views,
                                      medianViews: nil, engagementRate: rate, followerGain: nil)
        }
        let review = WorksRetrospective(current: period(4, 12_000, 0.031), previous: period(3, 10_000, 0.04), works: works)
        let figures = WorksReviewView.figures(review, comparing: true)
        guard figures.map(\.title) == ["发布", "总播放", "互动率", "涨粉"], figures[0].change == "比上期 +1 条",
              figures[1].change == "比上期 +20%", figures[2].changeSign == -1 else { return "craft-ui6: figures \(figures)" }
        let worksView = WorksReviewView(store: store, defaults: UserDefaults(suiteName: "craft-ui6-works") ?? .standard)
        worksView.render(review)
        guard worksView.rowViews.count == 4 else { return "craft-ui6: one row per work" }

        // 审片: selected item without files shows the drop stage, not the action bar.
        let strip = ReviewTimelineStrip(frame: NSRect(x: 0, y: 0, width: 216, height: 34))
        strip.duration = 40
        guard abs(strip.x(for: 20) - 108) < 0.5, abs(strip.seconds(at: 108) - 20) < 0.1 else { return "craft-ui6: timeline mapping" }

        // 排期: the item's controls live in a right-hand inspector.
        let schedule = SchedulePublishWorkspaceView(store: store)
        schedule.reload()
        func find(_ view: NSView, _ id: String) -> NSView? {
            view.identifier?.rawValue == id ? view : view.subviews.lazy.compactMap { find($0, id) }.first
        }
        guard find(schedule, "schedule.inspector") != nil else { return "craft-ui6: schedule inspector" }
        return nil
    }
}
