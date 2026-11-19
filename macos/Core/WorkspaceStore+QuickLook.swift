import Foundation

struct ItemQuickLook: Equatable {
    struct Release: Equatable {
        let platform: String
        let scheduledAt: String
    }

    let id: String
    let title: String
    let stage: String
    let coverPath: String?
    let excerpt: String
    let wordCount: Int
    let platforms: [String]
    let nextRelease: Release?
}

extension WorkspaceStore {
    func quickLook(itemID: String) -> ItemQuickLook? {
        guard let item = items.first(where: { $0.id == itemID }) else { return nil }
        let whitespace = CharacterSet.whitespacesAndNewlines
        let body = item.body.trimmingCharacters(in: whitespace)
        let prefix = body.prefix(200)
        let excerpt = prefix.endIndex == body.endIndex ? body : prefix.trimmingCharacters(in: whitespace) + "…"
        let wordCount = item.body.reduce(into: 0) { count, character in
            if !character.isWhitespace { count += 1 }
        }

        var platforms: [String] = []
        var seenPlatforms: Set<String> = []
        func includePlatform(_ platform: String?) {
            guard let platform, !platform.isEmpty, platform != "unassigned",
                  seenPlatforms.insert(platform).inserted else { return }
            platforms.append(platform)
        }

        var next: (date: Date, release: ItemQuickLook.Release)?
        func considerSchedule(_ scheduledAt: String, date: Date, platform: String) {
            if next.map({ date < $0.date }) ?? true {
                next = (date, ItemQuickLook.Release(platform: platform, scheduledAt: scheduledAt))
            }
        }

        let stage = pipelineStage(for: item)
        var hasPublication = stage >= .published
        includePlatform(item.platform)
        for row in allReleases() where row["episodeId"] as? String == itemID {
            let platform = row["platform"] as? String ?? "unassigned"
            includePlatform(platform)
            if row["status"] as? String == "published"
                || (row["publishedAt"] as? String).flatMap(ContentPipeline.date) != nil
                || (row["publishedUrl"] as? String)?.isEmpty == false {
                hasPublication = true
                continue
            }
            if let scheduledAt = row["scheduledAt"] as? String, !scheduledAt.isEmpty,
               let date = ContentPipeline.date(scheduledAt) {
                considerSchedule(scheduledAt, date: date, platform: platform)
            }
        }
        if !hasPublication, let scheduledAt = item.scheduledAt, let date = ContentPipeline.date(scheduledAt) {
            considerSchedule(scheduledAt, date: date, platform: item.platform ?? "unassigned")
        }
        for row in rawState["platformVariants"] as? [[String: Any]] ?? [] where row["contentId"] as? String == itemID {
            includePlatform(row["platform"] as? String)
        }

        return ItemQuickLook(id: itemID, title: item.title, stage: String(stage.rawValue),
                             coverPath: quickLookCoverPath(for: item), excerpt: excerpt, wordCount: wordCount,
                             platforms: platforms, nextRelease: next?.release)
    }

    func quickLookCoverPaths(for items: [ContentItem]) -> [String: String] {
        guard !items.isEmpty else { return [:] }
        let coverDirectory = appRoot.appendingPathComponent("covers", isDirectory: true)
        let coverNames: Set<String>?
        if let names = try? fileManager.contentsOfDirectory(atPath: coverDirectory.path) {
            coverNames = Set(names.map { $0.lowercased() })
        } else {
            coverNames = fileManager.fileExists(atPath: coverDirectory.path) ? nil : []
        }
        var assetsByItem: [String: [[String: Any]]] = [:]
        for row in rawState["assets"] as? [[String: Any]] ?? [] {
            let episodeID = row["episodeId"] as? String
            if let episodeID { assetsByItem[episodeID, default: []].append(row) }
            if let contentID = row["contentId"] as? String, contentID != episodeID {
                assetsByItem[contentID, default: []].append(row)
            }
        }

        var covers: [String: String] = [:]
        for item in items {
            covers[item.id] = quickLookCoverPath(for: item, coverDirectory: coverDirectory, coverNames: coverNames,
                                                 assets: assetsByItem[item.id, default: []])
        }
        return covers
    }

    func quickLookCoverPath(for item: ContentItem) -> String? {
        quickLookCoverPath(for: item, coverDirectory: appRoot.appendingPathComponent("covers", isDirectory: true),
                           coverNames: nil, assets: nil)
    }

    private func quickLookCoverPath(for item: ContentItem, coverDirectory: URL, coverNames: Set<String>?,
                                    assets: [[String: Any]]?) -> String? {
        func existingFile(_ path: String) -> String? {
            var directory: ObjCBool = false
            guard path.hasPrefix("/"), fileManager.fileExists(atPath: path, isDirectory: &directory),
                  !directory.boolValue else { return nil }
            return path
        }

        if let path = item.coverImagePath, !path.isEmpty,
           let cover = existingFile(path.hasPrefix("/") ? path : appRoot.appendingPathComponent(path).path) {
            return cover
        }
        let imageExtensions = ["jpg", "jpeg", "png", "webp", "heic"]
        // On case-insensitive volumes, single-item lookups can also find a differently cased filename.
        let indexedNames = item.id.utf8.allSatisfy { $0 < 128 && $0 != 47 } ? coverNames : nil
        if indexedNames?.isEmpty != true {
            for ext in imageExtensions {
                let name = "\(item.id).\(ext)"
                if let indexedNames, !indexedNames.contains(name.lowercased()) { continue }
                if let cover = existingFile(coverDirectory.appendingPathComponent(name).path) { return cover }
            }
        }
        for asset in resolvedAssets(from: assets ?? linkedAssets(for: item.id)) {
            let ext = URL(fileURLWithPath: asset.resolvedPath).pathExtension.lowercased()
            if asset.role == "cover" || imageExtensions.contains(ext), let cover = existingFile(asset.resolvedPath) {
                return cover
            }
        }
        return nil
    }
}
