import CryptoKit
import Foundation

extension WorkspaceStore {
    // MARK: - Multi-Agent Coordination (Inbox, Field-Level Concurrency, Proposal v1/v2, 3-Way Undo)

    /// 今天 and its health line both ask on every visit. The files are small and are read each time; checking each
    /// proposal against the workspace (the slow part) is redone only when a file's bytes or the workspace changed.
    func listInboxProposals() -> [PendingInboxProposal] {
        (try? readInboxProposals()) ?? []
    }

    /// The count only needs the files to parse; checking each proposal against the workspace is left to the list.
    func pendingInboxProposalCount() throws -> Int {
        let files = try inboxProposalFiles()
        if let cached = inboxProposalReading, cached.key == readingKey(files) { return cached.proposals.count }
        return files.reduce(into: 0) { count, file in if file.data.flatMap({ try? decodeStateObject($0) }) != nil { count += 1 } }
    }

    private func inboxProposalFiles() throws -> [(url: URL, data: Data?)] {
        try fileManager.contentsOfDirectory(at: inboxDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ($0, try? Data(contentsOf: $0)) }
    }

    private func readingKey(_ files: [(url: URL, data: Data?)]) -> InboxProposalReading.Key {
        InboxProposalReading.Key(files: files.map { $0.url.lastPathComponent }, contents: files.map(\.data),
                                 revision: snapshot.revision, hash: snapshot.hash, items: itemsGeneration)
    }

    private func readInboxProposals() throws -> [PendingInboxProposal] {
        let files = try inboxProposalFiles()
        let key = readingKey(files)
        if let cached = inboxProposalReading, cached.key == key { return cached.proposals }
        let proposals = files.compactMap { file -> PendingInboxProposal? in
            guard let data = file.data, let raw = try? decodeStateObject(data) else { return nil }
            return inspectProposal(raw: raw, url: file.url)
        }
        inboxProposalReading = InboxProposalReading(key: key, proposals: proposals)
        return proposals
    }

    func inspectProposal(raw: [String: Any], url: URL) -> PendingInboxProposal {
        let id = raw["id"] as? String ?? url.deletingPathExtension().lastPathComponent
        let schema = raw["schemaVersion"] as? String ?? "unknown"
        let action = raw["action"] as? String ?? "unknown"
        let actor = raw["actor"] as? [String: Any] ?? [:]
        let actorID = actor["id"] as? String ?? "agent"
        let actorKind = actor["kind"] as? String ?? "agent"
        let base = raw["base"] as? [String: Any] ?? [:]
        let objectID = base["objectId"] as? String ?? ""
        let baseRev = base["revision"] as? Int ?? -1
        let baseObjRev = base["objectRevision"] as? Int
        let key = raw["idempotencyKey"] as? String ?? ""
        let createdAt = raw["createdAt"] as? String ?? ""
        let ops = raw["ops"] as? [[String: Any]] ?? []
        let op = ops.first ?? [:]
        let proposedText = (op["text"] as? String) ?? (op["content"] as? String)
        let currentItem = items.first(where: { $0.id == objectID })
        let currentText = currentItem?.body

        let validation = validateProposalObject(raw)
        let status: String
        if validation.hasPrefix("proposal 可预演") {
            status = "ready"
        } else if validation.contains("冲突") || validation.contains("已过期") {
            status = "conflict"
        } else {
            status = "invalid"
        }

        let summary: String
        switch action {
        case "save_draft": summary = "草稿修改 (\(op["format"] as? String ?? "script"))"
        case "propose_packaging": summary = "包装候选提案"
        case "propose_storyboard": summary = "分镜表提案"
        case "propose_schedule": summary = "排期建议"
        case "propose_platform_variant": summary = "平台变体适配 (\(op["platform"] as? String ?? ""))"
        case "append_qa_report": summary = "机器 QA 检查结果"
        case "propose_metrics": summary = "指标快照导入"
        case "ingest_video_data": summary = "多平台发布与数据回读 (\(Self.countRecords(in: ops)) 条记录)"
        case "propose_rule": summary = "写作规则提案"
        default: summary = action
        }

        return PendingInboxProposal(
            url: url,
            filename: url.lastPathComponent,
            id: id,
            schemaVersion: schema,
            action: action,
            actorID: actorID,
            actorKind: actorKind,
            objectID: objectID,
            baseRevision: baseRev,
            baseObjectRevision: baseObjRev,
            idempotencyKey: key,
            createdAt: createdAt,
            summary: summary,
            proposedText: proposedText,
            currentText: currentText,
            status: status,
            statusMessage: validation,
            raw: raw
        )
    }

