import AppKit
import Foundation

private struct Round2Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func checkRound2(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Round2Failure(message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound2QuickLook(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let originalState = try Data(contentsOf: store.stateURL)
        let originalRevision = store.snapshot.revision
        let emoji = "👩🏽‍💻"
        let headline = String(repeating: "字", count: 199) + emoji
        let early = "2026-12-02T00:00:00+09:00"
        let late = "2026-12-01T20:00:00+02:00"
        let coverDirectory = root.appendingPathComponent("covers", isDirectory: true)
        try FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        let cover = coverDirectory.appendingPathComponent("fixture.png")
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jW5kAAAAASUVORK5CYII=")!
        try pixel.write(to: cover)
        let rows: [[String: Any]] = [
            ["id": "empty", "title": "空脚本", "body": " \n\t ", "coverImagePath": "covers/missing.png"],
            ["id": "full", "title": "脚本", "drafts": ["script": ["text": " \n" + headline + " 后文 \n"]],
             "coverImagePath": "covers/fixture.png", "platform": "B站"],
            ["id": "complete", "title": "刚好 200 字", "body": headline]
        ]
        store.rawState["items"] = rows
        store.rawState["releases"] = [
            ["episodeId": "full", "platform": "B站", "status": "published", "scheduledAt": "2026-12-01T00:00:00Z"],
            ["episodeId": "full", "platform": "小红书", "status": "planned", "scheduledAt": early],
            ["episodeId": "full", "platform": "抖音", "status": "planned", "scheduledAt": late]
        ]
        store.rebuildItems()
        try checkRound2(store.quickLook(itemID: "missing") == nil, "unknown item")
        let empty = store.quickLook(itemID: "empty")
        try checkRound2(empty == ItemQuickLook(id: "empty", title: "空脚本", stage: String(PipelineStage.idea.rawValue),
                        coverPath: nil, excerpt: "", wordCount: 0, platforms: [], nextRelease: nil), "empty script, missing cover and schedule")
        let full = store.quickLook(itemID: "full")
        try checkRound2(full == ItemQuickLook(id: "full", title: "脚本", stage: String(PipelineStage.published.rawValue),
                        coverPath: cover.path, excerpt: headline + "…", wordCount: 202, platforms: ["B站", "小红书", "抖音"],
                        nextRelease: .init(platform: "小红书", scheduledAt: early)), "graphemes, cover path, release order, and stage")
        try checkRound2(store.quickLook(itemID: "complete")?.excerpt == headline, "exactly 200 characters needs no ellipsis")

        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        let largeRows = (0..<1_000).map { index -> [String: Any] in
            ["id": "preview-\(index)", "title": "预览", "body": headline, "updatedAt": baseDate.addingTimeInterval(Double(index)).ISO8601Format()]
        }
        store.rawState["items"] = largeRows
        store.rawState["episodes"] = largeRows
        store.rawState["releases"] = largeRows.map { row in
            ["episodeId": row["id"]!, "platform": "小红书", "status": "planned", "scheduledAt": row["updatedAt"]!]
        }
        store.rebuildItems()
        func measure(_ index: Int) throws -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = store.quickLook(itemID: "preview-\(index)")
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            try checkRound2(value?.nextRelease?.platform == "小红书" && value?.stage == String(PipelineStage.scheduled.rawValue),
                            "missing release or wrong stage in 1,000-item preview fixture")
            return ms
        }
        let cold = try measure(999)
        // The list normally has the pipeline cached to render its stages.
        _ = store.contentPipeline
        let samples = try (970..<1_000).map(measure).sorted()
        let worst = samples.last!
        try checkRound2(max(cold, worst) < 2, String(format: "cold %.3f ms, warm maximum %.3f ms in 1,000-item fixture (budget <2 ms)", cold, worst))
        try checkRound2(store.snapshot.revision == originalRevision && Data(contentsOf: store.stateURL) == originalState, "preview changed saved state")
        print(String(format: "round2-quick-look-1000: PASS (cold %.3f ms, warm median %.3f ms, warm max %.3f ms)",
                     cold, samples[samples.count / 2], worst))
    }
}

