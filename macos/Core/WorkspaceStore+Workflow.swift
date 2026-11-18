import Foundation

extension WorkspaceStore {
    // MARK: - Packaging, Storyboard, Timecoded Review, Variants, Hypotheses, Comments

    @discardableResult
    func addPackagingOption(itemID: String, label: String, title: String, coverText: String, hookText: String, ratio: String) -> Bool {
        guard var item = items.first(where: { $0.id == itemID }) else { return false }
        for index in item.packagingOptions.indices {
            item.packagingOptions[index].isSelected = false
        }
        item.packagingOptions.append(PackagingOption(label: label, title: title, coverText: coverText, hookText: hookText, platformRatio: ratio, isSelected: true))
        return update(item: item)
    }

    func selectPackagingOption(itemID: String, optionID: String) {
        guard var item = items.first(where: { $0.id == itemID }) else { return }
        for index in item.packagingOptions.indices {
            item.packagingOptions[index].isSelected = (item.packagingOptions[index].id == optionID)
        }
        update(item: item)
    }

    func generateStoryboardFromScript(itemID: String) {
        guard var item = items.first(where: { $0.id == itemID }) else { return }
        let lines = item.body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") }
        let chunks = lines.isEmpty ? [item.title.isEmpty ? "开场定调" : item.title] : lines
        let wps = Double(item.wordsPerMinute) / 60.0
        item.storyboardShots = chunks.prefix(16).enumerated().map { idx, sentence in
            let charCount = sentence.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
            let sec = max(2, Int(ceil(Double(charCount) / max(1.0, wps))))
            let shotType = idx == 0 ? "特写/强动作" : (idx % 3 == 0 ? "图解/演示" : "中景口播")
            return StoryboardShot(index: idx + 1, shotType: shotType, visual: idx == 0 ? "0-2秒首帧立刻动起来，呈现核心对比" : "围绕本句台词展示关键画面或数据", voice: sentence, seconds: sec, assetHint: idx == 0 ? "封面/首帧" : "")
        }
        update(item: item)
        statusMessage = "已从脚本生成 \(item.storyboardShots.count) 条分镜"
        notify()
    }

    @discardableResult
    func addStoryboardShot(itemID: String, shotType: String, visual: String, voice: String, seconds: Int, assetHint: String) -> Bool {
        guard var item = items.first(where: { $0.id == itemID }) else { return false }
        item.storyboardShots.append(StoryboardShot(index: item.storyboardShots.count + 1, shotType: shotType, visual: visual, voice: voice, seconds: seconds, assetHint: assetHint))
        return update(item: item)
    }

    func removeStoryboardShot(itemID: String, shotID: String) {
        guard var item = items.first(where: { $0.id == itemID }) else { return }
        item.storyboardShots.removeAll { $0.id == shotID }
        for idx in item.storyboardShots.indices { item.storyboardShots[idx].index = idx + 1 }
        update(item: item)
    }

    @discardableResult
    func addReviewNote(itemID: String, timecodeSeconds: Double, category: String, note: String, assetPath: String? = nil) -> Bool {
        guard var item = items.first(where: { $0.id == itemID }), !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        item.reviewNotes.append(TimecodedReviewNote(timecodeSeconds: timecodeSeconds, category: category, note: note.trimmingCharacters(in: .whitespacesAndNewlines), resolved: false, assetPath: assetPath))
        item.reviewNotes.sort { $0.timecodeSeconds < $1.timecodeSeconds }
        guard update(item: item) else { return false }
        statusMessage = "已添加审片批注"
        notify()
        return true
    }

    func toggleReviewNoteResolved(itemID: String, noteID: String) {
        guard var item = items.first(where: { $0.id == itemID }),
              let idx = item.reviewNotes.firstIndex(where: { $0.id == noteID }) else { return }
        item.reviewNotes[idx].resolved.toggle()
        update(item: item)
    }

    func addHypothesis(itemID: String, variable: String, prediction: String) {
        guard var item = items.first(where: { $0.id == itemID }) else { return }
        item.hypotheses.append(HypothesisEntry(variable: variable, prediction: prediction))
        update(item: item)
    }

