import Foundation

@MainActor
enum AccountAgentCLI {
    static func isAccountCommand(args: [String]) -> Bool {
        positionalTokens(from: args).first == "account"
    }

    static func run(args: [String], rootOverride: URL?) -> Int32? {
        let positional = positionalTokens(from: args)
        guard positional.first == "account" else { return nil }

        let subTokens = Array(positional.dropFirst())
        let isDryRun = args.contains("--dry-run")
        guard let action = subTokens.first else {
            return printFailure("缺少 account 子命令，支持：list / snapshot add / import / export")
        }

        let isReadOnlyCommand = (action == "list" || action == "export")
        let readOnly = isDryRun || isReadOnlyCommand
        let store = WorkspaceStore(rootOverride: rootOverride, readOnly: readOnly)
        if !readOnly { store.load(scanAccountInbox: false) }

        switch action {
        case "list":
            return runList(args: args, isDryRun: isDryRun, store: store)
        case "snapshot":
            let subAction = subTokens.dropFirst().first
            guard subAction == "add" else {
                return printFailure("未知 account snapshot 子命令：\(subAction ?? "<空>")，仅支持 add")
            }
            return runSnapshotAdd(args: args, isDryRun: isDryRun, store: store)
        case "import":
            return runImport(args: args, isDryRun: isDryRun, store: store)
        case "export":
            return runExport(args: args, isDryRun: isDryRun, store: store)
        default:
            return printFailure("未知 account 子命令：\(action)，支持：list / snapshot add / import / export")
        }
    }

    // MARK: - Subcommands

    private static func runList(args: [String], isDryRun: Bool, store: WorkspaceStore) -> Int32 {
        let accountsDicts = store.accounts.map { $0.toDict() }
        if args.contains("--json") || true {
            var payload: [String: Any] = [
                "ok": true,
                "count": accountsDicts.count,
                "accounts": accountsDicts,
            ]
            if isDryRun {
                payload["dryRun"] = true
                payload["willInsert"] = []
                payload["willOverwrite"] = []
            }
            printJSON(payload)
        }
        return 0
    }

    private static func runExport(args: [String], isDryRun: Bool, store: WorkspaceStore) -> Int32 {
        let statusFilter = flagValue("--status", in: args)
        let filteredSnaps: [AccountSnapshotRecord]
        if let statusFilter, !statusFilter.isEmpty {
            guard AccountSnapshotStatus(rawValue: statusFilter) != nil else {
                return printFailure("无效的 --status 值：\(statusFilter)（可选 active / pending / rejected）")
            }
            filteredSnaps = store.accountSnapshots.filter { $0.status == statusFilter }
        } else {
            filteredSnaps = store.accountSnapshots
        }

        var payload: [String: Any] = [
            "ok": true,
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "accountCount": store.accounts.count,
            "snapshotCount": filteredSnaps.count,
            "accounts": store.accounts.map { $0.toDict() },
            "snapshots": filteredSnaps.map { $0.toDict() },
        ]
        if isDryRun {
            payload["dryRun"] = true
            payload["willInsert"] = []
            payload["willOverwrite"] = []
        }
        _ = args.contains("--json")
        printJSON(payload)
        return 0
    }

