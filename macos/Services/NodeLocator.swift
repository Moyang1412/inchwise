import Foundation

/// Finds a Node.js ≥ 22.5 for the 浏览器助手 (sidecar) the way the user's own terminal would.
///
/// An app opened from Finder or the Dock gets launchd's bare PATH (/usr/bin:/bin:…), not the one the shell builds
/// from ~/.zshrc, so `node` installed anywhere but Homebrew's default prefix was invisible — 「未检测到 Node.js」 while
/// `node -v` worked in Terminal. In order: a path the user picked; the login shell's own `command -v node`; the usual
/// install places (Homebrew, ~/.local/node*, nvm, Volta, asdf, fnm, nodenv, n, MacPorts). The first one whose
/// `node --version` is new enough wins; one that is too old is reported by version so the message can say so.
enum NodeLocator {
    static let minimum = (major: 22, minor: 5)
    static let overrideKey = "CutLoom.sidecar.nodePath"

    enum Outcome: Equatable {
        case found(URL, version: String)
        /// Only older versions exist; the newest one found.
        case tooOld(URL, version: String)
        case missing
    }

    static func locate(defaults: UserDefaults = .standard, home: String = NSHomeDirectory(),
                       environmentPath: String? = ProcessInfo.processInfo.environment["PATH"],
                       askLoginShell: Bool = true, versionOf: (URL) -> String? = runVersion) -> Outcome {
        var seen = Set<String>()
        var tooOld: (URL, String, (Int, Int, Int))?
        var ordered: [String] = []
        if let picked = defaults.string(forKey: overrideKey), !picked.isEmpty { ordered.append(picked) }
        if askLoginShell, let fromShell = loginShellNode() { ordered.append(fromShell) }
        ordered += candidates(home: home, environmentPath: environmentPath)
        let fm = FileManager.default
        for path in ordered {
            let resolved = (path as NSString).resolvingSymlinksInPath
            guard fm.isExecutableFile(atPath: path), seen.insert(resolved).inserted else { continue }
            let url = URL(fileURLWithPath: path)
            guard let text = versionOf(url), let version = parse(text) else { continue }
            if meetsMinimum(version) { return .found(url, version: text) }
            if tooOld == nil || version > tooOld!.2 { tooOld = (url, text, version) }
        }
        if let tooOld { return .tooOld(tooOld.0, version: tooOld.1) }
        return .missing
    }

    /// Every place a node binary commonly lives, best guesses first. Versioned folders newest first, pre-releases last.
    static func candidates(home: String, environmentPath: String?) -> [String] {
        var paths: [String] = []
        for dir in (environmentPath ?? "").split(separator: ":") where !dir.isEmpty { paths.append("\(dir)/node") }
        paths += ["/opt/homebrew/bin/node", "/usr/local/bin/node", "\(home)/homebrew/bin/node", "\(home)/.local/bin/node",
                  "\(home)/.volta/bin/node", "\(home)/.asdf/shims/node", "\(home)/.nodenv/shims/node", "\(home)/n/bin/node",
                  "\(home)/.n/bin/node", "/opt/local/bin/node"]
        paths += versioned(in: "\(home)/.local", prefix: "node", suffix: "bin/node")
        paths += versioned(in: "\(home)/.nvm/versions/node", prefix: "", suffix: "bin/node")
        paths += versioned(in: "\(home)/Library/Application Support/fnm/node-versions", prefix: "", suffix: "installation/bin/node")
        paths += versioned(in: "\(home)/.fnm/node-versions", prefix: "", suffix: "installation/bin/node")
        paths += versioned(in: "\(home)/.local/share/fnm/node-versions", prefix: "", suffix: "installation/bin/node")
        paths.append("/usr/bin/node")
        return paths
    }

    private static func versioned(in directory: String, prefix: String, suffix: String) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        let matching = names.filter { !$0.hasPrefix(".") && (prefix.isEmpty || $0.hasPrefix(prefix)) }
        func key(_ name: String) -> (Int, Int, Int, Int) {
            let prerelease = ["alpha", "beta", "rc", "nightly", "canary"].contains { name.lowercased().contains($0) }
            let version = parse(name) ?? (0, 0, 0)
            return (prerelease ? 0 : 1, version.0, version.1, version.2)
        }
        return matching.sorted { key($0) > key($1) }.map { "\(directory)/\($0)/\(suffix)" }
    }

    /// 「v22.23.5」, 「node-v26.13.0-darwin-arm64」, 「node22」 → (22, 23, 5) / (26, 13, 0) / (22, 0, 0).
    static func parse(_ text: String) -> (Int, Int, Int)? {
        let digits = text.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .first { $0.first?.isNumber == true }
        guard let digits else { return nil }
        let parts = digits.split(separator: ".").compactMap { Int($0) }
        guard let major = parts.first else { return nil }
        return (major, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0)
    }

    static func meetsMinimum(_ version: (Int, Int, Int)) -> Bool {
        version.0 > minimum.major || (version.0 == minimum.major && version.1 >= minimum.minor)
    }

    /// `node --version`, or nil if it doesn't answer within 3 s.
    static func runVersion(_ url: URL) -> String? {
        run(url, ["--version"], timeout: 3)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What `command -v node` says in the user's interactive login shell — where nvm, fnm and PATH edits in ~/.zshrc
    /// take effect. 4 s at most; the last line that is an absolute path wins (rc files may print other text).
    static func loginShellNode() -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        guard let output = run(URL(fileURLWithPath: shell), ["-ilc", "command -v node"], timeout: 4) else { return nil }
        return output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Output goes to a temporary file, not a pipe: a login shell can leave a background child holding a pipe open
    /// after it exits, and reading that pipe to its end then never returned. A file is read once the process is done.
    private static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval) -> String? {
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("inchwise-node-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: outputURL.path, contents: nil),
              let output = try? FileHandle(forWritingTo: outputURL) else { return nil }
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
        return String(data: data, encoding: .utf8)
    }
}