    func updateHypothesisOutcome(itemID: String, hypothesisID: String, outcome: String, verdict: String) {
        guard var item = items.first(where: { $0.id == itemID }),
              let idx = item.hypotheses.firstIndex(where: { $0.id == hypothesisID }) else { return }
        item.hypotheses[idx].outcome = outcome
        item.hypotheses[idx].verdict = verdict
        update(item: item)
    }

    // MARK: - Comment Mining -> New Inspiration

    func analyzeComments(rawText: String, sourceItemID: String?) -> [CommentInsight] {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var insights: [CommentInsight] = []
        for line in lines.prefix(100) {
            let lower = line.lowercased()
            let category: String
            if line.contains("？") || line.contains("?") || line.contains("我以为") || line.contains("是不是") || line.contains("为什么") || line.contains("没听懂") {
                category = "myth"
            } else if line.contains("不对") || line.contains("太长") || line.contains("太水") || line.contains("听不清") || lower.contains("bug") {
                category = "critique"
            } else if line.contains("讲透") || line.contains("干货") || line.contains("收藏") || line.contains("学到") {
                category = "praise"
            } else {
                category = "question"
            }
            insights.append(CommentInsight(category: category, text: String(line.prefix(240))))
        }
        var stored = rawState["commentInsights"] as? [[String: Any]] ?? []
        let now = ISO8601DateFormatter().string(from: Date())
        for insight in insights {
            var dict = insight.toDict()
            dict["sourceEpisodeId"] = sourceItemID ?? NSNull()
            dict["capturedAt"] = now
            stored.append(dict)
        }
        rawState["commentInsights"] = Array(stored.suffix(200))
        try? persist(reason: "analyze_comments")
        statusMessage = "已提炼 \(insights.count) 条评论线索"
        notify()
        return insights
    }

    func convertCommentInsightToIdea(insightID: String, text: String, sourceItemID: String?) -> String {
        let title = String(text.prefix(28))
        let hook = "有观众在评论里提到：「\(text)」"
        createItem(title: "选题线索：\(title)", body: "源自评论反馈：\n\(text)\n\n需要解答的核心问题：\n1. 观众为什么会这样想？\n2. 背后的真实机制和一手证据是什么？", kind: "quote", audienceMyth: text, coreHook: hook, sourceURL: nil, tags: ["评论选题"])
        if let newID = selectedID {
            var stored = rawState["commentInsights"] as? [[String: Any]] ?? []
            if let idx = stored.firstIndex(where: { ($0["id"] as? String) == insightID }) {
                stored[idx]["convertedItemID"] = newID
                rawState["commentInsights"] = stored
                try? persist(reason: "link_comment_idea")
            }
            if let sourceItemID {
                statusMessage = "已从 \(sourceItemID) 的评论转化为新灵感：\(title)"
            }
            return newID
        }
        return ""
    }

    func commentInsights(for episodeID: String?) -> [CommentInsight] {
        let rows = rawState["commentInsights"] as? [[String: Any]] ?? []
        return rows.filter { episodeID == nil || ($0["sourceEpisodeId"] as? String) == episodeID }.reversed().map(CommentInsight.init(raw:))
    }

    // MARK: - Platform Variants & Spec Checks

    func platformVariantData(for itemID: String, platform: String) -> (title: String, body: String, tags: [String]) {
        let variants = rawState["platformVariants"] as? [[String: Any]] ?? []
        if let match = variants.last(where: { ($0["contentId"] as? String) == itemID && ($0["platform"] as? String) == platform }) {
            let item = items.first(where: { $0.id == itemID })
            return (
                match["variantTitle"] as? String ?? item?.title ?? "",
                match["variantBody"] as? String ?? item?.body ?? "",
                match["variantTags"] as? [String] ?? item?.tags ?? []
            )
        }
        let item = items.first(where: { $0.id == itemID })
        return (item?.title ?? "", item?.body ?? "", item?.tags ?? [])
    }