extension IntegrationSelfTests {
    @MainActor
    static func checkRound2FollowerRefresh(root: URL) async throws {
        let store = WorkspaceStore(rootOverride: root)
        let accounts = ["success", "offline", "skip"].map {
            AccountRecord(id: $0, brand: "Fixture", platform: "B站", displayName: $0)
        }
        store.rawState["accounts"] = accounts.map { $0.toDict() }
        store.rawState["platformBindings"] = Dictionary(uniqueKeysWithValues: accounts.map {
            ($0.id, ["platform": $0.platform, "id": $0.id])
        })
        try store.persist(reason: "round2_refresh_fixture")
        store.rebuildAccountsAndSnapshots()
        let credentials = IntegrationCredentials(usesKeychain: false, environment: ["TIKHUB_API_KEY": "fixture-only"])
        let missing = FollowerRefreshCoordinator(transport: { _ in throw Round2Failure("missing credentials reached HTTP") },
                                                 credentials: .init(usesKeychain: false, environment: [:]))
        let missingOutcome = await missing.refresh(store: store, manual: true)
        try checkRound2(missingOutcome == .missingCredentials && !missing.isRunning, "missing credentials outcome")

        let offlineRequests = Round2Requests()
        let offline = FollowerRefreshCoordinator(transport: { request in
            let id = try round2FollowerID(request)
            await offlineRequests.record(id)
            if id == "offline" { throw URLError(.notConnectedToInternet) }
            return round2FollowerResponse(request)
        }, credentials: credentials)
        let notifications = NotificationCenter.default
        let observation = Round2RefreshObservation()
        let runningToken = notifications.addObserver(forName: FollowerRefreshCoordinator.didChange, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                if let coordinator = note.object as? FollowerRefreshCoordinator, coordinator === offline {
                    observation.running.append(coordinator.isRunning)
                }
            }
        }
        let storeToken = notifications.addObserver(forName: FollowerStatusItemController.storeDidChange, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { observation.commits += 1 }
        }
        defer { notifications.removeObserver(runningToken); notifications.removeObserver(storeToken) }

        var report: AccountRefreshReport<Int>?
        let outcome = await offline.refresh(store: store, manual: true) { report = $0 }
        let requested = await offlineRequests.entries
        try checkRound2(outcome == .updated(accounts: 1) && requested == ["success", "offline"]
                        && report?.skippedOffline == ["skip"] && report?.failed.keys.sorted() == ["offline"],
                        "offline batch must stop, retain the successful result and skip the rest")
        try checkRound2(store.accountSnapshots.count == 1 && store.accountSnapshots.first?.followers == 731
                        && (store.rawState["followerAttemptDays"] as? [String: String])?["skip"] == nil
                        && observation.running == [true, false] && observation.commits == 1, "refresh commit and notifications")

        let cancelledRequests = Round2Requests()
        let cancellable = FollowerRefreshCoordinator(transport: { request in
            let id = try round2FollowerID(request)
            await cancelledRequests.record(id)
            if id == "offline" { try await Task.sleep(for: .seconds(30)) }
            return round2FollowerResponse(request)
        }, credentials: credentials)
        let beforeCancel = try Data(contentsOf: store.stateURL)
        let cancelTask = Task { @MainActor in await cancellable.refresh(store: store, manual: true) }
        guard await cancelledRequests.waitForSecond() else {
            cancelTask.cancel()
            _ = await cancelTask.value
            throw Round2Failure("refresh did not reach its second mocked request")
        }
        let duplicate = await cancellable.refresh(store: store, manual: true)
        cancelTask.cancel()
        let cancelled = await cancelTask.value
        let cancelRequested = await cancelledRequests.entries
        try checkRound2(duplicate == .alreadyRunning && cancelled == .failed("已取消，未写入本次结果。")
                        && !cancellable.isRunning && cancelRequested == ["success", "offline"], "refresh mutex and cancellation")
        try checkRound2(try Data(contentsOf: store.stateURL) == beforeCancel && observation.commits == 1,
                        "cancellation must discard the partial result")
        print("round2-follower-refresh: PASS (mocked HTTP, updated, missing credentials, already running, offline, cancellation)")
    }
}