    func validateProposal(at url: URL) -> String {
        do {
            let proposal = try readObject(from: url)
            return validateProposalObject(proposal)
        } catch {
            return "读取 proposal 失败：\(error.localizedDescription)"
        }
    }

    func validateProposalObject(_ proposal: [String: Any]) -> String {
        let required = ["schemaVersion", "kind", "action", "id", "actor", "createdAt", "correlationId", "idempotencyKey", "base", "ops"]
        let missing = required.filter { proposal[$0] == nil }
        if !missing.isEmpty { return "proposal 缺少字段：\(missing.joined(separator: ", "))" }

        let schemaVersion = proposal["schemaVersion"] as? String ?? ""
        guard schemaVersion == "handoff.v1" || schemaVersion == "handoff.v2" else {
            return "不支持的 proposal schemaVersion：\(schemaVersion)"
        }
        guard proposal["kind"] as? String == "proposal" else { return "proposal.kind 必须为 proposal" }
        let action = proposal["action"] as? String ?? ""
        let v1Actions = ["save_draft"]
        let v2Actions = ["save_draft", "propose_packaging", "propose_storyboard", "propose_platform_variant", "propose_schedule", "append_qa_report", "propose_metrics", "ingest_video_data", "propose_rule"]
        if schemaVersion == "handoff.v1", !v1Actions.contains(action) { return "proposal 不是 handoff.v1 save_draft" }
        if schemaVersion == "handoff.v2", !v2Actions.contains(action) { return "不支持的 handoff.v2 action：\(action)" }

        let allowed = Set(["schemaVersion", "kind", "action", "id", "actor", "createdAt", "correlationId", "idempotencyKey", "base", "ops", "provenance", "requiresApproval", "summary"])
        if proposal.keys.contains(where: { !allowed.contains($0) }) { return "proposal 含有未知字段或可能的密钥字段" }

        guard let id = proposal["id"] as? String, !id.isEmpty,
              let actor = proposal["actor"] as? [String: Any], let actorID = actor["id"] as? String, !actorID.isEmpty,
              let createdAt = proposal["createdAt"] as? String, ISO8601DateFormatter().date(from: createdAt) != nil,
              let correlation = proposal["correlationId"] as? String, !correlation.isEmpty,
              let idempotency = proposal["idempotencyKey"] as? String, !idempotency.isEmpty else {
            return "proposal actor、时间、相关 ID 或幂等键无效"
        }

        guard let base = proposal["base"] as? [String: Any],
              let stateID = base["stateId"] as? String, !stateID.isEmpty,
              let objectID = base["objectId"] as? String, !objectID.isEmpty,
              let revision = base["revision"] as? Int,
              let hash = base["hash"] as? String, hash.hasPrefix("sha256:") else {
            return "proposal.base 字段无效"
        }
        guard stateID == snapshot.stateID else { return "proposal 来自另一个 workspace state" }

        let rows = rawState["items"] as? [[String: Any]] ?? []
        let targetRow = rows.first(where: { ($0["id"] as? String) == objectID })
        if action != "propose_rule" && action != "ingest_video_data" && targetRow == nil {
            return "找不到 proposal 目标内容：\(objectID)"
        }

        // Concurrency policy:
        // - handoff.v1 strictly requires global revision+hash match UNLESS base.objectRevision is provided
        //   (preserving strict stale-proposal rejection expected by v1 contracts & test-native.sh).
        // - handoff.v2 uses entity/field-level optimistic concurrency (`base.objectRevision` or `base.touchedFields`)
        //   so parallel agents working on different episodes or disjoint fields never block each other.
        let currentObjectRevision = (targetRow?["objectRevision"] as? NSNumber)?.intValue ?? 0
        if let baseObjectRevision = base["objectRevision"] as? Int {
            if baseObjectRevision != currentObjectRevision {
                let touched = base["touchedFields"] as? [String] ?? []
                if touched.isEmpty || hasFieldConflict(objectID: objectID, sinceObjectRevision: baseObjectRevision,
                                                         currentObjectRevision: currentObjectRevision, touchedFields: touched) {
                    return "proposal 与对象最新修改冲突：当前 objectRevision=\(currentObjectRevision)，收到 \(baseObjectRevision)"
                }
            }
        } else if revision != snapshot.revision || hash != snapshot.hash {
            return "proposal 已过期：当前 revision=\(snapshot.revision)，收到 revision=\(revision)"
        }

        guard let ops = proposal["ops"] as? [[String: Any]], ops.count == 1 else {
            return "proposal 只允许包含一个操作项"
        }
        let op = ops[0]
        if action == "save_draft" {
            guard op["op"] as? String == "save_draft" else { return "proposal 只允许一个 save_draft 操作" }
            let allowedOp = Set(["op", "id", "itemId", "format", "text", "content", "by", "engine"])
            if op.keys.contains(where: { !allowedOp.contains($0) }) { return "save_draft 含有未知字段" }
            let target = (op["id"] as? String) ?? (op["itemId"] as? String) ?? ""
            guard target == objectID else { return "proposal 目标与 base.objectId 不一致" }
            let format = op["format"] as? String ?? "article"
            guard format == "article" || format == "script" else { return "proposal format 无效" }
            let text = (op["text"] as? String) ?? (op["content"] as? String) ?? ""
            guard !text.isEmpty, text.count <= 200000 else { return "proposal 草稿为空或超过 200000 字" }
        }

        return "proposal 可预演，未写入正式状态"
    }

