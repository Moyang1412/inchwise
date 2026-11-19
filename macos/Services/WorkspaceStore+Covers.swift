import AppKit
import Foundation

extension WorkspaceStore {
    // MARK: - Video Covers (Upload, Frame Extraction & Remote Sync)

    func coverImage(for item: ContentItem) -> NSImage? {
        if onChange != nil {
            return CoverService.shared.thumbnail(for: item, appRoot: appRoot, fallback: { linkedCoverURLs(for: item) }) { [weak self] in
                self?.notify()
            }
        }
        return synchronousCoverImage(for: item)
    }

    func synchronousCoverImage(for item: ContentItem) -> NSImage? {
        if let direct = CoverService.shared.loadCoverImage(for: item, appRoot: appRoot) {
            return direct
        }
        return linkedCoverURLs(for: item).lazy.compactMap { NSImage(contentsOf: $0) }.first
    }

    private func linkedCoverURLs(for item: ContentItem) -> [URL] {
        let imgExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]
        return linkedAssets(for: item.id).compactMap { asset in
            let rel = (asset["relativePath"] as? String) ?? ""
            let ext = URL(fileURLWithPath: rel).pathExtension.lowercased()
            let role = (asset["role"] as? String) ?? ""
            if (imgExts.contains(ext) || role == "cover") {
                return appRoot.appendingPathComponent("assets").appendingPathComponent(rel)
            }
            return nil
        }
    }

    func setCoverImage(itemID: String, from fileURL: URL) -> String {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) else {
            return "找不到内容：\(itemID)"
        }
        do {
            let relPath = try CoverService.shared.saveCoverImageFile(itemID: itemID, sourceURL: fileURL, appRoot: appRoot)
            let now = ISO8601DateFormatter().string(from: Date())
            rows[idx]["coverImagePath"] = relPath
            rows[idx]["updatedAt"] = now
            rows[idx]["objectRevision"] = ((rows[idx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            rawState["items"] = rows
            try persist(reason: "set_cover_image")
            rebuildItems()
            statusMessage = "已更新封面：\(fileURL.lastPathComponent)"
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "设置封面失败：\(error.localizedDescription)"
        }
    }

    func extractVideoFrameAsCover(itemID: String, assetURL: URL, at seconds: Double = 0.5) -> String {
        var rows = rawState["items"] as? [[String: Any]] ?? []
        guard let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) else {
            return "找不到内容：\(itemID)"
        }
        do {
            let relPath = try CoverService.shared.extractFrame(itemID: itemID, videoURL: assetURL, seconds: seconds, appRoot: appRoot)
            let now = ISO8601DateFormatter().string(from: Date())
            rows[idx]["coverImagePath"] = relPath
            rows[idx]["updatedAt"] = now
            rows[idx]["objectRevision"] = ((rows[idx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
            rawState["items"] = rows
            try persist(reason: "extract_video_cover")
            rebuildItems()
            statusMessage = String(format: "已从视频 %.1fs 截取封面", seconds)
            notify()
            return statusMessage
        } catch {
            reloadFromDiskAfterFailure()
            return "截取视频封面失败：\(error.localizedDescription)"
        }
    }

    func extractVideoFrameAsCoverAsync(
        itemID: String,
        assetURL: URL,
        at seconds: Double = 1.0,
        requireSameSelection: Bool = false,
        loading: @escaping () -> Void = {},
        completion: ((String) -> Void)? = nil
    ) {
        prepareCoverAsync(itemID: itemID, requireSameSelection: requireSameSelection, reason: "extract_video_cover",
                          success: String(format: "已从视频 %.1fs 截取封面", seconds), loading: loading, completion: completion) { id, root in
            try CoverService.shared.extractFrame(itemID: id, videoURL: assetURL, seconds: seconds, appRoot: root)
        }
    }

    func setCoverImageAsync(itemID: String, from url: URL, loading: @escaping () -> Void, completion: @escaping (String) -> Void) {
        prepareCoverAsync(itemID: itemID, requireSameSelection: true, reason: "set_cover_image",
                          success: "已更新封面：\(url.lastPathComponent)", loading: loading, completion: completion) { id, root in
            try CoverService.shared.saveCoverImageFile(itemID: id, sourceURL: url, appRoot: root)
        }
    }

    private func prepareCoverAsync(itemID: String, requireSameSelection: Bool, reason: String, success: String,
                                   loading: @escaping () -> Void, completion: ((String) -> Void)?,
                                   work: @escaping @Sendable (String, URL) throws -> String) {
        let root = appRoot
        let assetID = "async-cover-\(UUID().uuidString)"
        _ = LocalFileRead.perform({ Result { try work(assetID, root) } }, loading: loading) { [weak self] result in
            let generated = try? result.get()
            var committed = false
            defer {
                if !committed, let generated {
                    LocalFileRead.queue.async { try? FileManager.default.removeItem(at: root.appendingPathComponent(generated)) }
                }
            }
            guard let self else { return }
            if requireSameSelection, self.selectedID != itemID {
                completion?("已切换条目，放弃覆盖异步封面")
                return
            }
            var rows = self.rawState["items"] as? [[String: Any]] ?? []
            guard let index = rows.firstIndex(where: { $0["id"] as? String == itemID }) else {
                completion?("条目已删除，放弃写入异步封面")
                return
            }
            do {
                let path = try result.get()
                rows[index]["coverImagePath"] = path
                rows[index]["updatedAt"] = ISO8601DateFormatter().string(from: Date())
                rows[index]["objectRevision"] = ((rows[index]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                self.rawState["items"] = rows
                try self.persist(reason: reason)
                committed = true
                CoverService.shared.invalidateCache(for: itemID)
                self.rebuildItems()
                self.statusMessage = success
                self.notify()
                completion?(self.lastPersistWarning ?? success)
            } catch {
                self.reloadFromDiskAfterFailure()
                completion?("未保存封面：\(error.localizedDescription)")
            }
        }
    }

    func syncRemoteCover(itemID: String, completion: ((String) -> Void)? = nil) {
        guard let item = items.first(where: { $0.id == itemID }) else {
            completion?("找不到条目")
            return
        }
        let releaseURL = releaseRecords(for: itemID).compactMap { $0["publishedUrl"] as? String }.first(where: { !$0.isEmpty })
        let pageURL = item.sourceURL ?? releaseURL
        CoverService.shared.fetchRemoteCover(itemID: itemID, sourceURLString: pageURL, explicitCoverURL: item.coverImageURL, appRoot: appRoot) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let relPath):
                var rows = self.rawState["items"] as? [[String: Any]] ?? []
                if let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) {
                    let now = ISO8601DateFormatter().string(from: Date())
                    rows[idx]["coverImagePath"] = relPath
                    rows[idx]["updatedAt"] = now
                    rows[idx]["objectRevision"] = ((rows[idx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                    self.rawState["items"] = rows
                    try? self.persist(reason: "sync_remote_cover")
                    self.rebuildItems()
                    self.statusMessage = "已拉取视频封面"
                    self.notify()
                }
                completion?("已拉取视频封面")
            case .failure(let err):
                self.statusMessage = "未能拉取封面：\(err.localizedDescription)"
                self.notify()
                completion?(err.localizedDescription)
            }
        }
    }

    func syncAllMissingCovers(completion: ((Int) -> Void)? = nil) {
        let candidates = items.filter { item in
            if CoverService.shared.resolveLocalCoverURL(for: item, appRoot: appRoot) != nil ||
                linkedCoverURLs(for: item).contains(where: { fileManager.fileExists(atPath: $0.path) }) { return false }
            let releaseURL = releaseRecords(for: item.id).compactMap { $0["publishedUrl"] as? String }.first(where: { !$0.isEmpty })
            let hasRemote = (item.coverImageURL?.isEmpty == false) || (item.sourceURL?.isEmpty == false) || (releaseURL != nil)
            return hasRemote
        }
        guard !candidates.isEmpty else {
            statusMessage = "没有待拉取远程封面的条目"
            notify()
            completion?(0)
            return
        }
        let group = DispatchGroup()
        var syncedCount = 0
        for item in candidates.prefix(24) {
            group.enter()
            let relURL = releaseRecords(for: item.id).compactMap { $0["publishedUrl"] as? String }.first(where: { !$0.isEmpty })
            CoverService.shared.fetchRemoteCover(
                itemID: item.id,
                sourceURLString: item.sourceURL ?? relURL,
                explicitCoverURL: item.coverImageURL,
                appRoot: appRoot
            ) { [weak self] result in
                if case .success(let relPath) = result, let self {
                    var rows = self.rawState["items"] as? [[String: Any]] ?? []
                    if let idx = rows.firstIndex(where: { ($0["id"] as? String) == item.id }) {
                        rows[idx]["coverImagePath"] = relPath
                        rows[idx]["updatedAt"] = ISO8601DateFormatter().string(from: Date())
                        self.rawState["items"] = rows
                        syncedCount += 1
                    }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            if syncedCount > 0 {
                try? self.persist(reason: "sync_batch_covers")
                self.rebuildItems()
            }
            self.statusMessage = "封面同步完成：成功拉取 \(syncedCount) / \(candidates.count) 个视频封面"
            self.notify()
            completion?(syncedCount)
        }
    }

}