    func upsertPlatformVariant(itemID: String, platform: String, title: String, body: String, tags: [String]) -> String {
        guard PlatformSpecRegistry.supportedPlatforms.contains(platform) else { return "平台不在支持列表：\(platform)" }
        guard let item = items.first(where: { $0.id == itemID }) else { return "找不到内容：\(itemID)" }
        let now = ISO8601DateFormatter().string(from: Date())
        let variantID = "variant:\(itemID):\(platform)"
        var variants = rawState["platformVariants"] as? [[String: Any]] ?? []
        let payload: [String: Any] = [
            "id": variantID,
            "contentId": itemID,
            "platform": platform,
            "variantTitle": title,
            "variantBody": body,
            "variantTags": tags,
            "state": "adapted",
            "updatedAt": now,
            "sourceRef": "native:variant:\(itemID):\(platform)",
        ]
        if let idx = variants.firstIndex(where: { ($0["contentId"] as? String) == itemID && ($0["platform"] as? String) == platform }) {
            var merged = variants[idx]
            for (k, v) in payload { merged[k] = v }
            variants[idx] = merged
        } else {
            variants.append(payload)
        }
        rawState["platformVariants"] = variants
        var releases = rawState["releases"] as? [[String: Any]] ?? []
        let releaseID = "release:\(itemID):\(platform)"
        if let rIdx = releases.firstIndex(where: { ($0["id"] as? String) == releaseID }) {
            releases[rIdx]["variantTitle"] = title
            releases[rIdx]["variantBody"] = body
            releases[rIdx]["variantTags"] = tags
        } else {
            let releaseScheduledAt = (item.platform == platform ? item.scheduledAt : nil)
            releases.append([
                "id": releaseID, "episodeId": itemID, "accountId": NSNull(),
                "platform": platform, "status": releaseScheduledAt == nil ? "ready" : "scheduled", "scheduledAt": releaseScheduledAt ?? NSNull(),
                "timezone": TimeZone.current.identifier, "publishedAt": NSNull(),
                "variantTitle": title, "variantBody": body, "variantTags": tags,
                "sourceRef": "native:variant:\(itemID):\(platform)", "observedAt": now, "capturedAt": now,
            ])
        }
        rawState["releases"] = releases
        do {
            try persist(reason: "upsert_platform_variant")
            rebuildItems()
            statusMessage = "已保存 \(platform) 平台变体"
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "保存平台变体失败：\(error.localizedDescription)"
        }
    }