    func hasFieldConflict(objectID: String, sinceObjectRevision: Int, currentObjectRevision: Int, touchedFields: [String]) -> Bool {
        let mutations = rawState["agentMutations"] as? [[String: Any]] ?? []
        let recent = mutations.filter { ($0["objectId"] as? String) == objectID && (($0["afterObjectRevision"] as? NSNumber)?.intValue ?? 0) > sinceObjectRevision }
        if recent.isEmpty { return true }
        // Every revision since the proposal's base has to be an Agent change we know the fields of. One that isn't —
        // a hand edit, an import, an undo — could have touched anything, so it counts as a conflict: otherwise a stale
        // script proposal, accepted after a packaging one, overwrote the body someone had edited in between.
        let explained = Set(recent.compactMap { ($0["afterObjectRevision"] as? NSNumber)?.intValue })
        if currentObjectRevision > sinceObjectRevision,
           !((sinceObjectRevision + 1)...currentObjectRevision).allSatisfy(explained.contains) { return true }
        for mutation in recent {
            let changed = Set(mutation["touchedFields"] as? [String] ?? [])
            if !changed.isDisjoint(with: touchedFields) { return true }
        }
        return false
    }

    static let proposalChangedMessage = "这条提议在你查看之后被改过了，请重新看一遍再批准"

