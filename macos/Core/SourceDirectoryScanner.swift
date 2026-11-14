import CryptoKit
import Foundation
import UniformTypeIdentifiers

struct ScannedSourceFile: Sendable {
    let relativePath: String
    let sourcePath: String
    let role: String
    let mediaType: String
    let bytes: Int64
    let sha256: String
    let modifiedAt: String?
}

struct ContentDirectoryScan: Sendable {
    let directoryPath: String
    let title: String
    let sourceHash: String
    let files: [ScannedSourceFile]
    let counts: [String: Int]
    let totalBytes: Int64
    let errors: [String]
}

enum SourceDirectoryScanner {
    static let knownRoles = ["research", "script", "storyboard", "handoff", "qa", "build", "subtitle", "audio", "video", "image", "evidence", "other"]

    static func scan(path: String) throws -> ContentDirectoryScan {
        let root = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let values = try root.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw ScanError.notDirectory }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { throw ScanError.unreadable }

        var files: [ScannedSourceFile] = []
        var counts: [String: Int] = [:]
        var totalBytes: Int64 = 0
        var errors: [String: Int] = [:]
        var errorList: [String] = []
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"

        for case let fileURL as URL in enumerator {
            let rawRelative = fileURL.path.replacingOccurrences(of: prefix, with: "")
            do {
                let fileValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                if fileValues.isSymbolicLink == true {
                    errorList.append("\(rawRelative)：符号链接已跳过")
                    continue
                }
                guard fileValues.isRegularFile == true else { continue }
                let normalizedFile = fileURL.standardizedFileURL.resolvingSymlinksInPath()
                let relative = normalizedFile.path.hasPrefix(prefix) ? String(normalizedFile.path.dropFirst(prefix.count)) : normalizedFile.lastPathComponent
                let bytes = Int64(fileValues.fileSize ?? 0)
                let ext = normalizedFile.pathExtension.lowercased()
                let fileRole = role(for: ext, relativePath: relative)
                let digest = try streamHash(normalizedFile)
                let modifiedAt = fileValues.contentModificationDate.map { ISO8601DateFormatter().string(from: $0) }
                let mediaType = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
                files.append(ScannedSourceFile(relativePath: relative, sourcePath: normalizedFile.path, role: fileRole, mediaType: mediaType, bytes: bytes, sha256: digest, modifiedAt: modifiedAt))
                counts[fileRole, default: 0] += 1
                totalBytes += bytes
            } catch {
                errors[rawRelative, default: 0] += 1
                errorList.append("\(rawRelative)：\(error.localizedDescription)")
            }
        }

        guard !files.isEmpty else { throw ScanError.empty }
        let sourceHash = hashText(files.map(\.sha256).sorted().joined(separator: "\n"))
        return ContentDirectoryScan(
            directoryPath: root.path,
            title: root.lastPathComponent.isEmpty ? "导入内容" : root.lastPathComponent,
            sourceHash: sourceHash,
            files: files.sorted { $0.relativePath < $1.relativePath },
            counts: counts,
            totalBytes: totalBytes,
            errors: errorList
        )
    }

    static func role(for ext: String, relativePath: String = "") -> String {
        let lower = relativePath.lowercased()
        if ["md", "txt", "rtf", "pdf", "doc", "docx"].contains(ext) {
            if lower.contains("分镜") || lower.contains("storyboard") { return "storyboard" }
            if lower.contains("交接") || lower.contains("handoff") || lower.contains("简报") { return "handoff" }
            if lower.contains("总稿") || lower.contains("念稿") || lower.contains("脚本") || lower.contains("script") { return "script" }
            return "research"
        }
        if ext == "py" {
            if lower.contains("qa") { return "qa" }
            if lower.contains("build") || lower.contains("封面") || lower.contains("短片") { return "build" }
            return "other"
        }
        if ["srt", "vtt", "ass"].contains(ext) { return "subtitle" }
        if ["wav", "mp3", "m4a", "ogg", "flac"].contains(ext) { return "audio" }
        if ["mp4", "mov", "mkv", "webm"].contains(ext) { return "video" }
        if ["png", "jpg", "jpeg", "webp", "gif"].contains(ext) { return "image" }
        if ["json", "csv", "log"].contains(ext) { return "evidence" }
        return "other"
    }

    private static func streamHash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func hashText(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum ScanError: LocalizedError {
        case notDirectory
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .notDirectory: return "所选路径不是目录"
            case .unreadable: return "无法读取所选目录"
            case .empty: return "目录里没有可索引的文件"
            }
        }
    }
}