    private static func runSnapshotAdd(args: [String], isDryRun: Bool, store: WorkspaceStore) -> Int32 {
        guard let accountId = flagValue("--account", in: args), !accountId.isEmpty else {
            return printFailure("缺少必填参数 --account <id>")
        }
        guard store.account(byID: accountId) != nil else {
            return printFailure("账号不存在：\(accountId)")
        }
        guard let rawDate = flagValue("--date", in: args), !rawDate.isEmpty else {
            return printFailure("缺少必填参数 --date YYYY-MM-DD")
        }
        let normalizedDate: String
        switch ChineseNumberParser.normalizeDate(rawDate) {
        case .success(let value): normalizedDate = value
        case .failure(let err): return printFailure(err.localizedDescription)
        }

        guard let rawFollowers = flagValue("--followers", in: args), !rawFollowers.isEmpty else {
            return printFailure("缺少必填参数 --followers N")
        }
        let followers: Int
        switch ChineseNumberParser.parseInt(rawFollowers, fieldName: "粉丝数(--followers)") {
        case .success(let value): followers = value
        case .failure(let err): return printFailure(err.localizedDescription)
        }

        let views: Int?
        switch ChineseNumberParser.parseOptionalInt(flagValue("--views", in: args) ?? "", fieldName: "累计播放(--views)") {
        case .success(let value): views = value
        case .failure(let err): return printFailure(err.localizedDescription)
        }

        let likes: Int?
        switch ChineseNumberParser.parseOptionalInt(flagValue("--likes", in: args) ?? "", fieldName: "累计获赞(--likes)") {
        case .success(let value): likes = value
        case .failure(let err): return printFailure(err.localizedDescription)
        }

        let works: Int?
        switch ChineseNumberParser.parseOptionalInt(flagValue("--works", in: args) ?? "", fieldName: "作品数(--works)") {
        case .success(let value): works = value
        case .failure(let err): return printFailure(err.localizedDescription)
        }

        guard let source = flagValue("--source", in: args)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !source.isEmpty else {
            return printFailure("缺少必填参数 --source agent:<名字>")
        }
        if source.hasPrefix("browser:"), source.range(of: "^browser:[a-z0-9-]{1,40}$", options: .regularExpression) == nil {
            return printFailure("--source browser:<名字> 只能用小写字母、数字和 -")
        }
        if source.hasPrefix("agent:"), let errMsg = store.validateAgentSource(source) {
            return printFailure(errMsg)
        }

        // When the page was read (the 浏览器助手 reads every platform before it writes any): what decides whether a
        // TikHub count taken meanwhile is newer. A time in the future is a broken clock or a typo.
        var observedAt: String?
        if let raw = flagValue("--captured-at", in: args), !raw.isEmpty {
            guard let date = WorkspaceStore.snapshotTime(raw), date <= Date().addingTimeInterval(300) else {
                return printFailure("--captured-at 需要 ISO 8601 时间（如 2026-11-21T08:00:00Z），且不能晚于现在")
            }
            observedAt = ISO8601DateFormatter().string(from: date)
        }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let item = AccountAgentPayloadItem(
            accountId: accountId,
            date: normalizedDate,
            followers: followers,
            views: views,
            likes: likes,
            works: works,
            source: source,
            submittedAt: nowISO
        )
        let preview = store.previewAgentPayloadItems([item], defaultSource: source)
        let rows = store.rawState["accountSnapshots"] as? [[String: Any]] ?? []
        var guarded = store.statusGuardingZero(source.hasPrefix("agent:") ? .pending : .active, followers: followers,
                                               accountId: accountId, source: source, date: normalizedDate, rows: rows)
        // A 浏览器助手 capture that leaves the day as it was (see browserCaptureKeeps): reported, not written.
        let unchanged = store.browserCaptureKeeps(source: source, accountId: accountId, date: normalizedDate, followers: followers,
                                                  capturedAt: observedAt ?? nowISO, rows: rows, status: &guarded) != nil
        let targetStatus = guarded.rawValue

        if isDryRun {
            printJSON([
                "ok": true,
                "dryRun": true,
                "status": targetStatus,
                "unchanged": unchanged,
                "source": source,
                "willInsert": preview.willInsert.map { $0.toDict() },
                "willOverwrite": preview.willOverwrite.map { $0.toDict() },
            ])
            return 0
        }

        switch store.recordAccountSnapshot(
            accountId: accountId,
            date: normalizedDate,
            followers: followers,
            views: views,
            likes: likes,
            works: works,
            source: source,
            capturedAt: observedAt,
            persistReason: "cli_account_snapshot_add"
        ) {
        case .failure(let err):
            return printFailure(err.localizedDescription)
        case .success(let stored):
            printJSON([
                "ok": true,
                "dryRun": false,
                "status": stored.status,
                "unchanged": unchanged,
                "willInsert": preview.willInsert.map { $0.toDict() },
                "willOverwrite": preview.willOverwrite.map { $0.toDict() },
                "snapshot": stored.toDict(),
            ])
            return 0
        }
    }