    /// `shown`: the proposal as the person saw it. A file rewritten since is not applied in its place.
    func acceptProposal(at url: URL, shown: [String: Any]? = nil) -> String {
        do {
            let proposal = try readObject(from: url)
            if let shown, !NSDictionary(dictionary: proposal).isEqual(to: shown) {
                return Self.proposalChangedMessage
            }
            guard let key = proposal["idempotencyKey"] as? String, !key.isEmpty else { return "proposal 缺少幂等键" }
            var meta = rawState["coreMeta"] as? [String: Any] ?? [:]
            var accepted = meta["acceptedIdempotencyKeys"] as? [String] ?? []
            if accepted.contains(key) {
                try appendReceipt(["kind": "receipt", "status": "duplicate", "proposalId": proposal["id"] as? String ?? "", "idempotencyKey": key, "revision": snapshot.revision])
                return "proposal 已处理过：\(key)"
            }
            let validation = validateProposalObject(proposal)
            guard validation.hasPrefix("proposal 可预演") else { return validation }

            let action = proposal["action"] as? String ?? "save_draft"
            let base = proposal["base"] as? [String: Any] ?? [:]
            let objectID = base["objectId"] as? String ?? ""
            let ops = proposal["ops"] as? [[String: Any]] ?? []
            guard let operation = ops.first else { return "proposal 缺少 ops" }
            let now = ISO8601DateFormatter().string(from: Date())
            var rows = rawState["items"] as? [[String: Any]] ?? []
            let rowIndex = rows.firstIndex(where: { ($0["id"] as? String) == objectID })
            let beforeItem: [String: Any]? = rowIndex.map { rows[$0] }
            let beforeReleases = releaseRows(episodeID: objectID)
            var touchedFields: [String] = []

            switch action {
            case "save_draft":
                guard let index = rowIndex, let text = (operation["text"] as? String) ?? (operation["content"] as? String) else { return "proposal 字段不完整" }
                var drafts = rows[index]["drafts"] as? [String: Any] ?? [:]
                let format = operation["format"] as? String == "script" ? "script" : "article"
                drafts[format] = ["text": String(text.prefix(200000)), "by": "ai", "engine": operation["engine"] as? String ?? "agent", "at": now, "aiText": text]
                rows[index]["drafts"] = drafts
                if format == "script" || (rows[index]["body"] as? String ?? "").isEmpty {
                    rows[index]["body"] = String(text.prefix(200000))
                    touchedFields.append("body")
                }
                touchedFields.append("drafts.\(format)")
                if let status = rows[index]["status"] as? String, status == "idea" || status == "outline" { rows[index]["status"] = "draft" }
                rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                rawState["items"] = rows
                let draftID = "draft:\(UUID().uuidString.lowercased())"
                var versions = rawState["draftVersions"] as? [[String: Any]] ?? []
                versions.append(["id": draftID, "episodeId": objectID, "format": format, "text": String(text.prefix(200000)), "actor": "ai", "generationRunId": NSNull(), "createdAt": now, "sourceRef": "proposal:\(proposal["id"] as? String ?? "unknown")"])
                rawState["draftVersions"] = versions

            case "propose_packaging":
                guard let index = rowIndex else { return "找不到目标内容" }
                var existing = rows[index]["packagingOptions"] as? [[String: Any]] ?? []
                let option = PackagingOption(
                    label: operation["label"] as? String ?? "Agent 方案",
                    title: operation["title"] as? String ?? "",
                    coverText: operation["coverText"] as? String ?? "",
                    hookText: operation["hookText"] as? String ?? "",
                    platformRatio: operation["platformRatio"] as? String ?? "3:4",
                    isSelected: existing.isEmpty
                )
                existing.append(option.toDict())
                rows[index]["packagingOptions"] = existing
                rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                touchedFields = ["packagingOptions"]
                rawState["items"] = rows

            case "propose_storyboard":
                guard let index = rowIndex, let rawShots = operation["shots"] as? [[String: Any]] else { return "storyboard 缺少 shots" }
                let shots = rawShots.enumerated().map { StoryboardShot(raw: $1, fallbackIndex: $0 + 1).toDict() }
                guard ThreeWayMerge.hasUniqueIDs(shots) else { return "storyboard 里有重复的镜头 id，没有采纳" }
                rows[index]["storyboardShots"] = shots
                rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                touchedFields = ["storyboardShots"]
                rawState["items"] = rows

            case "propose_schedule":
                guard let index = rowIndex else { return "找不到目标内容" }
                if let platform = operation["platform"] as? String, !platform.isEmpty {
                    rows[index]["platform"] = platform
                    touchedFields.append("platform")
                }
                if let scheduledAt = operation["scheduledAt"] as? String, ISO8601DateFormatter().date(from: scheduledAt) != nil {
                    rows[index]["scheduledAt"] = scheduledAt
                    touchedFields.append("scheduledAt")
                }
                rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                rawState["items"] = rows
                syncRelease(for: ContentItem(raw: rows[index]))

            case "propose_platform_variant":
                guard let platform = operation["platform"] as? String, PlatformSpecRegistry.supportedPlatforms.contains(platform) else { return "platform 无效" }
                let vTitle = operation["title"] as? String ?? ""
                let vBody = operation["body"] as? String ?? ""
                let vTags = operation["tags"] as? [String] ?? []
                _ = upsertPlatformVariant(itemID: objectID, platform: platform, title: vTitle, body: vBody, tags: vTags)
                touchedFields = ["platformVariant:\(platform)"]

            case "append_qa_report":
                guard var records = rawState["contentRecords"] as? [[String: Any]],
                      let recIndex = records.firstIndex(where: { ($0["id"] as? String) == objectID }) else { return "找不到对应内容索引" }
                let passed = operation["passed"] as? Bool ?? false
                var checkpoints = records[recIndex]["checkpoints"] as? [String: Any] ?? [:]
                checkpoints["qa"] = passed ? "passed" : "changes_requested"
                records[recIndex]["checkpoints"] = checkpoints
                records[recIndex]["updatedAt"] = now
                rawState["contentRecords"] = records
                var reports = rawState["qaReports"] as? [[String: Any]] ?? []
                reports.append(["id": "qa:\(UUID().uuidString.lowercased())", "contentId": objectID, "passed": passed, "checks": operation["checks"] ?? [], "actor": proposal["actor"] ?? [:], "createdAt": now])
                rawState["qaReports"] = reports
                touchedFields = ["qa"]

            case "propose_metrics":
                guard let platform = operation["platform"] as? String, !platform.isEmpty else { return "metrics 缺少 platform" }
                var opObj = operation
                if opObj["sourceRef"] == nil {
                    opObj["sourceRef"] = "proposal:\(proposal["id"] as? String ?? "")"
                }
                var record = VideoDataBundleJSONAdapter.decodeRecord(opObj, defaultPlatform: platform, fallbackSourceRef: "proposal:\(proposal["id"] as? String ?? "")")
                if record.match.episodeId == nil && !objectID.isEmpty {
                    record.match.episodeId = objectID
                }
                record.sourceKind = "agent-proposal"
                let report = applyVideoDataRecords([record], sourceName: "proposal:\(proposal["id"] as? String ?? "")", persistImmediately: false)
                if !report.errors.isEmpty && report.snapshotsAdded == 0 && report.releasesBound == 0 {
                    return report.errors.joined(separator: "；")
                }
                touchedFields = ["metrics", "releases", "comments", "hypotheses"]

            case "ingest_video_data":
                let defaultPlatform = operation["platform"] as? String
                let proposalID = proposal["id"] as? String ?? ""
                let rawList = (operation["records"] as? [[String: Any]]) ?? [operation]
                let records = rawList.enumerated().map { idx, rawRec -> IngestVideoRecord in
                    var rec = VideoDataBundleJSONAdapter.decodeRecord(rawRec, defaultPlatform: defaultPlatform, fallbackSourceRef: "proposal:\(proposalID)#\(idx + 1)")
                    if rec.match.episodeId == nil && rawList.count == 1 && rowIndex != nil {
                        rec.match.episodeId = objectID
                    }
                    rec.sourceKind = "agent-proposal"
                    return rec
                }
                let report = applyVideoDataRecords(records, sourceName: "proposal:\(proposalID)", persistImmediately: false)
                if !report.errors.isEmpty && report.matchedCount == 0 && report.snapshotsAdded == 0 && report.releasesBound == 0 {
                    return report.errors.joined(separator: "；")
                }
                touchedFields = ["metrics", "releases", "comments", "hypotheses"]

            case "propose_rule":
                var skills = rawState["skills"] as? [[String: Any]] ?? []
                skills.append([
                    "id": "skill:\(UUID().uuidString.lowercased())",
                    "name": operation["name"] as? String ?? "Agent 建议规则",
                    "rule": operation["rule"] as? String ?? "",
                    "evidence": operation["evidence"] as? String ?? "",
                    "source": "agent-proposal",
                    "enabled": true,
                    "createdAt": now,
                ])
                rawState["skills"] = skills
                touchedFields = ["skills"]

            default:
                return "不支持的 proposal action：\(action)"
            }

            let afterItem: [String: Any]? = rowIndex.flatMap { idx in
                let latestRows = rawState["items"] as? [[String: Any]] ?? []
                return idx < latestRows.count ? latestRows[idx] : nil
            }
            if let beforeItem, let afterItem {
                var mutations = rawState["agentMutations"] as? [[String: Any]] ?? []
                mutations.append([
                    "id": "mut:\(UUID().uuidString.lowercased())",
                    "proposalId": proposal["id"] as? String ?? "",
                    "action": action,
                    "actor": proposal["actor"] ?? NSNull(),
                    "objectId": objectID,
                    "afterObjectRevision": afterItem["objectRevision"] ?? 0,
                    "touchedFields": touchedFields,
                    "beforeItem": beforeItem,
                    "afterItem": afterItem,
                    // 排期 also writes the work's releases; undo has to put those back too.
                    "beforeReleases": beforeReleases,
                    "afterReleases": releaseRows(episodeID: objectID),
                    "acceptedAt": now,
                    "reverted": false,
                ])
                rawState["agentMutations"] = Array(mutations.suffix(100))
            }

            var proposals = rawState["proposals"] as? [[String: Any]] ?? []
            proposals.append(["id": proposal["id"] as? String ?? "", "action": action, "status": "accepted", "actor": proposal["actor"] ?? NSNull(), "idempotencyKey": key, "acceptedAt": now, "target": objectID])
            rawState["proposals"] = proposals
            accepted.append(key)
            meta["acceptedIdempotencyKeys"] = Array(accepted.suffix(200))
            rawState["coreMeta"] = meta

            let receipt: [String: Any] = [
                "id": "receipt:\(UUID().uuidString.lowercased())",
                "kind": "receipt",
                "status": "accepted",
                "action": action,
                "proposalId": proposal["id"] as? String ?? "",
                "idempotencyKey": key,
                "revision": snapshot.revision + 1,
                "target": objectID,
                "capturedAt": now,
            ]
            try persist(reason: "accept_proposal", receipt: receipt)

            if url.deletingLastPathComponent().standardizedFileURL == inboxDirectory.standardizedFileURL {
                try? fileManager.createDirectory(at: archiveDirectory, withIntermediateDirectories: true)
                securePermissions(archiveDirectory, directory: true)
                let archivedURL = archiveDirectory.appendingPathComponent(url.lastPathComponent)
                try? fileManager.removeItem(at: archivedURL)
                try? fileManager.moveItem(at: url, to: archivedURL)
            }

            rebuildItems()
            if !objectID.isEmpty && items.contains(where: { $0.id == objectID }) { selectedID = objectID }
            statusMessage = "proposal 已批准并保存"
            errorMessage = nil
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "批准 proposal 失败：\(error.localizedDescription)"
        }
    }

