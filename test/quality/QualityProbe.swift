import AppKit
import CoreFoundation
import Foundation

@main
struct QualityProbe {
    static func ms(_ work: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    @MainActor
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3, args[2].hasPrefix("/tmp/cutloom-quality.") else { throw CocoaError(.fileWriteInvalidFileName) }
        let root = URL(fileURLWithPath: args[2], isDirectory: true)
        if args[1] == "verify" { exit(NativeVerification.runVerifyUI(rootOverride: root)) }
        let store = WorkspaceStore(rootOverride: root)
        let result: [String: Any]
        switch args[1] {
        case "seed":
            let count = Int(args[3])!
            if count > 0 {
                let timestamp = "2026-01-01T12:00:00Z"
                let body = String(repeating: "合成文稿，供基线测量。", count: 35)
                let items: [[String: Any]] = (0..<count).map { index in
                    ["id": "quality-\(index)", "title": "合成条目 \(index)", "body": body,
                     "kind": "content-work", "status": "idea", "tags": ["基线"], "createdAt": timestamp, "updatedAt": timestamp]
                }
                store.rawState["items"] = items
                store.rawState["episodes"] = items
                store.rawState["releases"] = (0..<count).map { index -> [String: Any] in
                    ["id": "release:quality-\(index):bilibili", "episodeId": "quality-\(index)",
                     "platform": "bilibili", "status": "published", "publishedAt": timestamp, "sourceRef": "quality"]
                }
                store.rawState["metricSnapshots"] = (0..<count).map { index -> [String: Any] in
                    let observed = ["2026-01-02T12:00:00Z", "2026-01-04T12:00:00Z", "2026-01-08T12:00:00Z"][index % 3]
                    return ["id": "metric:quality-\(index)", "releaseId": "release:quality-\(index):bilibili",
                     "episodeId": "quality-\(index)", "platform": "bilibili", "metricKind": "cumulative",
                     "observedAt": observed, "capturedAt": observed, "values": ["views": index + 1, "likes": index / 10], "sourceRef": "quality"]
                }
                try store.persist(reason: "initialize")
            }
            result = ["items": count]
        case "perf":
            let fileManager = FileManager.default
            let counts = Dictionary(uniqueKeysWithValues: ["items", "episodes", "releases", "metricSnapshots", "accounts"].map {
                ($0, (store.rawState[$0] as? [Any])?.count ?? 0)
            })
            let initialBytes = try sizes(root)
            let reload = (0..<5).map { _ in ms { store.load(scanAccountInbox: false) } }
            let rebuild = (0..<5).map { _ in ms { store.rebuildItems() } }
            let fixtureEditRequired = store.items.isEmpty
            if fixtureEditRequired { store.createItem(title: "seed 单条编辑占位") }
            let beforeEdits = try sizes(root)
            let beforeRevision = store.snapshot.revision
            var edit: [Double] = []
            var phase: [[String: Double]] = []
            for index in 0..<100 {
                var item = store.items[0]
                item.title = String(format: "quality edit %03d", index)
                edit.append(ms { store.update(item: item, notifyObservers: false) })
                if let error = store.errorMessage { throw failure(error) }
                if index < 5 {
                    let disk = try store.readObject(from: store.stateURL)
                    var data = Data()
                    let encode = try ms { data = try JSONSerialization.data(withJSONObject: disk, options: [.prettyPrinted, .sortedKeys]) }
                    let hash = ms { _ = store.stateHash(for: disk); _ = store.stateHash(); _ = store.stateHash() }
                    var backup: URL?
                    let copy = try ms { backup = try store.createBackup() }
                    if let backup { try fileManager.removeItem(at: backup) }
                    let probeDirectory = root.appendingPathComponent("phase", isDirectory: true)
                    try fileManager.createDirectory(at: probeDirectory, withIntermediateDirectories: true)
                    let shadow = WorkspaceStore(rootOverride: probeDirectory)
                    let journal = try JSONSerialization.data(withJSONObject: ["event": ["reason": "update_item"], "afterHash": store.snapshot.hash])
                    let write = try ms {
                        try journal.write(to: shadow.pendingCommitURL, options: .atomic)
                        try data.write(to: shadow.stateURL, options: .atomic)
                    }
                    let eventLine = try String(contentsOf: root.appendingPathComponent("events.ndjson"), encoding: .utf8).split(separator: "\n").last!
                    let event = try JSONSerialization.jsonObject(with: Data(eventLine.utf8)) as! [String: Any]
                    let append = try ms { try shadow.appendEvent(event) }
                    phase.append(["backup": copy, "hash3": hash, "encode": encode, "atomicJournalAndState": write, "appendEvent": append])
                }
            }
            guard store.snapshot.revision == beforeRevision + 100 else { throw failure("Expected 100 committed edits") }
            WorkspaceStore.backupMaintenanceQueue.sync {}
            result = ["counts": counts, "initialBytes": initialBytes, "beforeEdits": beforeEdits, "after100": try sizes(root),
                      "seedEditFixtureAdded": fixtureEditRequired, "reloadMs": reload, "rebuildMs": rebuild,
                      "editMs": edit, "phaseProxyMs": phase]
        case "ui":
            let uiStart = DispatchTime.now().uptimeNanoseconds
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let split = MainSplitViewController(store: store, persistLayout: false)
            window.contentViewController = split
            window.toolbar = split.makeToolbar()
            window.appearance = NSAppearance(named: .aqua)
            window.orderBack(nil)
            let content = window.contentView!
            content.layoutSubtreeIfNeeded()
            let initialLayout = Double(DispatchTime.now().uptimeNanoseconds - uiStart) / 1_000_000
            var values: [String: [Double]] = [:]
            var modeDispatch: [String: [Double]] = [:]
            for _ in 0..<(store.items.count >= 5000 ? 1 : 3) {
                for mode in WorkspaceMode.allCases {
                    values[mode.title, default: []].append(ms {
                        modeDispatch[mode.title, default: []].append(ms {
                            split.switchMode(mode)
                            split.setInspectorCollapsed(true)
                        })
                        content.layoutSubtreeIfNeeded()
                    })
                    settleUI()
                }
                values["复盘详情", default: []].append(ms {
                    split.switchMode(.insights, showPostReviewDetail: true)
                    content.layoutSubtreeIfNeeded()
                })
                split.switchMode(.studio)
                content.layoutSubtreeIfNeeded()
                values["检查器展开", default: []].append(ms {
                    split.setInspectorCollapsed(false)
                    content.layoutSubtreeIfNeeded()
                })
                split.setInspectorCollapsed(true)
            }
            window.close()
            result = ["initialLayoutMs": initialLayout, "switchLayoutMs": values, "switchDispatchMs": modeDispatch]
        case "cohort-ui":
            NSApplication.shared.setActivationPolicy(.accessory)
            let split = MainSplitViewController(store: store, persistLayout: false)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = split
            window.orderBack(nil)
            defer { window.close() }
            func findReview(_ view: NSView) -> InsightsRulesWorkspaceView? {
                (view as? InsightsRulesWorkspaceView) ?? view.subviews.lazy.compactMap(findReview).first
            }
            guard let review = window.contentView.flatMap(findReview), store.items.count > 1 else { throw failure("Missing review fixture") }
            func isLoading(_ host: NSStackView) -> Bool {
                (host.arrangedSubviews.first as? NSTextField)?.stringValue == "正在计算…"
            }
            let firstID = store.items[0].id
            let secondID = store.items[1].id
            split.switchMode(.insights, itemID: firstID, showPostReviewDetail: true)
            guard let loadingHost = review.metricsStack.arrangedSubviews.first as? NSStackView, isLoading(loadingHost),
                  let leavingTask = review.cohortTask else { throw failure("Missing loading state") }
            await Task.yield()
            split.switchMode(.inbox)
            await leavingTask.value
            guard leavingTask.isCancelled, isLoading(loadingHost) else { throw failure("Hidden review applied a stale result") }

            split.switchMode(.insights, itemID: firstID, showPostReviewDetail: true)
            guard let staleHost = review.metricsStack.arrangedSubviews.first as? NSStackView,
                  let staleTask = review.cohortTask else { throw failure("Missing first selection task") }
            split.switchMode(.insights, itemID: secondID, showPostReviewDetail: true)
            guard let currentHost = review.metricsStack.arrangedSubviews.first as? NSStackView,
                  let currentTask = review.cohortTask, isLoading(currentHost) else { throw failure("Missing second selection task") }
            await staleTask.value
            await currentTask.value
            guard staleTask.isCancelled, isLoading(staleHost), !isLoading(currentHost),
                  currentHost.arrangedSubviews.first is ThemedGlassCard else { throw failure("Review selection did not receive its own result") }

            review.reload()
            guard let revisionHost = review.metricsStack.arrangedSubviews.first as? NSStackView,
                  let revisionTask = review.cohortTask else { throw failure("Missing revision probe task") }
            store.snapshot.revision += 1
            await revisionTask.value
            guard isLoading(revisionHost) else { throw failure("Review applied a stale revision") }
            split.switchMode(.studio)
            let table = NSTableView()
            let originalCount = split.listController.numberOfRows(in: table)
            split.switchMode(.inbox)
            store.items.removeLast()
            split.reloadAll()
            guard split.listController.numberOfRows(in: table) == originalCount else { throw failure("Hidden list refreshed") }
            split.switchMode(.studio)
            guard split.listController.numberOfRows(in: table) == originalCount - 1 else { throw failure("Revealed list did not refresh") }
            result = ["loadingShown": true, "leavingSuppressesResult": true, "selectionSuppressesResult": true,
                      "revisionSuppressesResult": true, "currentResultShown": true, "listRefreshDeferredUntilVisible": true]
        case "persist-only":
            var durations: [Double] = []
            for index in 0..<5 {
                for key in ["items", "episodes"] {
                    var rows = store.rawState[key] as! [[String: Any]]
                    rows[0]["title"] = "quality persist \(index)"
                    store.rawState[key] = rows
                }
                durations.append(try ms { try store.persist(reason: "update_item") })
            }
            result = ["ms": durations]
        case "backup-maintenance":
            WorkspaceStore.backupMaintenanceQueue.sync {}
            let directory = root.appendingPathComponent("backups", isDirectory: true)
            result = ["retained": try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()]
        case "denied-editor":
            NSApplication.shared.setActivationPolicy(.accessory)
            let studio = StudioWorkspaceView(store: store)
            studio.reload()
            studio.scriptTextView.string = "quality editor denied text"
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
            studio.commitScriptEdits(quiet: true)
            var item = store.items[0]
            item.body = studio.scriptTextView.string
            let storeSaved = store.update(item: item, notifyObservers: false)
            result = ["label": studio.statusHintLabel.stringValue, "error": store.errorMessage as Any? ?? NSNull(),
                      "storeSaved": storeSaved,
                      "textInEditor": studio.scriptTextView.string, "textPersisted": store.items[0].body == "quality editor denied text"]
        case "write":
            var item = store.items[0]
            if args.count > 4 && args[4] == "body" { item.body = args[3] }
            else { item.title = args[3] }
            print("READY")
            fflush(stdout)
            guard readLine() == "go" else { throw failure("Missing start signal") }
            let saved = store.update(item: item, notifyObservers: false)
            result = ["error": store.errorMessage as Any? ?? NSNull(), "title": store.items.first?.title ?? "", "revision": store.snapshot.revision,
                      "drafts": store.pendingDraftBuffers().map(\.text),
                      "saved": saved, "warning": store.lastPersistWarning as Any? ?? NSNull()]
        case "recover-conflict":
            let item = store.items[0]
            let draft = store.pendingDraftBuffers().first { $0.key.hasPrefix("conflict:") }
            let recovered = try draft.map { try store.recoverConflictingEdit($0, itemID: item.id) } ?? false
            result = ["recovered": recovered, "title": store.items[0].title, "remaining": store.pendingDraftBuffers().count]
        case "large-local-io":
            result = try measureLargeLocalIO(store: store, paths: Array(args.dropFirst(3)))
        case "reopen", "denied", "backup":
            if args[1] == "denied" {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
                var item = store.items[0]
                item.title = "quality denied edit"
                store.update(item: item, notifyObservers: false)
            }
            var restore: String? = nil
            if args[1] == "backup" {
                let backup = try store.createBackup()
                var item = store.items[0]
                item.title = "quality later edit"
                store.update(item: item, notifyObservers: false)
                restore = store.restoreBackup(at: backup)
            }
            result = ["items": store.items.count, "error": store.errorMessage as Any? ?? NSNull(),
                      "title": store.items.first?.title ?? "", "revision": store.snapshot.revision,
                      "hash": store.snapshot.hash, "status": store.statusMessage, "restore": restore as Any? ?? NSNull()]
        case "offline":
            result = try await offline(root: root, port: args[3])
        case "compatible":
            guard ProcessInfo.processInfo.environment["MEDIA_WORKBENCH_LLM_ENDPOINT"] == "http://127.0.0.1:\(args[3])/" else {
                throw failure("Expected only a loopback endpoint")
            }
            let start = DispatchTime.now().uptimeNanoseconds
            store.generateRemoteDraft()
            while store.errorMessage == nil && DispatchTime.now().uptimeNanoseconds - start < 10_000_000_000 {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            result = ["error": store.errorMessage as Any? ?? NSNull(), "ms": Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000,
                      "lastRunStatus": (store.rawState["generationRuns"] as? [[String: Any]])?.last?["status"] ?? NSNull()]
        default: throw failure("Unknown mode")
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self))
    }

