import Foundation

struct MP4FaststartReport: Equatable {
    let isMP4: Bool
    let hasMoov: Bool
    let hasMdat: Bool
    let moovOffset: UInt64?
    let mdatOffset: UInt64?
    let isFaststart: Bool
    let fileSizeBytes: UInt64
    let summary: String
    let fixCommand: String?
}

enum VideoContainerChecks {
    private static let knownTopLevelBoxes: Set<String> = [
        "ftyp", "moov", "mdat", "free", "skip", "wide",
        "pdin", "uuid", "meta", "styp", "sidx", "moof", "mfra",
    ]

    static func inspectMP4Faststart(at url: URL) -> MP4FaststartReport {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return MP4FaststartReport(
                isMP4: false,
                hasMoov: false,
                hasMdat: false,
                moovOffset: nil,
                mdatOffset: nil,
                isFaststart: false,
                fileSizeBytes: 0,
                summary: "视频文件不存在：\(url.lastPathComponent)",
                fixCommand: nil
            )
        }
        let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard fileSize >= 8, let handle = try? FileHandle(forReadingFrom: url) else {
            return MP4FaststartReport(
                isMP4: false,
                hasMoov: false,
                hasMdat: false,
                moovOffset: nil,
                mdatOffset: nil,
                isFaststart: false,
                fileSizeBytes: fileSize,
                summary: "无法读取视频头信息：\(url.lastPathComponent)",
                fixCommand: nil
            )
        }
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var moovOffset: UInt64?
        var mdatOffset: UInt64?
        var sawFtyp = false
        var boxCount = 0

        while offset + 8 <= fileSize, boxCount < 256 {
            do {
                try handle.seek(toOffset: offset)
                guard let header = try handle.read(upToCount: 8), header.count == 8 else { break }
                let size32 = readUInt32BE(header, at: 0)
                guard let boxType = String(data: header[4..<8], encoding: .ascii) else { break }

                if boxCount == 0 && !knownTopLevelBoxes.contains(boxType) {
                    return MP4FaststartReport(
                        isMP4: false,
                        hasMoov: false,
                        hasMdat: false,
                        moovOffset: nil,
                        mdatOffset: nil,
                        isFaststart: true,
                        fileSizeBytes: fileSize,
                        summary: "非 ISO-BMFF/MP4 容器（\(url.lastPathComponent)）",
                        fixCommand: nil
                    )
                }

                if boxType == "ftyp" { sawFtyp = true }
                if boxType == "moov", moovOffset == nil { moovOffset = offset }
                if boxType == "mdat", mdatOffset == nil { mdatOffset = offset }

                if moovOffset != nil && mdatOffset != nil { break }

                var boxSize: UInt64
                if size32 == 0 {
                    boxSize = fileSize - offset
                } else if size32 == 1 {
                    guard offset + 16 <= fileSize,
                          let ext = try handle.read(upToCount: 8),
                          ext.count == 8 else { break }
                    boxSize = readUInt64BE(ext, at: 0)
                    guard boxSize >= 16 else { break }
                } else {
                    boxSize = UInt64(size32)
                    guard boxSize >= 8 else { break }
                }

                if boxSize > fileSize - offset { break }
                offset += boxSize
                boxCount += 1
            } catch {
                break
            }
        }

        let isMP4 = sawFtyp || moovOffset != nil || mdatOffset != nil
        guard isMP4 else {
            return MP4FaststartReport(
                isMP4: false,
                hasMoov: false,
                hasMdat: false,
                moovOffset: nil,
                mdatOffset: nil,
                isFaststart: true,
                fileSizeBytes: fileSize,
                summary: "未检测到 MP4 box 结构",
                fixCommand: nil
            )
        }

        let hasMoov = moovOffset != nil
        let hasMdat = mdatOffset != nil
        let faststart = hasMoov && (!hasMdat || (moovOffset ?? UInt64.max) < (mdatOffset ?? UInt64.max))
        let fixCmd = faststart ? nil : "ffmpeg -i \"\(url.path)\" -c copy -movflags +faststart \"\(url.deletingPathExtension().path)_faststart.mp4\""

