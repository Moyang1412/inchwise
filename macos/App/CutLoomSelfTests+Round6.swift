import Foundation

private struct Round6Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func requireRound6(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw Round6Failure(message: message) }
}

extension AppDelegate {
    @MainActor
    static func checkRound6(root: URL) throws {
        try checkRound6Rename(root: root.appendingPathComponent("brand"))
    }

    @MainActor
    private static func checkRound6Rename(root: URL) throws {
        let store = WorkspaceStore(rootOverride: root)
        let a = AccountRecord(id: "a", brand: "原品牌", platform: "B站", displayName: "账号 A", notes: "保留备注")
        let b = AccountRecord(id: "b", brand: "原品牌", platform: "视频号", displayName: "账号 B", enabled: false)
        let occupied = AccountRecord(id: "c", brand: "已有品牌", platform: "YouTube", displayName: "账号 C", enabled: false)
        let rows = [a.toDict(preserving: ["legacyField": ["value": "保留"]]), b.toDict(), occupied.toDict()]
        store.rawState["accounts"] = rows
        store.rawState["accountSnapshots"] = [round6Snapshot("a", "2026-11-19", 100).toDict()]
        try store.persist(reason: "round6_fixture")
        store.rebuildAccountsAndSnapshots()
        store.selectedAccountID = b.id
        let initialAccounts = store.accounts
        let initialSnapshots = store.accountSnapshots
        let before = store.snapshot
        let beforeBytes = try Data(contentsOf: store.stateURL)
        let eventsFile = root.appendingPathComponent("events.ndjson")
        let beforeEvents = try Data(contentsOf: eventsFile)
        for (from, to) in [(" ", "新品牌"), ("原品牌", " \n "), ("原品牌", " 原品牌 "),
                           ("不存在", "新品牌"), ("原品牌", "\t已有品牌\n")] {
            try requireRound6(!store.renameBrand(from: from, to: to), "invalid rename succeeded: \(from) → \(to)")
        }
        try requireRound6(store.snapshot.revision == before.revision && store.accounts == initialAccounts
                          && Data(contentsOf: store.stateURL) == beforeBytes && Data(contentsOf: eventsFile) == beforeEvents,
                          "invalid rename must not change accounts, state bytes or the event log")

        try FileManager.default.createDirectory(at: store.pendingCommitURL, withIntermediateDirectories: false)
        let failed = !store.renameBrand(from: "原品牌", to: "新品牌")
        try FileManager.default.removeItem(at: store.pendingCommitURL)
        try requireRound6(failed && store.snapshot.revision == before.revision && store.snapshot.hash == before.hash
                          && store.accounts == initialAccounts && Data(contentsOf: store.stateURL) == beforeBytes
                          && Data(contentsOf: eventsFile) == beforeEvents, "pre-commit failure must preserve both accounts and the committed state")

        try requireRound6(store.renameBrand(from: " 原品牌\n", to: "\t新品牌 "), "trimmed rename failed")
        var expectedRows = rows
        expectedRows[0]["brand"] = "新品牌"
        expectedRows[1]["brand"] = "新品牌"
        let disk = try store.readObject(from: store.stateURL)
        let diskAccounts = try round6JSON(disk["accounts"] ?? NSNull())
        try requireRound6(store.snapshot.revision == before.revision + 1 && store.selectedAccountID == b.id
                          && store.accounts == expectedRows.map(AccountRecord.init(dict:)) && store.accountSnapshots == initialSnapshots
                          && diskAccounts == round6JSON(expectedRows), "rename must update every source account once and preserve all other fields")
        let events = try Data(contentsOf: eventsFile)
        let appendedEvents = events.dropFirst(beforeEvents.count).split(separator: 0x0A)
        let event = try appendedEvents.first.flatMap { try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
        try requireRound6(events.starts(with: beforeEvents) && appendedEvents.count == 1 && event?["reason"] as? String == "rename_brand",
                          "rename must append exactly one commit event")
        let reopened = WorkspaceStore(rootOverride: root)
        try requireRound6(reopened.errorMessage == nil && reopened.snapshot.revision == before.revision + 1
                          && reopened.accounts == store.accounts && reopened.accountSnapshots == initialSnapshots,
                          "reopening must recover the renamed accounts and preserve snapshots")
        print("round6-rename: PASS (invalid no-ops, pre-commit failure, one revision and event, preserved fields and snapshots, reopen)")
    }

    private static func round6Snapshot(_ account: String, _ day: String, _ followers: Int,
                                       status: AccountSnapshotStatus = .active, hour: String = "12") -> AccountSnapshotRecord {
        .init(id: "\(account):\(day):\(hour):\(status.rawValue)", accountId: account, date: day, followers: followers,
              source: "test", capturedAt: "\(day)T\(hour):00:00Z", status: status.rawValue)
    }

    private static func round6JSONValue<T>(_ value: T?) -> Any {
        value.map { $0 as Any } ?? NSNull()
    }

    private static func round6JSON(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
