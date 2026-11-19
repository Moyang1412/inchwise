import AppKit
import CryptoKit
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

    private let ioQueue = DispatchQueue(label: "cutloom.sidecar.bridge", qos: .userInitiated)
    private var widgetProcess: Process?
    private(set) var lastLogSummary: String = ""

    private init() {}

    var isWidgetServerRunning: Bool {
        widgetProcess?.isRunning == true
    }

    func resolveNodeBinary() -> URL? {
        let fm = FileManager.default
        var candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append("\(dir)/node")
            }
        }
        let nvmRoot = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".nvm/versions/node", isDirectory: true)
        if let versions = try? fm.contentsOfDirectory(at: nvmRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for v in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                candidates.append(v.appendingPathComponent("bin/node").path)
            }
        }
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    func resolveSidecarDirectory(explicitHint: URL? = nil) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let explicitHint { candidates.append(explicitHint) }
        if let envDir = ProcessInfo.processInfo.environment["CUTLOOM_SIDECAR_DIR"], !envDir.isEmpty {
            candidates.append(URL(fileURLWithPath: envDir, isDirectory: true))
        }
        var cursor = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            candidates.append(cursor.appendingPathComponent("sidecar", isDirectory: true))
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("sidecar", isDirectory: true))
        candidates.append(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Project/media-workbench/sidecar", isDirectory: true))
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("sidecar", isDirectory: true))
        }

        return candidates.first(where: Self.containsSidecarHub)?.standardizedFileURL
    }

    static func containsSidecarHub(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("src/hub.mjs").path)
    }

    func ensureConfigFile(in sidecarDir: URL, cutloomExecutablePath: String? = nil) -> URL? {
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
        if currentToken.isEmpty || currentToken == "REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN" {
            let seed = Data("\(UUID().uuidString)-\(Date().timeIntervalSince1970)-\(UUID().uuidString)".utf8)
            let hex = SHA256.hash(data: seed).map { String(format: "%02x", $0) }.joined()
            web["widgetToken"] = String(hex.prefix(48))
            obj["web"] = web
            modified = true
        }

        if let exe = cutloomExecutablePath ?? Bundle.main.executablePath,
           !exe.isEmpty,
           fm.isExecutableFile(atPath: exe),
           (obj["cutloomBin"] as? String) != exe {
            obj["cutloomBin"] = exe
            modified = true
        }

        if modified {
            guard let outData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
                return nil
            }
            try? outData.write(to: configURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: configURL.path)
        }
        return configURL
    }

    /// The browser profiles the sidecar knows (config.json › profiles), read without writing anything.
    func profileNames() -> [String] {
        guard let dir = resolveSidecarDirectory() else { return [] }
        let candidates = ["config.json", "config.example.json"].map { dir.appendingPathComponent($0) }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let profiles = object["profiles"] as? [String: Any] else { return [] }
        return profiles.keys.sorted()
    }

    /// Which sidecar profile serves an account named `brand` in 积微: the same name, or one name containing the
    /// other (积微 「莫扬Moyang」 ↔ sidecar 「莫扬」). nil when the sidecar has no browser for it yet.
    static func profile(for brand: String, in profiles: [String]) -> String? {
        if profiles.contains(brand) { return brand }
        let folded = { (text: String) in text.lowercased().replacingOccurrences(of: " ", with: "") }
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

    func openBrandLogin(brand: String, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        runHubCommand(args: ["login", "--brand", brand], appRoot: appRoot, timeoutSeconds: 45, completion: completion)
    }

    func runDoctor(brand: String, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        runHubCommand(args: ["doctor", "--brand", brand], appRoot: appRoot, timeoutSeconds: 180, completion: completion)
    }

    func collectTelemetry(brand: String?, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        var args = ["collect"]
        if let brand, !brand.isEmpty { args += ["--brand", brand] }
        runHubCommand(args: args, appRoot: appRoot, timeoutSeconds: 180, completion: completion)
    }

    func runPublishBundle(bundleDir: URL, brand: String?, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        var args = ["run", bundleDir.path]
        if let brand, !brand.isEmpty { args += ["--brand", brand] }
        runHubCommand(args: args, appRoot: appRoot, timeoutSeconds: 600, completion: completion)
    }

    func syncEpisode(episodeID: String, appRoot: URL, completion: @escaping @MainActor (SidecarCommandResult) -> Void) {
        runHubCommand(args: ["sync", episodeID], appRoot: appRoot, timeoutSeconds: 180, completion: completion)
    }

    func toggleWidgetServer(appRoot: URL) -> (running: Bool, message: String) {
        if isWidgetServerRunning {
            stopWidgetServer()
            return (false, "已停止 iPhone 小组件只读网关")
        }
        guard let nodeURL = resolveNodeBinary() else {
            return (false, "未找到 Node.js (≥22.5)，请先安装 Node")
        }
        guard let sidecarDir = resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: sidecarDir) else {
            return (false, "未找到 sidecar 目录或 config.example.json")
        }
        let widgetScript = sidecarDir.appendingPathComponent("src/widget-server.mjs")
        guard FileManager.default.fileExists(atPath: widgetScript.path) else {
            return (false, "缺少 \(widgetScript.path)")
        }

        let proc = Process()
        proc.executableURL = nodeURL
        proc.currentDirectoryURL = sidecarDir
        proc.arguments = [widgetScript.path]
        proc.environment = buildEnvironment(sidecarDir: sidecarDir, cfgURL: cfgURL, appRoot: appRoot)
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = outPipe
        do {
            try proc.run()
            widgetProcess = proc
            let urlText = widgetInstallURLString() ?? "http://localhost:8787/widget"
            lastLogSummary = "iPhone 只读小组件服务运行中：\(urlText)"
            return (true, lastLogSummary)
        } catch {
            return (false, "启动小组件服务失败：\(error.localizedDescription)")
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
        guard let nodeURL = resolveNodeBinary() else {
            completion(SidecarCommandResult(ok: false, exitCode: 127, output: "", errorText: "未检测到 Node.js (≥22.5)，请确认本机已安装 node"))
            return
        }
        guard let sidecarDir = resolveSidecarDirectory(),
              let cfgURL = ensureConfigFile(in: sidecarDir) else {
            completion(SidecarCommandResult(ok: false, exitCode: 2, output: "", errorText: "未定位到 sidecar 目录或配置文件（可设置 CUTLOOM_SIDECAR_DIR）"))
            return
        }
        let hubScript = sidecarDir.appendingPathComponent("src/hub.mjs")
        let env = buildEnvironment(sidecarDir: sidecarDir, cfgURL: cfgURL, appRoot: appRoot)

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
                    completion(SidecarCommandResult(ok: false, exitCode: 1, output: "", errorText: "启动 Sidecar 进程失败：\(error.localizedDescription)"))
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
            let errFinal = timedOut ? "Sidecar 执行超时（已终止子进程）" : errLines
            let res = SidecarCommandResult(ok: ok, exitCode: exitCode, output: outStr, errorText: errFinal)

            DispatchQueue.main.async {
                self?.lastLogSummary = res.output.isEmpty ? res.errorText : res.output
                completion(res)
            }
        }
    }

    private func buildEnvironment(sidecarDir: URL, cfgURL: URL, appRoot: URL) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/Users/milo/homebrew/bin:\(basePath)"
        env["SIDECAR_CONFIG"] = cfgURL.path
        env["CUTLOOM_ROOT"] = appRoot.path
        if let exe = Bundle.main.executablePath, !exe.isEmpty {
            env["CUTLOOM_BIN"] = exe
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