    @MainActor
    static func measureLargeLocalIO(store: WorkspaceStore, paths: [String]) throws -> [String: Any] {
        let image = URL(fileURLWithPath: paths[0])
        let csv = URL(fileURLWithPath: paths[1])
        let video = URL(fileURLWithPath: paths[2])
        let panel = AccountCSVImportPanelController(store: store)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        guard let commit = descendants(panel.panel.contentView!).compactMap({ $0 as? NSButton })
            .first(where: { $0.title == "确认写入" }), let item = store.selectedItem else { throw failure("probe UI unavailable") }

        func probe(_ start: (@escaping () -> Void) -> Void) throws -> [String: Double] {
            let clock = ProcessInfo.processInfo
            let interval = 0.005
            var last = clock.systemUptime
            var maxGap = 0.0
            var done = false
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { _, phase in
                let now = clock.systemUptime
                if phase == .afterWaiting || phase == .entry { last = now }
                else if phase == .beforeWaiting || phase == .exit {
                    maxGap = max(maxGap, (now - last) * 1_000)
                    last = now
                }
            }!
            let runLoop = CFRunLoopGetMain()
            CFRunLoopAddObserver(runLoop, observer, .defaultMode)
            defer { CFRunLoopRemoveObserver(runLoop, observer, .defaultMode) }
            let began = clock.systemUptime
            start { done = true }
            maxGap = max(maxGap, (clock.systemUptime - began) * 1_000)
            while !done && clock.systemUptime - began < 90 {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(interval))
            }
            guard done else { throw failure("local IO did not complete") }
            return ["maxMainMs": maxGap, "wallMs": (clock.systemUptime - began) * 1_000]
        }
        var hasImage = false
        let imageResult = try probe { done in
            _ = LocalFileRead.perform({ LocalFileRead.image(image) }, loading: {}, completion: {
                hasImage = $0 != nil
                done()
            })
        }
        let csvResult = try probe { done in
            panel.loadCSV(at: csv)
            Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { timer in
                MainActor.assumeIsolated {
                    if commit.isEnabled { timer.invalidate(); done() }
                }
            }
        }
        var frameStatus = ""
        let frameResult = try probe { done in
            store.extractVideoFrameAsCoverAsync(itemID: item.id, assetURL: video, at: 0.5, completion: {
                frameStatus = $0
                done()
            })
        }
        guard hasImage, commit.isEnabled, frameStatus.hasPrefix("已从视频") else { throw failure("invalid large fixture: \(frameStatus)") }
        return ["image": imageResult, "csv": csvResult, "video": frameResult]
    }

    static func sizes(_ root: URL) throws -> [String: Int] {
        let fileManager = FileManager.default
        func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        let backups = (try? fileManager.contentsOfDirectory(at: root.appendingPathComponent("backups"), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return ["state": size(root.appendingPathComponent("state.json")), "events": size(root.appendingPathComponent("events.ndjson")),
                "backups": backups.map(size).reduce(0, +), "backupCount": backups.count]
    }

    @MainActor
    static func settleUI() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.06))
    }

    @MainActor
    static func offline(root: URL, port: String) async throws -> [String: Any] {
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        let fixture = root.appendingPathComponent("fixture.pdf")
        try Data("%PDF-1.4\nfixture".utf8).write(to: fixture)
        let wav = WAVContainer.encode(monoPCM16: Data(repeating: 0, count: 3200), sampleRate: 16000)
        var results: [[String: Any]] = []
        for offlineCase in ["notConnected", "timeout"] {
            let transport: IntegrationHTTP.Transport = { request in
                print("REQUEST \(request.url!.path) \(request.timeoutInterval)")
                throw URLError(offlineCase == "timeout" ? .timedOut : .notConnectedToInternet)
            }
            let deep = DeepSeekClient(key: "fixture-only", transport: transport)
            let tik = TikHubClient(key: "fixture-only", transport: transport)
            let checks: [(String, () async throws -> Void)] = [
                ("TikHub 单作品", { _ = try await tik.post(TikHubClient.link(in: "https://www.bilibili.com/video/BVfixture")) }),
                ("DeepSeek 搜索", { _ = try await deep.search("fixture") }),
                ("DeepSeek 网页读取", { _ = try await deep.fetch(URL(string: "https://example.invalid/fixture")!) }),
                ("DeepSeek 普通调研", { _ = try await deep.research("fixture", deep: false) }),
                ("DeepSeek 深度调研", { _ = try await deep.research("fixture", deep: true) }),
                ("DeepSeek 语音识别", { _ = try await deep.transcribeWAV(wav) }),
                ("DeepSeek OCR", { _ = try await deep.recognizeText(in: fixture) }),
                ("DeepSeek 文件问答上传", { _ = try await deep.question("fixture", aboutDocument: fixture, richLayout: false) }),
                ("DeepSeek 语音合成", { _ = try await deep.synthesize("fixture", voice: .stella) }),
                ("DeepSeek 生成脚本", { _ = try await deep.generateScript(system: "fixture", user: "fixture") }),
            ]
            for (name, work) in checks { results.append(await networkResult(name, kind: offlineCase, work: work)) }
        }
        results.append(await networkResult("封面下载", kind: "loopbackRefused") {
            _ = try await CoverService.shared.downloadBytes(url: url)
        })
        results.append(await networkResult("头像传输层", kind: "loopbackRefused") {
            _ = try await IntegrationHTTP.production(URLRequest(url: url, timeoutInterval: 8))
        })
        return ["checks": results]
    }

    @MainActor
    static func networkResult(_ name: String, kind: String, work: () async throws -> Void) async -> [String: Any] {
        let start = DispatchTime.now().uptimeNanoseconds
        var message = "unexpected success"
        do { try await work() } catch { message = error.localizedDescription }
        return ["feature": name, "case": kind, "error": message,
                "ms": Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000]
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "QualityProbe", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