    func validatePlatformSpec(itemID: String, platform: String) -> PlatformSpecCheck {
        let item = items.first(where: { $0.id == itemID })
        let variant = platformVariantData(for: itemID, platform: platform)
        let hasCover = !(item?.coverImagePath ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasVisual = hasCover || !(item?.packagingOptions.isEmpty ?? true) || (item?.assetCount ?? 0) > 0 || !linkedAssets(for: itemID).isEmpty
        let unresolvedNotes = item?.reviewNotes.filter { !$0.resolved }.count ?? 0
        let extraBlockers = stagingGateBlockers(for: itemID, verifyAssetDigests: false)
        return PlatformSpecRegistry.validate(
            platform: platform,
            title: variant.title,
            body: variant.body,
            tags: variant.tags,
            hasCoverOrVisual: hasVisual,
            unresolvedReviewNotes: unresolvedNotes,
            extraBlockers: extraBlockers
        )
    }

    // MARK: - Stage Release (Atomic with Receipt)

    func stageRelease(itemID: String, platform: String) -> String {
        guard PlatformSpecRegistry.supportedPlatforms.contains(platform) else { return "平台不在支持列表：\(platform)" }
        guard let item = items.first(where: { $0.id == itemID }) else { return "找不到内容：\(itemID)" }
        let specCheck = validatePlatformSpec(itemID: itemID, platform: platform)
        if let firstBlocker = specCheck.blockers.first {
            errorMessage = firstBlocker
            notify()
            return firstBlocker
        }
        let digestBlockers = stagingGateBlockers(for: itemID, verifyAssetDigests: true)
        if let firstDigestBlocker = digestBlockers.first {
            errorMessage = firstDigestBlocker
            notify()
            return firstDigestBlocker
        }

        let contentRecord = (rawState["contentRecords"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == itemID })
        var assetManifest: [[String: Any]] = []
        let variant = platformVariantData(for: itemID, platform: platform)
        var inputHash = hashText("\(itemID):\(platform):\(variant.title):\(variant.body)")
        var draftVersionID: Any = NSNull()
        var platformVariantID = "variant:\(itemID):\(platform):\(inputHash.prefix(12))"
        var idempotencyKey = "staging:\(platformVariantID):\(inputHash)"

        if let contentRecord {
            let checkpoints = contentRecord["checkpoints"] as? [String: Any] ?? [:]
            guard (checkpoints["qa"] as? String) == "passed", (checkpoints["review"] as? String) == "passed" else {
                return "当前内容尚未通过 QA 和人工审阅，不能生成 staging"
            }
            let unresolved = (contentRecord["unresolvedCount"] as? NSNumber)?.intValue ?? 0
            let scanErrors = contentRecord["scanErrors"] as? [String] ?? []
            guard unresolved == 0, scanErrors.isEmpty else { return "当前内容仍有原始文件关系缺口，不能生成 staging" }
            let mappings = contentRecord["mappings"] as? [[String: Any]] ?? []
            guard mappings.allSatisfy({ ($0["decision"] as? String) == ImportDecision.accepted.rawValue }) else { return "当前内容有隔离或跳过文件，不能生成 staging" }
            let assetIDs = contentRecord["assetIds"] as? [String] ?? []
            let assets = (rawState["assets"] as? [[String: Any]] ?? []).filter { assetIDs.contains($0["id"] as? String ?? "") }
            for asset in assets {
                guard let sourcePath = asset["sourcePath"] as? String, fileManager.fileExists(atPath: sourcePath) else {
                    return "原始素材缺失，不能生成 staging：\(asset["relativePath"] as? String ?? "未知文件")"
                }
                guard let expected = asset["sha256"] as? String, let actual = try? fileDigest(at: URL(fileURLWithPath: sourcePath)), expected == actual else {
                    return "原始素材已变化，不能生成 staging：\(asset["relativePath"] as? String ?? "未知文件")"
                }
            }
            assetManifest = assets.map { ["assetId": $0["id"] ?? NSNull(), "sourceRef": $0["sourceRef"] ?? NSNull(), "relativePath": $0["relativePath"] ?? NSNull(), "sha256": $0["sha256"] ?? NSNull(), "bytes": $0["bytes"] ?? 0, "role": $0["role"] ?? "other"] }
            let sourceHash = contentRecord["sourceHash"] as? String ?? ""
            draftVersionID = contentRecord["draftVersionId"] ?? NSNull()
            inputHash = hashText([sourceHash, platform, assetManifest.compactMap { $0["sha256"] as? String }.sorted().joined(separator: "\\n")].joined(separator: "\\n"))
            platformVariantID = "variant:\(itemID):\(platform):\(inputHash.prefix(12))"
            idempotencyKey = "staging:\(platformVariantID):\(inputHash)"
        }

        if let prior = existingReceipt(idempotencyKey: idempotencyKey) {
            try? appendReceipt(["kind": "publication-receipt", "status": "duplicate", "result": "staged", "contentId": contentRecord?["id"] ?? NSNull(), "idempotencyKey": idempotencyKey, "platform": platform, "releaseId": "release:\(itemID):\(platform)", "priorRevision": prior["revision"] ?? NSNull(), "remoteWrite": false, "capturedAt": ISO8601DateFormatter().string(from: Date())])
            return "已存在相同输入的 staging，返回 duplicate"
        }

        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let itemIndex = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) else { return "找不到内容：\(itemID)" }
        if ((rows[itemIndex]["platform"] as? String) ?? "").isEmpty {
            rows[itemIndex]["platform"] = platform
        }
        rawState["items"] = rows

        let now = ISO8601DateFormatter().string(from: Date())
        var releases = rawState["releases"] as? [[String: Any]] ?? []
        let releaseID = "release:\(itemID):\(platform)"
        if !releases.contains(where: { ($0["id"] as? String) == releaseID }) {
            releases.append([
                "id": releaseID, "episodeId": itemID, "accountId": NSNull(),
                "platform": platform, "status": "ready", "scheduledAt": NSNull(),
                "timezone": TimeZone.current.identifier, "publishedAt": NSNull(),
                "sourceRef": "native:stage:\(itemID):\(platform)", "observedAt": now, "capturedAt": now,
            ])
        }
        guard let releaseIndex = releases.firstIndex(where: { ($0["id"] as? String) == releaseID }) else { return "无法建立发布记录" }
        var stagedItem = item
        stagedItem.platform = platform
        stagedItem.scheduledAt = releases[releaseIndex]["scheduledAt"] as? String
        releases[releaseIndex]["variantTitle"] = variant.title
        releases[releaseIndex]["variantBody"] = variant.body
        releases[releaseIndex]["variantTags"] = variant.tags

        let adapter = LocalPlatformAdapter(platformID: platform)
        let package = adapter.prepare(episode: stagedItem, release: releases[releaseIndex], base: snapshot)
        var payload = package.payload
        payload["draftVersionId"] = draftVersionID
        payload["platformVariantId"] = platformVariantID
        payload["idempotencyKey"] = idempotencyKey
        payload["inputHash"] = inputHash
        payload["inputs"] = assetManifest
        payload["reviewIds"] = contentRecord == nil ? [] : (rawState["reviews"] as? [[String: Any]] ?? []).filter { ($0["contentId"] as? String) == itemID && ($0["state"] as? String) == "passed" }.map { $0["id"] ?? NSNull() }

        var variants = rawState["platformVariants"] as? [[String: Any]] ?? []
        if contentRecord != nil {
            let variantEntry: [String: Any] = ["id": platformVariantID, "contentId": itemID, "draftVersionId": draftVersionID, "platform": platform, "variantTitle": variant.title, "variantBody": variant.body, "variantTags": variant.tags, "state": "staged", "inputHash": inputHash, "assetManifest": assetManifest, "createdAt": ISO8601DateFormatter().string(from: Date()), "sourceRef": "native:stage:\(itemID):\(platform)"]
            if let index = variants.firstIndex(where: { ($0["id"] as? String) == platformVariantID }) { variants[index] = variantEntry } else { variants.append(variantEntry) }
            rawState["platformVariants"] = variants
        }

        do {
            let directory = appRoot.appendingPathComponent("exports/releases", isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(safeFilename(package.filename))
            let unsignedData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            let packageHash = hashText(String(data: unsignedData, encoding: .utf8) ?? "")
            payload["packageHash"] = packageHash
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: file, options: .atomic)
            securePermissions(directory, directory: true)
            securePermissions(file, directory: false)

            let hasScheduledAt = !((releases[releaseIndex]["scheduledAt"] as? String) ?? "").isEmpty
            releases[releaseIndex]["status"] = contentRecord == nil ? (hasScheduledAt ? "scheduled" : "ready") : "staged"
            releases[releaseIndex]["stagedAt"] = ISO8601DateFormatter().string(from: Date())
            releases[releaseIndex]["stagingPath"] = file.lastPathComponent
            rawState["releases"] = releases
            if contentRecord != nil, var records = rawState["contentRecords"] as? [[String: Any]], let recordIndex = records.firstIndex(where: { ($0["id"] as? String) == itemID }) {
                var checkpoints = records[recordIndex]["checkpoints"] as? [String: Any] ?? [:]
                checkpoints["staging"] = "staged"
                records[recordIndex]["checkpoints"] = checkpoints
                records[recordIndex]["workflowState"] = "staged"
                records[recordIndex]["updatedAt"] = ISO8601DateFormatter().string(from: Date())
                rawState["contentRecords"] = records
            }

            let nextRevision = snapshot.revision + 1
            let receipt: [String: Any] = [
                "id": "receipt:\(UUID().uuidString.lowercased())",
                "kind": "publication-receipt",
                "status": "accepted",
                "result": "staged",
                "platform": platform,
                "releaseId": releaseID,
                "contentId": contentRecord?["id"] ?? NSNull(),
                "platformVariantId": platformVariantID,
                "draftVersionId": draftVersionID,
                "path": file.lastPathComponent,
                "packageHash": packageHash,
                "inputHash": inputHash,
                "idempotencyKey": idempotencyKey,
                "remoteWrite": false,
                "revision": nextRevision,
                "stateId": snapshot.stateID,
                "capturedAt": ISO8601DateFormatter().string(from: Date()),
            ]
            try persist(reason: "stage_release", receipt: receipt)
            rebuildItems()
            selectedID = itemID
            statusMessage = "已准备 \(platform) \(contentRecord == nil ? "草稿级 " : "")staging 包：exports/releases/\(file.lastPathComponent)"
            errorMessage = nil
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            let msg = "准备发布失败：\(error.localizedDescription)"
            errorMessage = msg
            notify()
            return msg
        }
    }