@MainActor
private final class Round2RefreshObservation {
    var running: [Bool] = []
    var commits = 0
}

private actor Round2Requests {
    private(set) var entries: [String] = []

    func record(_ id: String) {
        entries.append(id)
    }

    func waitForSecond() async -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while entries.count < 2 && ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(1)) } catch { return false }
        }
        return entries.count >= 2
    }
}

private func round2FollowerID(_ request: URLRequest) throws -> String {
    guard let url = request.url,
          url.path == "/api/v1/bilibili/web/fetch_user_relation_stat", request.httpMethod == "GET",
          request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only",
          let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "uid" })?.value
    else { throw Round2Failure("unexpected follower profile request") }
    return id
}

private func round2FollowerResponse(_ request: URLRequest) -> (Data, URLResponse) {
    let data = Data(#"{"code":200,"data":{"follower":731}}"#.utf8)
    return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
}

extension AppDelegate {
    @MainActor
    static func checkRound2AccountsPerformance(root: URL) -> String? {
        let store = WorkspaceStore(rootOverride: root)
        guard store.errorMessage == nil else { return "round2-accounts: fixture could not load" }
        let timestamp = "2026-11-18T12:00:00Z"
        let body = String(repeating: "合成文稿，供基线测量。", count: 35)
        let items: [[String: Any]] = (0..<5_000).map { index in
            ["id": "quality-\(index)", "title": "合成条目 \(index)", "body": body,
             "kind": "content-work", "status": "idea", "tags": ["基线"],
             "createdAt": timestamp, "updatedAt": timestamp]
        }
        let accounts = Array(store.accounts.prefix(6))
        let days = (-89...0).compactMap { WorkspaceStore.shiftDateString("2026-11-18", byDays: $0) }
        let snapshots = accounts.enumerated().flatMap { accountIndex, account in
            days.enumerated().compactMap { offset, day -> AccountSnapshotRecord? in
                guard !(accountIndex == 4 && (offset == 13 || offset == 24)) else { return nil }
                return AccountSnapshotRecord(id: "s-\(account.id)-\(offset)", accountId: account.id,
                                             date: day, followers: 1_200 + offset * 19,
                                             source: "manual", capturedAt: "\(day)T12:00:00Z")
            }
        }
        store.rawState["items"] = items
        store.rawState["episodes"] = items
        store.rawState["accounts"] = accounts.map { $0.toDict() }
        store.rawState["accountSnapshots"] = snapshots.map { $0.toDict() }
        store.rebuildItems()
        guard store.items.count == 5_000, store.accounts.count == 6, store.accountSnapshots.count == 538,
              let selectedAccount = store.selectedAccountID else {
            return "round2-accounts: incomplete performance fixture"
        }
        store.selectedID = store.items.first?.id

        NSApplication.shared.setActivationPolicy(.accessory)
        let split = MainSplitViewController(store: store, persistLayout: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = split
        window.toolbar = split.makeToolbar()
        window.appearance = NSAppearance(named: .aqua)
        window.orderBack(nil)
        defer { window.close() }
        guard let content = window.contentView,
              let detail = split.detailItem.viewController as? WorkspaceDetailController else {
            return "round2-accounts: native window was not installed"
        }
        let accountView = detail.accountsView
        // Two headings, the newest two weeks, and 「显示全部 90 条」; then every row.
        guard accountView.snapshotsHost.arrangedSubviews.count == 2 + AccountsWorkspaceView.recentSnapshotRows + 1,
              (accountView.snapshotsHost.arrangedSubviews.last as? NSButton)?.title == "显示全部 90 条" else {
            return "round2-accounts: history should list the newest two weeks first (\(accountView.snapshotsHost.arrangedSubviews.count))"
        }
        accountView.toggleAllSnapshotsTapped()
        let originalRows = accountView.snapshotsHost.arrangedSubviews
        guard originalRows.count == 93, accountView.trendChartView.points.count == 90 else {
            return "round2-accounts: fixture did not render 90 history rows"
        }
        // Each page joins the window on its first visit (a one-off cost that used to be paid at launch); the budget
        // is for switching back and forth after that.
        for mode in [WorkspaceMode.studio, .accounts] { split.switchMode(mode); content.layoutSubtreeIfNeeded() }
        var durations: [Double] = []
        for _ in 0..<15 {
            split.switchMode(.studio)
            split.setInspectorCollapsed(true)
            content.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            let start = DispatchTime.now().uptimeNanoseconds
            split.switchMode(.accounts)
            content.layoutSubtreeIfNeeded()
            durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            guard split.activeMode == .accounts, !accountView.isHidden,
                  accountView.snapshotsHost.arrangedSubviews.elementsEqual(originalRows, by: { $0 === $1 }) else {
                return "round2-accounts: switching accounts rebuilt unchanged history"
            }
        }

        // Change the in-memory records without bumping the workspace revision.
        // A direct mutation must invalidate the index independently of the workspace revision.
        guard let latest = store.accountSnapshotIndex.activeByAccount[selectedAccount]?.last,
              let index = store.accountSnapshots.firstIndex(where: { $0.id == latest.id }) else {
            return "round2-accounts: selected account history is missing"
        }
        store.accountSnapshots[index].followers += 10
        accountView.reload()
        let updatedRows = accountView.snapshotsHost.arrangedSubviews
        guard accountView.trendChartView.points.last?.followers == latest.followers + 10,
              updatedRows.count == originalRows.count,
              updatedRows[2] !== originalRows[2],
              updatedRows.dropFirst(3).elementsEqual(originalRows.dropFirst(3), by: { $0 === $1 }) else {
            return "round2-accounts: editing a snapshot must only replace the changed history row"
        }
        store.accountSnapshots.remove(at: index)
        accountView.reload()
        let remainingRows = accountView.snapshotsHost.arrangedSubviews
        guard accountView.trendChartView.points.count == 89, remainingRows.count == updatedRows.count - 1,
              remainingRows[2] === originalRows[3] else {
            return "round2-accounts: deleting a snapshot must remove its history row"
        }
        store.accountSnapshots.append(latest)
        accountView.reload()
        let restoredRows = accountView.snapshotsHost.arrangedSubviews
        guard accountView.trendChartView.points.last?.followers == latest.followers,
              restoredRows.count == originalRows.count, restoredRows[3] === originalRows[3] else {
            return "round2-accounts: inserting a snapshot must preserve neighboring history rows"
        }
        // Folded back to two weeks, rows still change in place and the 「显示全部」 line recounts.
        accountView.toggleAllSnapshotsTapped()
        let folded = accountView.snapshotsHost.arrangedSubviews
        let toggleTitle = { (accountView.snapshotsHost.arrangedSubviews.last as? NSButton)?.title }
        guard folded.count == 2 + AccountsWorkspaceView.recentSnapshotRows + 1, toggleTitle() == "显示全部 90 条",
              let newest = store.accountSnapshots.firstIndex(where: { $0.id == latest.id }) else {
            return "round2-accounts: folding the history should list two weeks again"
        }
        store.accountSnapshots.remove(at: newest)
        accountView.reload()
        let shifted = accountView.snapshotsHost.arrangedSubviews
        guard shifted.count == folded.count, shifted[2] === folded[3], shifted[2 + 12] === folded[2 + 13],
              shifted[0] === folded[0], toggleTitle() == "显示全部 89 条" else {
            return "round2-accounts: a folded history should keep its rows when one is removed (\(toggleTitle() ?? "-"))"
        }
        store.accountSnapshots.append(latest)
        accountView.reload()
        guard accountView.snapshotsHost.arrangedSubviews[3] === folded[3], toggleTitle() == "显示全部 90 条" else {
            return "round2-accounts: a folded history should keep its rows when one is added"
        }

        let sorted = durations.sorted()
        let median = sorted[sorted.count / 2]
        let maximum = sorted.last ?? .infinity
        guard maximum < 50 else {
            return String(format: "round2-accounts-5000: max %.2f ms, median %.2f ms (budget < 50 ms)", maximum, median)
        }
        print(String(format: "round2-accounts-5000: PASS (15 switches; first %.2f ms, median %.2f ms, max %.2f ms; synchronous layout)",
                     durations[0], median, maximum))
        return nil
    }
}
