import AppKit
import Foundation

/// The 浏览器助手 (sidecar) side of the app: its config is generated with a fresh widget token, the extended preset
/// accounts seed once, and the phone widget's summary shows only follower counts that took effect.
extension AppDelegate {
    @MainActor
    static func verifyMaitianIntegration(store: WorkspaceStore, tmp: URL) -> String? {
        if let err = verifyExtendedAccountsAndWidget(store: store) { return err }
        return verifySidecarBridgeConfigGeneration(tmp: tmp)
    }

    @MainActor
    private static func verifySidecarBridgeConfigGeneration(tmp: URL) -> String? {
        let stubSidecar = tmp.appendingPathComponent("sidecar-bridge-test", isDirectory: true)
        let srcDir = stubSidecar.appendingPathComponent("src", isDirectory: true)
        try? FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let hubFile = srcDir.appendingPathComponent("hub.mjs")
        let exampleFile = stubSidecar.appendingPathComponent("config.example.json")
        do {
            try "export const ok = true;\n".write(to: hubFile, atomically: true, encoding: .utf8)
            let sampleCfg = #"{"web":{"port":8787,"widgetToken":"REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN"},"cutloomBin":"/old/bin","inchwiseRoot":"","cutloomRoot":"/old/root"}"#
            try sampleCfg.write(to: exampleFile, atomically: true, encoding: .utf8)
        } catch {
            return "M4 bridge fixture write failed: \(error)"
        }

        guard let resolved = SidecarBridgeService.shared.resolveSidecarDirectory(explicitHint: stubSidecar),
              resolved.standardizedFileURL == stubSidecar.standardizedFileURL else {
            return "M4 resolveSidecarDirectory failed"
        }
        guard let cfgURL = SidecarBridgeService.shared.ensureConfigFile(in: stubSidecar, inchwiseExecutablePath: "/bin/ls"),
              let data = try? Data(contentsOf: cfgURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = obj["web"] as? [String: Any],
              let token = web["widgetToken"] as? String,
              token.count == 64, token.allSatisfy(\.isHexDigit),
              token != "REPLACE_WITH_LONG_RANDOM_READONLY_TOKEN",
              (obj["inchwiseBin"] as? String) == "/bin/ls", obj["cutloomBin"] == nil,
              (obj["inchwiseRoot"] as? String) == "/old/root", obj["cutloomRoot"] == nil else {
            return "M4 ensureConfigFile did not generate valid config.json"
        }
        return nil
    }

    @MainActor
    private static func verifyExtendedAccountsAndWidget(store: WorkspaceStore) -> String? {
        let before = store.accounts.count
        let seeded = store.seedExtendedPresetAccounts()
        guard seeded == 6, store.accounts.count == before + 6 else {
            return "M1 seedExtendedPresetAccounts expected +6, got seeded=\(seeded) total=\(store.accounts.count)"
        }
        guard store.seedExtendedPresetAccounts() == 0 else { return "M1 seedExtendedPresetAccounts not idempotent" }

        // A pending (browser) snapshot must not reach the widget; the manual one already in effect does.
        _ = store.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-15", followers: 5000, source: "manual")
        _ = store.recordAccountSnapshot(accountId: "acct_modian_bilibili", date: "2026-11-16", followers: 99999, source: "agent:maitian-chrome")
        let text = store.exportWidgetSummaryJSON()
        guard let widget = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              (widget["totalFollowers"] as? Int ?? -1) < 90000, widget["activeOnly"] as? Bool == true else {
            return "M1 widget-summary leaked pending account snapshot! \(text)"
        }
        guard let brands = widget["brands"] as? [[String: Any]],
              let modian = brands.first(where: { ($0["brand"] as? String) == "墨点实验室" }),
              let platforms = modian["platforms"] as? [[String: Any]],
              let bilibili = platforms.first(where: { ($0["platform"] as? String) == "B站" }),
              (bilibili["followers"] as? Int) == 5000 else {
            return "M1 widget-summary expected active B站=5000, got: \(text)"
        }
        return nil
    }
}
