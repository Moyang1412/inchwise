import AppKit
import Foundation

extension AppDelegate {
    /// 浏览器助手 finds a Node.js installed outside Homebrew (~/.local/node22, nvm …) that a Finder-launched app's
    /// PATH doesn't include, prefers a stable version that is new enough, and reports an old one by version.
    @MainActor
    static func verifyNodeLocator() -> String? {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("node-locator-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: home) }
        let versions = ["/.local/node20/bin/node": "v20.11.0", "/.local/node22/bin/node": "v22.23.5",
                        "/.local/node-v27.0.0-alpha.0-darwin-arm64/bin/node": "v27.0.0-alpha.0",
                        "/.nvm/versions/node/v18.19.0/bin/node": "v18.19.0"]
        for path in versions.keys {
            let full = home + path
            try? fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: full, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        }
        let suite = SelfTestDefaults.suiteName("node-locator")
        guard let defaults = UserDefaults(suiteName: suite) else { return "node-locator: defaults unavailable" }
        defer { defaults.removePersistentDomain(forName: suite) }
        let lookup: (URL) -> String? = { url in versions[String(url.path.dropFirst(home.count))] }
        let found = NodeLocator.locate(defaults: defaults, home: home, environmentPath: "/usr/bin:/bin", askLoginShell: false, versionOf: lookup)
        guard case .found(let url, "v22.23.5") = found, url.path.hasSuffix("/.local/node22/bin/node") else {
            return "node-locator: should pick ~/.local/node22 over the alpha and the old ones (\(found))"
        }
        try? fm.removeItem(atPath: home + "/.local/node22")
        try? fm.removeItem(atPath: home + "/.local/node-v27.0.0-alpha.0-darwin-arm64")
        guard case .tooOld(_, "v20.11.0") = NodeLocator.locate(defaults: defaults, home: home, environmentPath: nil,
                                                               askLoginShell: false, versionOf: lookup),
              NodeLocator.parse("node-v26.13.0-darwin-arm64").map({ [$0.0, $0.1, $0.2] }) == [26, 13, 0],
              NodeLocator.meetsMinimum((22, 5, 0)), !NodeLocator.meetsMinimum((22, 4, 9)),
              SidecarBridgeService.problem(for: .missing).contains("选择 node…") else {
            return "node-locator: old-version report, version parsing or the missing-node message"
        }
        print("node-locator: PASS (~/.local, nvm, stable over alpha, too-old report)")
        return nil
    }
}
