import AppKit
import CryptoKit
import Security
import Foundation

struct SidecarCommandResult {
    let ok: Bool
    let exitCode: Int32
    let output: String
    let errorText: String
}

@MainActor
final class SidecarBridgeService {
    static let shared = SidecarBridgeService()

    private let ioQueue = DispatchQueue(label: "inchwise.sidecar.bridge", qos: .userInitiated)
    private var widgetProcess: Process?
    private(set) var lastLogSummary: String = ""

    private init() {}

    var isWidgetServerRunning: Bool {
        widgetProcess?.isRunning == true
    }

    /// The node the 浏览器助手 runs on, found once per launch (see NodeLocator) and again after the user picks one.
    private var nodeOutcome: NodeLocator.Outcome?
    private var nodeWaiters: [@MainActor (NodeLocator.Outcome) -> Void] = []
    private var nodeGeneration = 0
    private var profileCache: (path: String, data: Data, names: [String])?
    private let profileCacheLock = NSLock()
    private let nodeQueue = DispatchQueue(label: "inchwise.sidecar.node", qos: .userInitiated)

    func clearProfileCache() {
        profileCacheLock.lock()
        profileCache = nil
        profileCacheLock.unlock()
    }

    /// Finds node off the main thread and answers on it. The search asks the login shell (up to 4 s) and runs
    /// `node --version` on each candidate (3 s each): on the main thread that froze the window on first use. A found
    /// node is kept; a miss is looked for again next time (the user may have just installed it). Callers that ask
    /// while a search runs share its answer.
    func lookUpNode(_ completion: @escaping @MainActor (NodeLocator.Outcome) -> Void) {
        if let nodeOutcome, case .found(let url, _) = nodeOutcome, FileManager.default.isExecutableFile(atPath: url.path) {
            completion(nodeOutcome)
            return
        }
        nodeWaiters.append(completion)
        guard nodeWaiters.count == 1 else { return }
        startNodeSearch()
    }

    private func startNodeSearch() {
        let generation = nodeGeneration
        nodeQueue.async { [weak self] in
            let outcome = NodeLocator.locate()
            DispatchQueue.main.async {
                guard let self else { return }
                // 「选择 node…」 during the search: that search predates the choice, so look again.
                guard generation == self.nodeGeneration else { self.startNodeSearch(); return }
                self.nodeOutcome = outcome
                self.lastNodeProblem = Self.problem(for: outcome)
                let waiters = self.nodeWaiters
                self.nodeWaiters = []
                waiters.forEach { $0(outcome) }
            }
        }
    }

    /// After 「选择 node…」: remember the file and look again.
    func useNode(at url: URL, completion: @escaping @MainActor (NodeLocator.Outcome) -> Void) {
        UserDefaults.standard.set(url.path, forKey: NodeLocator.overrideKey)
        nodeOutcome = nil
        nodeGeneration += 1
        lookUpNode(completion)
    }

    /// The last lookup's problem ("" when node was found or nobody looked yet) — for the UI, without looking again.
    private(set) var lastNodeProblem = ""

    static func problem(for outcome: NodeLocator.Outcome) -> String {
        switch outcome {
        case .found: return ""
        case .tooOld(let url, let version):
            return "找到了 Node.js \(version)（\(url.path)），但浏览器助手需要 22.5 或更新的版本。升级后再试，或点「选择 node…」指定新版本。"
        case .missing:
            return "没找到 Node.js。浏览器助手要用 Node.js 22.5 或更新版本运行：装好后再试；已经装了的话，点「选择 node…」指定它的位置（在终端里运行 which node 可以看到）。"
        }
    }