    private static func runImport(args: [String], isDryRun: Bool, store: WorkspaceStore) -> Int32 {
        guard let filePath = flagValue("--file", in: args), !filePath.isEmpty else {
            return printFailure("缺少必填参数 --file <csv或json>")
        }
        let fileURL = URL(fileURLWithPath: filePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return printFailure("导入文件不存在：\(fileURL.path)")
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            return printFailure("读取导入文件失败：\(error.localizedDescription)")
        }

        let accountOpt = flagValue("--account", in: args)
        let mappingOpt = flagValue("--mapping", in: args)
        let sourceOpt = flagValue("--source", in: args)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let sourceOpt, !sourceOpt.isEmpty, sourceOpt.hasPrefix("agent:"),
           let errMsg = store.validateAgentSource(sourceOpt) {
            return printFailure(errMsg)
        }

        let ext = fileURL.pathExtension.lowercased()
        let trimmedText = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let looksLikeJSON = ext == "json" || trimmedText.hasPrefix("{") || trimmedText.hasPrefix("[")

        if looksLikeJSON {
            return runImportJSON(
                data: data,
                accountOpt: accountOpt,
                sourceOpt: sourceOpt,
                isDryRun: isDryRun,
                store: store
            )
        }
        return runImportCSV(
            text: trimmedText,
            fileName: fileURL.lastPathComponent,
            accountOpt: accountOpt,
            mappingOpt: mappingOpt,
            sourceOpt: sourceOpt,
            isDryRun: isDryRun,
            store: store
        )
    }

    private static func runImportJSON(
        data: Data,
        accountOpt: String?,
        sourceOpt: String?,
        isDryRun: Bool,
        store: WorkspaceStore
    ) -> Int32 {
        let requireAgent = sourceOpt?.hasPrefix("agent:") ?? false
        switch store.parseAccountAgentJSON(
            data: data,
            defaultAccountID: accountOpt,
            defaultSource: sourceOpt,
            requireAgentPrefix: requireAgent
        ) {
        case .failure(let err):
            return printFailure(err.localizedDescription)
        case .success(let items):
            let resolvedSource = sourceOpt ?? items.first?.source ?? ""
            guard !resolvedSource.isEmpty else {
                return printFailure("缺少必填参数 --source agent:<名字>")
            }
            let effectiveItems: [AccountAgentPayloadItem]
            if let sourceOpt, !sourceOpt.isEmpty {
                effectiveItems = items.map {
                    AccountAgentPayloadItem(
                        accountId: $0.accountId,
                        date: $0.date,
                        followers: $0.followers,
                        views: $0.views,
                        likes: $0.likes,
                        works: $0.works,
                        source: sourceOpt,
                        submittedAt: $0.submittedAt
                    )
                }
            } else {
                effectiveItems = items
            }

            let preview = store.previewAgentPayloadItems(effectiveItems, defaultSource: resolvedSource)
            let targetStatus = resolvedSource.hasPrefix("agent:")
                ? AccountSnapshotStatus.pending.rawValue
                : AccountSnapshotStatus.active.rawValue

            if isDryRun {
                printJSON([
                    "ok": true,
                    "dryRun": true,
                    "format": "json",
                    "source": resolvedSource,
                    "status": targetStatus,
                    "willInsert": preview.willInsert.map { $0.toDict() },
                    "willOverwrite": preview.willOverwrite.map { $0.toDict() },
                ])
                return 0
            }

            switch store.ingestAccountAgentItems(effectiveItems, persistReason: "cli_account_import_json") {
            case .failure(let err):
                return printFailure(err.localizedDescription)
            case .success(let count):
                printJSON([
                    "ok": true,
                    "dryRun": false,
                    "format": "json",
                    "source": resolvedSource,
                    "status": targetStatus,
                    "imported": count,
                    "willInsert": preview.willInsert.map { $0.toDict() },
                    "willOverwrite": preview.willOverwrite.map { $0.toDict() },
                ])
                return 0
            }
        }
    }

