import AppKit
import Foundation

extension AppDelegate {
    @MainActor
    static func runSelfTests() -> Int32 {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mw-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        func fail(_ msg: String) -> Int32 {
            fputs("SELF-TEST FAIL: \(msg)\n", stderr)
            return 1
        }
        if let failure = checkFollowerWorks(root: tmp.appendingPathComponent("follower-works")) { return fail(failure) }
        if let failure = checkFollowerTrends(root: tmp.appendingPathComponent("follower-trends")) { return fail(failure) }
        if let failure = checkWorkGrowth(root: tmp.appendingPathComponent("work-growth")) { return fail(failure) }
        do { try checkRound3(root: tmp.appendingPathComponent("round3")) }
        catch { return fail("round3: \(error.localizedDescription)") }
        do { try checkRound4(root: tmp.appendingPathComponent("round4")) }
        catch { return fail("round4: \(error.localizedDescription)") }
        do { try checkRound6(root: tmp.appendingPathComponent("round6")) } catch { return fail("round6: \(error.localizedDescription)") }
        do { try checkRound7(root: tmp.appendingPathComponent("round7")) } catch { return fail("round7: \(error.localizedDescription)") }
        do { try checkDailyRefresh(root: tmp.appendingPathComponent("daily-refresh")) } catch { return fail(error.localizedDescription) }
        do { try checkInsights(root: tmp.appendingPathComponent("insights")) } catch { return fail(error.localizedDescription) }
        if let failure = checkRound2AccountsPerformance(root: tmp.appendingPathComponent("round2-accounts-perf")) { return fail(failure) }
        do { try checkCanonicalHashMigration(root: tmp.appendingPathComponent("canonical-hash-migration")) }
        catch { return fail("canonical-hash-migration: \(error.localizedDescription)") }
        do { try checkLockOwnerIdentity(root: tmp.appendingPathComponent("lock-owner-identity")) }
        catch { return fail("lock-pid-start-reuse: \(error.localizedDescription)") }
        do { try checkDataDirectoryMigration() }
        catch { return fail("data-directory-migration: \(error.localizedDescription)") }
        do { try checkNoLostWork(root: tmp.appendingPathComponent("no-lost-work")) }
        catch { return fail("no-lost-work: \(error.localizedDescription)") }
        do { try checkNoLostWorkUI(root: tmp.appendingPathComponent("no-lost-work-ui")) }
        catch { return fail("no-lost-work-ui: \(error.localizedDescription)") }
        do {
            let sample = try DelimitedTable.parse("\u{FEFF}日期,粉丝数,备注\r\n\r\n周一,20,\"两行\r\n带\"\"引号\"\"\"\r\n周二,0,")
            guard sample.headers == ["日期", "粉丝数", "备注"], sample.rows.map(\.lineNumber) == [3, 5], sample.rows.first?.fields.last == "两行\n带\"引号\"", sample.rows.last?.fields.last == "",
                  (try? DelimitedTable.parse("date,followers\n\"bad,3")) == nil else { return fail("CSV quoting or row provenance") }
        } catch { return fail(error.localizedDescription) }

        let store = WorkspaceStore(rootOverride: tmp)
        store.load()
        let stateFile = tmp.appendingPathComponent("state.json")
        let receiptsFile = tmp.appendingPathComponent("handoff/receipts.ndjson")
        let pendingFile = tmp.appendingPathComponent("pending-commit.json")
        if let stateData = try? Data(contentsOf: stateFile),
           let stateObj = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
           let coreMeta = stateObj["coreMeta"] as? [String: Any] {
            let syntheticPending: [String: Any] = [
                "revision": coreMeta["revision"] ?? 1,
                "afterHash": coreMeta["stateHash"] ?? "",
                "event": ["id": "evt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery"],
                "receipt": ["id": "rcpt-recover", "revision": coreMeta["revision"] ?? 1, "action": "test_recovery", "stateHash": coreMeta["stateHash"] ?? ""],
            ]
            try? JSONSerialization.data(withJSONObject: syntheticPending, options: .prettyPrinted).write(to: pendingFile)
            let store2 = WorkspaceStore(rootOverride: tmp)
            store2.load()
            let receiptsRaw = (try? String(contentsOf: receiptsFile, encoding: .utf8)) ?? ""
            guard !FileManager.default.fileExists(atPath: pendingFile.path),
                  receiptsRaw.contains("rcpt-recover") else {
                return fail("pending-commit recovery failed")
            }
        }

        if let err = verifyP0_8(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyAccountFeatures(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyUIPolishFeatures(store: store, tmp: tmp) {
            return fail(err)
        }
        if let err = verifyMaitianIntegration(store: store, tmp: tmp) {
            return fail(err)
        }

        if let failure = checkFollowerHome(root: tmp.appendingPathComponent("follower-home")) { return fail(failure) }
        if let failure = verifyMotionDetails() { return fail(failure) }
        if let failure = verifyMotionArt() { return fail(failure) }
        if let failure = verifyUXAndMotion(root: tmp.appendingPathComponent("ux-motion")) { return fail(failure) }
        if let failure = verifyWorksPaging(root: tmp.appendingPathComponent("works-paging")) { return fail(failure) }
        if let failure = verifyWorksOwnership(root: tmp.appendingPathComponent("works-ownership")) { return fail(failure) }
        if let failure = verifyM1Features(root: tmp.appendingPathComponent("m1-features")) { return fail(failure) }
        if let failure = verifyM2Features(root: tmp.appendingPathComponent("m2-features")) { return fail(failure) }
        if let failure = verifyM3Features(root: tmp.appendingPathComponent("m3-features")) { return fail(failure) }
        if let failure = verifyM4Features(root: tmp.appendingPathComponent("m4-features")) { return fail(failure) }
        if let failure = verifyTier5Features(root: tmp.appendingPathComponent("tier5-features")) { return fail(failure) }
        // Last: it opens a window and a player whose background work would skew the timing checks above.
        if let failure = verifySimplifiedPages(root: tmp.appendingPathComponent("simplified-pages")) { return fail(failure) }
        do { try checkBenchmarkStudio(root: tmp.appendingPathComponent("benchmark-studio")) }
        catch { return fail(error.localizedDescription) }
        print("Self-test passed: canonicalHash=\(store.snapshot.hash) rev=r\(store.snapshot.revision)")
        return 0
    }
}
