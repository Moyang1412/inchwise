import Foundation

extension WorkspaceStore {
    /// Query keys that say which video a link is (YouTube's `v`, B站's `p` part…); every other key is tracking or
    /// share noise and is dropped.
    static let identityQueryKeys: Set<String> = ["v", "p", "id", "aid", "bvid", "modal_id", "note_id", "item_id", "vid"]

    /// One string per video, for comparing links. Scheme, `www.`/`m.`, fragment, trailing slashes and tracking
    /// parameters don't count; the host is case-insensitive but the path keeps its case (BV号 and YouTube ids are
    /// case-sensitive). Dropping the whole query once made every `youtube.com/watch?v=…` the same video.
    func normalizeURLForMatch(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let parts = URLComponents(string: withScheme), var host = parts.host?.lowercased(), !host.isEmpty else {
            var fallback = trimmed
            while fallback.hasSuffix("/") { fallback.removeLast() }
            return fallback.lowercased()
        }
        for prefix in ["www.", "m."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        var query = (parts.queryItems ?? [])
            .filter { Self.identityQueryKeys.contains($0.name.lowercased()) && !($0.value ?? "").isEmpty }
            .map { "\($0.name.lowercased())=\($0.value ?? "")" }
        if host == "youtu.be", path.count > 1 {       // youtu.be/ID is youtube.com/watch?v=ID
            query = ["v=\(path.dropFirst())"] + query.filter { !$0.hasPrefix("v=") }
            host = "youtube.com"
            path = "/watch"
        }
        query.sort()
        return host + path + (query.isEmpty ? "" : "?" + query.joined(separator: "&"))
    }

    func extractIssueCode(from item: [String: Any]) -> String? {
        if let code = item["issueCode"] as? String, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return code.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ext = item["externalId"] as? String, !ext.isEmpty {
            let parts = ext.split(separator: ":").map(String.init)
            if parts.count >= 3, parts[0] == "notion", parts[1] == "release", !parts[2].isEmpty {
                return parts[2]
            }
        }
        if let body = item["body"] as? String {
            for line in body.components(separatedBy: .newlines).prefix(8) {
                let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                for prefix in ["期号：", "期号:", "issue:", "Issue:"] {
                    if t.hasPrefix(prefix) {
                        let val = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !val.isEmpty { return val }
                    }
                }
            }
        }
        return nil
    }

    func resolveEpisodeIndex(match: VideoMatchHint, in rows: [[String: Any]], defaultItemID: String?, requireUnique: Bool = false) -> Int? {
        func choose(_ candidates: [Int]) -> Int? { requireUnique && candidates.count != 1 ? nil : candidates.first }
        if let eid = match.episodeId, let idx = rows.firstIndex(where: { ($0["id"] as? String) == eid }) {
            return idx
        }
        if let ext = match.externalId, !ext.isEmpty {
            let matches = rows.indices.filter { rows[$0]["externalId"] as? String == ext }
            if !matches.isEmpty { return choose(matches) }
        }
        let releases = rawState["releases"] as? [[String: Any]] ?? []
        let wantedPlat = match.platform?.lowercased()
        func releaseTargets(_ matching: [[String: Any]]) -> [Int] {
            let ids = Set(matching.compactMap { $0["episodeId"] as? String })
            return rows.indices.filter { index in (rows[index]["id"] as? String).map(ids.contains) == true }
        }

        if let pid = match.platformPostId, !pid.isEmpty {
            let releaseMatches = releases.filter { ($0["platformPostId"] as? String) == pid }
            if requireUnique {
                let candidates = releaseTargets(releaseMatches.filter { wantedPlat == nil || ($0["platform"] as? String)?.lowercased() == wantedPlat })
                if !candidates.isEmpty { return choose(candidates) }
            }
            if let preferred = releaseMatches.first(where: { wantedPlat == nil || (($0["platform"] as? String)?.lowercased() == wantedPlat) }),
               let ep = preferred["episodeId"] as? String,
               let idx = rows.firstIndex(where: { ($0["id"] as? String) == ep }) {
                return idx
            }
            if !requireUnique, let idx = rows.firstIndex(where: {
                (($0["externalId"] as? String)?.contains(pid) ?? false) || (($0["url"] as? String)?.contains(pid) ?? false)
            }) {
                return idx
            }
        }

        if let normURL = normalizeURLForMatch(match.url) {
            if requireUnique {
                let candidates = releaseTargets(releases.filter {
                    normalizeURLForMatch($0["publishedUrl"] as? String) == normURL || normalizeURLForMatch($0["url"] as? String) == normURL
                }) + rows.indices.filter { normalizeURLForMatch(rows[$0]["url"] as? String) == normURL }
                if !candidates.isEmpty { return choose(Array(Set(candidates))) }
            }
            if let rel = releases.first(where: {
                normalizeURLForMatch($0["publishedUrl"] as? String) == normURL || normalizeURLForMatch($0["url"] as? String) == normURL
            }),
               let ep = rel["episodeId"] as? String,
               let idx = rows.firstIndex(where: { ($0["id"] as? String) == ep }) {
                return idx
            }
            if let idx = rows.firstIndex(where: { normalizeURLForMatch($0["url"] as? String) == normURL }) {
                return idx
            }
        }

        if let code = match.issueCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !code.isEmpty {
            let codeMatches = rows.indices.filter { extractIssueCode(from: rows[$0])?.lowercased() == code }
            if requireUnique, !codeMatches.isEmpty {
                let preferred = codeMatches.filter { wantedPlat != nil && (rows[$0]["platform"] as? String)?.lowercased() == wantedPlat }
                return choose(preferred.isEmpty ? codeMatches : preferred)
            }
            if let wantedPlat,
               let platIdx = codeMatches.first(where: { ((rows[$0]["platform"] as? String)?.lowercased() == wantedPlat) || ((rows[$0]["externalId"] as? String)?.lowercased().contains(":\(wantedPlat):") ?? false) }) {
                return platIdx
            }
            if let first = codeMatches.first { return first }
        }

        if let title = match.title?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !title.isEmpty {
            let titleMatches = rows.indices.filter {
                (($0 < rows.count ? rows[$0]["title"] as? String : nil)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title)
            }
            if requireUnique, !titleMatches.isEmpty {
                let preferred = titleMatches.filter { wantedPlat != nil && (rows[$0]["platform"] as? String)?.lowercased() == wantedPlat }
                return choose(preferred.isEmpty ? titleMatches : preferred)
            }
            if let wantedPlat,
               let platIdx = titleMatches.first(where: { (rows[$0]["platform"] as? String)?.lowercased() == wantedPlat }) {
                return platIdx
            }
            if let first = titleMatches.first { return first }
        }

        if let def = defaultItemID, let idx = rows.firstIndex(where: { ($0["id"] as? String) == def }) {
            return idx
        }
        return nil
    }
}
