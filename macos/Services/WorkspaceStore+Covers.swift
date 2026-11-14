import AppKit
import Foundation

extension WorkspaceStore {
    // MARK: - Video Covers (Upload, Frame Extraction & Remote Sync)

    func coverImage(for item: ContentItem) -> NSImage? {
        if let direct = CoverService.shared.loadCoverImage(for: item, appRoot: appRoot) {
            return direct
        }
        let imgExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]
        for asset in linkedAssets(for: item.id) {
            let rel = (asset["relativePath"] as? String) ?? ""
            let ext = URL(fileURLWithPath: rel).pathExtension.lowercased()
            let role = (asset["role"] as? String) ?? ""
            if (imgExts.contains(ext) || role == "cover") {
                let candidate = appRoot.appendingPathComponent("assets").appendingPathComponent(rel)
                if let img = NSImage(contentsOf: candidate) { return img }
            }
        }
        return nil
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
        completion: ((String) -> Void)? = nil
    ) {
        let root = appRoot
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<String, Error>
            do {
                let relPath = try CoverService.shared.extractFrame(itemID: itemID, videoURL: assetURL, seconds: seconds, appRoot: root)
                result = .success(relPath)
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.items.contains(where: { $0.id == itemID }) else {
                    completion?("条目已删除，放弃写入异步封面")
                    return
                }
                if requireSameSelection, self.selectedID != itemID {
                    completion?("已切换条目，放弃覆盖异步封面")
                    return
                }
                switch result {
                case .success(let relPath):
                    var rows = self.rawState["items"] as? [[String: Any]] ?? []
                    if let idx = rows.firstIndex(where: { ($0["id"] as? String) == itemID }) {
                        let now = ISO8601DateFormatter().string(from: Date())
                        rows[idx]["coverImagePath"] = relPath
                        rows[idx]["updatedAt"] = now
                        rows[idx]["objectRevision"] = ((rows[idx]["objectRevision"] as? NSNumber)?.intValue ?? 0) + 1
                        self.rawState["items"] = rows
                        try? self.persist(reason: "extract_video_cover")
                        self.rebuildItems()
                        self.statusMessage = String(format: "已从视频 %.1fs 截取封面", seconds)
                        self.notify()
                        completion?(self.statusMessage)
                    } else {
                        completion?("未找到对应条目")
                    }
                case .failure(let err):
                    let msg = "视频抽帧失败：\(err.localizedDescription)"
                    self.errorMessage = msg
                    self.notify()
                    completion?(msg)
                }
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
            if coverImage(for: item) != nil { return false }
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