    func rejectProposal(at url: URL, reason: String) -> String {
        do {
            let proposal = try readObject(from: url)
            let proposalID = proposal["id"] as? String ?? url.deletingPathExtension().lastPathComponent
            let key = proposal["idempotencyKey"] as? String ?? ""
            let base = proposal["base"] as? [String: Any] ?? [:]
            let objectID = base["objectId"] as? String ?? ""
            let now = ISO8601DateFormatter().string(from: Date())

            try fileManager.createDirectory(at: outboxDirectory, withIntermediateDirectories: true)
            securePermissions(outboxDirectory, directory: true)
            let feedback: [String: Any] = [
                "protocol": "media-workbench/handoff",
                "schemaVersion": "handoff.v2",
                "kind": "feedback",
                "status": "rejected",
                "proposalId": proposalID,
                "idempotencyKey": key,
                "objectId": objectID,
                "reason": reason,
                "currentRevision": snapshot.revision,
                "currentHash": snapshot.hash,
                "capturedAt": now,
            ]
            let feedbackURL = outboxDirectory.appendingPathComponent("\(safeFilename(proposalID)).feedback.json")
            let feedbackData = try JSONSerialization.data(withJSONObject: feedback, options: [.prettyPrinted, .sortedKeys])
            try feedbackData.write(to: feedbackURL, options: .atomic)
            securePermissions(feedbackURL, directory: false)

            if url.deletingLastPathComponent().standardizedFileURL == inboxDirectory.standardizedFileURL {
                try? fileManager.createDirectory(at: rejectedDirectory, withIntermediateDirectories: true)
                securePermissions(rejectedDirectory, directory: true)
                let rejectedURL = rejectedDirectory.appendingPathComponent(url.lastPathComponent)
                try? fileManager.removeItem(at: rejectedURL)
                try? fileManager.moveItem(at: url, to: rejectedURL)
            }

            try appendReceipt(["id": "receipt:\(UUID().uuidString.lowercased())", "kind": "receipt", "status": "rejected", "proposalId": proposalID, "idempotencyKey": key, "reason": reason, "target": objectID, "capturedAt": now])
            statusMessage = "已退回提案并写入反馈：\(feedbackURL.lastPathComponent)"
            notify()
            return statusMessage
        } catch {
            return "退回提案失败：\(error.localizedDescription)"
        }
    }

