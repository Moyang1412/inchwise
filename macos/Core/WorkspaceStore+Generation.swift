import CryptoKit
import Foundation

extension WorkspaceStore {
    // MARK: - Generation (Style & Rule Injected)

    func generateLocalDraft() {
        guard let selectedID, var rows = rawState["items"] as? [[String: Any]], let index = rows.firstIndex(where: { ($0["id"] as? String) == selectedID }) else {
            errorMessage = "先选择一条内容"
            notify()
            return
        }
        let item = ContentItem(raw: rows[index])
        let request = GenerationRequest(
            episodeID: selectedID,
            title: item.title.isEmpty ? "未命名内容" : item.title,
            body: item.body,
            format: "script",
            audienceMyth: item.audienceMyth,
            coreHook: item.coreHook,
            styleVoice: activeStyleVoice(),
            activeRules: activeRuleTexts(),
            targetPlatform: item.platform,
            targetDurationSeconds: max(45, item.estimatedDurationSeconds)
        )
        let result: GenerationResult
        do {
            result = try generationProvider.generate(request)
        } catch {
            errorMessage = "生成 provider 失败：\(error.localizedDescription)"
            notify()
            return
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let runID = "generation:\(UUID().uuidString.lowercased())"
        let draftID = "draft:\(UUID().uuidString.lowercased())"
        let wroteBody = applyGeneratedScript(result: result, episodeID: selectedID, rowIndex: index, actor: "system", engine: result.provider, runID: runID, draftID: draftID, at: now, rows: &rows)

        var runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        runs.append(["id": runID, "episodeId": selectedID, "kind": "script", "status": "succeeded", "provider": result.provider, "model": result.model, "inputHash": result.inputHash, "promptHash": result.promptHash, "promptVersion": result.promptVersion, "startedAt": now, "finishedAt": now, "outputRefs": [draftID], "checkpoint": ["stage": "script", "progress": 1.0]])
        rawState["generationRuns"] = runs

        do {
            try persist(reason: "generate_local_draft")
            rebuildItems()
            statusMessage = wroteBody
                ? "已按风格与规则生成脚本并写入正文"
                : "当前已有正文未覆盖，生成结果已存入「版本 Diff」供对比采纳"
            errorMessage = nil
            notify()
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "生成草稿失败：\(error.localizedDescription)"
            notify()
        }
    }

    private func applyGeneratedScript(
        result: GenerationResult,
        episodeID: String,
        rowIndex: Int,
        actor: String,
        engine: String,
        runID: String,
        draftID: String,
        at now: String,
        rows: inout [[String: Any]]
    ) -> Bool {
        let existingBody = rows[rowIndex]["body"] as? String ?? ""
        let bodyWasEmpty = existingBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var drafts = rows[rowIndex]["drafts"] as? [String: Any] ?? [:]
        drafts["script"] = ["text": bodyWasEmpty ? result.text : existingBody, "aiText": result.text, "by": actor, "engine": engine, "at": now]
        rows[rowIndex]["drafts"] = drafts

        var versions = rawState["draftVersions"] as? [[String: Any]] ?? []
        if bodyWasEmpty {
            rows[rowIndex]["body"] = result.text
            var episodes = rawState["episodes"] as? [[String: Any]] ?? []
            if let epIdx = episodes.firstIndex(where: { ($0["id"] as? String) == episodeID }) {
                episodes[epIdx]["body"] = result.text
                episodes[epIdx]["updatedAt"] = now
                rawState["episodes"] = episodes
            }
        } else {
            let lastVersionText = versions.last(where: { ($0["episodeId"] as? String) == episodeID })?["text"] as? String
            if lastVersionText != existingBody {
                versions.append([
                    "id": "draft:\(UUID().uuidString.lowercased())",
                    "episodeId": episodeID,
                    "format": "script",
                    "text": existingBody,
                    "actor": "user",
                    "generationRunId": NSNull(),
                    "createdAt": now,
                    "sourceRef": "native:pre-gen-snapshot:\(episodeID)",
                ])
            }
        }
        if !result.shots.isEmpty && (rows[rowIndex]["storyboardShots"] as? [[String: Any]] ?? []).isEmpty {
            rows[rowIndex]["storyboardShots"] = result.shots.map { $0.toDict() }
        }
        if let status = rows[rowIndex]["status"] as? String, status == "idea" || status == "outline" { rows[rowIndex]["status"] = "draft" }
        rows[rowIndex]["objectRevision"] = ((rows[rowIndex]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
        rawState["items"] = rows

        versions.append(["id": draftID, "episodeId": episodeID, "format": "script", "text": result.text, "actor": actor, "generationRunId": runID, "createdAt": now, "sourceRef": "generation:\(runID)"])
        rawState["draftVersions"] = versions
        return bodyWasEmpty
    }

    func generateRemoteDraft() {
        guard let selectedID, let item = items.first(where: { $0.id == selectedID }) else {
            errorMessage = "先选择一条内容"
            notify()
            return
        }
        let provider: OpenAICompatibleTextProvider
        do {
            provider = try configuredRemoteGenerationProvider()
        } catch {
            errorMessage = error.localizedDescription
            notify()
            return
        }
        let request = GenerationRequest(
            episodeID: selectedID,
            title: item.title,
            body: item.body,
            format: "script",
            audienceMyth: item.audienceMyth,
            coreHook: item.coreHook,
            styleVoice: activeStyleVoice(),
            activeRules: activeRuleTexts(),
            targetPlatform: item.platform,
            targetDurationSeconds: max(45, item.estimatedDurationSeconds)
        )
        let runID = "generation:\(UUID().uuidString.lowercased())"
        let now = ISO8601DateFormatter().string(from: Date())
        rawState["generationRuns"] = (rawState["generationRuns"] as? [[String: Any]] ?? []) + [["id": runID, "episodeId": selectedID, "kind": "script", "status": "running", "provider": provider.providerID, "model": provider.model, "inputHash": hashText(request.contextFingerprint), "promptVersion": provider.promptVersion, "startedAt": now, "checkpoint": ["stage": "request", "progress": 0.1]]]
        do {
            try persist(reason: "start_generation")
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "启动生成失败：\(error.localizedDescription)"
            notify()
            return
        }
        remoteGenerationTasks[runID] = Task { [weak self] in
            defer { self?.remoteGenerationTasks[runID] = nil }
            do {
                let result = try await provider.generate(request)
                try Task.checkCancellation()
                self?.finishRemoteGeneration(result: result, runID: runID, episodeID: selectedID)
            } catch {
                self?.failRemoteGeneration(runID: runID, error: error)
            }
        }
        statusMessage = "模型生成已启动（已注入风格卡与写作规则）"
        notify()
    }

    func finishRemoteGeneration(result: GenerationResult, runID: String, episodeID: String) {
        guard var rows = rawState["items"] as? [[String: Any]], let index = rows.firstIndex(where: { ($0["id"] as? String) == episodeID }) else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        let draftID = "draft:\(UUID().uuidString.lowercased())"
        let wroteBody = applyGeneratedScript(result: result, episodeID: episodeID, rowIndex: index, actor: "ai", engine: result.model, runID: runID, draftID: draftID, at: now, rows: &rows)
        var runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        if let runIndex = runs.firstIndex(where: { ($0["id"] as? String) == runID }) {
            runs[runIndex]["status"] = "succeeded"
            runs[runIndex]["provider"] = result.provider
            runs[runIndex]["model"] = result.model
            runs[runIndex]["inputHash"] = result.inputHash
            runs[runIndex]["promptHash"] = result.promptHash
            runs[runIndex]["promptVersion"] = result.promptVersion
            runs[runIndex]["finishedAt"] = now
            runs[runIndex]["outputRefs"] = [draftID]
            runs[runIndex]["checkpoint"] = ["stage": "script", "progress": 1.0]
        }
        rawState["generationRuns"] = runs
        do {
            try persist(reason: "finish_generation")
            rebuildItems()
            selectedID = episodeID
            statusMessage = wroteBody
                ? "AI 脚本已生成并写入正文"
                : "当前已有正文未覆盖，AI 生成结果已存入「版本 Diff」供对比采纳"
            errorMessage = nil
            notify()
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "保存模型结果失败：\(error.localizedDescription)"
            notify()
        }
    }

    func failRemoteGeneration(runID: String, error: Error) {
        let cancelled = error is CancellationError
        var runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        if let index = runs.firstIndex(where: { ($0["id"] as? String) == runID }) {
            runs[index]["status"] = cancelled ? "cancelled" : "failed"
            runs[index]["finishedAt"] = ISO8601DateFormatter().string(from: Date())
            runs[index]["errorCode"] = String(describing: error)
        }
        rawState["generationRuns"] = runs
        do {
            try persist(reason: "fail_generation")
            errorMessage = cancelled ? nil : "模型生成失败：\(error.localizedDescription)"
            if cancelled { statusMessage = "已取消生成，未写入生成结果。" }
            notify()
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "模型生成失败且无法记录：\(error.localizedDescription)"
            notify()
        }
    }

    func cancelRemoteGeneration(episodeID: String) {
        let runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        for run in runs where run["episodeId"] as? String == episodeID {
            if let runID = run["id"] as? String { remoteGenerationTasks[runID]?.cancel() }
        }
    }

    /// Generates or optimizes only the first-5-second hook without rewriting the full script (token-efficient).
    func generateHookVariant(preferRemote: Bool = true) {
        guard let selectedID, let item = items.first(where: { $0.id == selectedID }) else {
            errorMessage = "先选择一条内容"
            notify()
            return
        }
        let request = GenerationRequest(
            episodeID: selectedID,
            title: item.title.isEmpty ? "未命名内容" : item.title,
            body: item.body,
            format: "hook_5s",
            audienceMyth: item.audienceMyth,
            coreHook: item.coreHook,
            styleVoice: activeStyleVoice(),
            activeRules: activeRuleTexts(),
            targetPlatform: item.platform,
            targetDurationSeconds: 5,
            targetSection: "hook_5s"
        )

        if preferRemote, let provider = remoteGenerationProvider {
            let runID = "generation:\(UUID().uuidString.lowercased())"
            let now = ISO8601DateFormatter().string(from: Date())
            rawState["generationRuns"] = (rawState["generationRuns"] as? [[String: Any]] ?? []) + [[
                "id": runID,
                "episodeId": selectedID,
                "kind": "hook_5s",
                "status": "running",
                "provider": "openai-compatible",
                "model": provider.model,
                "inputHash": hashText(request.contextFingerprint),
                "promptVersion": "openai-compatible-video-v3-cached",
                "startedAt": now,
                "checkpoint": ["stage": "hook_5s", "progress": 0.1],
            ]]
            do {
                try persist(reason: "start_hook_generation")
            } catch {
                reloadFromDiskAfterFailure()
                errorMessage = "启动 5s 钩子优化失败：\(error.localizedDescription)"
                notify()
                return
            }
            remoteGenerationTasks[runID] = Task { [weak self] in
                defer { self?.remoteGenerationTasks[runID] = nil }
                do {
                    let result = try await provider.generate(request)
                    try Task.checkCancellation()
                    self?.finishHookGeneration(result: result, runID: runID, episodeID: selectedID)
                } catch {
                    self?.failRemoteGeneration(runID: runID, error: error)
                }
            }
            statusMessage = "5s 钩子局部生成已启动（已启用前缀缓存）"
            notify()
            return
        }

        do {
            let result = try generationProvider.generate(request)
            let runID = "generation:\(UUID().uuidString.lowercased())"
            let now = ISO8601DateFormatter().string(from: Date())
            rawState["generationRuns"] = (rawState["generationRuns"] as? [[String: Any]] ?? []) + [[
                "id": runID,
                "episodeId": selectedID,
                "kind": "hook_5s",
                "status": "running",
                "provider": result.provider,
                "model": result.model,
                "inputHash": result.inputHash,
                "promptVersion": result.promptVersion,
                "startedAt": now,
                "checkpoint": ["stage": "hook_5s", "progress": 0.5],
            ]]
            finishHookGeneration(result: result, runID: runID, episodeID: selectedID)
        } catch {
            errorMessage = "本地生成 5s 钩子失败：\(error.localizedDescription)"
            notify()
        }
    }

    func finishHookGeneration(result: GenerationResult, runID: String, episodeID: String) {
        guard var rows = rawState["items"] as? [[String: Any]], let index = rows.firstIndex(where: { ($0["id"] as? String) == episodeID }) else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        let draftID = "draft:\(UUID().uuidString.lowercased())"
        let cleanHook = result.text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty && !$0.hasPrefix("[") }) ?? result.text.trimmingCharacters(in: .whitespacesAndNewlines)

        rows[index]["coreHook"] = cleanHook
        let existingBody = rows[index]["body"] as? String ?? ""
        if !existingBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rows[index]["body"] = replaceOpeningHookBlock(in: existingBody, newHook: cleanHook)
        }
        var drafts = rows[index]["drafts"] as? [String: Any] ?? [:]
        drafts["hook_5s"] = ["text": cleanHook, "by": result.provider == "native-template" ? "system" : "ai", "engine": result.model, "at": now]
        rows[index]["drafts"] = drafts
        rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
        rawState["items"] = rows

        var runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        if let runIndex = runs.firstIndex(where: { ($0["id"] as? String) == runID }) {
            runs[runIndex]["status"] = "succeeded"
            runs[runIndex]["provider"] = result.provider
            runs[runIndex]["model"] = result.model
            runs[runIndex]["inputHash"] = result.inputHash
            runs[runIndex]["promptHash"] = result.promptHash
            runs[runIndex]["promptVersion"] = result.promptVersion
            runs[runIndex]["finishedAt"] = now
            runs[runIndex]["outputRefs"] = [draftID]
            runs[runIndex]["checkpoint"] = ["stage": "hook_5s", "progress": 1.0]
        }
        rawState["generationRuns"] = runs
        var versions = rawState["draftVersions"] as? [[String: Any]] ?? []
        versions.append(["id": draftID, "episodeId": episodeID, "format": "hook_5s", "text": "[00:00-00:05 钩子]\n\(cleanHook)", "actor": result.provider == "native-template" ? "system" : "ai", "generationRunId": runID, "createdAt": now, "sourceRef": "generation:\(runID)"])
        rawState["draftVersions"] = versions

        do {
            try persist(reason: "generate_hook_5s")
            rebuildItems()
            selectedID = episodeID
            statusMessage = "已局部更新前 5 秒钩子：\(cleanHook)"
            errorMessage = nil
            notify()
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "保存 5s 钩子失败：\(error.localizedDescription)"
            notify()
        }
    }

