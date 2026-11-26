import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CachedRemoteImage: Sendable {
    let contents: Data
    let fileExtension: String
    let sourceFingerprint: String?
}

@MainActor
final class RemoteImageCache {
    enum Folder: String {
        case avatars
        case workCovers = "covers/works"
    }

    typealias Fetch = @Sendable (URL) async throws -> Data
    var fetch: Fetch = RemoteImageDownloader.fetch
    private(set) var revision = 0

    private struct Key: Hashable {
        let folder: Folder
        let name: String
    }

    private struct Pending {
        let sourceFingerprint: String
        let task: Task<Void, Never>
    }

    private let root: URL
    private let fileManager = FileManager.default
    private var folders: [Folder: [String: URL]] = [:]
    private var pending: [Key: Pending] = [:]
    private static let sourceAttribute = "io.inchwise.remote-image-source"

    init(root: URL) { self.root = root }

    deinit { for download in pending.values { download.task.cancel() } }

    static func fileKey(_ id: String) -> String {
        let safeCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-"))
        guard !id.isEmpty, id.utf8.count <= 200, !id.hasPrefix("."),
              id.unicodeScalars.allSatisfy(safeCharacters.contains) else { return "~" + fingerprint(id) }
        return id
    }

    func files(in folder: Folder) -> [String: URL] {
        if let files = folders[folder] { return files }
        let directory = directory(for: folder)
        let contents = (try? fileManager.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        var files: [String: URL] = [:]
        for url in contents {
            guard !url.pathExtension.isEmpty,
                  let resource = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  resource.isRegularFile == true else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            if let previous = files[name],
               let modifiedAt = try? previous.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               modifiedAt >= (resource.contentModificationDate ?? .distantPast) { continue }
            files[name] = directory.appendingPathComponent(url.lastPathComponent)
        }
        folders[folder] = files
        return files
    }

    func file(in folder: Folder, named name: String) -> URL? {
        guard let url = files(in: folder)[name], fileManager.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func pendingTask(in folder: Folder, named name: String) -> Task<Void, Never>? {
        pending[Key(folder: folder, name: name)]?.task
    }

    @discardableResult
    func record(in folder: Folder, named name: String, url: URL,
                isCurrent: @escaping @MainActor () -> Bool,
                didInstall: @escaping @MainActor () -> Void,
                didFail: (@MainActor (String) -> Void)? = nil) -> Task<Void, Never>? {
        guard let url = FollowerAPI.allowedImageURL(url.absoluteString) else { return nil }
        let key = Key(folder: folder, name: name)
        let source = Self.fingerprint(url.absoluteString)
        if let download = pending[key], download.sourceFingerprint == source { return download.task }
        pending.removeValue(forKey: key)?.task.cancel()
        if let current = file(in: folder, named: name), fingerprint(at: current) == source { return nil }

        let fetch = self.fetch
        let task = Task { [weak self] in
            let download = Task.detached(priority: .utility) {
                let contents = try await fetch(url)
                try Task.checkCancellation()
                return try RemoteImageDownloader.decode(contents, sourceFingerprint: source)
            }
            let result = await withTaskCancellationHandler {
                await download.result
            } onCancel: {
                download.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.pending.removeValue(forKey: key)
            let image: CachedRemoteImage
            switch result {
            case .success(let value): image = value
            case .failure(let error):
                didFail?(RemoteImageDownloader.describe(error, host: url.host))
                return
            }
            guard isCurrent(), (try? self.install(image, in: folder, named: name)) != nil else { return }
            didInstall()
        }
        pending[key] = Pending(sourceFingerprint: source, task: task)
        return task
    }

    func remove(in folder: Folder, named name: String) throws -> CachedRemoteImage? {
        pending.removeValue(forKey: Key(folder: folder, name: name))?.task.cancel()
        guard let url = file(in: folder, named: name) else { return nil }
        let image = CachedRemoteImage(contents: try Data(contentsOf: url), fileExtension: url.pathExtension,
                                      sourceFingerprint: fingerprint(at: url))
        try fileManager.removeItem(at: url)
        folders[folder]?[name] = nil
        revision &+= 1
        return image
    }

    func install(_ image: CachedRemoteImage, in folder: Folder, named name: String) throws {
        let previous = file(in: folder, named: name)
        let directory = directory(for: folder)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: NSNumber(value: 0o700)])
        let temporary = directory.appendingPathComponent("." + UUID().uuidString)
        defer { try? fileManager.removeItem(at: temporary) }
        try image.contents.write(to: temporary, options: .withoutOverwriting)
        try fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: temporary.path)
        if let source = image.sourceFingerprint {
            let stored = source.withCString {
                setxattr(temporary.path, Self.sourceAttribute, $0, source.utf8.count, 0, 0)
            }
            guard stored == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
        let destination = directory.appendingPathComponent(name).appendingPathExtension(image.fileExtension)
        guard rename(temporary.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        if let previous, previous != destination { try? fileManager.removeItem(at: previous) }
        folders[folder, default: [:]][name] = destination
        revision &+= 1
    }

    private func directory(for folder: Folder) -> URL {
        root.appendingPathComponent(folder.rawValue, isDirectory: true)
    }

    private func fingerprint(at url: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let read = getxattr(url.path, Self.sourceAttribute, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        return read == bytes.count ? String(bytes: bytes, encoding: .utf8) : nil
    }

    nonisolated private static func fingerprint(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum RemoteImageDownloader {
    static let maximumBytes = 2 * 1024 * 1024

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = IntegrationLimits.followerRequest
        return URLSession(configuration: configuration, delegate: ImageRedirects(), delegateQueue: nil)
    }()

    static let fetch: RemoteImageCache.Fetch = { url in
        do {
            return try await performFetch(url, referer: nil)
        } catch let error as URLError where (error.userInfo["status"] as? Int) == 403 {
            guard let referer = fallbackReferer(for: url) else { throw error }
            return try await performFetch(url, referer: referer)
        }
    }

    private static func performFetch(_ url: URL, referer: String?) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: IntegrationLimits.followerRequest)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse, userInfo: ["status": (response as? HTTPURLResponse)?.statusCode ?? 0])
        }
        guard http.expectedContentLength <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    private static func fallbackReferer(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        func matches(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if matches("tc.qq.com") || matches("finder.video.qq.com") { return "https://channels.weixin.qq.com/" }
        if matches("tiktokcdn.com") || matches("tiktokcdn-us.com") || matches("tiktokcdn-eu.com")
            || matches("tiktokcdn-in.com") || matches("tiktokcdn-sg.com") || matches("tiktokcdn-ap.com")
            || matches("tiktokv.com") || matches("tiktokv.eu") || matches("tiktokv.us")
            || matches("ibyteimg.com") || matches("byteoversea.com") {
            return "https://www.tiktok.com/"
        }
        if matches("hdslb.com") { return "https://www.bilibili.com/" }
        if matches("xhscdn.com") || matches("xhscdn.net") || matches("xiaohongshu.com") || matches("rednotecdn.com") {
            return "https://www.xiaohongshu.com/"
        }
        return nil
    }

    static func describe(_ error: Error, host: String?) -> String {
        let where_ = host ?? "?"
        if let error = error as? URLError {
            if let status = error.userInfo["status"] as? Int { return "\(where_) HTTP \(status)" }
            return "\(where_) \(error.code.rawValue == URLError.cannotDecodeContentData.rawValue ? "not an image" : "URLError \(error.code.rawValue)")"
        }
        return "\(where_) \(type(of: error))"
    }

    static func preview(at url: URL) async -> Data? {
        guard let url = FollowerAPI.allowedImageURL(url.absoluteString), let contents = try? await fetch(url) else { return nil }
        return (try? decode(contents, sourceFingerprint: nil))?.contents
    }

    static func decode(_ data: Data, sourceFingerprint: String?) throws -> CachedRemoteImage {
        guard data.count <= maximumBytes,
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(image) == .statusComplete,
              let identifier = CGImageSourceGetType(image), let type = UTType(identifier as String),
              type.conforms(to: .image), let fileExtension = type.preferredFilenameExtension,
              CGImageSourceCreateThumbnailAtIndex(image, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 128,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) != nil else { throw URLError(.cannotDecodeContentData) }
        return CachedRemoteImage(contents: data, fileExtension: fileExtension, sourceFingerprint: sourceFingerprint)
    }
}

private final class ImageRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let destination = request.url.flatMap { FollowerAPI.allowedImageURL($0.absoluteString) }
        completionHandler(destination == nil ? nil : request)
    }
}