    func exportHandoffText(target: String, itemID: String? = nil) -> String {
        if target == "ingest-template" {
            return exportIngestTemplateJSON(itemID: itemID)
        }
        if target == "widget-summary" {
            return exportWidgetSummaryJSON()
        }
        if target == "cohort-review" {
            return exportCohortReviewJSON(itemID: itemID)
        }
        if target == "accounts" {
            return exportAccountsJSON()
        }
        if target == "account-works" {
            return exportAccountWorksJSON()
        }
        let item = itemID.flatMap { wanted in items.first(where: { $0.id == wanted }) } ?? selectedItem
        guard let item else { return "" }
        if target == "obsidian" { return obsidianMarkdown(for: item) }
        if target == "notion" {
            let object = notionProjection(for: item)
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return "" }
            return String(data: data, encoding: .utf8) ?? ""
        }
        let itemObject: [String: Any] = [
            "id": item.id, "title": item.title, "body": item.body, "kind": item.kind,
            "status": item.status, "tags": item.tags, "platform": item.platform ?? NSNull(),
            "scheduledAt": item.scheduledAt ?? NSNull(), "createdAt": item.createdAt ?? NSNull(),
            "objectRevision": item.objectRevision, "audienceMyth": item.audienceMyth, "coreHook": item.coreHook,
            "sourceRef": "core:episode:\(item.id)",
        ]
        let manifest: [String: Any] = [
            "protocol": "media-workbench/handoff", "schemaVersion": "handoff.v1", "kind": "manifest",
            "id": "manifest:\(UUID().uuidString.lowercased())", "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "from": ["system": "media-workbench-native", "actor": ["kind": "human", "id": NSUserName()]],
            "base": ["stateId": snapshot.stateID, "revision": snapshot.revision, "hash": snapshot.hash, "objectRevision": item.objectRevision],
            "target": target, "scope": ["kind": "episode", "id": item.id],
            "items": [itemObject], "completeness": "complete", "gaps": [],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func exportHandoff(target: String) {
        guard let item = selectedItem else {
            errorMessage = "先选择一条内容"
            notify()
            return
        }
        do {
            let exportRoot = appRoot.appendingPathComponent("exports", isDirectory: true)
            try fileManager.createDirectory(at: exportRoot, withIntermediateDirectories: true)
            let safeID = safeFilename(item.id)
            let file: URL
            let data: Data
            if target == "obsidian" {
                file = exportRoot.appendingPathComponent("handoff-\(safeID).md")
                data = Data(obsidianMarkdown(for: item).utf8)
            } else {
                file = exportRoot.appendingPathComponent("handoff-\(safeID)-\(safeFilename(target)).json")
                data = try JSONSerialization.data(withJSONObject: notionProjection(for: item), options: [.prettyPrinted, .sortedKeys])
            }
            try data.write(to: file, options: .atomic)
            securePermissions(exportRoot, directory: true)
            securePermissions(file, directory: false)
            let written = try Data(contentsOf: file)
            if target != "obsidian" { _ = try JSONSerialization.jsonObject(with: written) }
            try appendReceipt(["id": "receipt:\(UUID().uuidString.lowercased())", "kind": "projection-receipt", "status": "staged", "target": target, "path": file.lastPathComponent, "stateHash": snapshot.hash, "at": ISO8601DateFormatter().string(from: Date())])
            statusMessage = "已导出并验证：\(file.lastPathComponent)"
            notify()
        } catch {
            errorMessage = "导出失败：\(error.localizedDescription)"
            notify()
        }
    }

}