    /// Replaces only the opening `[00:00-00:05 ...]` section line when present, preserving the remaining script body verbatim.
    func replaceOpeningHookBlock(in body: String, newHook: String) -> String {
        var lines = body.components(separatedBy: .newlines)
        if let headerIdx = lines.firstIndex(where: {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("[") && trimmed.contains("]") && (trimmed.contains("00:00") || trimmed.contains("前5秒") || trimmed.contains("钩子"))
        }), headerIdx + 1 < lines.count {
            lines[headerIdx + 1] = newHook
            return lines.joined(separator: "\n")
        }
        return "[00:00-00:05 前5秒钩子]\n\(newHook)\n\n" + body
    }

    /// Runs a modular Fabric-style prompt pattern (`hook_matrix_3x`, `extract_wisdom_broll`, `platform_native_rewrite`).
    @discardableResult
    func runCreatorPattern(_ pattern: String, preferRemote: Bool = true) -> String? {
        guard let selectedID, let item = items.first(where: { $0.id == selectedID }) else {
            errorMessage = "先选择一条内容"
            notify()
            return nil
        }
        let request = GenerationRequest(
            episodeID: selectedID,
            title: item.title.isEmpty ? "未命名内容" : item.title,
            body: item.body,
            format: pattern,
            audienceMyth: item.audienceMyth,
            coreHook: item.coreHook,
            styleVoice: activeStyleVoice(),
            activeRules: activeRuleTexts(),
            targetPlatform: item.platform,
            targetDurationSeconds: max(45, item.estimatedDurationSeconds),
            targetSection: pattern
        )
        if preferRemote, let provider = remoteGenerationProvider {
            let runID = "generation:\(UUID().uuidString.lowercased())"
            let now = ISO8601DateFormatter().string(from: Date())
            rawState["generationRuns"] = (rawState["generationRuns"] as? [[String: Any]] ?? []) + [[
                "id": runID, "episodeId": selectedID, "kind": pattern, "status": "running",
                "provider": "openai-compatible", "model": provider.model,
                "inputHash": hashText(request.contextFingerprint),
                "promptVersion": "openai-compatible-video-v3-cached", "startedAt": now,
                "checkpoint": ["stage": pattern, "progress": 0.1],
            ]]
            do { try persist(reason: "start_\(pattern)") }
            catch {
                reloadFromDiskAfterFailure()
                errorMessage = "启动创作 Pattern 失败：\(error.localizedDescription)"
                notify()
                return nil
            }
            remoteGenerationTasks[runID] = Task { [weak self] in
                defer { self?.remoteGenerationTasks[runID] = nil }
                do {
                    let result = try await provider.generate(request)
                    try Task.checkCancellation()
                    self?.finishPatternGeneration(pattern: pattern, result: result, runID: runID, episodeID: selectedID)
                } catch {
                    self?.failRemoteGeneration(runID: runID, error: error)
                }
            }
            statusMessage = "已启动创作 Pattern：\(pattern)"
            notify()
            return nil
        }

        do {
            let result = try generationProvider.generate(request)
            let runID = "generation:\(UUID().uuidString.lowercased())"
            let now = ISO8601DateFormatter().string(from: Date())
            rawState["generationRuns"] = (rawState["generationRuns"] as? [[String: Any]] ?? []) + [[
                "id": runID, "episodeId": selectedID, "kind": pattern, "status": "running",
                "provider": result.provider, "model": result.model,
                "inputHash": result.inputHash, "promptVersion": result.promptVersion,
                "startedAt": now, "checkpoint": ["stage": pattern, "progress": 0.5],
            ]]
            finishPatternGeneration(pattern: pattern, result: result, runID: runID, episodeID: selectedID)
            return result.text
        } catch {
            errorMessage = "执行创作 Pattern 失败：\(error.localizedDescription)"
            notify()
            return nil
        }
    }