    func resolveSidecarDirectory(explicitHint: URL? = nil) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let explicitHint { candidates.append(explicitHint) }
        // INCHWISE_SIDECAR_DIR, or CUTLOOM_SIDECAR_DIR from before 3.0.
        for key in ["INCHWISE_SIDECAR_DIR", "CUTLOOM_SIDECAR_DIR"] {
            if let envDir = ProcessInfo.processInfo.environment[key], !envDir.isEmpty {
                candidates.append(URL(fileURLWithPath: envDir, isDirectory: true))
            }
        }
        var cursor = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            candidates.append(cursor.appendingPathComponent("sidecar", isDirectory: true))
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("sidecar", isDirectory: true))
        // The project folder was media-workbench before 3.0; a copy of the app outside the project still finds either.
        for folder in ["Project/inchwise/sidecar", "Project/media-workbench/sidecar"] {
            candidates.append(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(folder, isDirectory: true))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("sidecar", isDirectory: true))
        }

        return candidates.first(where: Self.containsSidecarHub)?.standardizedFileURL
    }

    static func containsSidecarHub(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("src/hub.mjs").path)
    }

    func ensureConfigFile(in sidecarDir: URL, inchwiseExecutablePath: String? = nil) -> URL? {
        let fm = FileManager.default
        let configURL = sidecarDir.appendingPathComponent("config.json")
        let exampleURL = sidecarDir.appendingPathComponent("config.example.json")

        let sourceURL = fm.fileExists(atPath: configURL.path) ? configURL : exampleURL
        guard fm.fileExists(atPath: sourceURL.path),
              let rawData = try? Data(contentsOf: sourceURL),
              var obj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] else {
            return nil
        }

        var modified = !fm.fileExists(atPath: configURL.path)
        var web = obj["web"] as? [String: Any] ?? [:]
        let currentToken = (web["widgetToken"] as? String) ?? ""
        // The gateway refuses a token under 24 characters: a short or placeholder one is replaced with 32 random bytes.
        if currentToken.count < 24 || currentToken == "REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN" {
            var bytes = [UInt8](repeating: 0, count: 32)
            if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
                bytes = Array(SHA256.hash(data: Data("\(UUID().uuidString)-\(UUID().uuidString)".utf8)))
            }
            web["widgetToken"] = bytes.map { String(format: "%02x", $0) }.joined()
            obj["web"] = web
            modified = true
        }

        if let exe = inchwiseExecutablePath ?? Bundle.main.executablePath,
           !exe.isEmpty,
           fm.isExecutableFile(atPath: exe),
           (obj["inchwiseBin"] as? String) != exe || obj["cutloomBin"] != nil {
            obj["inchwiseBin"] = exe
            obj["cutloomBin"] = nil
            modified = true
        }
        // cutloomRoot was the name before 3.0; the sidecar reads both, and the file keeps only the new one.
        if let oldRoot = obj["cutloomRoot"] {
            if ((obj["inchwiseRoot"] as? String) ?? "").isEmpty { obj["inchwiseRoot"] = oldRoot }
            obj["cutloomRoot"] = nil
            modified = true
        }

        if modified {
            guard let outData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
                return nil
            }
            do { try outData.write(to: configURL, options: .atomic) } catch { return nil }
        }
        // It holds the widget token: only this user may read it, also when an older file was left readable.
        try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: configURL.path)
        return configURL
    }

    /// The browser profiles the sidecar knows (config.json › profiles), read without writing anything.
    /// 今天 asks on every render: the small file is read each time, and parsed again only when its bytes changed. A
    /// read or parse that fails is not remembered.
    func profileNames() -> [String] {
        guard let dir = resolveSidecarDirectory() else { return [] }
        let candidates = ["config.json", "config.example.json"].map { dir.appendingPathComponent($0) }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url) else { return [] }
        profileCacheLock.lock()
        defer { profileCacheLock.unlock() }
        if let profileCache, profileCache.path == url.path, profileCache.data == data { return profileCache.names }
        guard let names = Self.readProfileNames(data) else { return [] }
        profileCache = (url.path, data, names)
        return names
    }
    private static func readProfileNames(_ data: Data) -> [String]? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return ((object["profiles"] as? [String: Any]) ?? [:]).keys.sorted()
    }

    /// Exact trimmed/case-folded match (plus explicit 「莫扬」 <-> 「莫扬Moyang」 legacy alias) — never substring matching.
    static func exactProfile(for brand: String, in profiles: [String]) -> String? {
        let trimmed = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = profiles.first(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }) {
            return exact
        }
        let folded = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let target = folded(trimmed)
        if let caseFolded = profiles.first(where: { folded($0) == target }) {
            return caseFolded
        }
        if target == "莫扬", let alias = profiles.first(where: { folded($0) == "莫扬moyang" }) {
            return alias
        }
        if target == "莫扬moyang", let alias = profiles.first(where: { folded($0) == "莫扬" }) {
            return alias
        }
        return nil
    }

    /// Which sidecar profile serves an account named `brand` in 积微: exact/case-folded match (and 莫扬Moyang ↔ 莫扬)
    /// first, then substring fallback only when no exact match exists. nil when the sidecar has no browser for it yet.
    static func profile(for brand: String, in profiles: [String]) -> String? {
        if let exact = exactProfile(for: brand, in: profiles) { return exact }
        let folded = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "")
        }
        let target = folded(brand)
        guard !target.isEmpty else { return nil }
        return profiles.filter { !folded($0).isEmpty && (target.contains(folded($0)) || folded($0).contains(target)) }
            .max { $0.count < $1.count }
    }

    func widgetInstallURLString() -> String? {
        guard let dir = resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: dir),
              let data = try? Data(contentsOf: cfgURL),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let web = obj["web"] as? [String: Any],
              let token = web["widgetToken"] as? String, !token.isEmpty else {
            return nil
        }
        let port = (web["port"] as? NSNumber)?.intValue ?? 8787
        let host = localLANAddress() ?? "localhost"
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return "http://\(host):\(port)/widget?t=\(encoded)"
    }

    /// Opens only the login pages of the platforms `targetBrand` (the 积微 brand) has accounts on.
    func openBrandLogin(brand: String, targetBrand: String? = nil, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        let resolvedBrand = ensureBrandProfile(brand: targetBrand ?? brand) ?? ensureBrandProfile(brand: brand) ?? brand
        runHubCommand(args: ["login", "--brand", resolvedBrand] + Self.targetArgs(targetBrand), appRoot: appRoot, timeoutSeconds: 45, completion: completion)
    }

    func runDoctor(brand: String, targetBrand: String? = nil, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        let resolvedBrand = ensureBrandProfile(brand: targetBrand ?? brand) ?? ensureBrandProfile(brand: brand) ?? brand
        runHubCommand(args: ["doctor", "--brand", resolvedBrand] + Self.targetArgs(targetBrand), appRoot: appRoot, timeoutSeconds: 180, completion: completion)
    }

    private static func targetArgs(_ targetBrand: String?) -> [String] {
        guard let targetBrand, !targetBrand.isEmpty else { return [] }
        return ["--target-brand", targetBrand]
    }

    /// `targetBrand`: the 积微 brand the profile's pages belong to, when the 账号 page paired them by a similar name.
    func collectTelemetry(brand: String?, targetBrand: String? = nil, appRoot: URL,
                          completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        var args = ["collect"]
        if let brand, !brand.isEmpty {
            let resolvedBrand = ensureBrandProfile(brand: targetBrand ?? brand) ?? ensureBrandProfile(brand: brand) ?? brand
            args += ["--brand", resolvedBrand]
        }
        if let targetBrand, !targetBrand.isEmpty, brand != nil { args += ["--target-brand", targetBrand] }
        // Every brand is read one after another: give them each the time one gets.
        let brands = brand == nil ? max(1, profileNames().count) : 1
        runHubCommand(args: args, appRoot: appRoot, timeoutSeconds: TimeInterval(180 * brands), completion: completion)
    }

    /// Reads comments through the signed-in browser and saves them in 积微's folder. `work`: 「bilibili:BV…」 for one
    /// work; nil for every listed work of the brand (one after another, with pauses, so it can take a while).
    func collectComments(brand: String, targetBrand: String?, work: String?, appRoot: URL,
                         completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        let resolvedBrand = ensureBrandProfile(brand: targetBrand ?? brand) ?? ensureBrandProfile(brand: brand) ?? brand
        var args = ["comments", "--brand", resolvedBrand] + Self.targetArgs(targetBrand)
        if let work, !work.isEmpty { args += ["--work", work] }
        runHubCommand(args: args, appRoot: appRoot, timeoutSeconds: work == nil ? 1800 : 300, completion: completion)
    }

    func toggleWidgetServer(appRoot: URL, completion: @escaping @MainActor ((running: Bool, message: String)) -> Void) {
        if isWidgetServerRunning {
            stopWidgetServer()
            completion((false, "已停止 iPhone 小组件只读网关"))
            return
        }
        lookUpNode { [weak self] outcome in
            guard let self else { return }
            guard case .found(let nodeURL, _) = outcome else {
                completion((false, Self.problem(for: outcome)))
                return
            }
            self.startWidgetServer(nodeURL: nodeURL, appRoot: appRoot, completion: completion)
        }
    }

    /// Reports 「运行中」 only once the gateway says it's listening; a refused token or a taken port comes back as the
    /// gateway's own message instead.
    private func startWidgetServer(nodeURL: URL, appRoot: URL, completion: @escaping @MainActor ((running: Bool, message: String)) -> Void) {
        guard let sidecarDir = resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: sidecarDir) else {
            completion((false, "没找到浏览器助手的程序目录 sidecar 或 config.example.json"))
            return
        }
        let widgetScript = sidecarDir.appendingPathComponent("src/widget-server.mjs")
        guard FileManager.default.fileExists(atPath: widgetScript.path) else {
            completion((false, "缺少 \(widgetScript.path)"))
            return
        }

        let proc = Process()
        proc.executableURL = nodeURL
        proc.currentDirectoryURL = sidecarDir
        proc.arguments = [widgetScript.path]
        proc.environment = buildEnvironment(nodeURL: nodeURL, sidecarDir: sidecarDir, cfgURL: cfgURL, appRoot: appRoot)
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = outPipe
        do {
            try proc.run()
        } catch {
            completion((false, "启动小组件服务失败：\(error.localizedDescription)"))
            return
        }
        widgetProcess = proc
        let urlText = widgetInstallURLString() ?? "http://localhost:8787/widget"
        let reader = outPipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // Read until the ready line or the end; keep draining afterwards so the gateway never blocks on a full pipe.
            let ready = DispatchSemaphore(value: 0)
            var text = ""
            var signalled = false
            let lock = NSLock()
            DispatchQueue.global(qos: .utility).async {
                while case let data = reader.availableData, !data.isEmpty {
                    lock.lock()
                    if !signalled {
                        text += String(data: data, encoding: .utf8) ?? ""
                        if text.contains("小组件网关已启动") { signalled = true; ready.signal() }
                    }
                    lock.unlock()
                }
                lock.lock()
                if !signalled { signalled = true; ready.signal() }
                lock.unlock()
            }
            _ = ready.wait(timeout: .now() + 8)
            lock.lock()
            let output = text.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.unlock()
            DispatchQueue.main.async {
                guard let self else { return }
                if proc.isRunning {
                    self.lastLogSummary = "iPhone 只读小组件服务运行中：\(urlText)"
                    completion((true, self.lastLogSummary))
                } else {
                    if self.widgetProcess === proc { self.widgetProcess = nil }
                    let reason = output.split(separator: "\n").last.map(String.init) ?? "网关没有启动"
                    completion((false, "小组件网关没有启动：\(reason)"))
                }
            }
        }
    }

    func stopWidgetServer() {
        if let proc = widgetProcess, proc.isRunning {
            proc.terminate()
        }
        widgetProcess = nil
    }

    private func runHubCommand(
        args: [String],
        appRoot: URL,
        timeoutSeconds: TimeInterval,
        completion: @escaping @MainActor (SidecarCommandResult) -> Void
    ) {
        lookUpNode { [weak self] outcome in
            guard let self else { return }
            guard case .found(let nodeURL, _) = outcome else {
                completion(SidecarCommandResult(ok: false, exitCode: 127, output: "", errorText: Self.problem(for: outcome)))
                return
            }
            self.runHubCommand(nodeURL: nodeURL, args: args, appRoot: appRoot, timeoutSeconds: timeoutSeconds, completion: completion)
        }
    }

    private func runHubCommand(
        nodeURL: URL,
        args: [String],
        appRoot: URL,
        timeoutSeconds: TimeInterval,
        completion: @escaping @MainActor (SidecarCommandResult) -> Void
    ) {
        guard let sidecarDir = resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: sidecarDir) else {
            completion(SidecarCommandResult(ok: false, exitCode: 2, output: "", errorText: "没找到浏览器助手的程序目录 sidecar 或它的配置文件（可用环境变量 INCHWISE_SIDECAR_DIR 指定）"))
            return
        }
        let hubScript = sidecarDir.appendingPathComponent("src/hub.mjs")
        let env = buildEnvironment(nodeURL: nodeURL, sidecarDir: sidecarDir, cfgURL: cfgURL, appRoot: appRoot)

        ioQueue.async { [weak self] in
            let proc = Process()
            proc.executableURL = nodeURL
            proc.currentDirectoryURL = sidecarDir
            proc.arguments = [hubScript.path] + args
            proc.environment = env
            proc.standardInput = FileHandle.nullDevice

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let done = DispatchSemaphore(value: 0)
            proc.terminationHandler = { _ in done.signal() }

            do {
                try proc.run()
            } catch {
                DispatchQueue.main.async {
                    completion(SidecarCommandResult(ok: false, exitCode: 1, output: "", errorText: "启动浏览器助手失败：\(error.localizedDescription)"))
                }
                return
            }

            var outData = Data()
            var errData = Data()
            let grp = DispatchGroup()
            grp.enter()
            DispatchQueue.global(qos: .utility).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                grp.leave()
            }
            grp.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                grp.leave()
            }

            var timedOut = false
            if done.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                timedOut = true
                proc.terminate()
            }
            _ = grp.wait(timeout: .now() + 2)

            let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let errLines = (String(data: errData, encoding: .utf8) ?? "")
                .components(separatedBy: .newlines)
                .filter { !$0.contains("ExperimentalWarning: SQLite") && !$0.contains("node --trace-warnings") }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let exitCode = timedOut ? Int32(124) : proc.terminationStatus
            let ok = (!timedOut && exitCode == 0)
            let errFinal = timedOut ? "浏览器助手运行超时，已停止" : errLines
            let res = SidecarCommandResult(ok: ok, exitCode: exitCode, output: outStr, errorText: errFinal)

            DispatchQueue.main.async {
                self?.lastLogSummary = res.output.isEmpty ? res.errorText : res.output
                completion(res)
            }
        }
    }

    private func buildEnvironment(nodeURL: URL, sidecarDir: URL, cfgURL: URL, appRoot: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // The sidecar never calls TikHub or a model; it shouldn't hold those keys (or pass them to Chrome and the pages it opens).
        for key in env.keys where key.hasPrefix("TIKHUB_") || key.hasPrefix("DEEPSEEK_") || key.hasPrefix("MEDIA_WORKBENCH_LLM_")
            || key.hasSuffix("_API_KEY") {
            env.removeValue(forKey: key)
        }
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        // The chosen node's own folder first, so anything the sidecar spawns (npx, node) is that same Node.
        let nodeDir = nodeURL.deletingLastPathComponent().path
        env["PATH"] = ([nodeDir, "/opt/homebrew/bin", "/usr/local/bin"] + [basePath]).joined(separator: ":")
        env["SIDECAR_CONFIG"] = cfgURL.path
        env["INCHWISE_ROOT"] = appRoot.path
        env.removeValue(forKey: "CUTLOOM_ROOT")
        if let exe = Bundle.main.executablePath, !exe.isEmpty {
            env["INCHWISE_BIN"] = exe
            env.removeValue(forKey: "CUTLOOM_BIN")
        }
        return env
    }

    private func localLANAddress() -> String? {
        for addr in Host.current().addresses {
            if addr.contains("."), !addr.hasPrefix("127."), !addr.hasPrefix("169.254.") {
                return addr
            }
        }
        return nil
    }
}