    private static func runImportCSV(
        text: String,
        fileName: String,
        accountOpt: String?,
        mappingOpt: String?,
        sourceOpt: String?,
        isDryRun: Bool,
        store: WorkspaceStore
    ) -> Int32 {
        guard let accountId = accountOpt, !accountId.isEmpty else {
            return printFailure("导入 CSV 需要通过 --account <id> 指定目标账号")
        }
        guard let mappingName = mappingOpt, !mappingName.isEmpty else {
            let names = store.savedAccountCSVMappings.map(\.name).joined(separator: ", ")
            let hint = names.isEmpty ? "当前尚无已保存映射" : "已保存映射：\(names)"
            return printFailure("导入 CSV 需要通过 --mapping <名称> 指定列映射（\(hint)）")
        }
        guard let mapping = store.savedAccountCSVMappings.first(where: { $0.name == mappingName }) else {
            return printFailure("未找到已保存的 CSV 列映射：\(mappingName)")
        }
        guard let source = sourceOpt, !source.isEmpty else {
            return printFailure("缺少必填参数 --source agent:<名字>")
        }

        switch store.previewAccountCSVImport(csvText: text, accountId: accountId, mapping: mapping, fileName: fileName) {
        case .failure(let err):
            return printFailure(err.localizedDescription)
        case .success(let preview):
            let willInsertDicts = preview.willInsert.map { csvPreviewDict($0, source: source) }
            let willOverwriteDicts = preview.willOverwrite.map { csvPreviewDict($0, source: source) }
            let invalidDicts = preview.invalidRows.map {
                ["lineNumber": $0.lineNumber, "reason": $0.reason, "rawSummary": $0.rawSummary] as [String: Any]
            }
            if preview.validRowsOrdered.isEmpty {
                printJSON([
                    "ok": false,
                    "dryRun": isDryRun,
                    "format": "csv",
                    "error": "CSV 没有有效数据行",
                    "invalidRows": invalidDicts,
                ])
                return 1
            }

            let targetStatus = source.hasPrefix("agent:")
                ? AccountSnapshotStatus.pending.rawValue
                : AccountSnapshotStatus.active.rawValue

            if isDryRun {
                printJSON([
                    "ok": true,
                    "dryRun": true,
                    "format": "csv",
                    "source": source,
                    "mapping": mapping.name,
                    "status": targetStatus,
                    "willInsert": willInsertDicts,
                    "willOverwrite": willOverwriteDicts,
                    "invalidRows": invalidDicts,
                ])
                return 0
            }

            switch store.commitAccountCSVImport(preview, sourceOverride: source) {
            case .failure(let err):
                return printFailure(err.localizedDescription)
            case .success(let count):
                printJSON([
                    "ok": true,
                    "dryRun": false,
                    "format": "csv",
                    "source": source,
                    "mapping": mapping.name,
                    "status": targetStatus,
                    "imported": count,
                    "willInsert": willInsertDicts,
                    "willOverwrite": willOverwriteDicts,
                    "invalidRows": invalidDicts,
                ])
                return 0
            }
        }
    }

    // MARK: - Helpers

    private static func csvPreviewDict(_ row: AccountCSVPreviewRow, source: String) -> [String: Any] {
        var out: [String: Any] = [
            "lineNumber": row.lineNumber,
            "accountId": row.accountId,
            "date": row.date,
            "followers": row.followers,
            "source": source,
        ]
        if let v = row.views { out["views"] = v }
        if let l = row.likes { out["likes"] = l }
        if let w = row.works { out["works"] = w }
        if let ex = row.existingFollowers { out["existingFollowers"] = ex }
        return out
    }

    private static func positionalTokens(from args: [String]) -> [String] {
        let valueFlags: Set<String> = [
            "--root", "--account", "--date", "--followers", "--views", "--likes",
            "--works", "--source", "--file", "--mapping", "--status", "--captured-at",
        ]
        var tokens: [String] = []
        var i = 1
        while i < args.count {
            let arg = args[i]
            if valueFlags.contains(arg) {
                i += 2
                continue
            }
            if arg.hasPrefix("-") {
                i += 1
                continue
            }
            tokens.append(arg)
            i += 1
        }
        return tokens
    }

    private static func flagValue(_ name: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func printFailure(_ message: String) -> Int32 {
        printJSON(["ok": false, "error": message])
        return 1
    }

    private static func printJSON(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            print(text)
        } else {
            print("{\"ok\":false,\"error\":\"JSON serialization failed\"}")
        }
    }
}
