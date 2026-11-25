import Foundation

enum LocalEnvironmentCheck {
    enum ToolStatus: Equatable, Sendable {
        case ready(path: String, version: String?)
        case outdated(path: String, version: String, requirement: String)
        case missing(hint: String)
    }

    struct ToolReport: Equatable, Sendable {
        let id: String
        let name: String
        let status: ToolStatus
    }

    struct Report: Equatable, Sendable {
        let tools: [ToolReport]

        var readyCount: Int {
            tools.filter {
                if case .ready = $0.status { return true }
                return false
            }.count
        }
    }

    struct Probes: Sendable {
        var node: @Sendable () -> NodeLocator.Outcome
        var ytDLP: @Sendable () -> URL?
        var ffmpeg: @Sendable () -> URL?
        var chrome: @Sendable () -> URL?
        var cliVersion: @Sendable (URL, [String]) -> String?
        var chromeVersion: @Sendable (URL) -> String?

        static var live: Probes {
            Probes(
                node: { NodeLocator.locate() },
                ytDLP: { BenchmarkVideoDownloader.findBinary("yt-dlp") },
                ffmpeg: { BenchmarkVideoDownloader.findBinary("ffmpeg") },
                chrome: { LocalEnvironmentCheck.resolveChromeExecutable() },
                cliVersion: { url, args in LocalEnvironmentCheck.readCLIVersion(url, arguments: args) },
                chromeVersion: { url in LocalEnvironmentCheck.readChromeBundleVersion(at: url) }
            )
        }
    }

    static let defaultChromePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

    static func run(probes: Probes = .live) async -> Report {
        await Task.detached(priority: .userInitiated) {
            let ytdlpReport: ToolReport = {
                guard let url = probes.ytDLP() else {
                    return ToolReport(id: "yt-dlp", name: "yt-dlp", status: .missing(hint: "用于无水印拉片下载，可执行 brew install yt-dlp 安装"))
                }
                let ver = probes.cliVersion(url, ["--version"])?.split(whereSeparator: \.isNewline).first.map(String.init)
                return ToolReport(id: "yt-dlp", name: "yt-dlp", status: .ready(path: url.path, version: ver))
            }()

            let ffmpegReport: ToolReport = {
                guard let url = probes.ffmpeg() else {
                    return ToolReport(id: "ffmpeg", name: "ffmpeg", status: .missing(hint: "用于口播提取与音视频合并，可执行 brew install ffmpeg 安装"))
                }
                let firstLine = probes.cliVersion(url, ["-version"])?.split(whereSeparator: \.isNewline).first.map(String.init)
                let ver = firstLine.flatMap { parseFirstVersion($0) }
                return ToolReport(id: "ffmpeg", name: "ffmpeg", status: .ready(path: url.path, version: ver))
            }()

            let nodeReport: ToolReport = {
                switch probes.node() {
                case .found(let url, let version):
                    return ToolReport(id: "node", name: "Node.js", status: .ready(path: url.path, version: version))
                case .tooOld(let url, let version):
                    return ToolReport(
                        id: "node",
                        name: "Node.js",
                        status: .outdated(path: url.path, version: version, requirement: "≥ 22.5 · 请升级：brew install node")
                    )
                case .missing:
                    return ToolReport(
                        id: "node",
                        name: "Node.js",
                        status: .missing(hint: "浏览器助手需要 Node.js ≥ 22.5，可执行 brew install node 安装")
                    )
                }
            }()

            let chromeReport: ToolReport = {
                guard let url = probes.chrome() else {
                    return ToolReport(
                        id: "chrome",
                        name: "Chrome",
                        status: .missing(hint: "请安装 Google Chrome 到 /Applications/Google Chrome.app")
                    )
                }
                let ver = probes.chromeVersion(url)
                return ToolReport(id: "chrome", name: "Chrome", status: .ready(path: url.path, version: ver))
            }()

            return Report(tools: [ytdlpReport, ffmpegReport, nodeReport, chromeReport])
        }.value
    }

    static func resolveChromeExecutable(
        sidecarConfigURL: URL? = nil,
        defaultPath: String = defaultChromePath,
        fileManager: FileManager = .default
    ) -> URL? {
        var candidates: [String] = []
        if let cfgURL = sidecarConfigURL ?? discoverSidecarConfigURL(fileManager: fileManager),
           let data = try? Data(contentsOf: cfgURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let raw = (obj["chromeBin"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            candidates.append((raw as NSString).expandingTildeInPath)
        }
        candidates.append(defaultPath)

        func resolveExecutable(_ candidate: URL) -> URL? {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir) else {
                return nil
            }
            if isDir.boolValue {
                guard candidate.pathExtension.lowercased() == "app" else { return nil }
                let bundled = candidate.appendingPathComponent("Contents/MacOS/Google Chrome")
                var bundledIsDir: ObjCBool = false
                guard fileManager.fileExists(atPath: bundled.path, isDirectory: &bundledIsDir),
                      !bundledIsDir.boolValue,
                      fileManager.isExecutableFile(atPath: bundled.path) else {
                    return nil
                }
                return bundled
            }
            return fileManager.isExecutableFile(atPath: candidate.path) ? candidate : nil
        }

        return candidates
            .map { URL(fileURLWithPath: $0) }
            .lazy
            .compactMap(resolveExecutable)
            .first
    }

    static func discoverSidecarConfigURL(fileManager: FileManager = .default) -> URL? {
        var dirs: [URL] = []
        for key in ["INCHWISE_SIDECAR_DIR", "CUTLOOM_SIDECAR_DIR"] {
            if let envDir = ProcessInfo.processInfo.environment[key], !envDir.isEmpty {
                dirs.append(URL(fileURLWithPath: envDir, isDirectory: true))
            }
        }
        var cursor = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<5 {
            dirs.append(cursor.appendingPathComponent("sidecar", isDirectory: true))
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
        dirs.append(URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true).appendingPathComponent("sidecar", isDirectory: true))
        for folder in ["Project/inchwise/sidecar", "Project/media-workbench/sidecar"] {
            dirs.append(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(folder, isDirectory: true))
        }
        if let resURL = Bundle.main.resourceURL {
            dirs.append(resURL.appendingPathComponent("sidecar", isDirectory: true))
        }
        for dir in dirs {
            let hub = dir.appendingPathComponent("src/hub.mjs")
            let cfg = dir.appendingPathComponent("config.json")
            if fileManager.fileExists(atPath: hub.path), fileManager.fileExists(atPath: cfg.path) {
                return cfg
            }
        }
        return nil
    }

    static func readChromeBundleVersion(at executableURL: URL) -> String? {
        // .../Google Chrome.app/Contents/MacOS/Google Chrome -> .../Google Chrome.app/Contents/Info.plist
        let contentsDir = executableURL.deletingLastPathComponent().deletingLastPathComponent()
        let plistURL = contentsDir.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
            if let ver = (plist[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !ver.isEmpty {
                return ver
            }
        }
        return nil
    }

    private static func parseFirstVersion(_ text: String) -> String? {
        guard let range = text.range(of: #"\d+(?:\.\d+)+"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    static func readCLIVersion(_ executable: URL, arguments: [String], timeout: TimeInterval = 2.0) -> String? {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-env-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil),
              let output = try? FileHandle(forWritingTo: outputURL) else {
            return nil
        }
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: outputURL)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 1)
            return nil
        }
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: outputURL) else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