    func finishPatternGeneration(pattern: String, result: GenerationResult, runID: String, episodeID: String) {
        guard var rows = rawState["items"] as? [[String: Any]], let index = rows.firstIndex(where: { ($0["id"] as? String) == episodeID }) else { return }
        let now = ISO8601DateFormatter().string(from: Date())
        let draftID = "draft:\(UUID().uuidString.lowercased())"
        var drafts = rows[index]["drafts"] as? [String: Any] ?? [:]
        drafts[pattern] = ["text": result.text, "by": result.provider == "native-template" ? "system" : "ai", "engine": result.model, "at": now]
        rows[index]["drafts"] = drafts

        let existingBody = rows[index]["body"] as? String ?? ""
        switch pattern {
        case "hook_matrix_3x":
            if (rows[index]["coreHook"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let firstOption = result.text.components(separatedBy: .newlines).first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("1.") }) {
                let clean = firstOption.replacingOccurrences(of: #"^1\.\s*[^：:]*[：:]\s*"#, with: "", options: .regularExpression)
                rows[index]["coreHook"] = clean
            }
            rows[index]["body"] = existingBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? result.text
                : (result.text + "\n\n---\n" + existingBody)
        case "extract_wisdom_broll":
            rows[index]["body"] = existingBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? result.text
                : (result.text + "\n\n--- 原始参考材料 ---\n" + existingBody)
        case "platform_native_rewrite":
            rows[index]["body"] = result.text
        default:
            break
        }
        rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
        rawState["items"] = rows

        var runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        if let runIndex = runs.firstIndex(where: { ($0["id"] as? String) == runID }) {
            runs[runIndex]["status"] = "succeeded"
            runs[runIndex]["provider"] = result.provider
            runs[runIndex]["model"] = result.model
            runs[runIndex]["inputHash"] = result.inputHash
            runs[runIndex]["promptHash"] = result.promptHash
            runs[runIndex]["promptVersion"] = result.promptVersion
            runs[runIndex]["finishedAt"] = now
            runs[runIndex]["outputRefs"] = [draftID]
            runs[runIndex]["checkpoint"] = ["stage": pattern, "progress": 1.0]
        }
        rawState["generationRuns"] = runs
        var versions = rawState["draftVersions"] as? [[String: Any]] ?? []
        versions.append(["id": draftID, "episodeId": episodeID, "format": pattern, "text": result.text, "actor": result.provider == "native-template" ? "system" : "ai", "generationRunId": runID, "createdAt": now, "sourceRef": "generation:\(runID)"])
        rawState["draftVersions"] = versions

        do {
            try persist(reason: "pattern_\(pattern)")
            rebuildItems()
            selectedID = episodeID
            let labelMap = ["hook_matrix_3x": "3 变体钩子矩阵", "extract_wisdom_broll": "素材浓缩卡 (省 Token)", "platform_native_rewrite": "平台原生口播重写"]
            statusMessage = "已应用「\(labelMap[pattern] ?? pattern)」"
            errorMessage = nil
            notify()
        } catch {
            reloadFromDiskAfterFailure()
            errorMessage = "保存 Pattern 结果失败：\(error.localizedDescription)"
            notify()
        }
    }

    func isGenerating(episodeID: String) -> Bool {
        let runs = rawState["generationRuns"] as? [[String: Any]] ?? []
        return runs.contains { ($0["episodeId"] as? String) == episodeID && ($0["status"] as? String) == "running" }
    }

}
