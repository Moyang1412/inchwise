import Foundation

extension Notification.Name {
    static let accountAvatarsDidChange = Notification.Name("Inchwise.accountAvatarsDidChange")
}

extension WorkspaceStore {
    var remoteImageRevision: Int { remoteImages.revision }

    func avatarFileURL(accountID: String) -> URL? {
        guard account(byID: accountID) != nil else { return nil }
        return remoteImages.file(in: .avatars, named: RemoteImageCache.fileKey(accountID))
    }

    func brandAvatarFileURL(brand: String) -> URL? {
        accounts.lazy.filter { $0.enabled && $0.brand == brand }.compactMap {
            self.remoteImages.file(in: .avatars, named: RemoteImageCache.fileKey($0.id))
        }.first
    }

    func recordAvatar(accountID: String, remoteURL: URL) {
        recordAccountAvatar(accountID: accountID, remoteURL: remoteURL)
    }

    @discardableResult
    func recordAccountAvatar(accountID: String, remoteURL: URL) -> Task<Void, Never>? {
        guard account(byID: accountID) != nil else { return nil }
        let stateID = snapshot.stateID
        let platform = account(byID: accountID)?.platform ?? ""
        guard FollowerAPI.allowedImageURL(remoteURL.absoluteString) != nil else {
            logAvatarIssue(accountID: accountID, platform: platform, reason: "host_not_allowed", detail: remoteURL.host ?? "")
            return nil
        }
        return remoteImages.record(in: .avatars, named: RemoteImageCache.fileKey(accountID), url: remoteURL,
                                    isCurrent: { [weak self] in
            guard let self, snapshot.stateID == stateID else { return false }
            return account(byID: accountID) != nil
        }, didInstall: { [weak self] in self?.notifyImageDownloaded() },
           didFail: { [weak self] detail in
            self?.logAvatarIssue(accountID: accountID, platform: platform, reason: "download_failed", detail: detail)
        })
    }

    func takeAccountAvatar(accountID: String) throws -> CachedRemoteImage? {
        try remoteImages.remove(in: .avatars, named: RemoteImageCache.fileKey(accountID))
    }

    func restoreAccountAvatar(_ image: CachedRemoteImage, accountID: String) throws {
        try remoteImages.install(image, in: .avatars, named: RemoteImageCache.fileKey(accountID))
    }

    func workCoverFileKey(platform: String, workID: String) -> String {
        RemoteImageCache.fileKey(platform + "-" + workID)
    }

    func workCoverFileURLs() -> [String: URL] { remoteImages.files(in: .workCovers) }

    func recordWorkCover(platform: String, workID: String, remoteURL: URL) {
        let stateID = snapshot.stateID
        remoteImages.record(in: .workCovers, named: workCoverFileKey(platform: platform, workID: workID), url: remoteURL,
                            isCurrent: { [weak self] in self?.snapshot.stateID == stateID },
                            didInstall: { [weak self] in self?.notifyImageDownloaded() },
                            didFail: { [weak self] detail in
            self?.appendDiagnostic("works", ["platform": platform, "work": workID, "coverFailure": detail])
        })
    }

    /// logs/avatar.jsonl — why a photo didn't land (no field, host, HTTP status), never URLs' queries or keys.
    func logAvatarIssue(accountID: String, platform: String, reason: String, detail: String = "") {
        appendDiagnostic("avatar", ["platform": platform, "account": accountID, "reason": reason, "detail": detail])
    }

    /// logs/<name>.jsonl, one JSON object per line with a timestamp.
    func appendDiagnostic(_ name: String, _ fields: [String: Any]) {
        let logs = appRoot.appendingPathComponent("logs", isDirectory: true)
        var entry = fields
        entry["time"] = ISO8601DateFormatter().string(from: Date())
        guard var line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes]),
              (try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)) != nil else { return }
        line.append(0x0a)
        let file = logs.appendingPathComponent(name + ".jsonl")
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: file, options: .atomic)
        }
    }

    /// A photo removed or put back (deleting an account, undo): said at once.
    func notifyAccountImagesChanged() {
        imageNoticeQueued = false
        NotificationCenter.default.post(name: .accountAvatarsDidChange, object: self)
    }

    /// A downloaded photo: the first of a batch shows at once; the rest of a burst (a page of covers landing together)
    /// arrive as one more notice a moment later, instead of one full page reload per picture.
    func notifyImageDownloaded() {
        if imageNoticeHold != nil { imageNoticeQueued = true; return }
        notifyAccountImagesChanged()
        imageNoticeHold = PanelUI.feedbackTimer(after: .milliseconds(400)) { [weak self] in
            guard let self else { return }
            self.imageNoticeHold = nil
            if self.imageNoticeQueued { self.notifyImageDownloaded() }
        }
    }
}
