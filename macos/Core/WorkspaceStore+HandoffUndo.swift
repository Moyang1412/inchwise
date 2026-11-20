import Foundation

/// Selective undo of an accepted Agent proposal: a three-way merge that keeps later hand edits.
extension WorkspaceStore {
    func releaseRows(episodeID: String) -> [[String: Any]] {
        (rawState["releases"] as? [[String: Any]] ?? []).filter { ($0["episodeId"] as? String) == episodeID }
    }

    func recentAgentMutations() -> [[String: Any]] {
        (rawState["agentMutations"] as? [[String: Any]] ?? []).filter { ($0["reverted"] as? Bool) != true }.reversed()
    }

    func undoAgentMutation(mutationID: String) -> String {
        var mutations = rawState["agentMutations"] as? [[String: Any]] ?? []
        guard let mIndex = mutations.firstIndex(where: { ($0["id"] as? String) == mutationID }) else {
            return "找不到可撤销的 Agent 修改记录"
        }
        let mutation = mutations[mIndex]
        guard (mutation["reverted"] as? Bool) != true else { return "该次 Agent 修改已撤销" }
        guard let objectID = mutation["objectId"] as? String,
              let beforeItem = mutation["beforeItem"] as? [String: Any],
              let afterItem = mutation["afterItem"] as? [String: Any] else {
            return "缺少三方合并撤销快照"
        }
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let rowIndex = rows.firstIndex(where: { ($0["id"] as? String) == objectID }) else {
            return "目标内容已不存在"
        }
        let currentItem = rows[rowIndex]
        guard var reverted = ThreeWayMerge.revert(before: beforeItem, after: afterItem, current: currentItem) as? [String: Any] else {
            return "三方合并撤销失败"
        }
        reverted["objectRevision"] = ((currentItem["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
        // The releases the proposal wrote (an accepted 排期 adds or moves one), merged the same three ways so a release
        // changed by hand since keeps that change. Without this the calendar kept an undone schedule.
        var revertedReleases: [[String: Any]]?
        if let beforeReleases = mutation["beforeReleases"] as? [[String: Any]],
           let afterReleases = mutation["afterReleases"] as? [[String: Any]] {
            let current = releaseRows(episodeID: objectID)
            guard let merged = ThreeWayMerge.revert(before: beforeReleases, after: afterReleases, current: current) as? [[String: Any]] else {
                return "三方合并撤销失败（发布记录）"
            }
            revertedReleases = merged
        }
        rows[rowIndex] = reverted
        rawState["items"] = rows
        if let revertedReleases {
            let others = (rawState["releases"] as? [[String: Any]] ?? []).filter { ($0["episodeId"] as? String) != objectID }
            rawState["releases"] = others + revertedReleases
        }
        mutations[mIndex]["reverted"] = true
        mutations[mIndex]["revertedAt"] = ISO8601DateFormatter().string(from: Date())
        rawState["agentMutations"] = mutations

        let receipt: [String: Any] = [
            "id": "receipt:\(UUID().uuidString.lowercased())",
            "kind": "undo-receipt",
            "status": "reverted",
            "mutationId": mutationID,
            "proposalId": mutation["proposalId"] as? String ?? "",
            "target": objectID,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        do {
            try persist(reason: "undo_agent_mutation", receipt: receipt)
            rebuildItems()
            selectedID = objectID
            statusMessage = "已局部撤销 Agent 修改（保留了后续手工编辑）"
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "局部撤销失败：\(error.localizedDescription)"
        }
    }
}