        let summary: String
        if !hasMoov {
            summary = "\(url.lastPathComponent) 缺少 moov atom（容器不完整）"
        } else if faststart {
            summary = "\(url.lastPathComponent) faststart 正常（moov @ \(moovOffset ?? 0) < mdat @ \(mdatOffset ?? 0)）"
        } else {
            summary = "\(url.lastPathComponent) 非 faststart（mdat @ \(mdatOffset ?? 0) 先于 moov @ \(moovOffset ?? 0)），平台起播/抽帧会变慢"
        }

        return MP4FaststartReport(
            isMP4: true,
            hasMoov: hasMoov,
            hasMdat: hasMdat,
            moovOffset: moovOffset,
            mdatOffset: mdatOffset,
            isFaststart: faststart,
            fileSizeBytes: fileSize,
            summary: summary,
            fixCommand: fixCmd
        )
    }

    @MainActor
    static func primaryVideoAssetURL(for itemID: String, store: WorkspaceStore) -> URL? {
        let videoExts: Set<String> = ["mp4", "mov", "m4v"]
        let fm = FileManager.default
        let assets = store.rawState["assets"] as? [[String: Any]] ?? []
        var candidates: [(score: Int, size: Int64, url: URL)] = []

        for asset in assets {
            let epID = (asset["episodeId"] as? String) ?? (asset["contentId"] as? String)
            guard epID == itemID else { continue }
            let status = (asset["status"] as? String) ?? ""
            if status == "quarantined" || status == "skipped" { continue }

            let rel = (asset["relativePath"] as? String) ?? ""
            let src = (asset["sourcePath"] as? String) ?? ""
            let ext = URL(fileURLWithPath: !src.isEmpty ? src : rel).pathExtension.lowercased()
            guard videoExts.contains(ext) else { continue }

            let url: URL? = {
                if !src.isEmpty && fm.fileExists(atPath: src) {
                    return URL(fileURLWithPath: src)
                }
                if !rel.isEmpty {
                    let inRoot = store.appRoot.appendingPathComponent("assets").appendingPathComponent(rel)
                    if fm.fileExists(atPath: inRoot.path) { return inRoot }
                }
                return nil
            }()
            guard let resolved = url else { continue }

            let name = resolved.lastPathComponent
            let role = (asset["role"] as? String) ?? ""
            var score = 0
            if role == "render" || role == "video" { score += 50 }
            if !rel.contains("试听") && !name.contains("试听") && !name.contains("样片") { score += 30 }
            if !name.contains("无BGM") && !name.lowercased().contains("nobgm") && !name.hasSuffix("-ig.mp4") { score += 20 }
            let size = (asset["bytes"] as? NSNumber)?.int64Value ?? 0
            candidates.append((score, size, resolved))
        }

        return candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.size > $1.size
        }.first?.url
    }

    @MainActor
    static func igVariantVideoAssetURL(for itemID: String, primaryVideo: URL?, store: WorkspaceStore) -> URL? {
        let fm = FileManager.default
        if let primaryVideo {
            let dir = primaryVideo.deletingLastPathComponent()
            let stem = primaryVideo.deletingPathExtension().lastPathComponent
            let directVariants = [
                dir.appendingPathComponent("\(stem)-ig.mp4"),
                dir.appendingPathComponent("成片-ig.mp4"),
            ]
            if let hit = directVariants.first(where: { fm.fileExists(atPath: $0.path) }) {
                return hit
            }
        }
        let assets = store.rawState["assets"] as? [[String: Any]] ?? []
        for asset in assets {
            let epID = (asset["episodeId"] as? String) ?? (asset["contentId"] as? String)
            guard epID == itemID else { continue }
            let src = (asset["sourcePath"] as? String) ?? ""
            let rel = (asset["relativePath"] as? String) ?? ""
            let lower = (!src.isEmpty ? src : rel).lowercased()
            if lower.hasSuffix("-ig.mp4") || lower.hasSuffix("_ig.mp4") {
                if !src.isEmpty && fm.fileExists(atPath: src) { return URL(fileURLWithPath: src) }
                let inRoot = store.appRoot.appendingPathComponent("assets").appendingPathComponent(rel)
                if fm.fileExists(atPath: inRoot.path) { return inRoot }
            }
        }
        return nil
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let s = data.startIndex + offset
        return (UInt32(data[s]) << 24)
            | (UInt32(data[s + 1]) << 16)
            | (UInt32(data[s + 2]) << 8)
            | UInt32(data[s + 3])
    }

    private static func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
        let s = data.startIndex + offset
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(data[s + i])
        }
        return value
    }
}