    // MARK: - Styles & Writing Rules

    func styleCards() -> [[String: Any]] {
        rawState["styles"] as? [[String: Any]] ?? []
    }

    func activeStyleID() -> String? {
        (rawState["coreMeta"] as? [String: Any])?["activeStyleId"] as? String
    }

    func activeStyleVoice() -> String {
        let styles = styleCards()
        let selected = activeStyleID().flatMap { sid in styles.first(where: { ($0["id"] as? String) == sid || ($0["name"] as? String) == sid }) } ?? styles.first
        guard let style = selected else { return "" }
        let opening = (style["opening"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (style["openingPreference"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let avoidList = (style["avoid"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
            ?? (style["forbiddenPhrases"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
        let parts: [String] = [
            (style["summary"] as? String).flatMap { $0.isEmpty ? nil : "整体：\($0)" },
            (style["tone"] as? String).flatMap { $0.isEmpty ? nil : "语气：\($0)" },
            (style["sentences"] as? String).flatMap { $0.isEmpty ? nil : "句式：\($0)" },
            opening.map { "开头：\($0)" },
            (style["structure"] as? String).flatMap { $0.isEmpty ? nil : "结构：\($0)" },
            avoidList.map { "绝不要：" + $0.joined(separator: "、") },
            (style["samples"] as? [String]).flatMap { $0.isEmpty ? nil : "样句：\n" + $0.joined(separator: "\n") },
        ].compactMap { $0 }
        return parts.joined(separator: "\n")
    }

    @discardableResult
    func saveStyleCard(name: String, summary: String, tone: String, opening: String, avoidCSV: String) -> Bool {
        var styles = styleCards()
        let avoid = avoidCSV
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let id = activeStyleID() ?? "style:\(UUID().uuidString.lowercased())"
        let card: [String: Any] = ["id": id, "name": name, "summary": summary, "tone": tone, "opening": opening, "avoid": avoid]
        if let idx = styles.firstIndex(where: { ($0["id"] as? String) == id }) {
            var merged = styles[idx]
            merged.removeValue(forKey: "openingPreference")
            merged.removeValue(forKey: "forbiddenPhrases")
            for (k, v) in card { merged[k] = v }
            styles[idx] = merged
        } else {
            styles.append(card)
        }
        rawState["styles"] = styles
        var meta = rawState["coreMeta"] as? [String: Any] ?? [:]
        meta["activeStyleId"] = id
        rawState["coreMeta"] = meta
        do {
            try persist(reason: "save_style_card")
            statusMessage = "已保存风格卡：\(name)"
            errorMessage = nil
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "保存失败：\(error.localizedDescription)"
        }
        notify()
        return errorMessage == nil
    }

    func writingRules() -> [[String: Any]] {
        rawState["skills"] as? [[String: Any]] ?? []
    }

    func activeRuleTexts() -> [String] {
        writingRules()
            .filter { ($0["enabled"] as? Bool ?? true) && !($0["rule"] as? String ?? "").isEmpty }
            .map { $0["rule"] as? String ?? "" }
    }

    func addWritingRule(name: String, rule: String, evidence: String = "") {
        var skills = writingRules()
        skills.append([
            "id": "skill:\(UUID().uuidString.lowercased())",
            "name": name.isEmpty ? "自定义规则" : name,
            "rule": rule,
            "evidence": evidence,
            "source": "manual",
            "enabled": true,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
        ])
        rawState["skills"] = skills
        try? persist(reason: "add_writing_rule")
        statusMessage = "已新增写作规则：\(name)"
        notify()
    }

    func toggleWritingRule(id: String) {
        var skills = writingRules()
        guard let idx = skills.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        let current = skills[idx]["enabled"] as? Bool ?? true
        skills[idx]["enabled"] = !current
        rawState["skills"] = skills
        try? persist(reason: "toggle_writing_rule")
        notify()
    }

}
