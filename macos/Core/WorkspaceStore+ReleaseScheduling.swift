import Foundation

extension WorkspaceStore {
    func stagingGateBlockers(for itemID: String, verifyAssetDigests: Bool = false) -> [String] {
        var blockers: [String] = []
        if let contentRecord = (rawState["contentRecords"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == itemID }) {
            let checkpoints = contentRecord["checkpoints"] as? [String: Any] ?? [:]
            if (checkpoints["qa"] as? String) != "passed" || (checkpoints["review"] as? String) != "passed" {
                blockers.append("当前内容尚未通过 QA 和人工审阅，不能生成 staging")
            }
            let unresolved = (contentRecord["unresolvedCount"] as? NSNumber)?.intValue ?? 0
            let scanErrors = contentRecord["scanErrors"] as? [String] ?? []
            if unresolved != 0 || !scanErrors.isEmpty {
                blockers.append("当前内容仍有原始文件关系缺口，不能生成 staging")
            }
            let mappings = contentRecord["mappings"] as? [[String: Any]] ?? []
            if !mappings.allSatisfy({ ($0["decision"] as? String) == ImportDecision.accepted.rawValue }) {
                blockers.append("当前内容有隔离或跳过文件，不能生成 staging")
            }
            let assetIDs = contentRecord["assetIds"] as? [String] ?? []
            let assets = (rawState["assets"] as? [[String: Any]] ?? []).filter { assetIDs.contains($0["id"] as? String ?? "") }
            for asset in assets {
                let relName = asset["relativePath"] as? String ?? asset["filename"] as? String ?? "未知文件"
                guard let sourcePath = asset["sourcePath"] as? String, fileManager.fileExists(atPath: sourcePath) else {
                    blockers.append("原始素材缺失，不能生成 staging：\(relName)")
                    continue
                }
                if verifyAssetDigests {
                    guard let expected = asset["sha256"] as? String,
                          let actual = try? fileDigest(at: URL(fileURLWithPath: sourcePath)),
                          expected == actual else {
                        blockers.append("原始素材已变化，不能生成 staging：\(relName)")
                        continue
                    }
                }
            }
        } else if let row = (rawState["items"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == itemID }),
                  (row["reviewState"] as? String) == "changes_requested" {
            blockers.append("当前条目审片已退回修改，请重新通过审片后再生成 staging")
        }
        return blockers
    }

    func scheduledRelease(for itemID: String, platform: String) -> [String: Any]? {
        let releaseID = "release:\(itemID):\(platform)"
        return (rawState["releases"] as? [[String: Any]] ?? []).first(where: { ($0["id"] as? String) == releaseID })
    }

    func scheduledReleases(for itemID: String) -> [[String: Any]] {
        (rawState["releases"] as? [[String: Any]] ?? []).filter {
            ($0["episodeId"] as? String) == itemID && !(($0["scheduledAt"] as? String) ?? "").isEmpty
        }
    }

    // MARK: - Independent Per-Platform Scheduling

    func scheduleRelease(itemID: String, platform: String, scheduledAt: String?) -> String {
        guard var item = items.first(where: { $0.id == itemID }) else { return "找不到内容：\(itemID)" }
        if let scheduledAt, ISO8601DateFormatter().date(from: scheduledAt) == nil { return "排期时间必须是带时区的 ISO 8601 时间" }
        let trimmedPlatform = platform.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPlatform.isEmpty {
            item.platform = nil
            item.scheduledAt = scheduledAt
            update(item: item)
            return errorMessage ?? "排期已更新"
        }

        let now = ISO8601DateFormatter().string(from: Date())
        var releases = rawState["releases"] as? [[String: Any]] ?? []
        let releaseID = "release:\(itemID):\(trimmedPlatform)"
        if let rIdx = releases.firstIndex(where: { ($0["id"] as? String) == releaseID }) {
            let currentStatus = releases[rIdx]["status"] as? String ?? "ready"
            if let scheduledAt {
                if currentStatus != "published" { releases[rIdx]["status"] = "scheduled" }
                releases[rIdx]["scheduledAt"] = scheduledAt
            } else {
                if currentStatus != "published" { releases[rIdx]["status"] = "ready" }
                releases[rIdx]["scheduledAt"] = NSNull()
            }
            releases[rIdx]["updatedAt"] = now
        } else if let scheduledAt {
            let variant = platformVariantData(for: itemID, platform: trimmedPlatform)
            releases.append([
                "id": releaseID,
                "episodeId": itemID,
                "accountId": NSNull(),
                "platform": trimmedPlatform,
                "status": "scheduled",
                "scheduledAt": scheduledAt,
                "timezone": TimeZone.current.identifier,
                "publishedAt": NSNull(),
                "variantTitle": variant.title,
                "variantBody": variant.body,
                "variantTags": variant.tags,
                "sourceRef": "native:schedule:\(itemID):\(trimmedPlatform)",
                "observedAt": now,
                "capturedAt": now,
                "updatedAt": now,
            ])
        }
        rawState["releases"] = releases

        if let scheduledAt {
            item.platform = trimmedPlatform
            item.scheduledAt = scheduledAt
        } else {
            let remaining = releases.first {
                ($0["episodeId"] as? String) == itemID
                    && ($0["status"] as? String) != "published"
                    && !(($0["scheduledAt"] as? String) ?? "").isEmpty
            }
            if let remaining {
                item.platform = remaining["platform"] as? String
                item.scheduledAt = remaining["scheduledAt"] as? String
            } else {
                item.platform = nil
                item.scheduledAt = nil
            }
        }
        update(item: item)
        return errorMessage ?? (scheduledAt == nil ? "已取消 \(trimmedPlatform) 排期" : "已排期 \(trimmedPlatform)")
    }
}
